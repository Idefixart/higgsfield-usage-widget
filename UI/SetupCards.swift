import SwiftUI
import AppKit

// MARK: - Building blocks

/// Card for a step the user has to take before figures can show.
struct SetupCard<Content: View>: View {
    let icon: String
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(HF.lime)
                    .frame(width: 26, height: 26)
                    .background(HF.lime.opacity(0.12), in: Circle())
                Text(title)
                    .font(HFFont.ui(13, .semibold))
                    .foregroundStyle(HF.textPrimary)
            }
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .hfCard()
    }
}

struct CardBody: View {
    let text: String

    var body: some View {
        Text(text)
            .font(HFFont.ui(12))
            .foregroundStyle(HF.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// One-line message: an error to act on, or a short confirmation.
struct MessageBanner: View {
    let text: String
    var isError = true

    private var accent: Color { isError ? HF.warning : HF.lime }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.system(size: 11))
                .foregroundStyle(accent)
            Text(text)
                .font(HFFont.ui(12))
                .foregroundStyle(HF.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(accent.opacity(0.08), in: RoundedRectangle(cornerRadius: HF.tileRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: HF.tileRadius, style: .continuous)
            .strokeBorder(accent.opacity(0.25), lineWidth: 1))
    }
}

// MARK: - Sign-in

struct AuthCard: View {
    @ObservedObject var store: CreditsStore
    let onSignIn: () -> Void
    let onCancel: () -> Void

    var body: some View {
        SetupCard(icon: "person.badge.key.fill",
                  title: store.t(store.isSigningIn ? "auth.waiting_title" : "auth.title")) {
            CardBody(text: store.t(store.isSigningIn ? "auth.waiting" : "auth.body"))
            if store.isSigningIn {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Button(store.t("auth.cancel"), action: onCancel)
                        .buttonStyle(HFLinkButtonStyle())
                }
            } else {
                Button(action: onSignIn) {
                    Label(store.t("auth.button"), systemImage: "arrow.up.forward.app.fill")
                }
                .buttonStyle(HFPrimaryButtonStyle())
            }
        }
    }
}

// MARK: - CLI install

/// A shell command the user has to run themselves, with one-click copying.
struct CommandRow: View {
    @ObservedObject var store: CreditsStore
    let command: String
    @State private var copied = false

    var body: some View {
        // Wraps instead of truncating: a half-shown command is useless to
        // anyone who would rather retype it than trust the button.
        VStack(alignment: .leading, spacing: 6) {
            Text(command)
                .font(HFFont.mono(11, .regular))
                .foregroundStyle(HF.textPrimary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: copy) {
                Label(store.t(copied ? "cli.copied" : "cli.copy"), systemImage: copied ? "checkmark" : "doc.on.doc")
            }
            .buttonStyle(HFLinkButtonStyle(color: HF.lime))
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(HF.surfaceRaised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(command, forType: .string)
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copied = false }
    }
}

/// Turns "higgsfield CLI not found" into a single button. A successful
/// install refreshes, which clears `needsCLI` and takes the card with it.
struct CLIInstallCard: View {
    @ObservedObject var store: CreditsStore
    let onInstall: () -> Void

    var body: some View {
        SetupCard(icon: isNodeMissing ? "shippingbox.fill" : "arrow.down.circle.fill",
                  title: store.t(isNodeMissing ? "cli.node_title" : "cli.title")) {
            CardBody(text: bodyText)
            switch store.cliIssue {
            case .nodeMissing:
                Button(action: openNodeSite) {
                    Label(store.t("cli.node_button"), systemImage: "arrow.up.forward.app.fill")
                }
                .buttonStyle(HFPrimaryButtonStyle())
                CardBody(text: store.t("cli.node_brew"))
                CommandRow(store: store, command: CLIInstall.brewNodeCommand)
            case .needsPrivileges:
                CommandRow(store: store, command: CLIInstall.sudoCommand)
                retryButton
            case .offline, .other:
                retryButton
            case nil:
                if store.isInstallingCLI {
                    ProgressView().controlSize(.small)
                } else {
                    Button(action: onInstall) {
                        Label(store.t("cli.button"), systemImage: "arrow.down.circle.fill")
                    }
                    .buttonStyle(HFPrimaryButtonStyle())
                }
            }
        }
    }

    private var isNodeMissing: Bool { store.cliIssue == .nodeMissing }

    private var bodyText: String {
        if store.isInstallingCLI { return store.t("cli.installing") }
        switch store.cliIssue {
        case .nodeMissing: return store.t("cli.node_body")
        case .needsPrivileges: return store.t("cli.privileges")
        case .offline: return store.t("cli.offline")
        case .other(let msg): return store.t("cli.failed", msg)
        case nil: return store.t("cli.body")
        }
    }

    private var retryButton: some View {
        Button(action: onInstall) {
            Label(store.t("cli.retry"), systemImage: "arrow.clockwise")
        }
        .buttonStyle(HFPrimaryButtonStyle())
        .disabled(store.isInstallingCLI)
    }

    private func openNodeSite() {
        guard let url = URL(string: CLIInstall.nodeDownloadURL) else { return }
        NSWorkspace.shared.open(url)
    }
}

// MARK: - Workspace

/// The CLI refuses to report credits until a billing workspace is picked. One
/// button covers the common single-workspace case; only accounts with
/// several ever see a list.
struct WorkspaceCard: View {
    @ObservedObject var store: CreditsStore
    let onChoose: () -> Void
    let onPick: (Workspace) -> Void

    var body: some View {
        SetupCard(icon: "building.2.fill", title: store.t("ws.title")) {
            CardBody(text: bodyText)
            if store.isWorkspaceBusy {
                ProgressView().controlSize(.small)
            } else if store.workspaces.count > 1 {
                VStack(spacing: 2) {
                    ForEach(store.workspaces) { ws in
                        Button { onPick(ws) } label: { workspaceRow(ws) }
                            .buttonStyle(HFRowButtonStyle())
                    }
                }
            } else {
                Button(action: onChoose) {
                    Label(store.t(store.workspaceError == nil ? "ws.button" : "ws.retry"),
                          systemImage: store.workspaceError == nil ? "building.2" : "arrow.clockwise")
                }
                .buttonStyle(HFPrimaryButtonStyle())
            }
        }
    }

    private var bodyText: String {
        if store.isWorkspaceBusy { return store.t("ws.loading") }
        if let err = store.workspaceError { return store.t("ws.failed", err) }
        if store.workspaces.count > 1 { return store.t("ws.pick") }
        return store.t("ws.body")
    }

    private func workspaceRow(_ ws: Workspace) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(ws.displayName)
                    .font(HFFont.ui(12, .medium))
                    .foregroundStyle(HF.textPrimary)
                Text(store.t("ws.credits", CreditFormat.credits(ws.credits, locale: store.locale)))
                    .font(HFFont.ui(11))
                    .foregroundStyle(HF.textSecondary)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(HF.textSecondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
    }
}
