import SwiftUI

/// Net spend per model over the chosen window.
struct ModelSpend: View {
    @ObservedObject var store: CreditsStore

    private static let visibleModels = 5

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 5) {
                Text(store.t("section.models"))
                    .font(HFFont.ui(11, .medium))
                    .foregroundStyle(HF.textSecondary)
                if store.breakdownStale {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(HF.warning)
                        .help(store.t("label.stale_breakdown"))
                }
                Spacer(minLength: 6)
                PillSwitch(options: StatsWindow.allCases.map { PillOption(value: $0, label: store.windowLabel($0)) },
                           selection: $store.window)
            }

            if let note = store.coverageNote {
                Text(note)
                    .font(HFFont.ui(11))
                    .foregroundStyle(HF.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            let stats = Array(store.breakdown.prefix(Self.visibleModels))
            if stats.isEmpty {
                Text(store.t("label.no_data"))
                    .font(HFFont.ui(12))
                    .foregroundStyle(HF.textSecondary)
                    .padding(.vertical, 4)
            } else {
                let top = stats.first?.creditsSpent ?? 1
                VStack(spacing: 9) {
                    ForEach(Array(stats.enumerated()), id: \.element.id) { rank, stat in
                        ModelBar(stat: stat,
                                 share: top > 0 ? stat.creditsSpent / top : 0,
                                 rank: rank,
                                 locale: store.locale)
                    }
                }
            }
        }
        .padding(.horizontal, 2)
    }
}

struct ModelBar: View {
    let stat: ModelStat
    let share: Double
    let rank: Int
    let locale: Locale
    @State private var grown = false

    /// Lower ranks fade so the eye lands on the biggest spender first.
    private var fill: Color { HF.lime.opacity(max(0.4, 1 - Double(rank) * 0.18)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(stat.name)
                    .font(HFFont.ui(12))
                    .foregroundStyle(HF.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text("\(CreditFormat.credits(stat.creditsSpent, locale: locale)) · \(stat.generations)")
                    .font(HFFont.mono(11, .regular))
                    .foregroundStyle(HF.textSecondary)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(HF.surfaceRaised)
                    Capsule()
                        .fill(fill)
                        .frame(width: max(5, geo.size.width * (grown ? share : 0)))
                }
            }
            .frame(height: 5)
        }
        .animation(HF.spring, value: share)
        .onAppear {
            withAnimation(HF.spring.delay(0.04 * Double(rank))) { grown = true }
        }
    }
}
