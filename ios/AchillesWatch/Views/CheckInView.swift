import SwiftUI

/// Pain 0 to 10, then swelling 0 to 3, picked with the Digital Crown. One tap to save.
struct CheckInView: View {
    @Environment(WatchStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var step = 0
    @State private var editing = false
    @State private var pain = 0.0
    @State private var swelling = 0.0

    var body: some View {
        Group {
            if let s = store.today, s.checkinDone, !editing {
                done(pain: s.pain ?? 0, swelling: s.swelling ?? 0)
            } else if step == 0 {
                picker(title: "Pain", value: $pain, maximum: 10, tint: WatchPain.tint(Int(pain)), word: WatchPain.word(Int(pain)), button: "Next") { step = 1 }
            } else {
                picker(title: "Swelling", value: $swelling, maximum: 3, tint: Aurora.water, word: WatchPain.swellingWords[Int(swelling)], button: "Log") {
                    store.send(.checkin(pain: Int(pain), swelling: Int(swelling)))
                    step = 0
                    editing = false
                }
            }
        }
        .containerBackground(Aurora.watchBg, for: .navigation)
        .navigationTitle("Check-in")
        .navigationBarTitleDisplayMode(.inline)
        .tint(Aurora.alert)
        .onAppear {
            if let s = store.today { pain = Double(s.pain ?? 0); swelling = Double(s.swelling ?? 0) }
        }
    }

    private func picker(title: String, value: Binding<Double>, maximum: Double, tint: Color, word: String, button: String, action: @escaping () -> Void) -> some View {
        VStack(spacing: 6) {
            Text(title).caption()
            Text(String(Int(value.wrappedValue)))
                .font(.system(size: 56, weight: .bold, design: .rounded)).foregroundStyle(tint)
                .focusable()
                .digitalCrownRotation(value, from: 0, through: maximum, by: 1, sensitivity: .medium, isContinuous: false, isHapticFeedbackEnabled: true)
            Text(word).font(.system(size: 15, weight: .semibold)).foregroundStyle(Aurora.textMuted)
            Button(button, action: action).buttonStyle(PrimaryButtonStyle(tint: tint))
        }
    }

    private func done(pain: Int, swelling: Int) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 36)).foregroundStyle(Aurora.recovery)
            Text("Logged today").font(.system(size: 17, weight: .semibold)).foregroundStyle(Aurora.text)
            Text("Pain \(pain) · Swelling \(swelling)").font(.system(size: 15)).foregroundStyle(Aurora.textMuted)
            Button("Change") {
                self.pain = Double(pain)
                self.swelling = Double(swelling)
                step = 0
                editing = true
            }
            .buttonStyle(SecondaryButtonStyle())
        }
    }
}
