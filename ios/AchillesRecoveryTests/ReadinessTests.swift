import Foundation
import Testing
@testable import AchillesRecovery

// All figures here are made up.

struct ReadinessTests {
    /// Alternating values, so the baseline has a spread.
    private let hrv: [Double] = (0..<20).map { $0.isMultiple(of: 2) ? 45 : 55 }
    private let rhr: [Double] = (0..<20).map { $0.isMultiple(of: 2) ? 50 : 54 }

    private func score(_ result: Readiness.Result) throws -> Double {
        guard case .score(let value) = result else {
            Issue.record("expected a score, got \(result)")
            return 0
        }
        return value
    }

    @Test func calibratesUntilSevenNights() {
        let result = Readiness.evaluate(hrv: 50, rhr: 52, sleepHours: 8, needHours: 8, hrvHistory: [48, 50, 52, 49], rhrHistory: [])
        #expect(result == .calibrating(4))
        let seven = Readiness.evaluate(hrv: 50, rhr: 52, sleepHours: 8, needHours: 8, hrvHistory: Array(hrv.prefix(7)), rhrHistory: [])
        #expect(seven != .calibrating(7))
    }

    @Test func noScoreWithoutOvernightHRV() {
        #expect(Readiness.evaluate(hrv: nil, rhr: 52, sleepHours: 8, needHours: 8, hrvHistory: hrv, rhrHistory: rhr) == .noData)
    }

    @Test func higherHRVLowerHeartRateAndMoreSleepScoreHigher() throws {
        func run(_ h: Double, _ r: Double, _ sleep: Double) throws -> Double {
            try score(Readiness.evaluate(hrv: h, rhr: r, sleepHours: sleep, needHours: 8, hrvHistory: hrv, rhrHistory: rhr))
        }
        let usual = try run(50, 52, 6.8)
        #expect(abs(usual - 50) <= 2)
        #expect(try run(58, 52, 6.8) > usual)
        #expect(try run(50, 49, 6.8) > usual)
        #expect(try run(50, 52, 8) > usual)
        // Sleep beyond 110% of need earns nothing more.
        #expect(try run(50, 52, 8.8) == run(50, 52, 11))
    }

    @Test func staysBetweenZeroAndOneHundred() throws {
        let high = Readiness.evaluate(hrv: 400, rhr: 30, sleepHours: 12, needHours: 8, hrvHistory: hrv, rhrHistory: rhr)
        let low = Readiness.evaluate(hrv: 5, rhr: 110, sleepHours: 0, needHours: 8, hrvHistory: hrv, rhrHistory: rhr)
        #expect(try score(high) == 100)
        #expect(try score(low) == 0)
    }

    @Test func aFlatBaselineDoesNotExaggerate() throws {
        let flat = Array(repeating: 50.0, count: 10)
        let value = try score(Readiness.evaluate(hrv: 51, rhr: nil, sleepHours: nil, needHours: 8, hrvHistory: flat, rhrHistory: []))
        #expect(value > 50 && value < 62)
    }

    @Test func bandsComeWithWords() {
        #expect(Readiness.band(67).word == "Ready")
        #expect(Readiness.band(34).word == "Steady")
        #expect(Readiness.band(33).word == "Take it easy")
    }
}

struct LoadTests {
    private let start = Date(timeIntervalSince1970: 1_000_000)

    private func workout(_ fromMinute: Double, _ minutes: Double, effort: Double? = nil) -> LoadWorkout {
        let from = start.addingTimeInterval(fromMinute * 60)
        return LoadWorkout(start: from, end: from.addingTimeInterval(minutes * 60), effort: effort)
    }

    @Test func effortWeightsMinutes() {
        #expect(TrainingLoad.workoutPoints([workout(0, 60)]) == 60)
        #expect(TrainingLoad.workoutPoints([workout(0, 60, effort: 10)]) == 120)
    }

    @Test func overlappingRecordingsCountOnce() {
        #expect(TrainingLoad.workoutPoints([workout(0, 60), workout(5, 60, effort: 8)]) == 65 * 8 / 5)
        #expect(TrainingLoad.workoutPoints([workout(0, 30), workout(40, 30)]) == 60)
    }

    @Test func scaleRunsFromRestToTwentyOne() throws {
        #expect(TrainingLoad.score(workouts: [], activeKcal: nil) == nil)
        #expect(TrainingLoad.score(workouts: [], activeKcal: 150) == 0)
        let easy = try #require(TrainingLoad.score(workouts: [], activeKcal: 450))
        let hard = try #require(TrainingLoad.score(workouts: [workout(0, 90, effort: 8)], activeKcal: 1100))
        #expect(easy > 2 && easy < 8)
        #expect(hard > 13 && hard < 19)
        #expect(TrainingLoad.score(workouts: [workout(0, 600, effort: 10)], activeKcal: 5000) == 21)
    }

    @Test func sleepNeedGrowsAfterAHighLoadDay() {
        #expect(SleepScore.need(base: 8, previousLoad: nil) == 8)
        #expect(SleepScore.need(base: 8, previousLoad: 10) == 8)
        #expect(SleepScore.need(base: 8, previousLoad: 14) == 8.375)
        #expect(SleepScore.need(base: 8, previousLoad: 21) == 8.75)
        #expect(SleepScore.performance(hours: 6, need: 8) == 75)
        #expect(SleepScore.performance(hours: 10, need: 8) == 100)
        #expect(SleepScore.performance(hours: nil, need: 8) == nil)
    }
}

struct SleepWindowTests {
    private let calendar = Calendar.current

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour, minute: minute))!
    }

    @Test func aNightAcrossMidnightBelongsToTheWakingDay() throws {
        let samples = [
            SleepSample(start: at(1, 23), end: at(1, 23, 50), stage: .core),
            SleepSample(start: at(1, 23, 50), end: at(2, 1), stage: .deep),
            SleepSample(start: at(2, 1), end: at(2, 1, 30), stage: .awake),
            SleepSample(start: at(2, 1, 30), end: at(2, 6), stage: .rem),
        ]
        let night = try #require(SleepWindow.night(samples, wakingOn: at(2, 9)))
        #expect(abs(night.asleepHours - 6.5) < 0.001)
        #expect(abs(night.deepHours - 70.0 / 60) < 0.001)
        #expect(abs(night.remHours - 4.5) < 0.001)
        #expect(night.start == at(1, 23) && night.end == at(2, 6))
        #expect(SleepWindow.night(samples, wakingOn: at(3, 9)) == nil)
    }

    @Test func anAfternoonNapCountsTowardTheNextMorning() throws {
        let samples = [
            SleepSample(start: at(2, 15), end: at(2, 16), stage: .asleep),
            SleepSample(start: at(2, 23), end: at(3, 6), stage: .core),
        ]
        #expect(SleepWindow.night(samples, wakingOn: at(2, 9)) == nil)
        #expect(abs(try #require(SleepWindow.night(samples, wakingOn: at(3, 9))).asleepHours - 8) < 0.001)
    }

    @Test func overlappingSourcesAreNotDoubled() throws {
        let samples = [
            SleepSample(start: at(2, 0), end: at(2, 6), stage: .core),
            SleepSample(start: at(2, 1), end: at(2, 7), stage: .asleep),
            SleepSample(start: at(1, 22), end: at(2, 8), stage: .inBed),
        ]
        #expect(abs(try #require(SleepWindow.night(samples, wakingOn: at(2, 9))).asleepHours - 7) < 0.001)
    }

    @Test func timeInBedAloneIsNotSleep() {
        #expect(SleepWindow.night([SleepSample(start: at(1, 23), end: at(2, 7), stage: .inBed)], wakingOn: at(2, 9)) == nil)
    }
}
