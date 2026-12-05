import Foundation

/// Where health data comes from: HealthKit in the app, a fake in tests and demo mode.
/// HealthKit calls stay behind this so scoring and syncing can be tested without it.
protocol HealthSource {
    var isAvailable: Bool { get }
    func requestAuthorization() async throws
    func samples(from: Date, to: Date) async throws -> HealthSamples
    /// Workouts added or deleted since the last `commit`, so older days get rescored.
    func workoutChanges() async throws -> WorkoutChanges
    /// Calls `onChange` when new data arrives, including while the app is in the background.
    func observe(_ onChange: @escaping () async -> Void)
}

struct WorkoutChanges {
    /// The earliest start among the added workouts.
    var earliestAdded: Date?
    /// Whether any were deleted. Health doesn't say from which day.
    var deleted = false
    var commit: () -> Void = {}
}

/// The real HealthKit, or stand-ins that do nothing in demo mode.
enum HealthSystem {
    static let source: HealthSource = DemoMode.isOn ? EmptyHealth() : HealthKitService.shared
    static let sink: HealthSink = DemoMode.isOn ? EmptyHealth() : HealthKitService.shared
}

struct EmptyHealth: HealthSource, HealthSink {
    var isAvailable: Bool { true }
    func requestAuthorization() async throws {}
    func samples(from: Date, to: Date) async throws -> HealthSamples { HealthSamples() }
    func workoutChanges() async throws -> WorkoutChanges { WorkoutChanges() }
    func observe(_ onChange: @escaping () async -> Void) {}
    func save(_ quantities: [HealthQuantity]) async throws {}
    func delete(ids: [String], kinds: Set<HealthQuantity.Kind>) async throws {}
    func save(_ workout: HealthWorkoutRecord) async throws {}
    func deleteWorkout(id: String) async throws {}
}

/// The two things a sync needs from the database.
struct HealthDatabase {
    var sleepNeedHours: () async throws -> Double?
    var save: (HealthDaily) async throws -> Void

    static let live = HealthDatabase(
        sleepNeedHours: {
            let rows: [UserSettings] = try await API.get("user_settings", query: ["order": "created_at", "limit": "1"])
            return rows.first?.sleepNeedHours
        },
        save: { try await API.upsert("health_daily", $0, onConflict: "date") })
}

/// Reads Apple Health, scores each day, and saves the daily summaries to `health_daily`.
@MainActor
final class HealthSync {
    static let shared = HealthSync(source: HealthSystem.source, preferences: HealthPreferences())
    static let backfillDays = 90

    let source: HealthSource
    let preferences: HealthPreferences
    private let database: HealthDatabase
    private var tail: Task<Int, Error>?
    private var observing = false

    init(source: HealthSource, preferences: HealthPreferences, database: HealthDatabase = .live) {
        self.source = source
        self.preferences = preferences
        self.database = database
    }

    var isAvailable: Bool { source.isAvailable }
    var connected: Bool { preferences.connected }

    /// Shows the permission sheet, then marks Health as set up.
    func connect() async throws {
        try await source.requestAuthorization()
        preferences.connected = true
    }

    /// Must run on every launch, or background delivery stops.
    func startObserving() {
        guard connected, isAvailable, !observing else { return }
        observing = true
        source.observe { [weak self] in _ = try? await self?.sync(days: 3) }
    }

    /// Rescores the last `days` days, returning how many rows were saved. Calls run one after another.
    @discardableResult
    func sync(days: Int, now: Date = Date()) async throws -> Int {
        guard connected, isAvailable else { return 0 }
        let previous = tail
        let task = Task { () throws -> Int in
            _ = await previous?.result
            return try await run(days: days, now: now)
        }
        tail = task
        return try await task.value
    }

    private func run(days: Int, now: Date) async throws -> Int {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        let changes = try await source.workoutChanges()
        var span = max(days, 1)
        // A deleted workout could be from any day, so the whole history is rescored.
        if changes.deleted { span = max(span, Self.backfillDays) }
        if let earliest = changes.earliestAdded {
            let back = calendar.dateComponents([.day], from: calendar.startOfDay(for: earliest), to: today).day ?? 0
            span = max(span, min(back + 1, Self.backfillDays))
        }
        let need = try await database.sleepNeedHours() ?? SleepScore.defaultNeed
        let firstSaved = calendar.date(byAdding: .day, value: -(span - 1), to: today) ?? today
        // Scoring needs the baseline days before the first saved one, and a day more for its sleep.
        let firstRead = calendar.date(byAdding: .day, value: -(Readiness.baselineDays + 1), to: firstSaved) ?? firstSaved
        // A failed read throws here, so a locked phone never overwrites good rows with empty ones.
        let samples = try await source.samples(from: calendar.date(byAdding: .day, value: -1, to: firstRead) ?? firstRead, to: now)
        let cutoff = Day.string(firstSaved)
        let rows = HealthSummarizer.days(samples, from: firstRead, through: today, baseNeed: need, calendar: calendar)
            .filter { $0.date >= cutoff && $0.hasData }
        let stamp = ISO8601DateFormatter().string(from: now)
        for var row in rows {
            row.syncedAt = stamp
            try await database.save(row)
        }
        changes.commit()
        return rows.count
    }
}
