import Foundation

/// Number presentation shared by the app and the widget, kept in the core so
/// the rules are tested once: small balances keep their cents, large ones are
/// grouped integers, and spend reads with a true minus sign.
public enum CreditFormat {
    /// Below this, fractional credits matter — an image can cost 0.25.
    static let fractionThreshold: Double = 100

    public static func credits(_ value: Double, locale: Locale = .current) -> String {
        let f = NumberFormatter()
        f.locale = locale
        f.numberStyle = .decimal
        f.usesGroupingSeparator = true
        // A narrow no-break space groups digits the same way in every
        // language and never lets "2 451" wrap across two lines.
        f.groupingSeparator = "\u{202F}"
        f.minimumFractionDigits = 0
        f.maximumFractionDigits = abs(value) < fractionThreshold ? 2 : 0
        return f.string(from: NSNumber(value: value)) ?? String(value)
    }

    /// Spend is kept positive internally; U+2212 lines up with monospaced
    /// digits where a hyphen would sit too short and too high.
    public static func spend(_ value: Double, locale: Locale = .current) -> String {
        value > 0 ? "\u{2212}" + credits(value, locale: locale) : credits(0, locale: locale)
    }

    public enum Runway: Equatable {
        case unknown
        case underOneDay
        case days(Int)
        case overMonth
    }

    /// Past a month the exact figure stops being useful.
    public static let runwayCap = 30

    public static func runway(_ days: Double?) -> Runway {
        guard let days else { return .unknown }
        if days < 1 { return .underOneDay }
        if days > Double(runwayCap) { return .overMonth }
        return .days(Int(days.rounded()))
    }
}
