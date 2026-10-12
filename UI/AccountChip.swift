import SwiftUI

/// The active account in the header. Clicking it opens the account menu —
/// the only place accounts are switched, added or signed out.
struct AccountChip: View {
    let label: String
    let initial: String
    let isOpen: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Avatar(initial: initial)
                Text(label)
                    .font(HFFont.ui(12, .medium))
                    .foregroundStyle(HF.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(HF.textSecondary)
                    .rotationEffect(.degrees(isOpen ? 180 : 0))
            }
            .padding(.leading, 3)
            .padding(.trailing, 10)
            .padding(.vertical, 3)
            .background(isHovered || isOpen ? HF.surfaceHover : HF.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(isOpen ? HF.hairlineStrong : HF.hairline, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(HF.spring, value: isOpen)
    }
}

struct AccountMenu: View {
    @ObservedObject var store: CreditsStore
    let onSwitch: (String) -> Void
    let onAdd: () -> Void
    let onSignOut: (String) -> Void

    /// Signing out deletes the account's history, so it takes a second click.
    @State private var confirmingSignOut = false
    private static let confirmWindow: TimeInterval = 3

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(store.registry.accounts) { account in
                Button { onSwitch(account.id) } label: { row(account) }
                    .buttonStyle(HFRowButtonStyle(isSelected: account.id == store.registry.activeID))
            }

            Rectangle()
                .fill(HF.divider)
                .frame(height: 1)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)

            Button(action: onAdd) {
                actionRow(icon: "plus", text: store.t("account.add"), color: HF.lime, weight: .medium)
            }
            .buttonStyle(HFRowButtonStyle())

            Text(store.t("account.hint"))
                .font(HFFont.ui(11))
                .foregroundStyle(HF.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 36)
                .padding(.trailing, 8)
                .padding(.bottom, 4)

            if let active = store.registry.active {
                Button { signOut(active.id) } label: {
                    actionRow(icon: "rectangle.portrait.and.arrow.right",
                              text: confirmingSignOut
                                ? store.t("account.signout_confirm")
                                : store.t("account.signout", store.label(for: active)),
                              color: confirmingSignOut ? HF.danger : HF.textSecondary,
                              weight: .regular)
                }
                .buttonStyle(HFRowButtonStyle())
            }
        }
        .padding(4)
        .background(HF.surfaceRaised, in: RoundedRectangle(cornerRadius: HF.cardRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: HF.cardRadius, style: .continuous)
            .strokeBorder(HF.hairline, lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 16, y: 8)
    }

    private func signOut(_ id: String) {
        if confirmingSignOut {
            onSignOut(id)
            return
        }
        withAnimation(HF.spring) { confirmingSignOut = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.confirmWindow) {
            withAnimation(HF.spring) { confirmingSignOut = false }
        }
    }

    private func row(_ account: Account) -> some View {
        let isActive = account.id == store.registry.activeID
        let isLow = (account.lastCredits ?? .infinity) < store.config.warnBelowCredits
        return HStack(spacing: 8) {
            Avatar(initial: store.initial(for: account), isActive: isActive, size: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(store.label(for: account))
                    .font(HFFont.ui(12, .medium))
                    .foregroundStyle(HF.textPrimary)
                    .lineLimit(1)
                if let plan = account.plan, !plan.isEmpty {
                    Text(plan.capitalized)
                        .font(HFFont.ui(11))
                        .foregroundStyle(HF.textSecondary)
                }
            }
            Spacer(minLength: 6)
            if let error = account.lastError {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(HF.warning)
                    .help(error)
            }
            Text(account.lastCredits.map { CreditFormat.credits($0, locale: store.locale) } ?? "—")
                .font(HFFont.mono(12))
                .foregroundStyle(isLow ? HF.danger : HF.textPrimary)
            Image(systemName: "checkmark")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(HF.lime)
                .opacity(isActive ? 1 : 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
    }

    private func actionRow(icon: String, text: String, color: Color, weight: Font.Weight) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .bold))
                .frame(width: 20)
            Text(text)
                .font(HFFont.ui(12, weight))
            Spacer()
        }
        .foregroundStyle(color)
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
    }
}
