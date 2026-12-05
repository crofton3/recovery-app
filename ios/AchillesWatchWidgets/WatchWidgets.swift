import SwiftUI
import WidgetKit

// Complications and Smart Stack widgets. They read the latest snapshot from the App Group, which the Watch app
// writes whenever the phone sends one, so they never need the network.

struct SnapshotEntry: TimelineEntry {
    var date: Date
    var snapshot: WatchSnapshot?
}

struct SnapshotProvider: TimelineProvider {
    func placeholder(in context: Context) -> SnapshotEntry { SnapshotEntry(date: Date(), snapshot: nil) }

    func getSnapshot(in context: Context, completion: @escaping (SnapshotEntry) -> Void) {
        completion(SnapshotEntry(date: Date(), snapshot: WatchSnapshotStore.load()?.forToday()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SnapshotEntry>) -> Void) {
        let now = Date()
        let snapshot = WatchSnapshotStore.load()
        // One entry now, and one at the 7 PM check-in reminder, so the check-in widget changes by itself.
        var entries = [SnapshotEntry(date: now, snapshot: snapshot?.forToday(now))]
        if let evening = Calendar.current.date(bySettingHour: 19, minute: 0, second: 0, of: now), evening > now {
            entries.append(SnapshotEntry(date: evening, snapshot: snapshot?.forToday(evening)))
        }
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(30 * 60))))
    }
}

// MARK: Readiness (circular, inline)

struct ReadinessWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "readiness", provider: SnapshotProvider()) { entry in
            ReadinessView(entry: entry).containerBackground(.black, for: .widget)
        }
        .configurationDisplayName("Recovery score")
        .description("Your Recovery or Readiness score.")
        .supportedFamilies([.accessoryCircular, .accessoryInline])
    }
}

struct ReadinessView: View {
    @Environment(\.widgetFamily) private var family
    var entry: SnapshotEntry

    var body: some View {
        let s = entry.snapshot
        switch family {
        case .accessoryInline:
            Text("\(s?.scoreName ?? "Score") \(s?.score.map { String(Int($0.rounded())) } ?? "--")")
        default:
            Gauge(value: min(max((s?.score ?? 0) / 100, 0), 1)) {
                Text(String((s?.scoreName ?? "R").prefix(1)))
            } currentValueLabel: {
                Text(s?.score.map { String(Int($0.rounded())) } ?? "--")
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .tint(Aurora.recovery)
        }
    }
}

// MARK: Phase (rectangular)

struct PhaseWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "phase", provider: SnapshotProvider()) { entry in
            PhaseView(entry: entry).containerBackground(.black, for: .widget)
        }
        .configurationDisplayName("Rehab phase")
        .description("Phase, day since surgery and today's pain.")
        .supportedFamilies([.accessoryRectangular])
    }
}

struct PhaseView: View {
    var entry: SnapshotEntry

    var body: some View {
        if let s = entry.snapshot {
            VStack(alignment: .leading, spacing: 1) {
                Text("Phase \(s.phase) · \(s.phaseName)").font(.headline).widgetAccentable()
                Text(s.daysSinceSurgery.map { "Day \($0)" } ?? "Set a surgery date")
                Text(s.pain.map { "Pain \($0) today" } ?? "Check-in not logged")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Text("Open Achilles on your iPhone")
        }
    }
}

// MARK: Water (corner, circular)

struct WaterWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "water", provider: SnapshotProvider()) { entry in
            WaterView(entry: entry).containerBackground(.black, for: .widget)
        }
        .configurationDisplayName("Water")
        .description("Water so far today.")
        .supportedFamilies([.accessoryCorner, .accessoryCircular])
    }
}

struct WaterView: View {
    @Environment(\.widgetFamily) private var family
    var entry: SnapshotEntry

    var body: some View {
        let s = entry.snapshot
        let progress = s?.waterProgress ?? 0
        switch family {
        case .accessoryCorner:
            Image(systemName: "drop.fill")
                .font(.title3).widgetAccentable()
                .widgetLabel {
                    ProgressView(value: progress) { Text("\(s?.waterOz ?? 0) oz") }.tint(Aurora.water)
                }
        default:
            Gauge(value: progress) { Image(systemName: "drop.fill") } currentValueLabel: { Text("\(s?.waterOz ?? 0)") }
                .gaugeStyle(.accessoryCircularCapacity)
                .tint(Aurora.water)
        }
    }
}

// MARK: Next (Smart Stack)

/// The workout today, or the check-in from 7 PM until it is logged.
struct NextWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "next", provider: SnapshotProvider()) { entry in
            NextView(entry: entry).containerBackground(.black, for: .widget)
        }
        .configurationDisplayName("Next up")
        .description("Today's workout, or the evening check-in.")
        .supportedFamilies([.accessoryRectangular])
    }
}

struct NextView: View {
    var entry: SnapshotEntry

    var body: some View {
        let hour = Calendar.current.component(.hour, from: entry.date)
        VStack(alignment: .leading, spacing: 1) {
            if let s = entry.snapshot, !s.checkinDone, hour >= 19 {
                Label("Check-in due", systemImage: "waveform.path.ecg").font(.headline).widgetAccentable()
                Text("Log pain and swelling")
            } else if let workout = entry.snapshot?.workout {
                Label(workout.title, systemImage: "dumbbell.fill").font(.headline).widgetAccentable()
                Text("\(workout.exercises.count) exercises today")
            } else {
                Label("Nothing planned", systemImage: "checkmark.circle").font(.headline)
                Text("Rest day")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

@main
struct AchillesWatchWidgetsBundle: WidgetBundle {
    var body: some Widget {
        ReadinessWidget()
        PhaseWidget()
        WaterWidget()
        NextWidget()
    }
}
