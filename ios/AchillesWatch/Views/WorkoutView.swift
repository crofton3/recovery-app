import SwiftUI
import WatchKit

/// Today's lift, one exercise at a time. The crown sets weight or reps, one tap logs the set, then a rest timer taps your wrist when it ends.
struct WorkoutView: View {
    @Environment(WatchStore.self) private var store
    @Environment(WorkoutController.self) private var controller

    var body: some View {
        Group {
            if let plan = store.today?.workout, !plan.exercises.isEmpty {
                if let lift = store.lift, lift.scheduleItemId == plan.scheduleItemId {
                    LiftSetView(plan: plan, lift: lift)
                } else {
                    intro(plan)
                }
            } else {
                VStack(spacing: 6) {
                    Image(systemName: "bed.double.fill").font(.system(size: 30)).foregroundStyle(Aurora.textMuted)
                    Text("No workout today").font(.system(size: 17, weight: .semibold)).foregroundStyle(Aurora.text)
                    Text("Add one to today's schedule on your iPhone.").font(.system(size: 15)).foregroundStyle(Aurora.textMuted).multilineTextAlignment(.center)
                }
            }
        }
        .containerBackground(Aurora.watchBg, for: .navigation)
        .navigationTitle("Workout")
        .navigationBarTitleDisplayMode(.inline)
        .tint(Aurora.strain)
    }

    private func intro(_ plan: WatchWorkoutPlan) -> some View {
        VStack(spacing: 8) {
            Text(plan.title).font(.system(size: 20, weight: .bold)).foregroundStyle(Aurora.text).multilineTextAlignment(.center)
            Text("\(plan.exercises.count) exercises").font(.system(size: 15)).foregroundStyle(Aurora.textMuted)
            Button("Start") {
                store.startLift(plan)
                Task { await controller.startStrength() }
            }
            .buttonStyle(PrimaryButtonStyle(tint: Aurora.strain))
        }
    }
}

/// The set in front of you.
private struct LiftSetView: View {
    enum Field { case weight, reps }

    @Environment(WatchStore.self) private var store
    @Environment(WorkoutController.self) private var controller
    let plan: WatchWorkoutPlan
    let lift: LiftProgress
    @State private var weight = 0.0
    @State private var reps = 10.0
    @State private var field = Field.reps
    @State private var restEnds: Date?
    @State private var restTask: Task<Void, Never>?
    @State private var loadedFor = ""

    private static let restSeconds = 90.0

    var body: some View {
        Group {
            if let exercise = lift.next(in: plan) {
                if let restEnds { rest(until: restEnds) } else { setPicker(exercise) }
            } else {
                finished
            }
        }
        .onAppear { load() }
        .onChange(of: lift.next(in: plan)?.id) { load() }
    }

    private func load() {
        guard let exercise = lift.next(in: plan) else { return }
        let key = "\(exercise.id)-\(lift.done(exercise))"
        guard key != loadedFor else { return }
        loadedFor = key
        let previous = lift.logged[exercise.id]?.last
        weight = previous?.weight ?? exercise.lastWeight ?? 0
        reps = Double(previous?.reps ?? exercise.reps)
        field = exercise.usesWeight ? .weight : .reps
    }

    private func setPicker(_ exercise: WatchExercise) -> some View {
        let number = lift.done(exercise) + 1
        return VStack(spacing: 4) {
            Text(exercise.name).font(.system(size: 17, weight: .semibold)).foregroundStyle(Aurora.text).lineLimit(2).multilineTextAlignment(.center)
            Text("Set \(number) of \(exercise.sets) · \(exercise.quantityUnit == "reps" ? "" : exercise.quantityUnit + " ")\(exercise.reps)").font(.system(size: 15)).foregroundStyle(Aurora.textMuted)
            if let w = exercise.lastWeight, let r = exercise.lastReps {
                Text("Last: \(format(w)) × \(r)").font(.system(size: 15)).foregroundStyle(Aurora.sleepInk)
            }
            HStack(spacing: 6) {
                if exercise.usesWeight { chip(.weight, text: "\(format(weight)) lb") }
                chip(.reps, text: "\(Int(reps)) \(exercise.quantityUnit == "reps" ? "reps" : exercise.quantityUnit)")
            }
            Button("Done set") { complete(exercise) }.buttonStyle(PrimaryButtonStyle(tint: Aurora.strain))
        }
        .focusable()
        .digitalCrownRotation(field == .weight ? $weight : $reps, from: 0, through: field == .weight ? 600 : 100,
                              by: field == .weight ? 2.5 : 1, sensitivity: .medium, isContinuous: false, isHapticFeedbackEnabled: true)
    }

    private func chip(_ which: Field, text: String) -> some View {
        Button { field = which } label: {
            Text(text).font(.system(size: 15, weight: .bold, design: .rounded))
                .foregroundStyle(field == which ? Aurora.onAccent : Aurora.text)
                .frame(maxWidth: .infinity, minHeight: 36)
                .background(field == which ? Aurora.strain : Aurora.cardRaised, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func complete(_ exercise: WatchExercise) {
        store.logSet(exercise, weight: exercise.usesWeight ? weight : nil, reps: Int(reps))
        WKInterfaceDevice.current().play(.success)
        guard lift.next(in: plan) != nil else { return }
        startRest()
    }

    private func startRest() {
        let end = Date().addingTimeInterval(Self.restSeconds)
        restEnds = end
        restTask?.cancel()
        restTask = Task {
            try? await Task.sleep(for: .seconds(Self.restSeconds))
            guard !Task.isCancelled else { return }
            WKInterfaceDevice.current().play(.notification)
            restEnds = nil
        }
    }

    private func rest(until end: Date) -> some View {
        VStack(spacing: 8) {
            Text("Rest").caption()
            Text(timerInterval: Date()...end, countsDown: true)
                .font(.system(size: 48, weight: .bold, design: .rounded)).foregroundStyle(Aurora.strain).monospacedDigit()
            Button("Skip") { restTask?.cancel(); restEnds = nil }.buttonStyle(SecondaryButtonStyle())
        }
    }

    private var finished: some View {
        VStack(spacing: 8) {
            Image(systemName: "checkmark.seal.fill").font(.system(size: 32)).foregroundStyle(Aurora.recovery)
            Text("All sets done").font(.system(size: 17, weight: .semibold)).foregroundStyle(Aurora.text)
            Button("Finish workout") {
                store.finishLift()
                Task { await controller.end(); controller.reset() }
            }
            .buttonStyle(PrimaryButtonStyle())
        }
    }

    private func format(_ value: Double) -> String { value.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(value)) : String(format: "%.1f", value) }
}
