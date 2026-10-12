import AppKit
import SwiftUI

final class SettingsWindowController {
    private var window: NSWindow?
    private let store: CreditsStore
    private let onSave: (AppConfig) -> Void

    init(store: CreditsStore, onSave: @escaping (AppConfig) -> Void) {
        self.store = store
        self.onSave = onSave
    }

    func show() {
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate()
            return
        }
        let view = SettingsView(config: store.config, store: store) { [weak self] config in
            self?.onSave(config)
            self?.window?.close()
            self?.window = nil
        }
        let hosting = NSHostingController(rootView: view)
        let w = NSWindow(contentViewController: hosting)
        w.title = store.t("settings.window_title")
        w.styleMask = [.titled, .closable, .fullSizeContentView]
        w.titlebarAppearsTransparent = true
        w.appearance = NSAppearance(named: .darkAqua)
        w.backgroundColor = NSColor(HF.page)
        w.isReleasedWhenClosed = false
        // Size to the content before centring; otherwise the window centres
        // at its placeholder size and then grows from the top of the screen.
        w.setContentSize(hosting.view.fittingSize)
        w.center()
        w.makeKeyAndOrderFront(nil)
        NSApp.activate()
        window = w
    }
}

struct SettingsView: View {
    @ObservedObject var store: CreditsStore
    @State private var refreshMinutes: Double
    @State private var warnBelow: Double
    @State private var autoStart: Bool
    @State private var autoStartError: String?
    @State private var language: Lang
    let onSave: (AppConfig) -> Void

    init(config: AppConfig, store: CreditsStore, onSave: @escaping (AppConfig) -> Void) {
        self.store = store
        _refreshMinutes = State(initialValue: config.refreshInterval / 60.0)
        _warnBelow = State(initialValue: config.warnBelowCredits)
        _autoStart = State(initialValue: LoginItem.isEnabled)
        _language = State(initialValue: Lang(rawValue: config.language) ?? .en)
        self.onSave = onSave
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                BrandMark(height: 18)
                Text(store.t("settings.title"))
                    .font(HFFont.ui(18, .semibold))
                    .foregroundStyle(HF.textPrimary)
            }
            .padding(.top, 26)
            .padding(.bottom, 4)

            section {
                HStack {
                    title(store.t("settings.language"))
                    Spacer()
                    PillSwitch(options: Lang.allCases.map { PillOption(value: $0, label: $0.displayName) },
                               selection: $language)
                }
            }

            section {
                HStack {
                    title(store.t("settings.interval"))
                    Spacer()
                    value("\(Int(refreshMinutes)) \(store.t("settings.min"))")
                }
                Slider(value: $refreshMinutes, in: 1...15, step: 1)
                    .tint(HF.lime)
            }

            section {
                HStack {
                    title(store.t("settings.warn"))
                    Spacer()
                    value(CreditFormat.credits(warnBelow, locale: store.locale), color: HF.danger)
                }
                Slider(value: $warnBelow, in: 0...2000, step: 50)
                    .tint(HF.lime)
                hint(store.t("settings.warn_hint"))
            }

            section {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        title(store.t("settings.autostart"))
                        hint(store.t("settings.autostart_hint"))
                    }
                    Spacer(minLength: 0)
                    Toggle(store.t("settings.autostart"), isOn: $autoStart)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .tint(HF.lime)
                }
                .onChange(of: autoStart) { _, newValue in
                    do {
                        try LoginItem.set(newValue)
                        autoStartError = nil
                    } catch {
                        autoStart = LoginItem.isEnabled
                        autoStartError = error.localizedDescription
                    }
                }
                if let err = autoStartError {
                    Text(err)
                        .font(HFFont.ui(11))
                        .foregroundStyle(HF.danger)
                }
            }

            HStack {
                hint(store.t("settings.data_source"))
                Spacer()
                Button(store.t("settings.save"), action: save)
                    .buttonStyle(HFPrimaryButtonStyle())
                    .frame(width: 130)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 6)
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 22)
        .frame(width: 440)
        .background(HF.page)
        .environment(\.colorScheme, .dark)
        .onChange(of: language) { _, newLang in
            store.language = newLang
        }
    }

    private func save() {
        var config = store.config
        config.refreshInterval = refreshMinutes * 60
        config.warnBelowCredits = warnBelow
        config.language = language.rawValue
        config.save()
        onSave(config)
    }

    private func section<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8, content: content)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .hfCard()
    }

    private func title(_ text: String) -> some View {
        Text(text)
            .font(HFFont.ui(13, .medium))
            .foregroundStyle(HF.textPrimary)
    }

    private func value(_ text: String, color: Color = HF.textPrimary) -> some View {
        Text(text)
            .font(HFFont.mono(13))
            .foregroundStyle(color)
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(HFFont.ui(11))
            .foregroundStyle(HF.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
