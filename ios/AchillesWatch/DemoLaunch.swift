#if DEBUG
import SwiftUI

/// Debug-only: lets a simulator launch straight into one screen with sample data, for screenshots.
/// Example: `xcrun simctl launch <watch> <bundle id> -demoScreen water`.
enum DemoLaunch {
    static var screen: String? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-demoScreen"), args.indices.contains(i + 1) else { return nil }
        return args[i + 1]
    }

    static var snapshot: WatchSnapshot {
        let exercises = [
            WatchExercise(id: "leg", name: "Leg press", sets: 3, reps: 12, quantityUnit: "reps", usesWeight: true, lastWeight: 180, lastReps: 10),
            WatchExercise(id: "calf", name: "Seated calf raise", sets: 3, reps: 15, quantityUnit: "reps", usesWeight: true, lastWeight: 90, lastReps: 15),
        ]
        return WatchSnapshot(
            date: Day.string(), updatedAt: Date(), source: "Apple Watch", scoreName: "Readiness", loadName: "Load",
            score: 72, scoreWord: "Ready", load: 8.4, sleepPercent: 90, sleepHours: 7.2, phase: 4, phaseName: "Run", daysSinceSurgery: 88,
            waterOz: 48, waterTargetOz: 110, pain: nil, swelling: nil,
            milestone: WatchMilestone(title: "Run 1 mile without pain", targetWeek: 14, phaseName: "Run"),
            workout: WatchWorkoutPlan(scheduleItemId: "demo", title: "Lower body", exercises: exercises),
            runPlan: RunPlan())
    }

    static var liftInProgress: LiftProgress {
        var lift = LiftProgress(scheduleItemId: "demo")
        lift.logged["leg"] = [.init(weight: 180, reps: 12)]
        return lift
    }

    @MainActor @ViewBuilder static func view(_ name: String) -> some View {
        NavigationStack {
            switch name {
            case "checkin": CheckInView()
            case "water": WaterView()
            case "milestone": MilestoneView()
            case "workout", "workout-set": WorkoutView()
            case "run": RunView()
            default: TodayView()
            }
        }
    }
}
#endif
