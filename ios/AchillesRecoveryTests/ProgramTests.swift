import Foundation
import Testing
@testable import AchillesRecovery

struct CappedRunTests {
    let mile = RunPlan.metersPerMile

    private func preset(_ jog: Double) -> RunPlan {
        RunPlan(runMiles: jog, walkMiles: 0.1, rounds: 4, startsWithWalk: true, capMiles: 2)
    }

    @Test(arguments: [0.4, 0.5, 0.75, 1.0])
    func presetsWalkFirstAndStopAtTwoMiles(jog: Double) {
        let plan = preset(jog)
        #expect(plan.intervals.first?.kind == .walk)
        #expect(abs(plan.intervals.reduce(0) { $0 + $1.meters } - 2 * mile) < 0.001)

        var jump = RunEngine(plan: plan)
        let events = jump.advance(meters: 2.1 * mile, elapsed: 1200)
        #expect(events.last == .planComplete)
        #expect(events.count == plan.intervals.count)

        var steps = RunEngine(plan: plan)
        for step in 1...2100 { _ = steps.advance(meters: mile / 1000, elapsed: Double(step)) }
        #expect(steps.planComplete)
        #expect(steps.completed.map(\.kind) == plan.intervals.map(\.kind))
        #expect(abs(steps.completed.reduce(0) { $0 + $1.meters } - 2 * mile) < 0.001)
    }

    @Test func shortestPresetIsFourFullRounds() {
        let plan = preset(0.4)
        #expect(plan.roundCount == 4)
        #expect(plan.intervals.count == 8)
        #expect(abs(plan.intervals.filter { $0.kind == .run }.reduce(0) { $0 + $1.meters } - 1.6 * mile) < 0.001)
    }

    @Test func aCapCanDropRoundsAndShortenTheLastRun() {
        let plan = preset(0.75)
        #expect(plan.roundCount == 3)
        #expect(plan.nextUp(afterInterval: 4) == "Next: run 0.2 mi")
        #expect(plan.nextUp(afterInterval: 5) == "Last one, then cool down")
    }

    @Test func walkFirstSaysWhatActuallyComesNext() {
        let plan = preset(0.4)
        #expect(plan.firstUp == "First up: walk 0.1 mi")
        #expect(plan.nextUp(afterInterval: 0) == "Next: run 0.4 mi")
        // The last round's walk still has a run after it.
        #expect(plan.nextUp(afterInterval: 6) == "Next: run 0.4 mi")
        #expect(PlanRail.segments(plan: plan, completed: 0, progress: 0).map(\.kind) == plan.intervals.map(\.kind))
    }

    @Test func savedRunsCountAShortenedFinalRun() {
        let plan = preset(1)
        var engine = RunEngine(plan: plan)
        _ = engine.advance(meters: 2 * mile, elapsed: 1200)
        let record = RunRecord.make(plan: plan, segments: engine.segments(elapsed: 1200), route: [], startedAt: Date(), elapsed: 1200)
        #expect(record.planRounds == 2)
        #expect(record.roundsDone == 2)
    }

    @Test func plansSavedBeforeStagesStillRunFirstAndUncapped() throws {
        let plan = try JSONDecoder().decode(RunPlan.self, from: Data(#"{"runMiles":0.3,"walkMiles":0.1,"rounds":4}"#.utf8))
        #expect(plan == RunPlan())
        #expect(plan.intervals.first?.kind == .run)
        #expect(plan.intervals.count == 8)
    }
}

struct ProgramRuleTests {
    private func logged(side: String?, pain: Int? = 0, morning: Int? = 0, rir: Int? = 2) -> WeeklyProgram.Logged {
        WeeklyProgram.Logged(done: true, reps: 8, recovery: RecoveryObservation(
            side: side, rir: rir, pain: pain, nextMorningPain: morning, qualityConfirmed: true))
    }

    private let rdl = PlanEntry(exerciseId: "x", sets: 3, reps: 6, maxReps: 8, programKey: "rdl")
    private let calf = PlanEntry(exerciseId: "y", sets: 4, reps: 6, maxReps: 8, programKey: "calf-heavy")

    private func suggestsProgress(_ plan: PlanEntry, _ sets: [WeeklyProgram.Logged]) -> Bool {
        WeeklyProgram.recommendation(plan: plan, sets: sets).hasPrefix("After baseline week")
    }

    @Test func progressionNeedsEveryObservation() {
        #expect(suggestsProgress(rdl, Array(repeating: logged(side: nil), count: 3)))
        for weak in [logged(side: nil, pain: nil), logged(side: nil, pain: 1), logged(side: nil, morning: nil),
                     logged(side: nil, morning: 1), logged(side: nil, rir: nil), logged(side: nil, rir: 1)] {
            #expect(!suggestsProgress(rdl, [logged(side: nil), logged(side: nil), weak]))
        }
        #expect(!suggestsProgress(rdl, Array(repeating: logged(side: nil), count: 2)))
    }

    @Test func oneSidedWorkNeedsBothSides() {
        let left = Array(repeating: logged(side: "L"), count: 4)
        #expect(!suggestsProgress(calf, left + left))
        #expect(suggestsProgress(calf, left + Array(repeating: logged(side: "R"), count: 4)))
    }

    @Test func weekMatchesTheProgram() {
        let days = Dictionary(uniqueKeysWithValues: WeeklyProgram.days.map { ($0.weekday, $0.exercises) })
        #expect([1, 2, 3, 4, 5, 6, 0].map { days[$0]?.count } == [11, 5, 5, 6, 11, 0, 0])
        let keys = WeeklyProgram.days.flatMap(\.exercises).map(\.key)
        #expect(Set(keys).count == keys.count)
        #expect(WeeklyProgram.exercise("calf-heavy")?.name != WeeklyProgram.exercise("calf-endurance")?.name)
    }

    @Test func oldSchedulesAndDraftsStillDecode() throws {
        let entry = try API.decoder.decode(PlanEntry.self, from: Data(#"{"exercise_id":"a","sets":3,"reps":10}"#.utf8))
        #expect(entry.programKey == nil)
        #expect(entry.summary == "3 × 10 reps")
        let draft = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","weight":"90","reps":"8","done":false,"isPR":false}"#
        #expect(try JSONDecoder().decode(TrainStore.SetDraft.self, from: Data(draft.utf8)).recovery == nil)
    }

    @Test func timedAndOneSidedSetsReadCorrectly() {
        var set = WorkoutSet(id: "a", sessionId: "s", exerciseId: "e", setNo: 1, weight: 40, reps: 30, done: true)
        set.recovery = RecoveryObservation(side: "L", quantityUnit: "seconds")
        #expect(WorkoutFormat.set(set, unit: "lb") == "40 lb × 30 sec · L")
        #expect(WorkoutActivityAttributes.ContentState.describe(weight: "", reps: "25", unit: "lb", withUnit: true, quantity: "yards") == "25 yards")
    }
}

struct DueTodayTests {
    private func item(_ id: String, exercises: [String] = []) -> ScheduleItem {
        ScheduleItem(id: id, weekday: 0, title: id, exerciseIds: exercises)
    }

    @Test func programRestAndRunDaysDoNotStartAWorkout() {
        let rest = item(WeeklyProgram.scheduleId(weekday: 0))
        let run = item(WeeklyProgram.scheduleId(weekday: 6))
        #expect(WeeklyProgram.kind(of: rest) == .rest)
        #expect(WeeklyProgram.kind(of: run) == .run)
        // The user's own sessions start a workout even with no exercises listed.
        #expect(WeeklyProgram.kind(of: item("mine")) == .workout)

        #expect(WeeklyProgram.dueItem([]) == nil)
        #expect(WeeklyProgram.dueItem([rest])?.id == rest.id)
        #expect(WeeklyProgram.dueItem([rest, run])?.id == run.id)
        #expect(WeeklyProgram.dueItem([rest, run, item("mine"), item("later")])?.id == "mine")
    }
}
