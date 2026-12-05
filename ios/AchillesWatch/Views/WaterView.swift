import SwiftUI

/// A ring toward the daily target, with one-tap adds.
struct WaterView: View {
    @Environment(WatchStore.self) private var store

    var body: some View {
        let s = store.today
        VStack(spacing: 8) {
            WatchRing(progress: s?.waterProgress ?? 0, tint: Aurora.water, lineWidth: 10) {
                VStack(spacing: 0) {
                    Text("\(s?.waterOz ?? 0)").font(.system(size: 32, weight: .bold, design: .rounded)).foregroundStyle(Aurora.text)
                    Text("of \(s?.waterTargetOz ?? 0) oz").font(.system(size: 15)).foregroundStyle(Aurora.textMuted)
                }
            }
            .frame(width: 110, height: 110)
            HStack(spacing: 6) {
                add(8)
                add(16)
            }
        }
        .containerBackground(Aurora.watchBg, for: .navigation)
        .navigationTitle("Water")
        .navigationBarTitleDisplayMode(.inline)
        .tint(Aurora.water)
    }

    private func add(_ oz: Int) -> some View {
        Button("+\(oz)") { store.send(.water(oz: oz)) }
            .buttonStyle(PrimaryButtonStyle(tint: Aurora.water))
            .disabled(store.today == nil)
    }
}
