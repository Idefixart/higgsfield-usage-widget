import SwiftUI
import AppKit
import CoreText

/// Higgsfield's own design tokens, lifted from higgsfield.ai's stylesheet
/// (`--hf-color-*`, `--color-surface-*`). The panel is always dark, like
/// their product — and never pure black, which reads cheap next to it; the
/// surfaces are their cool graphite greys instead.
enum HF {
    static let page = Color(hex: 0x131517)
    static let surface = Color(hex: 0x1C1E20)
    static let surfaceRaised = Color(hex: 0x23262A)
    static let surfaceHover = Color(hex: 0x2A2D32)
    static let hairline = Color.white.opacity(0.10)
    static let hairlineStrong = Color.white.opacity(0.20)
    static let divider = Color.white.opacity(0.05)
    static let textPrimary = Color.white
    static let textSecondary = Color(hex: 0x898A8B)
    static let lime = Color(hex: 0xD1FE17)
    static let onLime = Color(hex: 0x131517)
    static let danger = Color(hex: 0xFF5462)
    static let warning = Color(hex: 0xFFBE4C)

    static let panelWidth: CGFloat = 300
    static let panelRadius: CGFloat = 18
    static let cardRadius: CGFloat = 14
    static let tileRadius: CGFloat = 12

    /// One spring for everything that moves, so the panel moves as one piece.
    static let spring = Animation.spring(duration: 0.45, bounce: 0.18)
    static let ringSpring = Animation.spring(duration: 0.9, bounce: 0.12)
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }
}

/// Inter for text and IBM Plex Mono for every figure — Higgsfield's own
/// pairing. Both ship inside the bundle (app and widget each carry a copy);
/// if registration ever fails the system fonts stand in, so a missing file
/// costs looks, never a crash.
enum HFFont {
    private static let registration: Void = {
        guard let dir = Bundle.main.resourceURL?.appendingPathComponent("Fonts", isDirectory: true),
              let urls = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        else { return }
        for url in urls where url.pathExtension.lowercased() == "ttf" {
            // Fonts already loaded through ATSApplicationFontsPath make this
            // report "already registered", which is harmless.
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }()

    /// Safe to call repeatedly; the first call does the work.
    static func register() { _ = registration }

    private static let interFamily = "Inter"
    private static let plexRegular = "IBMPlexMono-Regular"
    private static let plexMedium = "IBMPlexMono-Medium"

    private static let hasInter: Bool = {
        register()
        return NSFontManager.shared.availableMembers(ofFontFamily: interFamily) != nil
    }()

    private static let hasPlex: Bool = {
        register()
        return NSFont(name: plexMedium, size: 12) != nil
    }()

    static func ui(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        hasInter ? Font.custom(interFamily, size: size).weight(weight) : .system(size: size, weight: weight)
    }

    static func mono(_ size: CGFloat, _ weight: Font.Weight = .medium) -> Font {
        guard hasPlex else { return .system(size: size, weight: weight, design: .monospaced) }
        return Font.custom(weight == .regular ? plexRegular : plexMedium, size: size)
    }
}
