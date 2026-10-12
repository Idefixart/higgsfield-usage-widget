import AppKit
import ServiceManagement

// MARK: - Login Item

enum LoginItem {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }
    static func set(_ enabled: Bool) throws {
        let svc = SMAppService.mainApp
        if enabled {
            if svc.status != .enabled { try svc.register() }
        } else {
            if svc.status == .enabled { try svc.unregister() }
        }
    }
}

// MARK: - Assets

enum AppAssets {
    /// The Higgsfield glyph as a vector PDF, so it stays crisp at any menu bar
    /// or Retina scale. Loaded once; nil if the resource is missing from the
    /// bundle, in which case callers fall back to an SF Symbol.
    static let logo: NSImage? = {
        guard let url = Bundle.main.url(forResource: "MenuBarIcon", withExtension: "pdf") else { return nil }
        return NSImage(contentsOf: url)
    }()

    /// Menu bar glyphs sit around 15pt in a 22pt bar. Template mode lets macOS
    /// invert it for light/dark menu bars instead of us guessing.
    static func menuBarIcon(height: CGFloat = 15, badged: Bool = false) -> NSImage? {
        guard let img = logo?.copy() as? NSImage else { return nil }
        let aspect = img.size.height > 0 ? img.size.width / img.size.height : 1
        img.size = NSSize(width: height * aspect, height: height)
        img.isTemplate = true
        return badged ? withBadge(img) : img
    }

    /// The glyph with a solid dot at its top-right corner, still a template:
    /// the menu bar on macOS 26 hides any status item that carries colour.
    private static func withBadge(_ glyph: NSImage) -> NSImage {
        let dot: CGFloat = 6
        let size = NSSize(width: glyph.size.width + dot / 2, height: glyph.size.height)
        let badged = NSImage(size: size, flipped: false) { _ in
            glyph.draw(in: NSRect(origin: .zero, size: glyph.size))
            let ring = NSRect(x: size.width - dot - 1, y: size.height - dot - 1, width: dot + 2, height: dot + 2)
            // Punch a gap around the dot so it reads as a badge, not a blob.
            NSGraphicsContext.current?.compositingOperation = .clear
            NSBezierPath(ovalIn: ring).fill()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            NSColor.black.setFill()
            NSBezierPath(ovalIn: ring.insetBy(dx: 1, dy: 1)).fill()
            return true
        }
        badged.isTemplate = true
        return badged
    }
}

// MARK: - Localization

enum Lang: String, CaseIterable, Identifiable {
    case en, de
    var id: String { rawValue }
    var displayName: String {
        switch self { case .en: return "English"; case .de: return "Deutsch" }
    }
    var localeIdentifier: String {
        switch self { case .en: return "en_US"; case .de: return "de_DE" }
    }
}

enum L10n {
    static let strings: [String: [Lang: String]] = [
        "app.name":                [.en: "Higgsfield Usage", .de: "Higgsfield Usage"],
        "label.credits":           [.en: "Credits", .de: "Credits"],
        "label.updated":           [.en: "Updated %@", .de: "Aktualisiert %@"],
        "label.stale":             [.en: "As of %@", .de: "Stand %@"],
        "label.loading":           [.en: "Loading credits…", .de: "Lade Credits…"],
        "label.no_data":           [.en: "No spend in this window", .de: "Kein Verbrauch in diesem Zeitraum"],
        "label.coverage":          [.en: "History starts %@ — shorter than this window", .de: "Verlauf beginnt %@ — kürzer als dieser Zeitraum"],
        "label.coverage_all":      [.en: "History since %@", .de: "Verlauf seit %@"],
        "label.stale_breakdown":   [.en: "Couldn't refresh model spend — showing the last known figures.", .de: "Model-Verbrauch nicht aktualisiert — zeigt den letzten Stand."],
        "section.models":          [.en: "Spend by model", .de: "Verbrauch nach Modell"],
        "tile.today":              [.en: "Today", .de: "Heute"],
        "tile.week":               [.en: "7 days", .de: "7 Tage"],
        "tile.runway":             [.en: "Runway", .de: "Reicht"],
        "runway.under_day":        [.en: "<1 day", .de: "<1 Tag"],
        "runway.day":              [.en: "~%d day", .de: "~%d Tag"],
        "runway.days":             [.en: "~%d days", .de: "~%d Tage"],
        "runway.over":             [.en: "%d+ days", .de: "%d+ Tage"],
        "window.7d":               [.en: "7D", .de: "7T"],
        "window.30d":              [.en: "30D", .de: "30T"],
        "window.all":              [.en: "All", .de: "Alle"],
        "action.refresh":          [.en: "Refresh", .de: "Aktualisieren"],
        "action.settings":         [.en: "Settings", .de: "Einstellungen"],
        "action.quit":             [.en: "Quit", .de: "Beenden"],
        "account.add":             [.en: "Add account", .de: "Account hinzufügen"],
        "account.hint":            [.en: "Uses whoever is signed in to higgsfield.ai in your browser — switch accounts there first.", .de: "Nimmt den Account, der im Browser bei higgsfield.ai eingeloggt ist — dort vorher wechseln."],
        "account.signout":         [.en: "Sign out %@", .de: "%@ abmelden"],
        "account.signout_confirm": [.en: "Click again to sign out", .de: "Nochmal klicken zum Abmelden"],
        "account.fallback":        [.en: "Account %d", .de: "Account %d"],
        "account.duplicate":       [.en: "%@ is already connected.", .de: "%@ ist bereits verbunden."],
        "settings.title":          [.en: "Settings", .de: "Einstellungen"],
        "settings.window_title":   [.en: "Higgsfield Usage – Settings", .de: "Higgsfield Usage – Einstellungen"],
        "settings.interval":       [.en: "Refresh interval", .de: "Aktualisierungs-Intervall"],
        "settings.min":            [.en: "min", .de: "Min"],
        "settings.warn":           [.en: "Warn below", .de: "Warnung unter"],
        "settings.warn_hint":      [.en: "Below this the ring turns red and the menu bar glyph gets a dot.", .de: "Darunter wird der Ring rot und das Menüleisten-Symbol bekommt einen Punkt."],
        "settings.autostart":      [.en: "Launch at login", .de: "Beim Login automatisch starten"],
        "settings.autostart_hint": [.en: "Higgsfield Usage opens at every system start", .de: "Higgsfield Usage öffnet sich bei jedem Systemstart"],
        "settings.language":       [.en: "Language", .de: "Sprache"],
        "settings.save":           [.en: "Save", .de: "Speichern"],
        "settings.data_source":    [.en: "Data via higgsfield CLI", .de: "Daten via higgsfield CLI"],
        "error.cli_missing":       [.en: "higgsfield CLI not found", .de: "higgsfield CLI nicht gefunden"],
        "error.auth":              [.en: "Not signed in", .de: "Nicht angemeldet"],
        "error.invalid_json":      [.en: "Invalid JSON from CLI", .de: "Ungültiges JSON vom CLI"],
        "error.login_failed":      [.en: "Sign-in did not complete", .de: "Anmeldung nicht abgeschlossen"],
        "auth.title":              [.en: "Not signed in", .de: "Nicht angemeldet"],
        "auth.body":               [.en: "Higgsfield Usage needs access to your Higgsfield account.", .de: "Higgsfield Usage braucht Zugriff auf dein Higgsfield-Konto."],
        "auth.button":             [.en: "Sign in to Higgsfield", .de: "Bei Higgsfield anmelden"],
        "auth.waiting_title":      [.en: "Finish in your browser", .de: "Im Browser abschließen"],
        "auth.waiting":            [.en: "Waiting for browser — finish sign-in there, then this updates on its own.", .de: "Warte auf den Browser — schließe die Anmeldung dort ab, danach aktualisiert sich das hier von selbst."],
        "auth.cancel":             [.en: "Cancel", .de: "Abbrechen"],
        "cli.title":               [.en: "One step left", .de: "Nur noch ein Schritt"],
        "cli.body":                [.en: "Higgsfield Usage reads your credits through the higgsfield CLI. Install it once and this card disappears.", .de: "Higgsfield Usage liest deine Credits über die higgsfield CLI. Einmal installieren, dann verschwindet diese Karte."],
        "cli.button":              [.en: "Install higgsfield CLI", .de: "higgsfield CLI installieren"],
        "cli.installing":          [.en: "Installing @higgsfield/cli — this takes up to a minute.", .de: "Installiere @higgsfield/cli — das dauert bis zu einer Minute."],
        "cli.retry":               [.en: "Try again", .de: "Erneut versuchen"],
        "cli.copy":                [.en: "Copy command", .de: "Befehl kopieren"],
        "cli.copied":              [.en: "Copied", .de: "Kopiert"],
        "cli.node_title":          [.en: "Node.js required", .de: "Node.js erforderlich"],
        "cli.node_body":           [.en: "The CLI ships as an npm package, so Node.js has to be installed first. Install it, then come back here.", .de: "Die CLI ist ein npm-Paket, deshalb muss zuerst Node.js installiert werden. Installieren, dann hierher zurückkommen."],
        "cli.node_button":         [.en: "Open nodejs.org", .de: "nodejs.org öffnen"],
        "cli.node_brew":           [.en: "With Homebrew instead:", .de: "Alternativ mit Homebrew:"],
        "cli.privileges":          [.en: "npm may not write to its global folder. Run this in Terminal, then try again:", .de: "npm darf nicht in seinen globalen Ordner schreiben. Führe das im Terminal aus, dann erneut versuchen:"],
        "cli.offline":             [.en: "No connection to the npm registry. Check your internet, then try again.", .de: "Keine Verbindung zur npm-Registry. Prüfe dein Internet und versuche es erneut."],
        "cli.failed":              [.en: "Install failed: %@", .de: "Installation fehlgeschlagen: %@"],
        "ws.title":                [.en: "No workspace selected", .de: "Kein Workspace ausgewählt"],
        "ws.body":                 [.en: "Credits are billed per workspace. Pick the one this widget should track.", .de: "Credits werden pro Workspace abgerechnet. Wähle den, den dieses Widget anzeigen soll."],
        "ws.button":               [.en: "Choose workspace", .de: "Workspace auswählen"],
        "ws.loading":              [.en: "Loading workspaces…", .de: "Lade Workspaces…"],
        "ws.pick":                 [.en: "Pick the workspace to track:", .de: "Wähle den Workspace zum Anzeigen:"],
        "ws.personal":             [.en: "Personal account", .de: "Persönliches Konto"],
        "ws.credits":              [.en: "%@ credits", .de: "%@ Credits"],
        "ws.failed":               [.en: "Could not load workspaces: %@", .de: "Workspaces konnten nicht geladen werden: %@"],
        "ws.retry":                [.en: "Try again", .de: "Erneut versuchen"],
    ]
}

// MARK: - Configuration

struct AppConfig: Codable {
    var refreshInterval: TimeInterval
    var warnBelowCredits: Double
    var language: String    // "en" | "de"
    var statsWindow: String // StatsWindow rawValue

    static let `default` = AppConfig(
        refreshInterval: 120,
        warnBelowCredits: 500,
        language: "en",
        statsWindow: "days7"
    )

    static var configDir: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return "\(home)/.higgsfield-usage-widget"
    }
    static var configPath: String { "\(configDir)/config.json" }

    static func load() -> AppConfig {
        if let data = FileManager.default.contents(atPath: configPath),
           let decoded = try? JSONDecoder().decode(AppConfig.self, from: data) {
            return decoded
        }
        return .default
    }

    func save() {
        try? FileManager.default.createDirectory(atPath: AppConfig.configDir, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = .prettyPrinted
        if let data = try? enc.encode(self) {
            FileManager.default.createFile(atPath: AppConfig.configPath, contents: data)
        }
    }
}

// MARK: - Edit menu

/// An accessory app has no menu bar, so ⌘C in the panel's command rows has
/// nothing to route through. A hidden main menu provides the key equivalents.
func installEditMenu(quitTitle: String) {
    let mainMenu = NSMenu()
    let appItem = NSMenuItem()
    let appMenu = NSMenu()
    appMenu.addItem(withTitle: quitTitle, action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    appItem.submenu = appMenu
    mainMenu.addItem(appItem)
    let editItem = NSMenuItem()
    let editMenu = NSMenu(title: "Edit")
    editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
    editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
    editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
    editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
    editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
    editItem.submenu = editMenu
    mainMenu.addItem(editItem)
    NSApp.mainMenu = mainMenu
}
