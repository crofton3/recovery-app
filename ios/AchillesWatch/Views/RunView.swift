import SwiftUI

/// Run/walk intervals on the wrist. No phone needed: the Watch has its own GPS and heart rate sensor.
struct RunView: View {
    @Environment(WatchStore.self) private var store
    @Environment(WorkoutController.self) private var controller
    @State private var pain = 0.0

    var body: some View {
        Group {
            switch controller.phase {
            case .idle:
                ready
            case .starting:
                ProgressView("Finding GPS").foregroundStyle(Aurora.textMuted)
            case .running, .paused:
                if controller.kind == .run {
                    TabView {
                        live
                        controls
                    }
                    .tabViewStyle(.verticalPage)
                } else {
                    Text("A workout is already running.").font(.system(size: 15)).foregroundStyle(Aurora.textMuted)
                }
            case .ended:
                if controller.kind == .run { review } else { ready }
            }
        }
        .containerBackground(Aurora.watchBg, for: .navigation)
        .navigationTitle("Run/Walk")
        .navigationBarTitleDisplayMode(.inline)
        .tint(Aurora.strain)
    }

    private var plan: RunPlan { store.today?.runPlan ?? RunPlan() }

    // MARK: Before

    private var ready: some View {
        VStack(spacing: 8) {
            Text("Run \(RunFormat.planMiles(plan.runMiles)) mi").font(.system(size: 20, weight: .bold)).foregroundStyle(Aurora.strain)
            if plan.walkMiles > 0 { Text("Walk \(RunFormat.planMiles(plan.walkMiles)) mi").font(.system(size: 17, weight: .semibold)).foregroundStyle(Aurora.textMuted) }
            Text("\(plan.roundCount) rounds · \(String(format: "%.1f", plan.totalMiles)) mi").font(.system(size: 15)).foregroundStyle(Aurora.textMuted)
            Button("Start") {
                Task { await controller.startRun(plan: plan) }
            }
            .buttonStyle(PrimaryButtonStyle(tint: Aurora.strain))
            if let message = controller.errorMessage { Text(message).font(.system(size: 15)).foregroundStyle(Aurora.alert) }
        }
    }

    // MARK: During

    private var live: some View {
        let engine = controller.engine
        let running = engine.kind != .walk
        let tint = engine.kind == .walk ? Aurora.textMuted : Aurora.strain
        return TimelineView(.periodic(from: .now, by: 1)) { _ in
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Label(engine.planComplete ? "COOL DOWN" : (running ? "RUN" : "WALK"), systemImage: running ? "figure.run" : "figure.walk")
                        .font(.system(size: 17, weight: .heavy)).foregroundStyle(Aurora.onAccent)
                        .padding(.horizontal, 10).frame(minHeight: 30)
                        .background(engine.kind == .walk ? Aurora.textMuted : Aurora.strain, in: Capsule())
                    Spacer()
                    Text("\(engine.round) of \(engine.plan.roundCount)").font(.system(size: 15, weight: .semibold)).foregroundStyle(Aurora.textMuted)
                }
                Text(engine.remaining.map { RunFormat.miles($0) } ?? RunFormat.miles(engine.segmentMeters))
                    .font(.system(size: 50, weight: .bold, design: .rounded)).foregroundStyle(tint).monospacedDigit().minimumScaleFactor(0.6)
                Text(engine.planComplete ? "mi since the plan ended" : "mi left · \(engine.plan.nextUp(afterInterval: engine.completed.count).lowercased())")
                    .font(.system(size: 15)).foregroundStyle(Aurora.textMuted).lineLimit(1).minimumScaleFactor(0.7)
                HStack {
                    metric(RunFormat.miles(controller.distanceMeters), "mi", Aurora.text)
                    Spacer()
                    metric(controller.heartRate > 0 ? String(Int(controller.heartRate.rounded())) : "--", "bpm", Aurora.alert)
                    Spacer()
                    metric(RunFormat.pace(meters: controller.distanceMeters, seconds: controller.elapsed()), "/mi", Aurora.text)
                }
            }
        }
    }

    private func metric(_ value: String, _ unit: String, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(.system(size: 17, weight: .bold, design: .rounded)).foregroundStyle(tint).monospacedDigit()
            Text(unit).font(.system(size: 15)).foregroundStyle(Aurora.textMuted)
        }
    }

    private var controls: some View {
        VStack(spacing: 8) {
            if controller.phase == .paused {
                Button("Resume") { controller.resume() }.buttonStyle(PrimaryButtonStyle(tint: Aurora.strain))
            } else {
                Button("Pause") { controller.pause() }.buttonStyle(SecondaryButtonStyle())
            }
            Button("End run") {
                Task {
                    await controller.end()
                    pain = 0
                }
            }
            .buttonStyle(SecondaryButtonStyle())
        }
    }

    // MARK: After

    private var review: some View {
        VStack(spacing: 6) {
            Text("How did the Achilles feel?").font(.system(size: 15, weight: .semibold)).foregroundStyle(Aurora.text).multilineTextAlignment(.center)
            Text(String(Int(pain))).font(.system(size: 48, weight: .bold, design: .rounded)).foregroundStyle(WatchPain.tint(Int(pain)))
                .focusable()
                .digitalCrownRotation($pain, from: 0, through: 10, by: 1, sensitivity: .medium, isContinuous: false, isHapticFeedbackEnabled: true)
            Button("Save run") {
                if let record = controller.runRecord(pain: Int(pain)) { store.send(.run(record)) }
                controller.reset()
            }
            .buttonStyle(PrimaryButtonStyle(tint: Aurora.strain))
        }
    }
}
