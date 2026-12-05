import SwiftUI

@main
struct AchillesWatchApp: App {
    @State private var store = WatchStore()
    @State private var controller = WorkoutController()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .environment(controller)
                .task { store.start() }
        }
    }
}
