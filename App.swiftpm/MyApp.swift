import SwiftUI

@main
struct MyApp: App {
    var body: some Scene {
        WindowGroup { MainWindow().tint(Theme.accent) }
            .commands {
                AppCommands()
                ReplayCommands()
            }
    }
}
