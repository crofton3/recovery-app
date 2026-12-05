import SwiftUI

struct RootView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(WatchStore.self) private var store

    var body: some View {
        TodayView()
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { store.refresh() }
            }
    }
}
