import SwiftUI

/// Everything the panel can ask of the app — plain closures, so the views
/// never reach into the session or the CLI.
struct PanelActions {
    let refresh: () -> Void
    let openSettings: () -> Void
    let quit: () -> Void
    let signIn: () -> Void
    let cancelSignIn: () -> Void
    let installCLI: () -> Void
    let chooseWorkspace: () -> Void
    let pickWorkspace: (Workspace) -> Void
    let switchAccount: (String) -> Void
    let addAccount: () -> Void
    let signOut: (String) -> Void
}

struct PanelView: View {
    @ObservedObject var store: CreditsStore
    let actions: PanelActions

    /// The menu overlays the content instead of pushing it down, so opening
    /// it never resizes the window mid-animation. This keeps the content
    /// tall enough to hold it.
    private var menuHeight: CGFloat { CGFloat(store.registry.accounts.count) * 40 + 140 }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            ZStack(alignment: .top) {
                content
                    .opacity(store.isAccountMenuOpen ? 0.35 : 1)
                    .allowsHitTesting(!store.isAccountMenuOpen)
                if store.isAccountMenuOpen {
                    Color.black.opacity(0.001)
                        .onTapGesture { setMenu(open: false) }
                    AccountMenu(store: store,
                                onSwitch: { id in withAnimation(HF.spring) { actions.switchAccount(id) } },
                                onAdd: { withAnimation(HF.spring) { actions.addAccount() } },
                                onSignOut: { id in withAnimation(HF.spring) { actions.signOut(id) } })
                        .transition(.asymmetric(
                            insertion: .opacity.combined(with: .scale(scale: 0.96, anchor: .top)),
                            removal: .opacity))
                        .zIndex(1)
                }
            }
            .frame(minHeight: store.isAccountMenuOpen ? menuHeight : nil, alignment: .top)
            footer
        }
        .padding(12)
        .frame(width: HF.panelWidth)
        .background(HF.page)
        .clipShape(RoundedRectangle(cornerRadius: HF.panelRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: HF.panelRadius, style: .continuous)
            .strokeBorder(HF.hairline, lineWidth: 1))
        .environment(\.colorScheme, .dark)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func setMenu(open: Bool) {
        withAnimation(HF.spring) { store.isAccountMenuOpen = open }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 8) {
            if store.registry.accounts.isEmpty {
                HStack(spacing: 8) {
                    BrandMark(height: 15)
                    Text("Higgsfield")
                        .font(HFFont.ui(14, .semibold))
                        .foregroundStyle(HF.textPrimary)
                    Spacer()
                }
            } else {
                AccountChip(label: store.activeLabel,
                            initial: store.activeInitial,
                            isOpen: store.isAccountMenuOpen) {
                    setMenu(open: !store.isAccountMenuOpen)
                }
            }
            HFIconButton(systemName: "arrow.clockwise", help: store.t("action.refresh"),
                         isSpinning: store.isLoading, action: actions.refresh)
            HFIconButton(systemName: "gearshape", help: store.t("action.settings"),
                         action: actions.openSettings)
        }
    }

    // MARK: Content

    private var showsFigures: Bool {
        store.credits != nil && !store.needsAuth && !store.needsCLI && !store.needsWorkspace
    }

    private var showsLoading: Bool {
        store.credits == nil && store.errorMessage == nil
            && !store.needsAuth && !store.needsCLI && !store.needsWorkspace
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let notice = store.notice {
                MessageBanner(text: notice, isError: false)
            }
            if store.needsCLI {
                CLIInstallCard(store: store, onInstall: actions.installCLI)
            }
            if store.needsWorkspace {
                WorkspaceCard(store: store, onChoose: actions.chooseWorkspace, onPick: actions.pickWorkspace)
            }
            if store.needsAuth {
                AuthCard(store: store, onSignIn: actions.signIn, onCancel: actions.cancelSignIn)
            }
            if let error = store.errorMessage {
                MessageBanner(text: error)
            }
            if showsFigures, let credits = store.credits {
                CreditRing(credits: credits,
                           fraction: store.ringFraction,
                           isLow: store.isLow,
                           caption: store.ringCaption,
                           locale: store.locale)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                StatTiles(store: store)
                ModelSpend(store: store)
            } else if showsLoading {
                VStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(store.t("label.loading"))
                        .font(HFFont.ui(12))
                        .foregroundStyle(HF.textSecondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 40)
            }
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack {
            if let updated = store.lastUpdated {
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    Text(store.t(store.isStale ? "label.stale" : "label.updated",
                                 store.relativeTime(updated, now: context.date)))
                }
            }
            Spacer()
            Button(store.t("action.quit"), action: actions.quit)
                .buttonStyle(HFLinkButtonStyle())
        }
        .font(HFFont.ui(11))
        .foregroundStyle(HF.textSecondary)
        .padding(.horizontal, 2)
    }
}
