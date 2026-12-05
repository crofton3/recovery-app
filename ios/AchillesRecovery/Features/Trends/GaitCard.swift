import SwiftUI
import Charts

/// A rehab phase as a span of dates, for shading behind the gait lines.
struct PhaseSpan: Identifiable, Equatable {
    var number: Int
    var name: String
    var start: Date
    var end: Date
    var id: Int { number }

    /// Phases that overlap `range`, trimmed to it. Empty without a surgery date.
    static func spans(surgeryDate: String?, in range: ClosedRange<Date>, calendar: Calendar = .current) -> [PhaseSpan] {
        guard let surgeryDate, let surgery = Day.parse(surgeryDate) else { return [] }
        func date(week: Int) -> Date { calendar.date(byAdding: .day, value: week * 7, to: surgery) ?? surgery }
        return RehabPhases.all.enumerated().compactMap { index, phase in
            let start = max(date(week: phase.startWeek), range.lowerBound)
            let end = min(phase.endWeek.map(date(week:)) ?? range.upperBound, range.upperBound)
            return start < end ? PhaseSpan(number: index + 1, name: phase.name, start: start, end: end) : nil
        }
    }
}

/// Walking asymmetry and speed from the iPhone, with rehab phases behind them.
struct GaitCard: View {
    @Environment(TrendsStore.self) private var trends
    private static let milesPerHour = 2.236936

    var body: some View {
        let asymmetry = points(\.walkingAsymmetry)
        let speed = points(\.walkingSpeed, scale: Self.milesPerHour)
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Walking").caption()
                Text("From Apple Health, while your phone is on you").font(.system(size: 13)).foregroundStyle(Aurora.textMuted)
            }
            if asymmetry.isEmpty && speed.isEmpty {
                Text("No walking data for this range yet.").font(.system(size: 15)).foregroundStyle(Aurora.textMuted).padding(.vertical, 24)
            } else {
                if !asymmetry.isEmpty { chart("Asymmetry", asymmetry, unit: "%", note: "Lower is more even.", tint: Aurora.alert) }
                if !speed.isEmpty { chart("Speed", speed, unit: "mph", note: "Average walking speed.", tint: Aurora.strain) }
            }
        }
        .auroraCard()
    }

    private struct Point: Identifiable {
        var date: Date
        var value: Double
        var id: Date { date }
    }

    private func points(_ value: KeyPath<HealthDaily, Double?>, scale: Double = 1) -> [Point] {
        trends.health.compactMap { row in
            guard let v = row[keyPath: value], let date = Day.parse(row.date) else { return nil }
            return Point(date: date, value: v * scale)
        }
    }

    private func chart(_ title: String, _ points: [Point], unit: String, note: String, tint: Color) -> some View {
        let first = Calendar.current.startOfDay(for: trends.from)
        let range = first...max(Date(), first.addingTimeInterval(86_400))
        let spans = PhaseSpan.spans(surgeryDate: trends.settings.surgeryDate, in: range)
        let latest = points.last?.value ?? 0
        let top = (points.map(\.value).max() ?? 1) * 1.25
        let bottom = unit == "%" ? 0 : (points.map(\.value).min() ?? 0) * 0.8
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.system(size: 17, weight: .semibold))
                Spacer()
                Text(String(format: "%.1f", latest)).font(.system(size: 28, weight: .semibold)).monospacedDigit().foregroundStyle(tint)
                Text(unit).font(.system(size: 13)).foregroundStyle(Aurora.textMuted)
            }
            Chart {
                ForEach(spans) { span in
                    RectangleMark(xStart: .value("From", span.start), xEnd: .value("To", span.end),
                                  yStart: .value("Bottom", bottom), yEnd: .value("Top", top))
                        .foregroundStyle(Aurora.text.opacity(span.number.isMultiple(of: 2) ? 0.09 : 0.04))
                        .annotation(position: .overlay, alignment: .topLeading) {
                            // A sliver of a phase has no room for its name.
                            if span.end.timeIntervalSince(span.start) > range.upperBound.timeIntervalSince(range.lowerBound) * 0.2 {
                                Text(span.name).font(.system(size: 12)).foregroundStyle(Aurora.textMuted).lineLimit(1).padding(4)
                            }
                        }
                }
                ForEach(points) { p in
                    LineMark(x: .value("Day", p.date), y: .value(title, p.value))
                        .foregroundStyle(tint).lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                }
            }
            .chartXScale(domain: range)
            .chartYScale(domain: bottom...max(top, bottom + 1))
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 3)) { _ in
                    AxisValueLabel(format: .dateTime.month(.abbreviated).day()).foregroundStyle(Aurora.textMuted)
                }
            }
            .chartYAxis {
                AxisMarks(values: .automatic(desiredCount: 3)) { _ in
                    AxisGridLine().foregroundStyle(Aurora.hairline)
                    AxisValueLabel().foregroundStyle(Aurora.textMuted)
                }
            }
            .frame(height: 150)
            .accessibilityLabel("Walking \(title.lowercased()), latest \(String(format: "%.1f", latest)) \(unit)")
            Text(note).font(.system(size: 13)).foregroundStyle(Aurora.textMuted)
        }
    }
}
