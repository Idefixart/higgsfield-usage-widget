import SwiftUI

/// Today, the past seven days and how long the balance lasts at that pace.
struct StatTiles: View {
    @ObservedObject var store: CreditsStore

    var body: some View {
        HStack(spacing: 6) {
            StatTile(label: store.t("tile.today"),
                     value: CreditFormat.spend(store.todaySpent, locale: store.locale))
            StatTile(label: store.t("tile.week"),
                     value: CreditFormat.spend(store.weekSpent, locale: store.locale))
            StatTile(label: store.t("tile.runway"), value: store.runwayText, tint: runwayTint)
        }
    }

    private var runwayTint: Color {
        guard let days = store.runwayDays else { return HF.textPrimary }
        if days < 3 { return HF.danger }
        if days < 7 { return HF.warning }
        return HF.textPrimary
    }
}

struct StatTile: View {
    let label: String
    let value: String
    var tint: Color = HF.textPrimary

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(HFFont.ui(11))
                .foregroundStyle(HF.textSecondary)
                .lineLimit(1)
            Text(value)
                .font(HFFont.mono(13))
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .contentTransition(.numericText())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .hfCard(radius: HF.tileRadius)
    }
}
