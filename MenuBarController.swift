import AppKit
import SwiftUI
import Combine

/// The status item, the refresh timer and the panel behind the item.
final class MenuBarController: NSObject {
    private let statusItem: NSStatusItem
    private let store: CreditsStore
    private let session: UsageSession
    private let panel = PanelController()
    private var settingsController: SettingsWindowController?
    private var refreshTimer: Timer?
    private var cancellables = Set<AnyCancellable>()

    /// Opening the panel refreshes when the figures are older than this.
    private static let staleOnOpen: TimeInterval = 60

    init(store: CreditsStore, session: UsageSession) {
        self.store = store
        self.session = session
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()

        if let btn = statusItem.button {
            btn.image = AppAssets.menuBarIcon()
                ?? NSImage(systemSymbolName: "bolt.fill", accessibilityDescription: "Higgsfield Credits")
            btn.image?.accessibilityDescription = "Higgsfield Credits"
            btn.imagePosition = .imageLeft
            btn.title = store.menuBarTitle
            btn.action = #selector(togglePanel)
            btn.target = self
        }
        panel.onEscape = { [weak store] in
            guard let store, store.isAccountMenuOpen else { return false }
            withAnimation(HF.spring) { store.isAccountMenuOpen = false }
            return true
        }
        panel.onClose = { [weak store] in store?.isAccountMenuOpen = false }

        observeStore()
        startTimer()
        session.refreshAll()
    }

    private func observeStore() {
        store.objectWillChange
            .debounce(for: .milliseconds(200), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.updateStatusItem() }
            .store(in: &cancellables)
    }

    private func updateStatusItem() {
        guard let btn = statusItem.button else { return }
        btn.title = store.menuBarTitle
        // macOS 26 drops a status item from the menu bar outright as soon as
        // it carries colour (tint or attributed text) — so the low-credit
        // warning has to be a monochrome badge instead.
        btn.image = AppAssets.menuBarIcon(badged: store.isLow) ?? btn.image
    }

    func startTimer() {
        refreshTimer?.invalidate()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: store.config.refreshInterval, repeats: true) { [weak self] _ in
            self?.session.refreshAll()
        }
    }

    // MARK: Panel

    @objc func togglePanel() {
        if panel.isVisible {
            panel.close()
            return
        }
        guard !panel.closedJustNow else { return }
        showPanel(anchor: statusAnchor(trustMouse: true))
    }

    /// Opened from Finder or Spotlight while running — also the way back in
    /// should the menu bar ever hide the item again.
    func showPanelFromReopen() {
        guard !panel.isVisible else { return }
        showPanel(anchor: statusAnchor(trustMouse: false))
    }

    private func showPanel(anchor: NSRect?) {
        store.isAccountMenuOpen = false
        NSApp.activate()
        panel.show(PanelView(store: store, actions: actions), below: anchor)
        let age = store.lastUpdated.map { Date().timeIntervalSince($0) } ?? .infinity
        if age > Self.staleOnOpen && !store.isLoading && !store.isSigningIn {
            session.refreshAll()
        }
    }

    /// The status button's frame on screen. On macOS 26 status items are
    /// drawn by Control Center and the button's own window geometry is not
    /// always real, so only a rect that touches the top of a screen is
    /// trusted. Failing that, a click on the item is where the item is.
    private func statusAnchor(trustMouse: Bool) -> NSRect? {
        if let btn = statusItem.button, let window = btn.window {
            let rect = window.convertToScreen(btn.convert(btn.bounds, to: nil))
            let plausible = rect.width > 0 && NSScreen.screens.contains { screen in
                screen.frame.contains(NSPoint(x: rect.midX, y: rect.midY))
                    && screen.frame.maxY - rect.maxY < 60
            }
            if plausible { return rect }
        }
        guard trustMouse else { return nil }
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) else { return nil }
        let barHeight = screen.frame.maxY - screen.visibleFrame.maxY
        return NSRect(x: mouse.x - 1, y: screen.visibleFrame.maxY, width: 2, height: barHeight)
    }

    private var actions: PanelActions {
        PanelActions(
            refresh: { [weak self] in self?.session.refreshAll() },
            openSettings: { [weak self] in self?.showSettings() },
            quit: { NSApp.terminate(nil) },
            signIn: { [weak self] in self?.session.signIn() },
            cancelSignIn: { [weak self] in self?.session.cancelSignIn() },
            installCLI: { [weak self] in self?.session.installCLI() },
            chooseWorkspace: { [weak self] in self?.session.chooseWorkspace() },
            pickWorkspace: { [weak self] ws in self?.session.pickWorkspace(ws) },
            switchAccount: { [weak self] id in self?.session.switchAccount(to: id) },
            addAccount: { [weak self] in self?.session.addAccount() },
            signOut: { [weak self] id in self?.session.signOut(id) }
        )
    }

    // MARK: Settings

    func showSettings() {
        panel.close()
        if settingsController == nil {
            settingsController = SettingsWindowController(store: store) { [weak self] config in
                guard let self else { return }
                self.store.config = config
                self.startTimer()
                self.updateStatusItem()
                self.store.publishSnapshot()
            }
        }
        settingsController?.show()
    }
}
