import SwiftUI
import Charts

struct TrendsView: View {
    @Environment(TrendsStore.self) private var trends

    var body: some View {
        ZStack {
            Aurora.bg.ignoresSafeArea()
            ScrollView {
                VStack(spacing: 20) {
                    header
                    if trends.hasBothSources {
                        Toggle("Show both sources", isOn: Bindable(trends).showBoth)
                            .tint(Aurora.recovery)
                            .frame(minHeight: 44)
                            .auroraCard()
                    }
                    RecoveryChart()
                    SleepChart()
                    StrainChart()
                    OverlayChart()
                    HRVChart()
                    GaitCard()
                    BodyCard()
                    if let message = trends.errorMessage {
                        Text(message).font(.system(size: 13)).foregroundStyle(Aurora.alert)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .refreshable { await trends.load() }
            .statusBarScrim()
        }
        .foregroundStyle(Aurora.text)
        .task { await trends.load() }
    }

    private var header: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Recovery, walking and body check-ins").font(.system(size: 13)).foregroundStyle(Aurora.textMuted)
                Text("Trends").font(.system(size: 28, weight: .bold))
            }
            Spacer()
            HStack(spacing: 6) {
                ForEach([7, 30, 90], id: \.self) { d in
                    Button { Task { await trends.setRange(d) } } label: {
                        Text("\(d)D").font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(trends.rangeDays == d ? Aurora.strain : Aurora.text)
                            .padding(.horizontal, 12).frame(minHeight: 44)
                            .background(trends.rangeDays == d ? Aurora.strain.opacity(0.14) : Color.clear, in: Capsule())
                            .overlay(Capsule().stroke(trends.rangeDays == d ? Aurora.strain : Aurora.borderControl, lineWidth: 1))
                    }
                    .accessibilityLabel("Last \(d) days")
                    .accessibilityAddTraits(trends.rangeDays == d ? .isSelected : [])
                }
            }
        }
        .padding(.top, 8)
    }
}

// MARK: Shared pieces

private func day(_ s: String) -> Date { Day.parse(s) ?? Date() }

private struct ChartCard<Content: View>: View {
    var title: String
    var subtitle: String
    var average: String?
    var tint: Color
    var isEmpty: Bool
    var footer: String?
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).caption()
                    Text(subtitle).font(.system(size: 13)).foregroundStyle(Aurora.textMuted)
                }
                Spacer()
                if let average {
                    VStack(alignment: .trailing, spacing: 0) {
                        Text(average).font(.system(size: 28, weight: .semibold)).foregroundStyle(tint).monospacedDigit()
                        Text("average").font(.system(size: 13)).foregroundStyle(Aurora.textMuted)
                    }
                }
            }
            if isEmpty {
                Text("No data for this range yet.").font(.system(size: 15)).foregroundStyle(Aurora.textMuted).padding(.vertical, 24)
            } else {
                content().frame(height: 170)
                if let footer { Text(footer).font(.system(size: 13)).foregroundStyle(Aurora.textMuted) }
            }
        }
        .auroraCard()
    }
}

/// Leaves room after the last check-in so its axis label isn't cut off.
private func dateDomain(_ dates: [Date]) -> ClosedRange<Date> {
    let first = dates.min() ?? Date(), last = dates.max() ?? first
    let span = max(last.timeIntervalSince(first), 86_400 * 7)
    return first.addingTimeInterval(-span * 0.03)...last.addingTimeInterval(span * 0.14)
}

private extension View {
    func auroraAxes(yValues: [Double]? = nil) -> some View {
        self
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 3)) { _ in
                    AxisValueLabel(format: .dateTime.month(.abbreviated).day()).foregroundStyle(Aurora.textMuted)
                }
            }
            .chartYAxis {
                if let yValues {
                    AxisMarks(values: yValues) { _ in
                        AxisGridLine().foregroundStyle(Aurora.hairline)
                        AxisValueLabel().foregroundStyle(Aurora.textMuted)
                    }
                } else {
                    AxisMarks(values: .automatic(desiredCount: 3)) { _ in
                        AxisGridLine().foregroundStyle(Aurora.hairline)
                        AxisValueLabel().foregroundStyle(Aurora.textMuted)
                    }
                }
            }
    }
}

// MARK: Charts

/// Names and colours for whichever sources a chart is drawing.
private enum SourceStyle {
    static func names(_ rows: [RecoveryDaily], _ name: (RecoveryDaily.Origin) -> String) -> String {
        let origins: [RecoveryDaily.Origin] = [.whoop, .appleHealth].filter { origin in rows.contains { $0.source == origin } }
        return origins.isEmpty ? name(.whoop) : origins.map(name).joined(separator: " · ")
    }

    static func faded(_ row: RecoveryDaily, in rows: [RecoveryDaily]) -> Double {
        row.source == .appleHealth && rows.contains { $0.source == .whoop } ? 0.55 : 1
    }
}

private struct LegendKey: View {
    var color: Color
    var text: String

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(text).font(.system(size: 13)).foregroundStyle(Aurora.textMuted)
        }
    }
}

/// Shown under a chart that draws both sources.
private struct SourceLegend: View {
    var rows: [RecoveryDaily]
    var tint: Color

    var body: some View {
        if Set(rows.map(\.source)).count > 1 {
            HStack(spacing: 14) {
                LegendKey(color: tint, text: RecoveryDaily.Origin.whoop.title)
                LegendKey(color: tint.opacity(0.55), text: RecoveryDaily.Origin.appleHealth.title)
            }
        }
    }
}

private struct RecoveryChart: View {
    @Environment(TrendsStore.self) private var trends

    var body: some View {
        let rows = trends.chartDays.filter { $0.score != nil }
        let both = trends.showBoth && trends.hasBothSources
        // One average across two different scores would mean nothing.
        let avg = Set(rows.map(\.source)).count > 1 ? nil : TrendsStore.average(rows.compactMap(\.score))
        let title = SourceStyle.names(rows, \.scoreName)
        let footer = rows.contains(where: { ($0.score ?? 0) < 34 }) ? "Coral bars are low days, under 34%." : nil
        ChartCard(title: title, subtitle: "Daily score", average: avg.map { "\(Int($0.rounded()))%" }, tint: Aurora.recovery, isEmpty: rows.isEmpty, footer: footer) {
            VStack(alignment: .leading, spacing: 8) {
                Chart(rows) { r in
                    BarMark(x: .value("Day", day(r.date), unit: .day), y: .value("Score", r.score ?? 0))
                        .foregroundStyle(((r.score ?? 0) < 34 ? Aurora.alert : Aurora.recovery).opacity(SourceStyle.faded(r, in: rows)))
                        .position(by: .value("Source", both ? r.source.title : ""))
                        .cornerRadius(3)
                }
                .chartYScale(domain: 0...100)
                .auroraAxes(yValues: [0, 50, 100])
                SourceLegend(rows: rows, tint: Aurora.recovery)
            }
            .accessibilityLabel("\(title) scores, average \(avg.map { "\(Int($0.rounded())) percent" } ?? "none")")
        }
    }
}

private struct SleepChart: View {
    @Environment(TrendsStore.self) private var trends

    var body: some View {
        let rows = trends.chartDays.filter { $0.sleepHours != nil }
        let avg = Set(rows.map(\.source)).count > 1 && trends.showBoth ? nil : TrendsStore.average(rows.compactMap(\.sleepHours))
        let goal = trends.settings.sleepNeedHours ?? SleepScore.defaultNeed
        let overlaid = trends.showBoth && trends.hasBothSources
        ChartCard(title: "Sleep", subtitle: "Hours asleep, goal \(TrainStore.format(goal)) h", average: avg.map(SleepText.hours), tint: Aurora.sleepInk, isEmpty: rows.isEmpty) {
            VStack(alignment: .leading, spacing: 8) {
                Chart {
                    RuleMark(y: .value("Goal", goal)).foregroundStyle(Aurora.textMuted.opacity(0.6)).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    ForEach(rows) { r in
                        if !overlaid {
                            AreaMark(x: .value("Day", day(r.date), unit: .day), yStart: .value("Base", 0), yEnd: .value("Hours", r.sleepHours ?? 0))
                                .foregroundStyle(Aurora.sleep.opacity(0.22))
                        }
                        LineMark(x: .value("Day", day(r.date), unit: .day), y: .value("Hours", r.sleepHours ?? 0),
                                 series: .value("Source", overlaid ? r.source.title : ""))
                            .foregroundStyle(overlaid && r.source == .appleHealth ? Aurora.water : Aurora.sleep)
                            .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                    }
                }
                .chartYScale(domain: 0...10)
                .auroraAxes(yValues: [0, 4, 8])
                if overlaid {
                    HStack(spacing: 14) {
                        LegendKey(color: Aurora.sleep, text: RecoveryDaily.Origin.whoop.title)
                        LegendKey(color: Aurora.water, text: RecoveryDaily.Origin.appleHealth.title)
                    }
                }
            }
            .accessibilityLabel("Hours of sleep, average \(avg.map(SleepText.hours) ?? "none")")
        }
    }
}

private struct StrainChart: View {
    @Environment(TrendsStore.self) private var trends

    var body: some View {
        let rows = trends.chartDays.filter { $0.load != nil }
        let both = trends.showBoth && trends.hasBothSources
        let avg = Set(rows.map(\.source)).count > 1 ? nil : TrendsStore.average(rows.compactMap(\.load))
        let title = SourceStyle.names(rows, \.loadName)
        ChartCard(title: title, subtitle: "Day total, scale 0 to 21", average: avg.map { String(format: "%.1f", $0) }, tint: Aurora.strain, isEmpty: rows.isEmpty) {
            VStack(alignment: .leading, spacing: 8) {
                Chart(rows) { r in
                    BarMark(x: .value("Day", day(r.date), unit: .day), y: .value("Load", r.load ?? 0))
                        .foregroundStyle(Aurora.strain.opacity(SourceStyle.faded(r, in: rows)))
                        .position(by: .value("Source", both ? r.source.title : ""))
                        .cornerRadius(3)
                }
                .chartYScale(domain: 0...21)
                .auroraAxes(yValues: [0, 10, 21])
                SourceLegend(rows: rows, tint: Aurora.strain)
            }
            .accessibilityLabel("\(title), average \(avg.map { String(format: "%.1f", $0) } ?? "none") of 21")
        }
    }
}

private struct OverlayChart: View {
    @Environment(TrendsStore.self) private var trends

    var body: some View {
        let rows = trends.days.filter { $0.score != nil || $0.load != nil }
        let score = SourceStyle.names(rows, \.scoreName)
        ChartCard(title: "\(score) vs training", subtitle: "Does a hard session cost you the next morning?", average: nil, tint: Aurora.recovery, isEmpty: rows.isEmpty) {
            VStack(alignment: .leading, spacing: 8) {
                Chart {
                    ForEach(rows) { r in
                        if let load = r.load {
                            BarMark(x: .value("Day", day(r.date), unit: .day), y: .value("Load", load / 21 * 100))
                                .foregroundStyle(Aurora.strain.opacity(0.38)).cornerRadius(3)
                        }
                        if let value = r.score {
                            LineMark(x: .value("Day", day(r.date), unit: .day), y: .value("Score", value))
                                .foregroundStyle(Aurora.recovery).lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                        }
                        if trends.trainingDays.contains(r.date) {
                            PointMark(x: .value("Day", day(r.date), unit: .day), y: .value("Trained", 4))
                                .foregroundStyle(Aurora.text).symbolSize(36)
                        }
                    }
                }
                .chartYScale(domain: 0...100)
                .auroraAxes(yValues: [0, 50, 100])
                HStack(spacing: 14) {
                    LegendKey(color: Aurora.recovery, text: score)
                    LegendKey(color: Aurora.strain.opacity(0.6), text: SourceStyle.names(rows, \.loadName))
                    LegendKey(color: Aurora.text, text: "Training day")
                }
            }
        }
    }
}

/// The two HRV measures are always drawn as separate lines.
private struct HRVChart: View {
    @Environment(TrendsStore.self) private var trends

    var body: some View {
        let rows = trends.recovery.filter { $0.hrv != nil }
        ChartCard(title: "HRV", subtitle: "WHOOP measures RMSSD, Apple Watch SDNN. Don't compare the numbers.", average: nil, tint: Aurora.sleepInk, isEmpty: rows.isEmpty) {
            VStack(alignment: .leading, spacing: 8) {
                Chart(rows) { r in
                    LineMark(x: .value("Day", day(r.date), unit: .day), y: .value("HRV", r.hrv ?? 0),
                             series: .value("Measure", r.source.title))
                        .foregroundStyle(r.source == .whoop ? Aurora.sleepInk : Aurora.water)
                        .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                }
                .chartYScale(domain: .automatic(includesZero: false))
                .auroraAxes()
                HStack(spacing: 14) {
                    if rows.contains(where: { $0.source == .whoop }) { LegendKey(color: Aurora.sleepInk, text: "WHOOP (RMSSD, ms)") }
                    if rows.contains(where: { $0.source == .appleHealth }) { LegendKey(color: Aurora.water, text: "Apple Watch (SDNN, ms)") }
                }
            }
            .accessibilityLabel("Heart rate variability by source")
        }
    }
}

private struct BodyCard: View {
    @Environment(TrendsStore.self) private var trends

    var body: some View {
        let weights = trends.checkins.filter { $0.bodyWeight != nil }
        let waists = trends.checkins.filter { $0.waist != nil }
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Body").caption()
                Text("Check-ins every two weeks").font(.system(size: 13)).foregroundStyle(Aurora.textMuted)
            }
            if let newer = trends.newerHealthWeight {
                Text("Apple Health has \(TrainStore.format(newer.pounds)) lb on \(day(newer.date).formatted(.dateTime.month(.abbreviated).day())).")
                    .font(.system(size: 15)).foregroundStyle(Aurora.textMuted)
            }
            if weights.isEmpty {
                Text("No check-ins yet.").font(.system(size: 15)).foregroundStyle(Aurora.textMuted).padding(.vertical, 24)
            } else {
                let latest = weights.last?.bodyWeight ?? 0
                HStack(alignment: .firstTextBaseline) {
                    Text(TrainStore.format((latest * 10).rounded() / 10)).font(.system(size: 40, weight: .bold)).monospacedDigit()
                    Text("lb").font(.system(size: 15)).foregroundStyle(Aurora.textMuted)
                    Spacer()
                    if let first = weights.first?.bodyWeight, weights.count > 1 {
                        let d = latest - first
                        Text("\(d <= 0 ? "down" : "up") \(String(format: "%.1f", abs(d))) lb since \(day(weights.first!.date).formatted(.dateTime.month(.abbreviated).day()))")
                            .font(.system(size: 15)).foregroundStyle(Aurora.textMuted)
                    }
                }
                Chart(weights) { c in
                    LineMark(x: .value("Day", day(c.date), unit: .day), y: .value("Weight", c.bodyWeight ?? 0))
                        .foregroundStyle(Aurora.text).lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                    PointMark(x: .value("Day", day(c.date), unit: .day), y: .value("Weight", c.bodyWeight ?? 0))
                        .foregroundStyle(Aurora.text).symbolSize(40)
                }
                .chartXScale(domain: dateDomain(weights.map { day($0.date) }))
                .chartYScale(domain: .automatic(includesZero: false))
                .auroraAxes()
                .frame(height: 170)
                .accessibilityLabel("Body weight at each check-in")
            }
            if let w = waists.last?.waist {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Waist").font(.system(size: 17, weight: .semibold))
                        if let first = waists.first?.waist, waists.count > 1 {
                            Text("\(TrainStore.format((first * 10).rounded() / 10)) in at first check-in").font(.system(size: 13)).foregroundStyle(Aurora.textMuted)
                        }
                    }
                    Spacer()
                    Text(TrainStore.format((w * 10).rounded() / 10)).font(.system(size: 28, weight: .semibold)).monospacedDigit()
                    Text("in").font(.system(size: 13)).foregroundStyle(Aurora.textMuted)
                }
                .padding(.top, 8)
                .overlay(alignment: .top) { Divider().overlay(Aurora.hairline) }
            }
        }
        .auroraCard()
    }
}
