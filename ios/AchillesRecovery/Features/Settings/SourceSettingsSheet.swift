import SwiftUI

/// Recovery source, sleep need, and what gets written to Apple Health.
struct SourceSettingsSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    private let preferences = HealthSync.shared.preferences
    @State private var writes: [HealthPreferences.Category: Bool] = [:]

    var body: some View {
        NavigationStack {
            ZStack {
                Aurora.bg.ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 20) {
                        sourceCard
                        sleepCard
                        healthCard
                        if let message = store.errorMessage {
                            Text(message).font(.system(size: 13)).foregroundStyle(Aurora.alert)
                        }
                    }
                    .padding(16)
                }
            }
            .foregroundStyle(Aurora.text)
            .navigationTitle("Sources")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear { writes = Dictionary(uniqueKeysWithValues: HealthPreferences.Category.allCases.map { ($0, preferences.writes($0)) }) }
    }

    private var sourceCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Recovery source").caption()
            Picker("Recovery source", selection: Binding(
                get: { store.recoverySource },
                set: { new in Task { await store.saveRecoverySettings(RecoverySettingsPatch(recoverySource: new.rawValue)) } }
            )) {
                ForEach(RecoverySource.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            Text(explanation).font(.system(size: 13)).foregroundStyle(Aurora.textMuted)
        }
        .auroraCard()
    }

    private var explanation: String {
        switch store.recoverySource {
        case .whoop: "Today and Trends show WHOOP Recovery, Strain and Sleep."
        case .appleHealth: "Today and Trends show Readiness, Load and Sleep, worked out from your Watch. WHOOP isn't synced."
        case .auto: "WHOOP for any day it has a recovery score, otherwise Apple Watch."
        }
    }

    private var sleepCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Sleep need").caption()
            Stepper(value: Binding(
                get: { store.sleepNeedHours },
                set: { new in
                    Task {
                        await store.saveRecoverySettings(RecoverySettingsPatch(sleepNeedHours: new))
                        await store.refreshHealth(days: 30, quiet: true)
                    }
                }
            ), in: 6...10, step: 0.25) {
                Text(SleepText.hours(store.sleepNeedHours)).font(.system(size: 22, weight: .semibold)).monospacedDigit()
            }
            Text("Used for Apple Watch sleep scores. Up to 45 minutes is added after a high-load day.")
                .font(.system(size: 13)).foregroundStyle(Aurora.textMuted)
        }
        .auroraCard()
    }

    private var healthCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Apple Health").caption()
            if !store.healthAvailable {
                Text("Apple Health isn't available on this device.").font(.system(size: 15)).foregroundStyle(Aurora.textMuted)
            } else if !store.healthConnected {
                Text("Read sleep, heart and activity data, and copy what you log here into Health.")
                    .font(.system(size: 15)).foregroundStyle(Aurora.textMuted)
                Button("Allow Apple Health") { Task { await store.connectHealth() } }
                    .buttonStyle(PrimaryButtonStyle())
            } else {
                Text("Write to Apple Health").font(.system(size: 17, weight: .semibold))
                ForEach(HealthPreferences.Category.allCases) { category in
                    Toggle(category.title, isOn: Binding(
                        get: { writes[category] ?? true },
                        set: { on in
                            writes[category] = on
                            preferences.setWrites(category, on)
                        }
                    ))
                    .tint(Aurora.recovery)
                    .frame(minHeight: 44)
                }
                Button(store.syncing ? "Reading..." : "Read the last 90 days") {
                    Task { await store.refreshHealth(days: HealthSync.backfillDays) }
                }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(store.syncing)
                Text("To change what Achilles may read or write, open the Health app, tap your picture, then Apps.")
                    .font(.system(size: 13)).foregroundStyle(Aurora.textMuted)
                if let message = HealthWriter.shared.lastError {
                    Text("Last write failed: \(message)").font(.system(size: 13)).foregroundStyle(Aurora.alert)
                }
            }
            if let message = store.healthMessage {
                Text(message).font(.system(size: 13)).foregroundStyle(Aurora.alert)
            }
        }
        .auroraCard()
    }
}
