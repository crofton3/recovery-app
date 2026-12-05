import SwiftUI

/// Where you are in rehab and what comes next. Read-only.
struct MilestoneView: View {
    @Environment(WatchStore.self) private var store

    var body: some View {
        ScrollView {
            if let s = store.today {
                VStack(alignment: .leading, spacing: 8) {
                    WatchCard {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Phase \(s.phase)").caption()
                            Text(s.phaseName).font(.system(size: 22, weight: .bold)).foregroundStyle(Aurora.recovery)
                            if let days = s.daysSinceSurgery {
                                Text("\(days) days since surgery").font(.system(size: 15)).foregroundStyle(Aurora.textMuted)
                            }
                        }
                    }
                    WatchCard {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Next milestone").caption()
                            if let m = s.milestone {
                                Text(m.title).font(.system(size: 17, weight: .semibold)).foregroundStyle(Aurora.text)
                                Text(m.targetWeek.map { "Target week \($0)" } ?? m.phaseName).font(.system(size: 15)).foregroundStyle(Aurora.sleepInk)
                            } else {
                                Text("All done for now").font(.system(size: 17, weight: .semibold)).foregroundStyle(Aurora.text)
                            }
                        }
                    }
                }
            }
        }
        .containerBackground(Aurora.watchBg, for: .navigation)
        .navigationTitle("Milestone")
        .tint(Aurora.sleepInk)
    }
}
