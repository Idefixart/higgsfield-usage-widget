import SwiftUI

/// The hero: the balance as a ring, alone and centred. The arc is the share
/// left since the last top-up, so it empties as the credits are used.
struct CreditRing: View {
    let credits: Double
    let fraction: Double
    let isLow: Bool
    let caption: String
    let locale: Locale

    @State private var shown: Double = 0

    private static let diameter: CGFloat = 160
    private static let stroke: CGFloat = 11
    /// A sliver stays visible at 0 % so an empty ring never looks broken.
    private static let minimumArc = 0.012

    private var tint: Color { isLow ? HF.danger : HF.lime }

    var body: some View {
        ZStack {
            Circle()
                .stroke(HF.surfaceRaised, lineWidth: Self.stroke)
            Circle()
                .trim(from: 0, to: max(Self.minimumArc, shown))
                .stroke(tint, style: StrokeStyle(lineWidth: Self.stroke, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 3) {
                Text(CreditFormat.credits(credits, locale: locale))
                    .font(HFFont.mono(32))
                    .foregroundStyle(isLow ? HF.danger : HF.textPrimary)
                    .contentTransition(.numericText(value: credits))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                Text(caption)
                    .font(HFFont.ui(11))
                    .foregroundStyle(HF.textSecondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 24)
        }
        .frame(width: Self.diameter, height: Self.diameter)
        .animation(HF.spring, value: credits)
        .onAppear { withAnimation(HF.ringSpring) { shown = fraction } }
        .onChange(of: fraction) { _, value in
            withAnimation(HF.ringSpring) { shown = value }
        }
        .accessibilityElement(children: .combine)
    }
}
