import SwiftUI

// Recovery Aurora on the Watch: true black so the OLED switches off and the screen blends into the bezel.

extension Aurora {
    static let watchBg = Color.black
}

/// A progress ring with the soft glow the phone uses.
struct WatchRing<Content: View>: View {
    var progress: Double
    var tint: Color
    var lineWidth: CGFloat = 10
    @ViewBuilder var content: () -> Content

    var body: some View {
        ZStack {
            Circle().stroke(tint.opacity(0.18), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(min(progress, 1), 0.001))
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .shadow(color: tint.opacity(0.55), radius: 5)
            content()
        }
    }
}

extension WatchRing where Content == EmptyView {
    init(progress: Double, tint: Color, lineWidth: CGFloat = 10) {
        self.init(progress: progress, tint: tint, lineWidth: lineWidth) { EmptyView() }
    }
}

/// A full-width card for one action or fact. Text stays at 15 pt or larger.
struct WatchCard<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Aurora.card, in: RoundedRectangle(cornerRadius: Aurora.radiusMd, style: .continuous))
    }
}

enum WatchPain {
    /// Green when it is low, amber in the middle, red when it is high.
    static func tint(_ value: Int) -> Color {
        value <= 2 ? Aurora.recovery : (value <= 5 ? Aurora.nutrition : Aurora.alert)
    }

    static func word(_ value: Int) -> String {
        value <= 2 ? "Low" : (value <= 5 ? "Moderate" : "High")
    }

    static let swellingWords = ["None", "Mild", "Moderate", "Severe"]
}

extension WatchSnapshot {
    func scoreTint(_ value: Double) -> Color {
        value >= 67 ? Aurora.recovery : (value >= 34 ? Aurora.nutrition : Aurora.alert)
    }

    var sleepLabel: String {
        guard let hours = sleepHours else { return "--" }
        let minutes = Int((hours * 60).rounded())
        return "\(minutes / 60)h \(minutes % 60)"
    }
}
