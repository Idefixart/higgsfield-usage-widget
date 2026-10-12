import WidgetKit
import SwiftUI
import AppKit

// MARK: - Timeline

struct CreditsEntry: TimelineEntry {
    let date: Date
    let snapshot: CreditsSnapshot
}

struct CreditsProvider: TimelineProvider {
    func placeholder(in context: Context) -> CreditsEntry {
        CreditsEntry(date: Date(), snapshot: .placeholder)
    }

    func getSnapshot(in context: Context, completion: @escaping (CreditsEntry) -> Void) {
        let snap: CreditsSnapshot = context.isPreview ? .placeholder : (SharedStore.read() ?? .placeholder)
        completion(CreditsEntry(date: Date(), snapshot: snap))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<CreditsEntry>) -> Void) {
        let snap = SharedStore.read() ?? .placeholder
        let now = Date()
        // The main app pushes reloads after each fetch; this is just a safety
        // net so the widget stays roughly fresh if the app is not running.
        let next = Calendar.current.date(byAdding: .minute, value: 15, to: now) ?? now.addingTimeInterval(900)
        completion(Timeline(entries: [CreditsEntry(date: now, snapshot: snap)], policy: .after(next)))
    }
}

// MARK: - Text

/// The widget runs in its own process and cannot see the app's language
/// setting, so it follows the system language.
private enum WidgetText {
    static var isGerman: Bool { Locale.current.language.languageCode?.identifier == "de" }

    static let credits = "Credits"

    static func runway(_ days: Double?) -> String {
        switch CreditFormat.runway(days) {
        case .unknown:
            return isGerman ? "Kein Verbrauch" : "No recent spend"
        case .underOneDay:
            return isGerman ? "Reicht <1 Tag" : "Runway <1 day"
        case .days(let n):
            return isGerman ? "Reicht ~\(n) \(n == 1 ? "Tag" : "Tage")" : "Runway ~\(n) \(n == 1 ? "day" : "days")"
        case .overMonth:
            let cap = CreditFormat.runwayCap
            return isGerman ? "Reicht \(cap)+ Tage" : "Runway \(cap)+ days"
        }
    }
}

// MARK: - Pieces

/// The extension has its own bundle, so it carries its own copy of the glyph.
private let brandLogo: NSImage? = {
    guard let url = Bundle.main.url(forResource: "MenuBarIcon", withExtension: "pdf") else { return nil }
    return NSImage(contentsOf: url)
}()

private func isLow(_ s: CreditsSnapshot) -> Bool { s.credits < s.warnBelow }

/// Signed out, or nothing loaded yet: the app then publishes an error and no
/// figures. Snapshots from older builds carry figures without a ring.
private func hasFigures(_ s: CreditsSnapshot) -> Bool { s.ringFraction != nil || s.error == nil }

private func creditsText(_ s: CreditsSnapshot) -> String {
    hasFigures(s) ? CreditFormat.credits(s.credits) : "\u{2014}"
}

private func statusLine(_ s: CreditsSnapshot) -> String {
    hasFigures(s) ? WidgetText.runway(s.runwayDays) : (s.error ?? "")
}

private func runwayColor(_ days: Double?) -> Color {
    guard let days else { return HF.textSecondary }
    if days < 3 { return HF.danger }
    if days < 7 { return HF.warning }
    return HF.textSecondary
}

private struct Header: View {
    let accountLabel: String?

    var body: some View {
        HStack(spacing: 5) {
            Group {
                if let logo = brandLogo {
                    Image(nsImage: logo)
                        .resizable()
                        .renderingMode(.template)
                        .aspectRatio(contentMode: .fit)
                        .frame(height: 11)
                } else {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 10))
                }
            }
            .foregroundStyle(HF.lime)
            Text("Higgsfield")
                .font(HFFont.ui(11, .semibold))
                .foregroundStyle(HF.textSecondary)
            Spacer(minLength: 4)
            if let first = accountLabel?.first {
                Text(String(first).uppercased())
                    .font(HFFont.ui(9, .semibold))
                    .foregroundStyle(HF.onLime)
                    .frame(width: 16, height: 16)
                    .background(HF.lime, in: Circle())
            }
        }
    }
}

private struct Ring: View {
    let snapshot: CreditsSnapshot
    var lineWidth: CGFloat = 8

    var body: some View {
        ZStack {
            Circle()
                .stroke(HF.surfaceRaised, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0.012, snapshot.ringFraction ?? 1))
                .stroke(isLow(snapshot) ? HF.danger : HF.lime,
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 1) {
                Text(creditsText(snapshot))
                    .font(HFFont.mono(20))
                    .foregroundStyle(isLow(snapshot) ? HF.danger : HF.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                Text(WidgetText.credits)
                    .font(HFFont.ui(9))
                    .foregroundStyle(HF.textSecondary)
            }
            .padding(.horizontal, lineWidth + 8)
        }
    }
}

private struct ModelMini: View {
    let model: CreditsSnapshot.Model
    let maxCredits: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(model.name)
                    .font(HFFont.ui(10, .medium))
                    .foregroundStyle(HF.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(CreditFormat.credits(model.credits))
                    .font(HFFont.mono(9, .regular))
                    .foregroundStyle(HF.textSecondary)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(HF.surfaceRaised)
                    Capsule()
                        .fill(HF.lime)
                        .frame(width: max(4, geo.size.width * CGFloat(maxCredits > 0 ? model.credits / maxCredits : 0)))
                }
            }
            .frame(height: 4)
        }
    }
}

// MARK: - Families

private struct SmallView: View {
    let snapshot: CreditsSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Header(accountLabel: snapshot.accountLabel)
            Spacer(minLength: 0)
            Text(WidgetText.credits)
                .font(HFFont.ui(10, .medium))
                .foregroundStyle(HF.textSecondary)
            Text(creditsText(snapshot))
                .font(HFFont.mono(30))
                .foregroundStyle(isLow(snapshot) ? HF.danger : HF.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            Text(statusLine(snapshot))
                .font(HFFont.ui(10, .medium))
                .foregroundStyle(runwayColor(snapshot.runwayDays))
                .lineLimit(1)
        }
    }
}

private struct MediumView: View {
    let snapshot: CreditsSnapshot

    var body: some View {
        HStack(spacing: 14) {
            Ring(snapshot: snapshot)
                .frame(width: 112, height: 112)
            VStack(alignment: .leading, spacing: 7) {
                Header(accountLabel: snapshot.accountLabel)
                let maxCredits = snapshot.topModels.map(\.credits).max() ?? 1
                ForEach(Array(snapshot.topModels.prefix(3).enumerated()), id: \.offset) { _, model in
                    ModelMini(model: model, maxCredits: maxCredits)
                }
                Spacer(minLength: 0)
                Text(statusLine(snapshot))
                    .font(HFFont.ui(10, .medium))
                    .foregroundStyle(runwayColor(snapshot.runwayDays))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Widget

struct HiggsfieldWidgetEntryView: View {
    @Environment(\.widgetFamily) var family
    var entry: CreditsEntry

    var body: some View {
        Group {
            switch family {
            case .systemSmall: SmallView(snapshot: entry.snapshot)
            default: MediumView(snapshot: entry.snapshot)
            }
        }
        .environment(\.colorScheme, .dark)
        .containerBackground(HF.surface, for: .widget)
    }
}

struct HiggsfieldUsageWidget: Widget {
    let kind = "HiggsfieldUsageWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: CreditsProvider()) { entry in
            HiggsfieldWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("Higgsfield Usage")
        .description("Your Higgsfield credits, runway and top model spend.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@main
struct HiggsfieldUsageWidgetBundle: WidgetBundle {
    var body: some Widget {
        HiggsfieldUsageWidget()
    }
}
