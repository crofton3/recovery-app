import SwiftUI

struct RootView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(WatchStore.self) private var store

    var body: some View {
        #if DEBUG
        if let screen = DemoLaunch.screen {
            DemoLaunch.view(screen)
        } else {
            home
        }
        #else
        home
        #endif
    }

    private var home: some View {
        TodayView()
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { store.refresh() }
            }
    }
}
