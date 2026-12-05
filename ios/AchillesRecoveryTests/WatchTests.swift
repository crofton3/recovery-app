import Foundation
import Testing
@testable import AchillesRecovery

struct WatchSnapshotTests {
    private func snapshot(date: String = Day.string()) -> WatchSnapshot {
        WatchSnapshot(date: date, updatedAt: Date(timeIntervalSince1970: 1_800_000_000), source: "WHOOP", scoreName: "Recovery", loadName: "Strain",
                      score: 72, scoreWord: "Ready", load: 8.4, sleepPercent: 90, sleepHours: 7.2, phase: 2, phaseName: "Load", daysSinceSurgery: 41,
                      waterOz: 30, waterTargetOz: 110, pain: nil, swelling: nil, milestone: WatchMilestone(title: "Walk without a boot", targetWeek: 6, phaseName: "Load"),
                      workout: nil, runPlan: RunPlan())
    }

    @Test func survivesTheTripToTheWatch() throws {
        var s = snapshot()
        s.workout = WatchWorkoutPlan(scheduleItemId: "a", title: "Lower", exercises: [
            WatchExercise(id: "e", name: "Leg press", sets: 3, reps: 10, quantityUnit: "reps", usesWeight: true, lastWeight: 180, lastReps: 8)])
        let payload = try WatchCodec.pack(s)
        #expect(WatchCodec.snapshot(from: payload) == s)
        #expect(WatchCodec.write(from: payload) == nil)
    }

    @Test func writesRoundTripWithEveryAction() throws {
        let run = RunRecord.treadmill(finishedAt: Date(timeIntervalSince1970: 1_800_000_000), distanceM: 1609, durationS: 600)
        let actions: [WatchWrite.Action] = [
            .checkin(pain: 3, swelling: 1), .water(oz: 8), .startWorkout(scheduleItemId: "a"),
            .logSet(scheduleItemId: "a", exerciseId: "e", index: 1, weight: 185, reps: 8), .finishWorkout(scheduleItemId: "a"), .run(run),
        ]
        for action in actions {
            let write = WatchWrite(action, createdAt: Date(timeIntervalSince1970: 1_800_000_000))
            #expect(WatchCodec.write(from: try WatchCodec.pack(write)) == write)
        }
    }

    @Test func loggingOnTheWatchShowsAtOnce() {
        var s = snapshot()
        s.apply(.water(oz: 16))
        s.apply(.water(oz: 8))
        #expect(s.waterOz == 54)
        #expect(!s.checkinDone)
        s.apply(.checkin(pain: 4, swelling: 2))
        #expect(s.checkinDone)
        #expect(s.pain == 4 && s.swelling == 2)
        #expect(abs(s.waterProgress - 54.0 / 110) < 0.0001)
    }

    @Test func yesterdaysNumbersAreNotShownAsToday() {
        var s = snapshot(date: "2020-01-01")
        s.pain = 5
        let today = s.forToday()
        #expect(today.score == nil && today.waterOz == 0 && today.pain == nil)
        // Phase and milestone aren't daily, so they stay.
        #expect(today.phaseLine == "Phase 2 · Load · Day 41")
        #expect(snapshot().forToday().score == 72)
    }

    @Test func aRepeatedDeliveryIsSavedOnce() {
        var ledger = WatchWriteLedger()
        let id = UUID()
        let first = ledger.claim(id)
        let second = ledger.claim(id)
        #expect(first)
        #expect(!second)
        #expect(ledger.contains(id))
        for _ in 0..<(WatchWriteLedger.limit + 10) { _ = ledger.claim(UUID()) }
        #expect(ledger.seen.count == WatchWriteLedger.limit)
    }
}

struct WatchSnapshotBuilderTests {
    private let legPress = Exercise(id: "leg", name: "Leg press", category: "lower", unit: "lb")
    private let heelRaise = Exercise(id: "heel", name: "Heel raise", category: "rehab", unit: "bodyweight")

    @Test func followsTheSelectedRecoverySource() {
        var health = HealthDaily(date: Day.string())
        health.readiness = 40
        health.load = 6
        health.sleepHours = 7
        let day = RecoveryDaily(health: health)
        let s = WatchSnapshotBuilder.make(today: day, source: .appleHealth, phase: 3, surgeryDate: nil, milestones: [], waterOz: 0, waterTarget: 110,
                                          pain: nil, swelling: nil, scheduled: nil, exercises: [], last: [:], runPlan: RunPlan())
        #expect(s.source == "Apple Watch")
        #expect(s.scoreName == "Readiness" && s.loadName == "Load")
        #expect(s.score == 40 && s.scoreWord == "Steady")
        #expect(s.phaseName == "Strength" && s.daysSinceSurgery == nil)

        let whoop = WatchSnapshotBuilder.make(today: nil, source: .whoop, phase: 1, surgeryDate: nil, milestones: [], waterOz: 0, waterTarget: 110,
                                              pain: nil, swelling: nil, scheduled: nil, exercises: [], last: [:], runPlan: RunPlan())
        #expect(whoop.scoreName == "Recovery" && whoop.loadName == "Strain" && whoop.score == nil)
    }

    @Test func countsDaysAndPicksTheNextOpenMilestone() {
        let now = Date()
        let surgery = Day.string(Calendar.current.date(byAdding: .day, value: -41, to: now) ?? now)
        let milestones = [Milestone(id: "1", phase: 1, title: "Done one", targetWeek: 2, doneAt: "2026-01-01"),
                          Milestone(id: "2", phase: 2, title: "Walk without a boot", targetWeek: 6, doneAt: nil)]
        let s = WatchSnapshotBuilder.make(today: nil, source: .whoop, phase: 2, surgeryDate: surgery, milestones: milestones, waterOz: 8, waterTarget: 110,
                                          pain: 2, swelling: 1, scheduled: nil, exercises: [], last: [:], runPlan: RunPlan(), now: now)
        #expect(s.daysSinceSurgery == 41)
        #expect(s.milestone?.title == "Walk without a boot")
        #expect(s.milestone?.phaseName == "Load")
        #expect(s.checkinDone)
    }

    @Test func buildsTodaysWorkoutWithLastTimesValues() {
        let item = ScheduleItem(id: "s", weekday: 1, title: "Lower", exerciseIds: nil, plan: [
            PlanEntry(exerciseId: "leg", sets: 3, reps: 10),
            PlanEntry(exerciseId: "heel", sets: 2, reps: 12, programKey: "standing-a"),
            PlanEntry(exerciseId: "gone", sets: 1, reps: 1),
        ], reminderTime: nil)
        let plan = WatchSnapshotBuilder.workout(for: item, exercises: [legPress, heelRaise],
                                                last: ["leg": .init(weight: 180, reps: 8)])
        #expect(plan.exercises.map(\.id) == ["leg", "heel"])
        #expect(plan.exercises[0].sets == 3 && plan.exercises[0].usesWeight)
        #expect(plan.exercises[0].lastWeight == 180)
        // A one-leg exercise is logged once per side, like on the phone.
        #expect(plan.exercises[1].sets == 4 && !plan.exercises[1].usesWeight)
    }
}

/// The phone saving what the Watch logged, against demo data.
@MainActor
@Suite(.serialized)
struct WatchWriteTests {
    init() { UserDefaults.standard.set(true, forKey: "demoMode") }

    @Test func loggingASetTwiceChangesNothingTheSecondTime() async throws {
        defer { UserDefaults.standard.removeObject(forKey: "demoMode") }
        let train = TrainStore()
        await train.load()
        // Other tests share the demo data, so open a workout if none is open rather than relying on the seed.
        let item = try #require(train.weekSchedule.first { !($0.plan ?? []).isEmpty })
        #expect(await train.startFromWatch(scheduleItemId: item.id))
        let block = try #require(train.blocks.first)
        let index = block.sets.firstIndex { !$0.done } ?? block.sets.count

        #expect(await train.logSetFromWatch(scheduleItemId: item.id, exerciseId: block.id, index: index, weight: 190, reps: 8))
        let after = try #require(train.blocks.first { $0.id == block.id })
        #expect(after.sets[index].done)
        #expect(after.sets[index].weight == "190" && after.sets[index].reps == "8")
        let count = after.sets.count

        // The same write again changes nothing.
        #expect(await train.logSetFromWatch(scheduleItemId: item.id, exerciseId: block.id, index: index, weight: 190, reps: 8))
        #expect(train.blocks.first { $0.id == block.id }?.sets.count == count)

        // A set past the plan adds one, and the workout already being open is not an error.
        #expect(await train.startFromWatch(scheduleItemId: item.id))
        #expect(await train.logSetFromWatch(scheduleItemId: item.id, exerciseId: block.id, index: count, weight: 190, reps: 6))
        #expect(train.blocks.first { $0.id == block.id }?.sets.count == count + 1)
    }

    @Test func aSetForADeletedPlanOrExerciseDoesNotBlockTheQueue() async throws {
        defer { UserDefaults.standard.removeObject(forKey: "demoMode") }
        let train = TrainStore()
        await train.load()
        #expect(await train.startFromWatch(scheduleItemId: "deleted"))
        #expect(await train.logSetFromWatch(scheduleItemId: "deleted", exerciseId: "deleted", index: 0, weight: 100, reps: 5))
    }

    @Test func finishingTwiceIsFine() async {
        defer { UserDefaults.standard.removeObject(forKey: "demoMode") }
        let train = TrainStore()
        await train.load()
        #expect(await train.finishFromWatch(scheduleItemId: "any"))
        #expect(train.session == nil)
        #expect(await train.finishFromWatch(scheduleItemId: "any"))
    }
}
