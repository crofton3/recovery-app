import SwiftUI

extension Readiness.Band {
    var tint: Color {
        switch self {
        case .ready: Aurora.recovery
        case .steady: Aurora.nutrition
        case .easy: Aurora.alert
        }
    }
}

enum SleepText {
    static func hours(_ h: Double) -> String {
        let total = Int((h * 60).rounded())
        return "\(total / 60)h \(String(format: "%02d", total % 60))m"
    }
}

/// The ring cluster, following the Recovery source setting.
struct RecoveryCard: View {
    @Environment(AppStore.self) private var store
    @State private var editingTarget = false
    @State private var targetText = ""

    var body: some View {
        let day = store.today
        let origin = store.shownSource
        let ours = origin == .appleHealth
        let target = store.strainTarget
        VStack(spacing: 16) {
            header(day, origin)
            rings(day, origin, target)
            stats(day, origin, target)
            if ours { readinessNote(day) }
            actions(day, origin)
            if let message = ours ? store.healthMessage : store.whoopMessage ?? store.healthMessage {
                Text(message).font(.system(size: 13)).foregroundStyle(Aurora.alert)
            }
        }
        .auroraCard()
        .alert("Today's strain target", isPresented: $editingTarget) {
            TextField(String(format: "%.1f", StrainTarget.estimatedMax(recovery: day?.score ?? 0)), text: $targetText)
                .keyboardType(.decimalPad)
            Button("Save") { store.setStrainMax(Double(targetText.replacingOccurrences(of: ",", with: "."))) }
            if store.strainMaxOverride != nil {
                Button("Use estimate", role: .destructive) { store.setStrainMax(nil) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Enter the top of the optimal strain range from the WHOOP app. Leave it blank to use the estimate from your recovery.")
        }
    }

    private func header(_ day: RecoveryDaily?, _ origin: RecoveryDaily.Origin) -> some View {
        HStack {
            Text(origin.scoreName).caption()
            Spacer()
            if let day, day.date != Day.string(), let date = Day.parse(day.date) {
                Text(date.formatted(.dateTime.month(.abbreviated).day())).font(.system(size: 13)).foregroundStyle(Aurora.textMuted)
            }
            if day == nil && !isSetUp(origin) {
                Chip(text: "Not connected", tint: Aurora.nutrition)
            } else {
                Chip(text: origin.title, tint: Aurora.strain)
            }
        }
    }

    private func rings(_ day: RecoveryDaily?, _ origin: RecoveryDaily.Origin, _ target: ClosedRange<Double>?) -> some View {
        let maximum = target?.upperBound ?? TrainingLoad.maximum
        let tint = scoreTint(day)
        return RingCluster(rings: [
            RingSpec(value: (day?.score ?? 0) / 100, color: tint, label: origin.scoreName,
                     display: day?.score.map { "\(Int($0)) percent" } ?? "no data"),
            // The load ring fills toward today's target, not toward 21.
            RingSpec(value: (day?.load ?? 0) / maximum, color: Aurora.strain, label: origin.loadName,
                     display: day?.load.map { String(format: "%.1f of %.1f target", $0, maximum) } ?? "no data",
                     band: target.map { ($0.lowerBound / maximum)...1 }),
            RingSpec(value: (day?.sleepPerformance ?? 0) / 100, color: Aurora.sleep, label: "Sleep",
                     display: day?.sleepPerformance.map { "\(Int($0)) percent" } ?? "no data"),
        ], size: 248, stroke: 16, gap: 5) {
            VStack(spacing: 2) {
                Text(day?.score.map { "\(Int($0))" } ?? "--")
                    .font(.system(size: 56, weight: .bold)).monospacedDigit()
                    .foregroundStyle(tint)
                    .shadow(color: tint.opacity(0.35), radius: 10)
                Text(origin.scoreName).caption()
            }
        }
    }

    private func stats(_ day: RecoveryDaily?, _ origin: RecoveryDaily.Origin, _ target: ClosedRange<Double>?) -> some View {
        let maximum = target?.upperBound ?? TrainingLoad.maximum
        let over = (day?.load ?? 0) > maximum
        let load = stat(origin.loadName, day?.load.map { String(format: "%.1f", $0) },
                        sub: over ? String(format: "over %.1f", maximum) : String(format: "of %.1f", maximum),
                        color: Aurora.strain, subColor: over ? Aurora.alert : Aurora.textMuted)
        return HStack {
            stat(origin.scoreName, day?.score.map { "\(Int($0))%" }, sub: day?.hrv.map { "HRV \(Int($0)) ms" } ?? "", color: scoreTint(day))
            if origin == .whoop {
                Button {
                    targetText = store.strainMaxOverride.map { String(format: "%.1f", $0) } ?? ""
                    editingTarget = true
                } label: { load }
                .buttonStyle(.plain)
                .accessibilityHint("Sets today's strain target")
            } else {
                load
            }
            stat("Sleep", day?.sleepPerformance.map { "\(Int($0))%" }, sub: day?.sleepHours.map(SleepText.hours) ?? "", color: Aurora.sleepInk)
        }
    }

    /// A word to go with the colour, or how far along the baseline is.
    @ViewBuilder private func readinessNote(_ day: RecoveryDaily?) -> some View {
        if let score = day?.score {
            let band = Readiness.band(score)
            Chip(text: band.word, tint: band.tint)
        } else if let nights = day?.baselineNights, nights < Readiness.minimumNights {
            Chip(text: "Calibrating · \(nights) of \(Readiness.minimumNights) nights", tint: Aurora.sleepInk)
        } else if day != nil {
            Text("No overnight HRV yet. Wear your Watch to bed for a score.")
                .font(.system(size: 13)).foregroundStyle(Aurora.textMuted)
        }
    }

    /// Each source has its own connect button, shown only until it is set up.
    @ViewBuilder private func actions(_ day: RecoveryDaily?, _ origin: RecoveryDaily.Origin) -> some View {
        let needsWhoop = !isSetUp(.whoop) && store.recoverySource != .appleHealth
        let needsHealth = !store.healthConnected && store.healthAvailable
        if needsWhoop {
            Button(store.syncing ? "Connecting..." : "Connect WHOOP") { Task { await store.connectWhoop() } }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(store.syncing)
        }
        if needsHealth {
            Button("Allow Apple Health") { Task { await store.connectHealth() } }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(store.syncing)
        }
        if isSetUp(origin) {
            Button(store.syncing ? "Syncing..." : "Sync now") { Task { await store.syncSources(whoopDays: 14, healthDays: 14) } }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(store.syncing)
            if day == nil {
                Text(origin == .whoop ? "Connected. No WHOOP data yet. Pull your first sync above." : "No Apple Health data yet. Check what Achilles may read in the Health app.")
                    .font(.system(size: 13)).foregroundStyle(Aurora.textMuted)
            }
        }
    }

    private func isSetUp(_ origin: RecoveryDaily.Origin) -> Bool {
        origin == .whoop ? store.whoopConnected == true || store.whoop != nil : store.healthConnected
    }

    private func scoreTint(_ day: RecoveryDaily?) -> Color {
        guard let day, day.source == .appleHealth, let score = day.score else { return Aurora.recovery }
        return Readiness.band(score).tint
    }

    private func stat(_ label: String, _ value: String?, sub: String, color: Color, subColor: Color = Aurora.textMuted) -> some View {
        VStack(spacing: 2) {
            HStack(spacing: 6) {
                Circle().fill(color).frame(width: 8, height: 8)
                Text(label).caption()
            }
            Text(value ?? "--").font(.system(size: 28, weight: .semibold)).monospacedDigit()
            Text(sub).font(.system(size: 13)).foregroundStyle(subColor)
        }
        .frame(maxWidth: .infinity)
    }
}
