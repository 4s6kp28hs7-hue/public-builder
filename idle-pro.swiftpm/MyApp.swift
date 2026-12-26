import SwiftUI

@main
struct MyApp: App {
    init() {
        LaunchGuard.begin()
        // The phrases of Siri are in Italian too (it.lproj), the interface isn't: it stays all in English, also the parts of iPadOS
        let languages = Locale.preferredLanguages
        if languages.first?.hasPrefix("en") != true { UserDefaults.standard.set(["en"] + languages, forKey: "AppleLanguages") }
        // The shared stores are created here, one at a time and before any view is drawn (creating them
        // the first time while SwiftUI is drawing the title bar crashed the app). Each step is marked:
        // if something still goes wrong, the safe start screen says exactly where.
        LaunchGuard.mark("backup"); Backup.applyPending()      // a backup to restore: before the stores read their values
        LaunchGuard.mark("settings"); _ = SettingsStore.shared
        LaunchGuard.mark("profiles"); _ = AccountStore.shared
        LaunchGuard.mark("statistics"); _ = CodingStats.shared
        LaunchGuard.mark("notifications"); _ = AppNotifications.shared
        LaunchGuard.mark("extensions (loading)"); _ = ExtensionHost.shared
        LaunchGuard.mark("chats"); _ = ChatLibrary.shared
        let o = LaunchOptions.current
        if o.focus { LaunchGuard.mark("Focus"); _ = FocusStore.shared }
        if o.connector { LaunchGuard.mark("Claude connector"); _ = BridgeClient.shared }
        if o.browser { LaunchGuard.mark("browser"); _ = BrowserStore.shared }
        LaunchGuard.mark("stores ready")
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { MainActor.assumeIsolated { HomeIcon.repairOnce() } }
        // the changes of the shared stores are counted during the launch (an endless redraw says who)
        guard o.watchdogs else { return }
        RenderWatch.watch("settings", SettingsStore.shared)
        RenderWatch.watch("profiles", AccountStore.shared)
        RenderWatch.watch("statistics", CodingStats.shared)
        RenderWatch.watch("notifications", AppNotifications.shared)
        RenderWatch.watch("extensions", ExtensionHost.shared)
        RenderWatch.watch("Python versions", PythonStore.shared)
        RenderWatch.watch("About", AboutPresenter.shared)
        RenderWatch.watch("How to Use", HowToPresenter.shared)
        RenderWatch.watch("Aula live", LiveShare.shared)
        RenderWatch.watch("remote", RemoteSession.shared)
        RenderWatch.watch("sparks", SparkCenter.shared)
        if o.browser { RenderWatch.watch("browser", BrowserStore.shared) }
        if o.focus { RenderWatch.watch("Focus", FocusStore.shared) }
        if o.connector { RenderWatch.watch("Claude connector", BridgeClient.shared) }
    }

    var body: some Scene {
        // Every window of iPadOS is a whole workbench (folder, editor groups, terminal, Command Palette)
        WindowGroup {
            let _ = LaunchGuard.mark("window")
            RootView()
        }
        .commands {
            AppMenus()
            ExtraMenus()
        }
    }
}
