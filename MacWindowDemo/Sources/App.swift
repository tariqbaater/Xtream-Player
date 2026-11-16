import SwiftUI

@main
struct VARDemoApp: App {
    var body: some Scene {
        WindowGroup("Mac Window Demo") {
            ContentView()
        }
        .defaultSize(width: 1100, height: 700)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }
    }
}
