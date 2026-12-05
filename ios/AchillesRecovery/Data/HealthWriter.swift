import Foundation

/// What the user has allowed, saved on this device.
struct HealthPreferences {
    enum Category: String, CaseIterable, Identifiable {
        case food, water, body, runs, lifts

        var id: String { rawValue }

        var title: String {
            switch self {
            case .food: "Food"
            case .water: "Water"
            case .body: "Weight and waist"
            case .runs: "GPS runs"
            case .lifts: "Strength workouts"
            }
        }
    }

    var defaults: UserDefaults = .standard

    /// Set once the Apple Health permission sheet has been shown. Health never says what was allowed to be read.
    var connected: Bool {
        get { defaults.bool(forKey: "healthConnected") }
        nonmutating set { defaults.set(newValue, forKey: "healthConnected") }
    }

    func writes(_ category: Category) -> Bool { defaults.object(forKey: "healthWrite.\(category.rawValue)") as? Bool ?? true }
    func setWrites(_ category: Category, _ on: Bool) { defaults.set(on, forKey: "healthWrite.\(category.rawValue)") }
}

/// One number to put into Apple Health. `id` is our own, so saving again replaces it instead of adding a copy.
struct HealthQuantity: Equatable {
    enum Kind: CaseIterable { case energy, protein, carbs, fat, water, bodyMass, waist }

    var id: String
    var kind: Kind
    var value: Double
    var date: Date
}

struct HealthWorkoutRecord: Equatable {
    enum Activity { case run, strength }

    var id: String
    var activity: Activity
    var start: Date
    var end: Date
    var distanceM: Double?
    /// [[latitude, longitude]]
    var route: [[Double]] = []
}

/// Where write-back goes: HealthKit in the app, a fake in tests.
protocol HealthSink {
    func save(_ quantities: [HealthQuantity]) async throws
    func delete(ids: [String], kinds: Set<HealthQuantity.Kind>) async throws
    /// Replaces any workout saved earlier under the same id.
    func save(_ workout: HealthWorkoutRecord) async throws
    func deleteWorkout(id: String) async throws
}

/// Copies what the app logs into Apple Health. The stores call it after their own saves succeed.
/// A Health failure never fails the save: it is kept in `lastError` for the settings screen.
@MainActor
final class HealthWriter {
    static let shared = HealthWriter(sink: HealthSystem.sink, preferences: HealthPreferences())

    private let sink: HealthSink
    private let preferences: HealthPreferences
    private var tail: Task<Void, Never>?
    private(set) var lastError: String?

    init(sink: HealthSink, preferences: HealthPreferences) {
        self.sink = sink
        self.preferences = preferences
    }

    // MARK: Food and water

    /// Brings one day's food into line. An end-of-day total stands in for the foods, so only it is written.
    func syncFood(date: String, logs: [DailyLog], removed: [String] = []) {
        let eod = logs.last { $0.itemName == FuelMath.endOfDayName }
        let counted = eod.map { [$0] } ?? logs
        let kept = Set(counted.map(\.id))
        let dropped = logs.map(\.id).filter { !kept.contains($0) } + removed
        let quantities = counted.flatMap { Self.quantities(for: $0, date: date) }
        // Zero values aren't written, so clear anything saved for them before.
        let written = Set(quantities.map(\.id))
        let stale = (dropped + kept).flatMap { Self.foodIDs($0) }.filter { !written.contains($0) }
        run(.food, saving: preferences.writes(.food) ? quantities : [], deleting: stale, kinds: [.energy, .protein, .carbs, .fat])
    }

    func syncWater(date: String, ounces: Int) {
        let id = "water-\(date)"
        let quantity = HealthQuantity(id: id, kind: .water, value: Double(ounces), date: Self.moment(date))
        run(.water, saving: ounces > 0 && preferences.writes(.water) ? [quantity] : [], deleting: ounces > 0 ? [] : [id], kinds: [.water])
    }

    /// Check-ins are entered outside the app, so they are copied over during each Health sync.
    func syncCheckins(_ checkins: [Checkin]) {
        let quantities = checkins.flatMap { c -> [HealthQuantity] in
            let when = Self.moment(c.date)
            return [
                c.bodyWeight.map { HealthQuantity(id: "checkin-\(c.id)-weight", kind: .bodyMass, value: $0, date: when) },
                c.waist.map { HealthQuantity(id: "checkin-\(c.id)-waist", kind: .waist, value: $0, date: when) },
            ].compactMap { $0 }.filter { $0.value > 0 }
        }
        run(.body, saving: preferences.writes(.body) ? quantities : [], deleting: [], kinds: [.bodyMass, .waist])
    }

    // MARK: Workouts

    /// GPS runs only. A treadmill run is usually recorded by the Watch already.
    func save(run record: RunRecord) {
        guard preferences.writes(.runs), !record.isTreadmill, let start = record.started else { return }
        let workout = HealthWorkoutRecord(id: "run-\(record.id)", activity: .run, start: start,
                                          end: start.addingTimeInterval(Double(max(record.durationS, 1))),
                                          distanceM: record.distanceM, route: record.route ?? [])
        enqueue { try await $0.save(workout) }
    }

    func save(session: WorkoutSession, completedAt: Date) {
        guard preferences.writes(.lifts), let start = TrainStore.date(session.startedAt), completedAt > start else { return }
        // A session left open overnight isn't a real workout length.
        guard completedAt.timeIntervalSince(start) < 6 * 3600 else { return }
        let workout = HealthWorkoutRecord(id: "session-\(session.id)", activity: .strength, start: start, end: completedAt)
        enqueue { try await $0.save(workout) }
    }

    // Deletes happen whether or not writing is switched on, so nothing deleted in the app lingers in Health.
    func deleteRun(_ id: String) { enqueue { try await $0.deleteWorkout(id: "run-\(id)") } }
    func deleteSession(_ id: String) { enqueue { try await $0.deleteWorkout(id: "session-\(id)") } }

    /// Waits for queued writes.
    func flush() async { await tail?.value }

    // MARK: Pieces

    static func quantities(for log: DailyLog, date: String) -> [HealthQuantity] {
        let created = TrainStore.date(log.createdAt).flatMap { Day.string($0) == date ? $0 : nil }
        let when = created ?? moment(date)
        let values: [(String, HealthQuantity.Kind, Int?)] = [
            ("energy", .energy, log.calories), ("protein", .protein, log.protein), ("carbs", .carbs, log.carbs), ("fat", .fat, log.fat),
        ]
        return values.compactMap { suffix, kind, value in
            guard let value, value > 0 else { return nil }
            return HealthQuantity(id: "food-\(log.id)-\(suffix)", kind: kind, value: Double(value), date: when)
        }
    }

    private static func foodIDs(_ logId: String) -> [String] {
        ["energy", "protein", "carbs", "fat"].map { "food-\(logId)-\($0)" }
    }

    /// Noon on the day, or now if noon hasn't come yet.
    static func moment(_ date: String, now: Date = Date()) -> Date {
        let day = Day.parse(date) ?? now
        let noon = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: day) ?? day
        return min(noon, now)
    }

    private func run(_ category: HealthPreferences.Category, saving: [HealthQuantity], deleting: [String], kinds: Set<HealthQuantity.Kind>) {
        guard !saving.isEmpty || !deleting.isEmpty else { return }
        enqueue { sink in
            if !deleting.isEmpty { try await sink.delete(ids: deleting, kinds: kinds) }
            if !saving.isEmpty { try await sink.save(saving) }
        }
    }

    /// Runs writes one at a time, so a quick add then delete can't land out of order.
    private func enqueue(_ work: @escaping (HealthSink) async throws -> Void) {
        guard preferences.connected else { return }
        let previous = tail
        tail = Task { [weak self, sink] in
            await previous?.value
            do {
                try await work(sink)
                self?.lastError = nil
            } catch {
                self?.lastError = error.localizedDescription
            }
        }
    }
}
