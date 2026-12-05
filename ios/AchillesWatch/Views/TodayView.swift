import SwiftUI

/// Home: the three rings from the selected source, the rehab phase, and a way into each action.
struct TodayView: View {
    @Environment(WatchStore.self) private var store

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 8) {
                    if let s = store.today {
                        hero(s)
                        HStack(spacing: 6) {
                            small(value: s.load.map { String(format: "%.1f", $0) } ?? "--", label: s.loadName, tint: Aurora.strain, progress: (s.load ?? 0) / 21)
                            small(value: s.sleepLabel, label: "Sleep", tint: Aurora.sleepInk, progress: (s.sleepPercent ?? 0) / 100)
                        }
                        Label(s.phaseLine, systemImage: "bandage")
                            .font(.system(size: 15))
                            .foregroundStyle(Aurora.textMuted)
                            .multilineTextAlignment(.center)
                        actions(s)
                    } else {
                        WatchCard {
                            Text("Open the Achilles app on your iPhone once to load today.")
                                .font(.system(size: 15)).foregroundStyle(Aurora.textMuted)
                        }
                    }
                }
            }
            .containerBackground(Aurora.watchBg, for: .navigation)
            .navigationTitle("Today")
        .tint(Aurora.recovery)
        }
        .onAppear { store.refresh() }
    }

    private func hero(_ s: WatchSnapshot) -> some View {
        let tint = s.score.map(s.scoreTint) ?? Aurora.textMuted
        return WatchRing(progress: (s.score ?? 0) / 100, tint: tint, lineWidth: 12) {
            VStack(spacing: 0) {
                Text(s.scoreName).caption()
                Text(s.score.map { String(Int($0.rounded())) } ?? "--")
                    .font(.system(size: 44, weight: .bold, design: .rounded)).foregroundStyle(Aurora.text)
                Text(s.scoreWord ?? s.source).font(.system(size: 15, weight: .semibold)).foregroundStyle(tint)
            }
        }
        .frame(width: 140, height: 140)
        .padding(.vertical, 4)
    }

    private func small(value: String, label: String, tint: Color, progress: Double) -> some View {
        WatchCard {
            VStack(alignment: .leading, spacing: 2) {
                Text(value).font(.system(size: 17, weight: .bold, design: .rounded)).foregroundStyle(Aurora.text).minimumScaleFactor(0.7)
                Text(label).font(.system(size: 15, weight: .semibold)).foregroundStyle(tint)
            }
        }
    }

    @ViewBuilder private func actions(_ s: WatchSnapshot) -> some View {
        NavigationLink { CheckInView() } label: {
            row(icon: "waveform.path.ecg", title: s.checkinDone ? "Pain \(s.pain ?? 0) · Swelling \(s.swelling ?? 0)" : "Log pain check", tint: Aurora.alert, done: s.checkinDone)
        }
        NavigationLink { WorkoutView() } label: {
            row(icon: "dumbbell.fill", title: s.workout?.title ?? "No workout today", tint: Aurora.strain, done: false)
        }
        NavigationLink { RunView() } label: { row(icon: "figure.run", title: "Run / walk", tint: Aurora.strain, done: false) }
        NavigationLink { WaterView() } label: { row(icon: "drop.fill", title: "Water \(s.waterOz) / \(s.waterTargetOz) oz", tint: Aurora.water, done: false) }
        NavigationLink { MilestoneView() } label: { row(icon: "flag.fill", title: s.milestone?.title ?? "Milestones", tint: Aurora.sleepInk, done: false) }
    }

    private func row(icon: String, title: String, tint: Color, done: Bool) -> some View {
        WatchCard {
            HStack(spacing: 8) {
                Image(systemName: done ? "checkmark.circle.fill" : icon).foregroundStyle(tint).font(.system(size: 17))
                Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Aurora.text).lineLimit(2)
            }
        }
    }
}
