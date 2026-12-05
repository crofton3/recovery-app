import Foundation

/// A workout recorded outside this app (a Fitness+ class, a Watch swim), kept for the calendar.
struct HealthWorkout: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var minutes: Double
    var kcal: Double?
}

/// One day of Apple Health, summarised on the phone. Only these summaries leave the device.
struct HealthDaily: Codable, Equatable {
    var date: String
    var readiness: Double?
    var baselineNights: Int?
    var hrvSdnn: Double?
    var rhr: Double?
    var sleepHours: Double?
    var sleepNeedHours: Double?
    var sleepDeepHours: Double?
    var sleepRemHours: Double?
    var load: Double?
    var activeKcal: Double?
    var exerciseMin: Double?
    var steps: Int?
    /// Percent of walking time with an uneven gait.
    var walkingAsymmetry: Double?
    /// Metres per second.
    var walkingSpeed: Double?
    /// Metres.
    var walkingStepLength: Double?
    /// Percent of walking time with both feet down.
    var walkingDoubleSupport: Double?
    var vo2max: Double?
    /// Weight logged in Apple Health by something other than this app.
    var bodyMassLb: Double?
    var workouts: [HealthWorkout]?
    var syncedAt: String?

    var hasData: Bool {
        [hrvSdnn, rhr, sleepHours, load, activeKcal, exerciseMin, walkingAsymmetry, walkingSpeed, vo2max, bodyMassLb].contains { $0 != nil }
            || steps != nil || workouts?.isEmpty == false
    }
}

extension HealthDaily {
    /// Every metric is sent, missing ones as null. The upsert merges, so a column left out would keep its old value.
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(date, forKey: .date)
        try c.encode(readiness, forKey: .readiness)
        try c.encode(baselineNights, forKey: .baselineNights)
        try c.encode(hrvSdnn, forKey: .hrvSdnn)
        try c.encode(rhr, forKey: .rhr)
        try c.encode(sleepHours, forKey: .sleepHours)
        try c.encode(sleepNeedHours, forKey: .sleepNeedHours)
        try c.encode(sleepDeepHours, forKey: .sleepDeepHours)
        try c.encode(sleepRemHours, forKey: .sleepRemHours)
        try c.encode(load, forKey: .load)
        try c.encode(activeKcal, forKey: .activeKcal)
        try c.encode(exerciseMin, forKey: .exerciseMin)
        try c.encode(steps, forKey: .steps)
        try c.encode(walkingAsymmetry, forKey: .walkingAsymmetry)
        try c.encode(walkingSpeed, forKey: .walkingSpeed)
        try c.encode(walkingStepLength, forKey: .walkingStepLength)
        try c.encode(walkingDoubleSupport, forKey: .walkingDoubleSupport)
        try c.encode(vo2max, forKey: .vo2max)
        try c.encode(bodyMassLb, forKey: .bodyMassLb)
        // This column doesn't take null.
        try c.encode(workouts ?? [], forKey: .workouts)
        try c.encodeIfPresent(syncedAt, forKey: .syncedAt)
    }
}

/// Which source the Today rings and Trends follow.
enum RecoverySource: String, CaseIterable, Identifiable {
    case whoop
    case appleHealth = "apple_health"
    case auto

    var id: String { rawValue }

    var title: String {
        switch self {
        case .whoop: "WHOOP"
        case .appleHealth: "Apple Health"
        case .auto: "Auto"
        }
    }
}

/// One day from one source, in shared terms. Mirrors the `recovery_daily` view.
struct RecoveryDaily: Codable, Equatable, Identifiable {
    enum Origin: String, Codable {
        case whoop
        case appleHealth = "apple_health"

        var title: String { self == .whoop ? "WHOOP" : "Apple Watch" }
        /// Our scores have their own names, so they are never passed off as WHOOP's.
        var scoreName: String { self == .whoop ? "Recovery" : "Readiness" }
        var loadName: String { self == .whoop ? "Strain" : "Load" }
    }

    var date: String
    var source: Origin
    var score: Double?
    var load: Double?
    /// The two HRV measures aren't comparable, so they stay in separate fields.
    var hrvRmssd: Double?
    var hrvSdnn: Double?
    var rhr: Double?
    var sleepHours: Double?
    var sleepPerformance: Double?
    var baselineNights: Int?

    var id: String { "\(date)-\(source.rawValue)" }
    var hrv: Double? { source == .whoop ? hrvRmssd : hrvSdnn }

    init(whoop w: WhoopDaily) {
        date = w.date
        source = .whoop
        score = w.recoveryScore
        load = w.strain
        hrvRmssd = w.hrv
        rhr = w.rhr
        sleepHours = w.sleepHours
        sleepPerformance = w.sleepPerformance
    }

    init(health h: HealthDaily) {
        date = h.date
        source = .appleHealth
        score = h.readiness
        load = h.load
        hrvSdnn = h.hrvSdnn
        rhr = h.rhr
        sleepHours = h.sleepHours
        sleepPerformance = SleepScore.performance(hours: h.sleepHours, need: h.sleepNeedHours ?? SleepScore.defaultNeed)
        baselineNights = h.baselineNights
    }

    /// One row per date, oldest first, following the setting. Auto takes WHOOP for any day it has a score.
    static func resolve(_ rows: [RecoveryDaily], source setting: RecoverySource) -> [RecoveryDaily] {
        Dictionary(grouping: rows, by: \.date).compactMap { _, day -> RecoveryDaily? in
            let whoop = day.first { $0.source == .whoop }
            let health = day.first { $0.source == .appleHealth }
            switch setting {
            case .whoop: return whoop
            case .appleHealth: return health
            case .auto: return whoop?.score != nil ? whoop : health ?? whoop
            }
        }
        .sorted { $0.date < $1.date }
    }
}

struct HealthReading: Equatable {
    var date: Date
    var value: Double
}

struct WorkoutSample: Equatable {
    var id: String
    var start: Date
    var end: Date
    var name: String
    var kcal: Double?
    var effort: Double?
    var fromThisApp: Bool
}

/// What is read out of Apple Health for a date range. Per-day values are keyed "yyyy-MM-dd".
struct HealthSamples {
    var sleep: [SleepSample] = []
    /// SDNN in milliseconds.
    var hrv: [HealthReading] = []
    var restingHeartRate: [String: Double] = [:]
    var activeKcal: [String: Double] = [:]
    var exerciseMin: [String: Double] = [:]
    var steps: [String: Double] = [:]
    var walkingAsymmetry: [String: Double] = [:]
    var walkingSpeed: [String: Double] = [:]
    var walkingStepLength: [String: Double] = [:]
    var walkingDoubleSupport: [String: Double] = [:]
    var vo2max: [String: Double] = [:]
    var bodyMassLb: [String: Double] = [:]
    var workouts: [WorkoutSample] = []
}

enum HealthSummarizer {
    /// Builds one row per day from `first` through `last`, oldest first. Days are scored in order,
    /// because each night's baseline comes from the days before it and its sleep need from the day before's load.
    static func days(_ samples: HealthSamples, from first: Date, through last: Date, baseNeed: Double,
                     calendar: Calendar = .current) -> [HealthDaily] {
        var rows: [HealthDaily] = []
        var day = calendar.startOfDay(for: first)
        let end = calendar.startOfDay(for: last)
        while day <= end {
            let key = Day.string(day)
            let night = SleepWindow.night(samples.sleep, wakingOn: day, calendar: calendar)
            let workouts = samples.workouts.filter { calendar.isDate($0.start, inSameDayAs: day) }
            var row = HealthDaily(date: key)
            row.hrvSdnn = overnightHRV(samples.hrv, night: night, day: day, calendar: calendar)
            row.rhr = samples.restingHeartRate[key]
            row.sleepHours = night.map { round($0.asleepHours, 2) }
            row.sleepDeepHours = night.map { round($0.deepHours, 2) }
            row.sleepRemHours = night.map { round($0.remHours, 2) }
            let need = SleepScore.need(base: baseNeed, previousLoad: rows.last?.load)
            row.sleepNeedHours = round(need, 2)
            row.load = TrainingLoad.score(workouts: workouts.map { LoadWorkout(start: $0.start, end: $0.end, effort: $0.effort) },
                                          activeKcal: samples.activeKcal[key])
            row.activeKcal = samples.activeKcal[key].map { $0.rounded() }
            row.exerciseMin = samples.exerciseMin[key].map { $0.rounded() }
            row.steps = samples.steps[key].map { Int($0.rounded()) }
            row.walkingAsymmetry = samples.walkingAsymmetry[key].map { round($0, 2) }
            row.walkingSpeed = samples.walkingSpeed[key].map { round($0, 3) }
            row.walkingStepLength = samples.walkingStepLength[key].map { round($0, 3) }
            row.walkingDoubleSupport = samples.walkingDoubleSupport[key].map { round($0, 2) }
            row.vo2max = samples.vo2max[key].map { round($0, 1) }
            row.bodyMassLb = samples.bodyMassLb[key].map { round($0, 1) }
            row.workouts = workouts.filter { !$0.fromThisApp }.sorted { $0.start < $1.start }.map {
                HealthWorkout(id: $0.id, name: $0.name, minutes: ($0.end.timeIntervalSince($0.start) / 60).rounded(), kcal: $0.kcal?.rounded())
            }

            let history = rows.suffix(Readiness.baselineDays)
            let hrvHistory = history.compactMap(\.hrvSdnn)
            row.baselineNights = hrvHistory.count
            if case .score(let value) = Readiness.evaluate(hrv: row.hrvSdnn, rhr: row.rhr, sleepHours: row.sleepHours, needHours: need,
                                                           hrvHistory: hrvHistory, rhrHistory: history.compactMap(\.rhr)) {
                row.readiness = value
            }
            rows.append(row)
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return rows
    }

    /// The average while asleep. With no sleep recorded, the readings from midnight to noon.
    private static func overnightHRV(_ readings: [HealthReading], night: SleepWindow.Night?, day: Date, calendar: Calendar) -> Double? {
        let from = night?.start ?? calendar.startOfDay(for: day)
        let to = night?.end ?? SleepWindow.interval(wakingOn: day, calendar: calendar).through
        let values = readings.filter { $0.date >= from && $0.date <= to }.map(\.value)
        return values.isEmpty ? nil : round(values.reduce(0, +) / Double(values.count), 1)
    }

    private static func round(_ value: Double, _ places: Int) -> Double {
        let scale = pow(10, Double(places))
        return (value * scale).rounded() / scale
    }
}
