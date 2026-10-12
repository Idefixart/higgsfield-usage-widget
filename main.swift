import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: MenuBarController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        HFFont.register()
        let config = AppConfig.load()
        let files = AccountFiles()
        let store = CreditsStore(accountFiles: files)
        store.config = config
        store.language = Lang(rawValue: config.language) ?? .en
        store.window = StatsWindow(rawValue: config.statsWindow) ?? .days7
        // Upgrading from the single-account layout turns the existing
        // session into the first account, so nobody has to sign in again.
        // An account whose browser sign-in never finished (the app quit
        // meanwhile) has no session; dropping it avoids a phantom entry.
        store.registry = AccountBootstrap.droppingUnfinished(
            AccountBootstrap.loadOrMigrate(files: files), files: files
        ) { AccountBootstrap.hasSession($0, files: files) }
        store.loadActive()
        installEditMenu(quitTitle: store.t("action.quit"))
        controller = MenuBarController(store: store, session: UsageSession(store: store, files: files))
        NSApp.setActivationPolicy(.accessory)
    }

    /// Launching the app again from Finder or Spotlight opens the panel.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        controller?.showPanelFromReopen()
        return false
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
