import Foundation

// Our own scores for Apple Watch data. WHOOP gives these directly; Apple Health doesn't.
// Everything here is pure so it can be tested with fixed inputs.

/// Readiness (0 to 100), the Apple Health counterpart to WHOOP Recovery.
enum Readiness {
    /// Nights of HRV needed before there is a baseline to compare against.
    static let minimumNights = 7
    static let baselineDays = 30
    static let maxSleepRatio = 1.1

    enum Result: Equatable {
        case score(Double)
        /// Not enough earlier nights yet. The value is how many there are.
        case calibrating(Int)
        /// No overnight HRV for the night being scored.
        case noData
    }

    enum Band: Equatable {
        case ready, steady, easy

        var word: String {
            switch self {
            case .ready: "Ready"
            case .steady: "Steady"
            case .easy: "Take it easy"
            }
        }
    }

    static func band(_ score: Double) -> Band {
        if score >= 67 { return .ready }
        return score >= 34 ? .steady : .easy
    }

    /// `hrvHistory` and `rhrHistory` are the previous 30 days, without the night being scored.
    static func evaluate(hrv: Double?, rhr: Double?, sleepHours: Double?, needHours: Double,
                         hrvHistory: [Double], rhrHistory: [Double]) -> Result {
        // HRV is skewed, so it is compared on a log scale.
        let logs = hrvHistory.filter { $0 > 0 }.map { log($0) }
        guard logs.count >= minimumNights else { return .calibrating(logs.count) }
        guard let hrv, hrv > 0 else { return .noData }
        // The floors stop a very steady baseline from turning a tiny change into a huge swing.
        let hrvZ = z(log(hrv), in: logs, floor: 0.05)
        let rhrZ = rhr.map { rhrHistory.count >= minimumNights ? -z($0, in: rhrHistory, floor: 1) : 0 } ?? 0
        let sleepTerm = sleepHours.map { 25 * (min($0 / max(needHours, 1), maxSleepRatio) - 0.85) } ?? 0
        let raw = 50 + 18 * hrvZ + 10 * rhrZ + sleepTerm
        return .score(min(max(raw, 0), 100).rounded())
    }

    private static func z(_ value: Double, in history: [Double], floor: Double) -> Double {
        let mean = history.reduce(0, +) / Double(history.count)
        let variance = history.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(max(history.count - 1, 1))
        return (value - mean) / max(variance.squareRoot(), floor)
    }
}

/// A stretch of exercise, for the load score.
struct LoadWorkout: Equatable {
    var start: Date
    var end: Date
    /// Apple's 1 to 10 effort rating, if there is one.
    var effort: Double?
}

/// Load (0 to 21), the counterpart to WHOOP Strain.
enum TrainingLoad {
    static let maximum = 21.0
    /// Active energy spent just getting through a day, which doesn't count toward load.
    static let restingKcal = 200.0
    static let defaultEffort = 5.0
    private static let kcalPerPoint = 10.0
    private static let curve = 20.0
    /// Points that reach the top of the scale.
    private static let fullPoints = 600.0

    /// Workout minutes weighted by effort. Overlapping recordings (say the phone and the Watch) count once, at the higher effort.
    static func workoutPoints(_ workouts: [LoadWorkout]) -> Double {
        var points = 0.0
        var cluster: LoadWorkout?
        func close() {
            guard let c = cluster else { return }
            points += c.end.timeIntervalSince(c.start) / 60 * (c.effort ?? defaultEffort) / defaultEffort
        }
        for workout in workouts.sorted(by: { $0.start < $1.start }) {
            if var c = cluster, workout.start < c.end {
                c.end = max(c.end, workout.end)
                c.effort = [c.effort, workout.effort].compactMap { $0 }.max()
                cluster = c
            } else {
                close()
                cluster = workout
            }
        }
        close()
        return points
    }

    /// Nil when there is nothing to measure.
    static func score(workouts: [LoadWorkout], activeKcal: Double?) -> Double? {
        guard activeKcal != nil || !workouts.isEmpty else { return nil }
        let points = workoutPoints(workouts) + max((activeKcal ?? 0) - restingKcal, 0) / kcalPerPoint
        let value = maximum * log(1 + points / curve) / log(1 + fullPoints / curve)
        return (min(value, maximum) * 10).rounded() / 10
    }
}

/// Sleep as a percent of what was needed.
enum SleepScore {
    static let defaultNeed = 8.0
    static let maxExtraHours = 0.75

    /// The baseline need, plus up to 45 minutes after a high-load day (nothing at load 10, all of it from 18).
    static func need(base: Double, previousLoad: Double?) -> Double {
        let share = previousLoad.map { min(max(($0 - 10) / 8, 0), 1) } ?? 0
        return base + share * maxExtraHours
    }

    static func performance(hours: Double?, need: Double) -> Double? {
        guard let hours, need > 0 else { return nil }
        return min(hours / need * 100, 100).rounded()
    }
}

enum SleepStage: Equatable {
    case inBed, awake, asleep, core, deep, rem

    var isAsleep: Bool { self != .inBed && self != .awake }
}

struct SleepSample: Equatable {
    var start: Date
    var end: Date
    var stage: SleepStage
}

/// A night belongs to the date you wake up: sleep ending after noon the day before, up to noon that day.
enum SleepWindow {
    struct Night: Equatable {
        var asleepHours: Double
        var deepHours: Double
        var remHours: Double
        var start: Date
        var end: Date
    }

    static func interval(wakingOn day: Date, calendar: Calendar = .current) -> (after: Date, through: Date) {
        let start = calendar.startOfDay(for: day)
        let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: start) ?? start.addingTimeInterval(43_200)
        let previous = calendar.date(byAdding: .day, value: -1, to: noon) ?? noon.addingTimeInterval(-86_400)
        return (previous, noon)
    }

    static func night(_ samples: [SleepSample], wakingOn day: Date, calendar: Calendar = .current) -> Night? {
        let window = interval(wakingOn: day, calendar: calendar)
        let asleep = samples.filter { $0.stage.isAsleep && $0.end > window.after && $0.end <= window.through }
        guard let start = asleep.map(\.start).min(), let end = asleep.map(\.end).max() else { return nil }
        func hours(_ rows: [SleepSample]) -> Double { coveredSeconds(rows.map { ($0.start, $0.end) }) / 3600 }
        return Night(asleepHours: hours(asleep), deepHours: hours(asleep.filter { $0.stage == .deep }),
                     remHours: hours(asleep.filter { $0.stage == .rem }), start: start, end: end)
    }

    /// Time covered by any of the spans, so two apps recording the same night don't double it.
    static func coveredSeconds(_ spans: [(Date, Date)]) -> TimeInterval {
        var total: TimeInterval = 0
        var reached = Date.distantPast
        for (start, end) in spans.sorted(by: { $0.0 < $1.0 }) where end > reached {
            total += end.timeIntervalSince(max(start, reached))
            reached = end
        }
        return total
    }
}
