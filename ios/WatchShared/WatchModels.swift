import Foundation

// Shared by the iPhone app, the Watch app and the Watch complications. Plain Foundation only, so it builds on watchOS.

// MARK: Phone to Watch

/// One exercise in today's workout, as the Watch shows it.
struct WatchExercise: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var sets: Int
    var reps: Int
    /// "reps", "seconds" or "yards".
    var quantityUnit: String
    /// Whether a load is logged (false for bodyweight exercises).
    var usesWeight: Bool
    var lastWeight: Double?
    var lastReps: Int?
}

struct WatchWorkoutPlan: Codable, Equatable {
    var scheduleItemId: String
    var title: String
    var exercises: [WatchExercise]
}

struct WatchMilestone: Codable, Equatable {
    var title: String
    var targetWeek: Int?
    var phaseName: String
}

/// Everything the Watch shows, in one small value. The phone sends the latest one after every change,
/// and the Watch edits its own copy right away when you log something, so it never waits on the phone.
struct WatchSnapshot: Codable, Equatable {
    /// "yyyy-MM-dd" the snapshot was made for.
    var date: String
    var updatedAt: Date
    /// "WHOOP" or "Apple Watch".
    var source: String
    /// "Recovery" or "Readiness".
    var scoreName: String
    /// "Strain" or "Load".
    var loadName: String
    var score: Double?
    /// "Ready", "Steady" or "Take it easy".
    var scoreWord: String?
    var load: Double?
    /// Sleep as a percent of the need.
    var sleepPercent: Double?
    var sleepHours: Double?
    var phase: Int
    var phaseName: String
    var daysSinceSurgery: Int?
    var waterOz: Int
    var waterTargetOz: Int
    /// Today's check-in, nil until it is logged.
    var pain: Int?
    var swelling: Int?
    var milestone: WatchMilestone?
    var workout: WatchWorkoutPlan?
    var runPlan: RunPlan

    /// The same snapshot with anything left over from an earlier day cleared, so yesterday's score and water don't show as today's.
    func forToday(_ now: Date = Date()) -> WatchSnapshot {
        guard date != Day.string(now) else { return self }
        var fresh = self
        fresh.score = nil
        fresh.scoreWord = nil
        fresh.load = nil
        fresh.sleepPercent = nil
        fresh.sleepHours = nil
        fresh.waterOz = 0
        fresh.pain = nil
        fresh.swelling = nil
        return fresh
    }

    var checkinDone: Bool { pain != nil }
    var waterProgress: Double { waterTargetOz > 0 ? min(Double(waterOz) / Double(waterTargetOz), 1) : 0 }

    /// "Phase 2 · Load · Day 41"
    var phaseLine: String {
        var line = "Phase \(phase) · \(phaseName)"
        if let days = daysSinceSurgery { line += " · Day \(days)" }
        return line
    }

    /// Applies something just logged on the Watch, so the screen is right before the phone has answered.
    mutating func apply(_ action: WatchWrite.Action) {
        switch action {
        case .checkin(let pain, let swelling):
            self.pain = pain
            self.swelling = swelling
        case .water(let oz):
            waterOz += oz
        case .startWorkout, .logSet, .finishWorkout, .run:
            break
        }
    }
}

// MARK: Watch to phone

/// Something done on the Watch that the phone must save. The id is made on the Watch, so a delivery
/// that happens twice (or a retry) is saved once.
struct WatchWrite: Codable, Equatable, Identifiable {
    enum Action: Codable, Equatable {
        case checkin(pain: Int, swelling: Int)
        case water(oz: Int)
        /// Starts today's workout on the phone, unless one is already open.
        case startWorkout(scheduleItemId: String)
        /// `index` is the position of the set within its exercise, starting at 0.
        case logSet(scheduleItemId: String, exerciseId: String, index: Int, weight: Double?, reps: Int?)
        case finishWorkout(scheduleItemId: String)
        /// A run recorded on the Watch. The Watch has already saved it to Health.
        case run(RunRecord)
    }

    var id: UUID
    var createdAt: Date
    var action: Action

    init(_ action: Action, id: UUID = UUID(), createdAt: Date = Date()) {
        self.id = id
        self.createdAt = createdAt
        self.action = action
    }
}

/// Remembers which writes were already saved, so a repeated delivery does nothing.
struct WatchWriteLedger: Codable, Equatable {
    static let limit = 500
    private(set) var seen: [UUID] = []

    func contains(_ id: UUID) -> Bool { seen.contains(id) }

    /// True the first time an id is claimed.
    mutating func claim(_ id: UUID) -> Bool {
        guard !seen.contains(id) else { return false }
        seen.append(id)
        if seen.count > Self.limit { seen.removeFirst(seen.count - Self.limit) }
        return true
    }
}

// MARK: Transport

/// How values are packed for WatchConnectivity, which only carries property lists.
enum WatchCodec {
    static let snapshotKey = "snapshot"
    static let writeKey = "write"

    /// Milliseconds, not ISO 8601 (which drops the fraction). The Watch compares when a write was made with when a snapshot was built.
    static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .millisecondsSince1970
        return e
    }

    static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .millisecondsSince1970
        return d
    }

    static func pack(_ snapshot: WatchSnapshot) throws -> [String: Any] { [snapshotKey: try encoder.encode(snapshot)] }
    static func pack(_ write: WatchWrite) throws -> [String: Any] { [writeKey: try encoder.encode(write)] }

    static func snapshot(from payload: [String: Any]) -> WatchSnapshot? {
        (payload[snapshotKey] as? Data).flatMap { try? decoder.decode(WatchSnapshot.self, from: $0) }
    }

    static func write(from payload: [String: Any]) -> WatchWrite? {
        (payload[writeKey] as? Data).flatMap { try? decoder.decode(WatchWrite.self, from: $0) }
    }

    static func data(_ snapshot: WatchSnapshot) -> Data? { try? encoder.encode(snapshot) }
    static func snapshot(from data: Data) -> WatchSnapshot? { try? decoder.decode(WatchSnapshot.self, from: data) }
}

/// The latest snapshot, kept in the App Group so the Watch app and its complications read the same copy.
enum WatchSnapshotStore {
    private static let key = "latestSnapshot"

    private static var defaults: UserDefaults {
        let group = Bundle.main.object(forInfoDictionaryKey: "AppGroupID") as? String
        return group.flatMap { UserDefaults(suiteName: $0) } ?? .standard
    }

    static func load() -> WatchSnapshot? { defaults.data(forKey: key).flatMap(WatchCodec.snapshot(from:)) }

    static func save(_ snapshot: WatchSnapshot) {
        if let data = WatchCodec.data(snapshot) { defaults.set(data, forKey: key) }
    }
}
