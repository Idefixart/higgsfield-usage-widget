import SwiftUI
import AppKit

// MARK: - Surfaces

private struct HFCard: ViewModifier {
    let radius: CGFloat

    func body(content: Content) -> some View {
        content
            .background(HF.surface, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(HF.hairline, lineWidth: 1))
    }
}

extension View {
    /// The card surface every block in the panel sits on.
    func hfCard(radius: CGFloat = HF.cardRadius) -> some View {
        modifier(HFCard(radius: radius))
    }
}

// MARK: - Buttons

/// The lime call to action — at most one per card.
struct HFPrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(HFFont.ui(13, .semibold))
            .foregroundStyle(HF.onLime)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(HF.lime.opacity(configuration.isPressed ? 0.8 : 1), in: Capsule())
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Text-only action for secondary choices such as "Cancel".
struct HFLinkButtonStyle: ButtonStyle {
    var color: Color = HF.textSecondary

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(HFFont.ui(12, .medium))
            .foregroundStyle(color.opacity(configuration.isPressed ? 0.6 : 1))
    }
}

/// A list row that lights up under the pointer, like rows on higgsfield.ai.
struct HFRowButtonStyle: ButtonStyle {
    var isSelected = false

    func makeBody(configuration: Configuration) -> some View {
        HoverRow(isSelected: isSelected, isPressed: configuration.isPressed) {
            configuration.label
        }
    }
}

private struct HoverRow<Label: View>: View {
    let isSelected: Bool
    let isPressed: Bool
    @ViewBuilder let label: () -> Label
    @State private var isHovered = false

    var body: some View {
        label()
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected || isHovered ? HF.surfaceHover : .clear)
            )
            .opacity(isPressed ? 0.75 : 1)
            .onHover { isHovered = $0 }
            .animation(.easeOut(duration: 0.12), value: isHovered)
    }
}

/// Round 28 pt header button.
struct HFIconButton: View {
    let systemName: String
    let help: String
    var isSpinning = false
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(isHovered ? HF.textPrimary : HF.textSecondary)
                .rotationEffect(.degrees(isSpinning ? 360 : 0))
                .animation(isSpinning ? .linear(duration: 0.9).repeatForever(autoreverses: false) : .default,
                           value: isSpinning)
                .frame(width: 28, height: 28)
                .background(isHovered ? HF.surfaceHover : HF.surface, in: Circle())
                .overlay(Circle().strokeBorder(HF.hairline, lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
        .onHover { isHovered = $0 }
    }
}

// MARK: - Controls

struct PillOption<Value: Hashable>: Identifiable {
    let value: Value
    let label: String
    var id: Value { value }
}

/// Segmented switch whose lime pill slides to the selection.
struct PillSwitch<Value: Hashable>: View {
    let options: [PillOption<Value>]
    @Binding var selection: Value
    @Namespace private var pill

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options) { option in
                let isOn = option.value == selection
                Button {
                    withAnimation(HF.spring) { selection = option.value }
                } label: {
                    Text(option.label)
                        .font(HFFont.ui(11, .semibold))
                        .foregroundStyle(isOn ? HF.onLime : HF.textSecondary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background {
                            if isOn {
                                Capsule().fill(HF.lime).matchedGeometryEffect(id: "pill", in: pill)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(HF.surface, in: Capsule())
        .overlay(Capsule().strokeBorder(HF.hairline, lineWidth: 1))
    }
}

// MARK: - Identity

struct Avatar: View {
    let initial: String
    var isActive = true
    var size: CGFloat = 22

    var body: some View {
        Text(initial)
            .font(HFFont.ui(size * 0.5, .semibold))
            .foregroundStyle(isActive ? HF.onLime : HF.textPrimary)
            .frame(width: size, height: size)
            .background(isActive ? HF.lime : HF.surfaceHover, in: Circle())
    }
}

/// The Higgsfield glyph in brand lime; an SF Symbol if the vector is missing.
struct BrandMark: View {
    var height: CGFloat = 15

    var body: some View {
        Group {
            if let logo = AppAssets.logo {
                Image(nsImage: logo)
                    .resizable()
                    .renderingMode(.template)
                    .aspectRatio(contentMode: .fit)
                    .frame(height: height)
            } else {
                Image(systemName: "bolt.fill")
                    .font(.system(size: height))
            }
        }
        .foregroundStyle(HF.lime)
    }
}
