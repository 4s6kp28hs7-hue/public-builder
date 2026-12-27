import SwiftUI

@main
struct MyApp: App {
    var body: some Scene {
        WindowGroup { MainWindow() }
            .commands {
                AppCommands()
                ReplayCommands()
            }
    }
}
