# Redesign and Multi-Account Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Rebuild panel, settings and widget in Higgsfield CI (graphite, lime, Inter + IBM Plex Mono), drop the recent-generations list, and add multi-account switching from the header chip.

**Architecture:** Pure, tested logic lands in the SwiftPM core (`CreditFormat`, `Metrics`, `Accounts`, snapshot fields). The app layer is split by responsibility: `UsageSession` owns CLI round-trips per account, `CreditsStore` holds observable state, `PanelController` hosts SwiftUI in a borderless panel, `UI/` holds one file per visual component. Each account gets its own CLI home and history folder.

**Tech Stack:** Swift 5.9, SwiftUI + AppKit (macOS 14+), WidgetKit, XCTest via `swift test`, `swiftc` build script.

**Spec:** `docs/superpowers/specs/2026-10-12-redesign-and-accounts-design.md`

**File convention:** every code block preceded by `<!-- file: path -->` is the complete content of that file. Write it verbatim.

---

## File map

| File | Status | Responsibility |
|---|---|---|
| `Sources/HiggsfieldUsageCore/CreditFormat.swift` | new | Number, spend and runway presentation |
| `Sources/HiggsfieldUsageCore/Metrics.swift` | new | Net spend, today, 7 days, runway, ring fraction |
| `Sources/HiggsfieldUsageCore/Aggregation.swift` | replace | Net per-model breakdown, coverage; sparkline removed |
| `Sources/HiggsfieldUsageCore/Accounts.swift` | new | Account, registry, per-account paths, migration |
| `Sources/HiggsfieldUsageCore/Snapshot.swift` | replace | Widget snapshot with new optional fields |
| `Tests/HiggsfieldUsageCoreTests/CreditFormatTests.swift` | new | |
| `Tests/HiggsfieldUsageCoreTests/MetricsTests.swift` | new | |
| `Tests/HiggsfieldUsageCoreTests/AggregationTests.swift` | replace | Net breakdown tests, sparkline tests removed |
| `Tests/HiggsfieldUsageCoreTests/AccountsTests.swift` | new | |
| `Tests/HiggsfieldUsageCoreTests/SnapshotTests.swift` | replace | Adds legacy-decode and new-field tests |
| `Fonts/` | new | Inter variable, IBM Plex Mono Regular/Medium, OFL licences |
| `UI/Theme.swift` | new | CI tokens, fonts (shared with widget) |
| `UI/Components.swift` | new | Card, buttons, hover rows, pill switch, avatar, brand mark |
| `UI/CreditRing.swift` | new | Ring hero |
| `UI/StatTiles.swift` | new | Today / 7 days / Runway |
| `UI/ModelSpend.swift` | new | Pill switch + model bars |
| `UI/AccountChip.swift` | new | Header chip + account menu |
| `UI/SetupCards.swift` | new | CLI install, sign-in, workspace cards, banners |
| `UI/PanelView.swift` | new | Panel layout, actions |
| `UI/SettingsView.swift` | new | Settings window |
| `Panel.swift` | new | Borderless panel, anchoring, dismissal |
| `CLI.swift` | new | Toolchain lookup, home-aware CLI runner, installer |
| `AppSupport.swift` | replace | Login item, assets, l10n, config, edit menu |
| `Store.swift` | replace | Observable state for registry + active account |
| `Session.swift` | new | All CLI flows per account |
| `MenuBarController.swift` | new | Status item, timer, panel toggle, settings |
| `main.swift` | replace | AppDelegate, bootstrap, reopen |
| `Views.swift` | delete | Superseded by `UI/` |
| `HiggsfieldWidget.swift` | replace | CI widget, small + medium |
| `build.sh` | replace | New sources, fonts, version 2.0.0 |
| `README.md` | modify | Features, accounts, paths |

---

### Task 1: CreditFormat

**Files:**
- Create: `Tests/HiggsfieldUsageCoreTests/CreditFormatTests.swift`
- Create: `Sources/HiggsfieldUsageCore/CreditFormat.swift`

- [ ] **Step 1: Write the failing test**

<!-- file: Tests/HiggsfieldUsageCoreTests/CreditFormatTests.swift -->
```swift
import XCTest
@testable import HiggsfieldUsageCore

final class CreditFormatTests: XCTestCase {
    private let en = Locale(identifier: "en_US")
    private let de = Locale(identifier: "de_DE")
    private let nnbsp = "\u{202F}"

    func testSmallBalancesKeepCents() {
        XCTAssertEqual(CreditFormat.credits(11.78, locale: en), "11.78")
        XCTAssertEqual(CreditFormat.credits(0.5, locale: en), "0.5")
        XCTAssertEqual(CreditFormat.credits(12, locale: en), "12")
    }

    func testLargeBalancesAreGroupedIntegers() {
        XCTAssertEqual(CreditFormat.credits(2451.4, locale: en), "2\(nnbsp)451")
        XCTAssertEqual(CreditFormat.credits(1_234_567, locale: en), "1\(nnbsp)234\(nnbsp)567")
    }

    func testDecimalSeparatorFollowsLocale() {
        XCTAssertEqual(CreditFormat.credits(11.78, locale: de), "11,78")
        XCTAssertEqual(CreditFormat.credits(2451, locale: de), "2\(nnbsp)451")
    }

    func testSpendUsesTrueMinus() {
        XCTAssertEqual(CreditFormat.spend(0.25, locale: en), "\u{2212}0.25")
        XCTAssertEqual(CreditFormat.spend(42, locale: en), "\u{2212}42")
        XCTAssertEqual(CreditFormat.spend(0, locale: en), "0")
    }

    func testRunwayBuckets() {
        XCTAssertEqual(CreditFormat.runway(nil), .unknown)
        XCTAssertEqual(CreditFormat.runway(0.4), .underOneDay)
        XCTAssertEqual(CreditFormat.runway(2.3), .days(2))
        XCTAssertEqual(CreditFormat.runway(30), .days(30))
        XCTAssertEqual(CreditFormat.runway(45), .overMonth)
    }
}
```

- [ ] **Step 2: Run it to verify it fails**

Run: `swift test --filter CreditFormatTests 2>&1 | tail -5`
Expected: compile error `cannot find 'CreditFormat' in scope`.

- [ ] **Step 3: Implement**

<!-- file: Sources/HiggsfieldUsageCore/CreditFormat.swift -->
```swift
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
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `swift test --filter CreditFormatTests 2>&1 | grep -E "Executed|error"`
Expected: `Executed 5 tests, with 0 failures`.

- [ ] **Step 5: Commit**

```bash
git add Sources/HiggsfieldUsageCore/CreditFormat.swift Tests/HiggsfieldUsageCoreTests/CreditFormatTests.swift
git commit -m "feat: credit, spend and runway formatting in core"
```

---

### Task 2: Metrics and net model breakdown

**Files:**
- Create: `Tests/HiggsfieldUsageCoreTests/MetricsTests.swift`
- Replace: `Tests/HiggsfieldUsageCoreTests/AggregationTests.swift`
- Create: `Sources/HiggsfieldUsageCore/Metrics.swift`
- Replace: `Sources/HiggsfieldUsageCore/Aggregation.swift`

- [ ] **Step 1: Write the failing tests**

<!-- file: Tests/HiggsfieldUsageCoreTests/MetricsTests.swift -->
```swift
import XCTest
@testable import HiggsfieldUsageCore

final class MetricsTests: XCTestCase {
    private let now = ISO8601.parse("2026-10-12T12:00:00Z")!

    private var utc: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    private func tx(_ credits: Double, hoursAgo: Double, action: String = "spend",
                    name: String = "Seedance 2.5") -> Transaction {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        let d = now.addingTimeInterval(-hoursAgo * 3600)
        return Transaction(displayName: name, credits: credits, action: action, createdAt: f.string(from: d))
    }

    func testConsumptionPerAction() {
        XCTAssertEqual(Metrics.consumption(of: tx(-2, hoursAgo: 1)), 2)
        XCTAssertEqual(Metrics.consumption(of: tx(-3, hoursAgo: 1, action: "deduct")), 3)
        XCTAssertEqual(Metrics.consumption(of: tx(2, hoursAgo: 1, action: "refund")), -2)
        XCTAssertEqual(Metrics.consumption(of: tx(500, hoursAgo: 1, action: "grant", name: "Credit Package")), 0)
        XCTAssertEqual(Metrics.consumption(of: tx(500, hoursAgo: 1, action: "refill", name: "Top Up")), 0)
    }

    func testNetSpendSubtractsRefundsAndIgnoresOlderRows() {
        let txs = [
            tx(-42, hoursAgo: 2),
            tx(42, hoursAgo: 1, action: "refund"),
            tx(-5, hoursAgo: 3),
            tx(-100, hoursAgo: 48),
        ]
        XCTAssertEqual(Metrics.netSpend(txs, since: now.addingTimeInterval(-24 * 3600)), 5)
    }

    func testNetSpendNeverNegative() {
        // The refund's spend fell before the window.
        let txs = [tx(10, hoursAgo: 1, action: "refund")]
        XCTAssertEqual(Metrics.netSpend(txs, since: now.addingTimeInterval(-24 * 3600)), 0)
    }

    func testSpentTodayStartsAtMidnight() {
        // now is 12:00 UTC: 11 h ago is today, 13 h ago is yesterday.
        let txs = [tx(-1, hoursAgo: 11), tx(-4, hoursAgo: 13)]
        XCTAssertEqual(Metrics.spentToday(txs, now: now, calendar: utc), 1)
    }

    func testSpentLastWeekIsRolling() {
        let txs = [tx(-2, hoursAgo: 24 * 6.9), tx(-3, hoursAgo: 24 * 7.1)]
        XCTAssertEqual(Metrics.spentLastWeek(txs, now: now), 2)
    }

    func testRunwayUsesSevenDayRate() {
        // 70 net over the week with eight days of history: 10 a day.
        let txs = [tx(-35, hoursAgo: 24), tx(-35, hoursAgo: 24 * 6), tx(-1, hoursAgo: 24 * 8)]
        XCTAssertEqual(try XCTUnwrap(Metrics.runwayDays(credits: 25, transactions: txs, now: now)), 2.5, accuracy: 0.001)
    }

    func testRunwayWithShortHistoryUsesCoveredDays() {
        // 20 over two days of history: 10 a day.
        let txs = [tx(-10, hoursAgo: 48), tx(-10, hoursAgo: 1)]
        XCTAssertEqual(try XCTUnwrap(Metrics.runwayDays(credits: 50, transactions: txs, now: now)), 5, accuracy: 0.001)
    }

    func testRunwayHistoryUnderADayCountsAsOneDay() {
        let txs = [tx(-4, hoursAgo: 2)]
        XCTAssertEqual(try XCTUnwrap(Metrics.runwayDays(credits: 8, transactions: txs, now: now)), 2, accuracy: 0.001)
    }

    func testRunwayNilWithoutSpend() {
        XCTAssertNil(Metrics.runwayDays(credits: 100, transactions: [], now: now))
        XCTAssertNil(Metrics.runwayDays(credits: 100,
                                        transactions: [tx(500, hoursAgo: 2, action: "grant", name: "Credit Package")],
                                        now: now))
    }

    func testRingFractionMeasuresFromLastGrant() {
        let txs = [
            tx(100, hoursAgo: 24 * 10, action: "grant", name: "Credit Package"),
            tx(500, hoursAgo: 48, action: "grant", name: "Credit Package"),
            tx(-420, hoursAgo: 24),
            tx(20, hoursAgo: 23, action: "refund"),
        ]
        // 100 left of the 500 the account held right after the last grant.
        XCTAssertEqual(Metrics.ringFraction(credits: 100, transactions: txs, balances: [], now: now), 0.2, accuracy: 0.0001)
    }

    func testRingFractionFallsBackToBalancePeak() {
        let pts = [800.0, 600, 400].enumerated().map {
            BalancePoint(timestamp: now.addingTimeInterval(Double($0.offset - 3) * 3600), credits: $0.element)
        }
        XCTAssertEqual(Metrics.ringFraction(credits: 200, transactions: [], balances: pts, now: now), 0.25, accuracy: 0.0001)
    }

    func testRingFractionFullWithoutHistory() {
        XCTAssertEqual(Metrics.ringFraction(credits: 300, transactions: [], balances: [], now: now), 1)
    }

    func testRingFractionClamps() {
        let pts = [BalancePoint(timestamp: now.addingTimeInterval(-3600), credits: 100)]
        XCTAssertEqual(Metrics.ringFraction(credits: 150, transactions: [], balances: pts, now: now), 1)
        XCTAssertEqual(Metrics.ringFraction(credits: 0, transactions: [], balances: pts, now: now), 0)
        XCTAssertEqual(Metrics.ringFraction(credits: 0, transactions: [], balances: [], now: now), 0)
    }
}
```

<!-- file: Tests/HiggsfieldUsageCoreTests/AggregationTests.swift -->
```swift
import XCTest
@testable import HiggsfieldUsageCore

final class AggregationTests: XCTestCase {
    private let now = ISO8601.parse("2026-07-28T12:00:00Z")!

    private func tx(_ name: String, _ credits: Double, daysAgo: Double, action: String = "spend") -> Transaction {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        let d = now.addingTimeInterval(-daysAgo * 86400)
        return Transaction(displayName: name, credits: credits, action: action, createdAt: f.string(from: d))
    }

    func testBreakdownSumsCountsAndSorts() {
        let txs = [
            tx("Nano Banana Pro", -2, daysAgo: 1),
            tx("Nano Banana Pro", -2, daysAgo: 2),
            tx("Kling 3.0", -20, daysAgo: 1),
            tx("Top Up", 500, daysAgo: 1, action: "refill"),
        ]
        let stats = Aggregation.modelBreakdown(txs, window: .all, now: now)
        XCTAssertEqual(stats.count, 2)
        XCTAssertEqual(stats[0].name, "Kling 3.0")
        XCTAssertEqual(stats[0].creditsSpent, 20)
        XCTAssertEqual(stats[0].generations, 1)
        XCTAssertEqual(stats[1].name, "Nano Banana Pro")
        XCTAssertEqual(stats[1].creditsSpent, 4)
        XCTAssertEqual(stats[1].generations, 2)
    }

    func testBreakdownNetsRefundsPerModel() {
        let txs = [
            tx("Seedance 2.5", -42, daysAgo: 1),
            tx("Seedance 2.5", -42, daysAgo: 1),
            tx("Seedance 2.5", 42, daysAgo: 1, action: "refund"),
            tx("Credit Package", 500, daysAgo: 1, action: "grant"),
        ]
        let stats = Aggregation.modelBreakdown(txs, window: .all, now: now)
        XCTAssertEqual(stats.count, 1)
        XCTAssertEqual(stats[0].creditsSpent, 42)
        XCTAssertEqual(stats[0].generations, 1)
    }

    func testBreakdownDropsFullyRefundedModels() {
        let txs = [tx("Kling 3.0", -2, daysAgo: 1), tx("Kling 3.0", 2, daysAgo: 1, action: "refund")]
        XCTAssertTrue(Aggregation.modelBreakdown(txs, window: .all, now: now).isEmpty)
    }

    func testDeductCountsCreditsButNotGenerations() {
        let stats = Aggregation.modelBreakdown([tx("Adjustment", -3, daysAgo: 1, action: "deduct")], window: .all, now: now)
        XCTAssertEqual(stats.first?.creditsSpent, 3)
        XCTAssertEqual(stats.first?.generations, 0)
    }

    func testBreakdownTiesBreakOnNameForDeterministicOrder() {
        let txs = [
            tx("Zulu", -10, daysAgo: 1),
            tx("Alpha", -10, daysAgo: 1),
            tx("Mike", -10, daysAgo: 1),
        ]
        let stats = Aggregation.modelBreakdown(txs, window: .all, now: now)
        XCTAssertEqual(stats.map(\.name), ["Alpha", "Mike", "Zulu"])
    }

    func testCoverageReportsOldestSpendAndSpan() {
        let txs = [
            tx("A", -2, daysAgo: 0.5),
            tx("A", -2, daysAgo: 3),
            tx("Top Up", 500, daysAgo: 40, action: "refill"),  // refills don't count
        ]
        let c = Aggregation.coverage(txs, now: now)
        XCTAssertEqual(c?.days ?? 0, 3, accuracy: 0.01)
    }

    func testCoverageNilWithoutSpend() {
        XCTAssertNil(Aggregation.coverage([], now: now))
        XCTAssertNil(Aggregation.coverage([tx("T", 500, daysAgo: 1, action: "refill")], now: now))
    }

    func testCoverageTruncationPerWindow() {
        let c = Coverage(oldest: now.addingTimeInterval(-3 * 86400), days: 3)
        XCTAssertTrue(c.isTruncated(for: .days7))  // 3 days of history < 7d window
        XCTAssertTrue(c.isTruncated(for: .days30))
        XCTAssertTrue(c.isTruncated(for: .all))

        let deep = Coverage(oldest: now.addingTimeInterval(-40 * 86400), days: 40)
        XCTAssertFalse(deep.isTruncated(for: .days7))
        XCTAssertFalse(deep.isTruncated(for: .days30))
        XCTAssertTrue(deep.isTruncated(for: .all))
    }

    func testWindowFiltering() {
        let txs = [
            tx("A", -2, daysAgo: 1),
            tx("A", -2, daysAgo: 10),
            tx("A", -2, daysAgo: 40),
        ]
        XCTAssertEqual(Aggregation.modelBreakdown(txs, window: .days7, now: now).first?.generations, 1)
        XCTAssertEqual(Aggregation.modelBreakdown(txs, window: .days30, now: now).first?.generations, 2)
        XCTAssertEqual(Aggregation.modelBreakdown(txs, window: .all, now: now).first?.generations, 3)
    }

    func testUnparsableDateOnlyCountsInAll() {
        let bad = Transaction(displayName: "A", credits: -2, action: "spend", createdAt: "garbage")
        XCTAssertTrue(Aggregation.modelBreakdown([bad], window: .days7, now: now).isEmpty)
        XCTAssertEqual(Aggregation.modelBreakdown([bad], window: .all, now: now).first?.generations, 1)
    }

    func testSnapshotCodableRoundtrip() throws {
        let snap = CreditsSnapshot(
            credits: 2451.5, plan: "creator",
            topModels: [CreditsSnapshot.Model(name: "Nano Banana Pro", credits: 486, generations: 243)],
            windowLabel: "7d", warnBelow: 500,
            updatedAt: Date(timeIntervalSince1970: 1_785_239_275), error: nil)
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        let back = try dec.decode(CreditsSnapshot.self, from: enc.encode(snap))
        XCTAssertEqual(back.credits, 2451.5)
        XCTAssertEqual(back.topModels.first?.generations, 243)
        XCTAssertEqual(back.warnBelow, 500)
    }
}
```

- [ ] **Step 2: Run to verify failure**

Run: `swift test --filter "MetricsTests|AggregationTests" 2>&1 | tail -5`
Expected: compile error `cannot find 'Metrics' in scope`.

- [ ] **Step 3: Implement**

<!-- file: Sources/HiggsfieldUsageCore/Metrics.swift -->
```swift
import Foundation

/// Net credit figures derived from the transaction history.
///
/// The API reports four actions: `spend` (a generation), `refund` (a failed
/// generation paid back), `deduct` (a manual charge) and `grant` (credits
/// added). Counting spends alone overstates usage — refunds are common for
/// video models — so everything here works on net consumption.
public enum Metrics {
    public static func consumption(of tx: Transaction) -> Double {
        switch tx.action {
        case "spend", "deduct": return abs(tx.credits)
        case "refund": return -abs(tx.credits)
        default: return 0
        }
    }

    /// Net consumption at or after `since`, never below zero: a refund whose
    /// spend fell before the window must not read as negative usage.
    public static func netSpend(_ txs: [Transaction], since: Date) -> Double {
        let total = txs.reduce(0.0) { sum, tx in
            guard let d = tx.date, d >= since else { return sum }
            return sum + consumption(of: tx)
        }
        return max(0, total)
    }

    public static func spentToday(_ txs: [Transaction], now: Date = Date(),
                                  calendar: Calendar = .current) -> Double {
        netSpend(txs, since: calendar.startOfDay(for: now))
    }

    public static func spentLastWeek(_ txs: [Transaction], now: Date = Date()) -> Double {
        netSpend(txs, since: now.addingTimeInterval(-7 * 86400))
    }

    /// Days the balance lasts at the past week's net rate. A history shorter
    /// than a week is averaged over the days it actually covers (at least
    /// one), so a fresh install does not under-report the rate sevenfold.
    /// Nil when nothing was spent, since no rate means no estimate.
    public static func runwayDays(credits: Double, transactions txs: [Transaction],
                                  now: Date = Date()) -> Double? {
        let covered = Aggregation.coverage(txs, now: now)?.days ?? 0
        let span = max(1, min(7, covered))
        let rate = spentLastWeek(txs, now: now) / span
        guard rate > 0 else { return nil }
        return max(0, credits) / rate
    }

    /// Share of the balance left since the most recent top-up. The balance
    /// right after a grant is today's credits plus everything consumed since;
    /// without any grant in the history, the highest balance on record stands
    /// in. With neither, there is nothing to measure against: full ring.
    public static func ringFraction(credits: Double, transactions txs: [Transaction],
                                    balances: [BalancePoint], now: Date = Date()) -> Double {
        let reference: Double
        if let lastGrant = txs.filter({ $0.action == "grant" }).compactMap(\.date).max() {
            reference = credits + netSpend(txs, since: lastGrant)
        } else {
            reference = (balances.map(\.credits) + [credits]).max() ?? credits
        }
        guard reference > 0 else { return credits > 0 ? 1 : 0 }
        return min(1, max(0, credits / reference))
    }
}
```

<!-- file: Sources/HiggsfieldUsageCore/Aggregation.swift -->
```swift
import Foundation

public enum StatsWindow: String, CaseIterable, Identifiable {
    case days7, days30, all
    public var id: String { rawValue }
    public var days: Double? {
        switch self {
        case .days7: return 7
        case .days30: return 30
        case .all: return nil
        }
    }
}

public struct ModelStat: Equatable, Identifiable {
    public let name: String
    public let creditsSpent: Double
    public let generations: Int
    public var id: String { name }
    public init(name: String, creditsSpent: Double, generations: Int) {
        self.name = name
        self.creditsSpent = creditsSpent
        self.generations = generations
    }
}

/// How far back the stored history actually reaches. Without this the window
/// picker looks broken: with only a day of data, 7d/30d/All are identical
/// numbers and nothing explains why.
public struct Coverage: Equatable {
    public let oldest: Date
    public let days: Double

    /// True when the window asks for more history than we hold, i.e. the
    /// figures shown are the same as the next window down.
    public func isTruncated(for window: StatsWindow) -> Bool {
        guard let want = window.days else { return true }
        return days < want
    }
}

public enum Aggregation {
    public static func coverage(_ txs: [Transaction], now: Date = Date()) -> Coverage? {
        let dates = txs.filter { $0.action == "spend" }.compactMap(\.date)
        guard let oldest = dates.min() else { return nil }
        return Coverage(oldest: oldest, days: max(0, now.timeIntervalSince(oldest) / 86400))
    }

    /// Below this a model's net spend is float dust from offsetting refunds.
    static let minimumCredits = 0.0001

    /// Net per-model spend over a window: spends and deductions count,
    /// refunds give back, grants are ignored. Generations are spends minus
    /// refunds — a refunded generation produced nothing. Models refunded down
    /// to zero drop out. Sorted by credits, descending.
    public static func modelBreakdown(_ txs: [Transaction], window: StatsWindow, now: Date = Date()) -> [ModelStat] {
        let cutoff = window.days.map { now.addingTimeInterval(-$0 * 86400) }
        var spent: [String: Double] = [:]
        var count: [String: Int] = [:]
        for tx in txs {
            let consumed = Metrics.consumption(of: tx)
            guard consumed != 0 else { continue }
            if let cutoff {
                guard let d = tx.date, d >= cutoff else { continue }
            }
            spent[tx.displayName, default: 0] += consumed
            switch tx.action {
            case "spend": count[tx.displayName, default: 0] += 1
            case "refund": count[tx.displayName, default: 0] -= 1
            default: break
            }
        }
        // Ties break on name — dictionary iteration order is randomized per
        // process, so without it equal-spend rows shuffle between launches.
        return spent
            .filter { $0.value > minimumCredits }
            .map { ModelStat(name: $0.key, creditsSpent: $0.value, generations: max(0, count[$0.key] ?? 0)) }
            .sorted { $0.creditsSpent == $1.creditsSpent ? $0.name < $1.name : $0.creditsSpent > $1.creditsSpent }
    }
}
```

- [ ] **Step 4: Run all tests**

Run: `swift test 2>&1 | grep -E "Executed|error:" | tail -3`
Expected: all pass, 0 failures.

- [ ] **Step 5: Commit**

```bash
git add Sources/HiggsfieldUsageCore/Metrics.swift Sources/HiggsfieldUsageCore/Aggregation.swift Tests/HiggsfieldUsageCoreTests/MetricsTests.swift Tests/HiggsfieldUsageCoreTests/AggregationTests.swift
git commit -m "feat: net spend metrics, runway and ring fraction; refunds net out of model spend"
```

---

### Task 3: Accounts

**Files:**
- Create: `Tests/HiggsfieldUsageCoreTests/AccountsTests.swift`
- Create: `Sources/HiggsfieldUsageCore/Accounts.swift`

- [ ] **Step 1: Write the failing tests**

<!-- file: Tests/HiggsfieldUsageCoreTests/AccountsTests.swift -->
```swift
import XCTest
@testable import HiggsfieldUsageCore

final class AccountRegistryTests: XCTestCase {
    private let status = AccountStatus(email: "Renelt@Example.com", credits: 11.78, subscriptionPlanType: "creator")
    private let date = Date(timeIntervalSince1970: 1_790_000_000)

    func testAddingActivatesByDefault() {
        let r = AccountRegistry().adding(Account(id: "a")).adding(Account(id: "b"))
        XCTAssertEqual(r.accounts.map(\.id), ["a", "b"])
        XCTAssertEqual(r.activeID, "b")
    }

    func testAddingWithoutActivationKeepsCurrent() {
        let r = AccountRegistry().adding(Account(id: "a")).adding(Account(id: "b"), activate: false)
        XCTAssertEqual(r.activeID, "a")
    }

    func testFirstAccountBecomesActiveEvenWithoutActivation() {
        XCTAssertEqual(AccountRegistry().adding(Account(id: "a"), activate: false).activeID, "a")
    }

    func testAddingExistingIDDoesNotDuplicate() {
        let r = AccountRegistry().adding(Account(id: "a")).adding(Account(id: "a"))
        XCTAssertEqual(r.accounts.count, 1)
    }

    func testRemovingActiveFallsBackToFirstRemaining() {
        let r = AccountRegistry()
            .adding(Account(id: "a")).adding(Account(id: "b")).adding(Account(id: "c"))
            .removing("c")
        XCTAssertEqual(r.accounts.map(\.id), ["a", "b"])
        XCTAssertEqual(r.activeID, "a")
    }

    func testRemovingInactiveKeepsActive() {
        let r = AccountRegistry().adding(Account(id: "a")).adding(Account(id: "b")).removing("a")
        XCTAssertEqual(r.activeID, "b")
    }

    func testRemovingLastLeavesNoActive() {
        let r = AccountRegistry().adding(Account(id: "a")).removing("a")
        XCTAssertTrue(r.accounts.isEmpty)
        XCTAssertNil(r.activeID)
        XCTAssertNil(r.active)
    }

    func testActivatingUnknownIsNoOp() {
        let r = AccountRegistry().adding(Account(id: "a"))
        XCTAssertEqual(r.activating("zzz"), r)
    }

    func testUpdatingStoresStatusAndClearsError() throws {
        let r = AccountRegistry().adding(Account(id: "a"))
            .failing("a", message: "boom")
            .updating("a", status: status, at: date)
        let a = try XCTUnwrap(r.active)
        XCTAssertEqual(a.email, "Renelt@Example.com")
        XCTAssertEqual(a.plan, "creator")
        XCTAssertEqual(a.lastCredits, 11.78)
        XCTAssertEqual(a.lastUpdated, date)
        XCTAssertNil(a.lastError)
    }

    func testFailingRecordsMessageOnlyOnThatAccount() {
        let r = AccountRegistry().adding(Account(id: "a")).adding(Account(id: "b")).failing("a", message: "boom")
        XCTAssertEqual(r.accounts[0].lastError, "boom")
        XCTAssertNil(r.accounts[1].lastError)
    }

    func testExistingAccountMatchesEmailCaseInsensitively() {
        let r = AccountRegistry()
            .adding(Account(id: "a", email: "renelt@example.com"))
            .adding(Account(id: "b"))
        XCTAssertEqual(r.existingAccount(email: "RENELT@example.com", excluding: "b")?.id, "a")
        XCTAssertNil(r.existingAccount(email: "renelt@example.com", excluding: "a"))
    }

    func testShortEmail() {
        XCTAssertEqual(Account(id: "a", email: "reneltlaurin.art@gmail.com").shortEmail, "reneltlaurin.art")
        XCTAssertNil(Account(id: "a").shortEmail)
        XCTAssertNil(Account(id: "a", email: "").shortEmail)
    }

    func testMakeIDSkipsTakenIDs() {
        var queue = ["AAAAAAAA-1111", "BBBBBBBB-2222"]
        let r = AccountRegistry().adding(Account(id: "aaaaaaaa"))
        XCTAssertEqual(r.makeID { queue.removeFirst() }, "bbbbbbbb")
    }

    func testCodableRoundtrip() throws {
        let r = AccountRegistry().adding(Account(id: "a")).updating("a", status: status, at: date)
        let back = try JSONDecoder().decode(AccountRegistry.self, from: JSONEncoder().encode(r))
        XCTAssertEqual(back, r)
    }
}

final class AccountFilesTests: XCTestCase {
    private var root: URL!
    private var files: AccountFiles!
    private let fm = FileManager.default

    override func setUp() {
        root = fm.temporaryDirectory.appendingPathComponent("hf-accounts-\(UUID().uuidString)", isDirectory: true)
        files = AccountFiles(configDir: root.appendingPathComponent("config", isDirectory: true),
                             supportDir: root.appendingPathComponent("support", isDirectory: true))
    }

    override func tearDown() {
        try? fm.removeItem(at: root)
    }

    private func touch(_ url: URL, _ text: String = "x") throws {
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    func testPathsPerAccount() {
        XCTAssertEqual(files.cliHome(for: "a").path, root.appendingPathComponent("support/accounts/a").path)
        XCTAssertEqual(files.historyDir(for: "a").path, root.appendingPathComponent("config/accounts/a").path)
    }

    func testSaveAndLoadRoundtrip() {
        let r = AccountRegistry().adding(Account(id: "a", email: "x@y.z"))
        files.save(r)
        XCTAssertEqual(files.load(), r)
    }

    func testLoadMissingReturnsNil() {
        XCTAssertNil(files.load())
    }

    func testCorruptRegistryIsMovedAside() throws {
        try touch(files.registryURL, "not json")
        XCTAssertNil(files.load())
        XCTAssertFalse(fm.fileExists(atPath: files.registryURL.path))
        XCTAssertTrue(fm.fileExists(atPath: files.corruptRegistryURL.path))
    }

    func testRemoveDataDeletesBothFolders() throws {
        try touch(files.cliHome(for: "a").appendingPathComponent("f"))
        try touch(files.historyDir(for: "a").appendingPathComponent("f"))
        files.removeData(for: "a")
        XCTAssertFalse(fm.fileExists(atPath: files.cliHome(for: "a").path))
        XCTAssertFalse(fm.fileExists(atPath: files.historyDir(for: "a").path))
    }

    func testMigrationMovesLegacyHomeAndExistingHistory() {
        let moves = AccountBootstrap.migrationMoves(files: files, id: "a") {
            $0 == self.files.legacyCLIHome || $0 == self.files.legacyTransactions
        }
        XCTAssertEqual(moves, [
            FileMove(from: files.legacyCLIHome, to: files.cliHome(for: "a")),
            FileMove(from: files.legacyTransactions,
                     to: files.historyDir(for: "a").appendingPathComponent("transactions.json")),
        ])
    }

    func testNoMigrationWithoutLegacyHome() {
        XCTAssertTrue(AccountBootstrap.migrationMoves(files: files, id: "a") { _ in false }.isEmpty)
    }

    func testLoadOrMigrateCarriesLegacySessionOver() throws {
        try touch(files.legacyCLIHome.appendingPathComponent(".config/higgsfield/credentials.json"))
        try touch(files.legacyTransactions, "[]")

        let r = AccountBootstrap.loadOrMigrate(files: files) { _ in "first" }

        XCTAssertEqual(r.accounts.map(\.id), ["first"])
        XCTAssertEqual(r.activeID, "first")
        XCTAssertTrue(fm.fileExists(atPath: files.cliHome(for: "first")
            .appendingPathComponent(".config/higgsfield/credentials.json").path))
        XCTAssertTrue(fm.fileExists(atPath: files.historyDir(for: "first")
            .appendingPathComponent("transactions.json").path))
        XCTAssertFalse(fm.fileExists(atPath: files.legacyCLIHome.path))
        XCTAssertEqual(files.load(), r)
    }

    func testLoadOrMigratePrefersSavedRegistry() throws {
        let saved = AccountRegistry().adding(Account(id: "saved"))
        files.save(saved)
        try touch(files.legacyCLIHome.appendingPathComponent("f"))
        XCTAssertEqual(AccountBootstrap.loadOrMigrate(files: files) { _ in "new" }, saved)
        XCTAssertTrue(fm.fileExists(atPath: files.legacyCLIHome.path))
    }

    func testLoadOrMigrateAdoptsAccountFoldersWithoutRegistry() throws {
        try touch(files.cliHome(for: "zzz").appendingPathComponent("f"))
        try touch(files.accountsRoot.appendingPathComponent(".DS_Store"))
        let r = AccountBootstrap.loadOrMigrate(files: files) { _ in "new" }
        XCTAssertEqual(r.accounts.map(\.id), ["zzz"])
        XCTAssertEqual(r.activeID, "zzz")
    }

    func testLoadOrMigrateEmptyWhenNothingExists() {
        XCTAssertEqual(AccountBootstrap.loadOrMigrate(files: files) { _ in "new" }, AccountRegistry())
    }
}
```

- [ ] **Step 2: Run to verify failure**

Run: `swift test --filter "AccountRegistryTests|AccountFilesTests" 2>&1 | tail -5`
Expected: compile error `cannot find 'AccountRegistry' in scope`.

- [ ] **Step 3: Implement**

<!-- file: Sources/HiggsfieldUsageCore/Accounts.swift -->
```swift
import Foundation

// MARK: - Model

/// One Higgsfield login the app tracks. Everything but the id is a cache of
/// that account's last `account status`, so the chip menu can show balances
/// for accounts that are not the active one.
public struct Account: Codable, Equatable, Identifiable {
    public let id: String
    public var email: String?
    public var plan: String?
    public var lastCredits: Double?
    public var lastUpdated: Date?
    public var lastError: String?

    public init(id: String, email: String? = nil, plan: String? = nil,
                lastCredits: Double? = nil, lastUpdated: Date? = nil, lastError: String? = nil) {
        self.id = id
        self.email = email
        self.plan = plan
        self.lastCredits = lastCredits
        self.lastUpdated = lastUpdated
        self.lastError = lastError
    }

    /// The part before "@" — what tells one person's accounts apart in a
    /// narrow chip. Nil until the first status call has named the account.
    public var shortEmail: String? {
        guard let email, !email.isEmpty else { return nil }
        return email.split(separator: "@", maxSplits: 1).first.map(String.init) ?? email
    }
}

/// The tracked accounts and which one is active. Every transition returns a
/// new registry, so a caller can never leave it half-changed.
public struct AccountRegistry: Codable, Equatable {
    public private(set) var accounts: [Account]
    public private(set) var activeID: String?

    public init(accounts: [Account] = [], activeID: String? = nil) {
        self.accounts = accounts
        self.activeID = activeID
    }

    public var active: Account? { accounts.first { $0.id == activeID } }

    public func index(of id: String) -> Int? { accounts.firstIndex { $0.id == id } }

    /// Appends the account. Without `activate` the current one stays active —
    /// unless there is none, since a registry with accounts but no active
    /// one would show nothing.
    public func adding(_ account: Account, activate: Bool = true) -> AccountRegistry {
        guard index(of: account.id) == nil else { return activate ? activating(account.id) : self }
        return AccountRegistry(accounts: accounts + [account],
                               activeID: activate ? account.id : (activeID ?? account.id))
    }

    /// Removing the active account hands over to the first remaining one.
    public func removing(_ id: String) -> AccountRegistry {
        let rest = accounts.filter { $0.id != id }
        return AccountRegistry(accounts: rest, activeID: activeID == id ? rest.first?.id : activeID)
    }

    public func activating(_ id: String) -> AccountRegistry {
        guard index(of: id) != nil else { return self }
        return AccountRegistry(accounts: accounts, activeID: id)
    }

    public func updating(_ id: String, status: AccountStatus, at date: Date) -> AccountRegistry {
        mapping(id) { account in
            var copy = account
            copy.email = status.email
            copy.plan = status.subscriptionPlanType
            copy.lastCredits = status.credits
            copy.lastUpdated = date
            copy.lastError = nil
            return copy
        }
    }

    public func failing(_ id: String, message: String) -> AccountRegistry {
        mapping(id) { account in
            var copy = account
            copy.lastError = message
            return copy
        }
    }

    /// Another account already signed in as `email`. Compared without case,
    /// since the CLI echoes whatever case the account was created with.
    public func existingAccount(email: String, excluding id: String) -> Account? {
        let needle = email.lowercased()
        return accounts.first { $0.id != id && $0.email?.lowercased() == needle }
    }

    /// Short, filesystem-safe and unused in this registry.
    public func makeID(_ generate: () -> String = { UUID().uuidString }) -> String {
        while true {
            let candidate = String(generate().lowercased().filter { $0.isLetter || $0.isNumber }.prefix(8))
            if !candidate.isEmpty && index(of: candidate) == nil { return candidate }
        }
    }

    private func mapping(_ id: String, _ transform: (Account) -> Account) -> AccountRegistry {
        AccountRegistry(accounts: accounts.map { $0.id == id ? transform($0) : $0 }, activeID: activeID)
    }
}

// MARK: - Storage

/// Where each account keeps its CLI session and its history. Sessions live
/// apart because the CLI rotates its refresh token on every use: two
/// accounts — or the app and a terminal — sharing one credentials file would
/// keep signing each other out.
public struct AccountFiles {
    public let configDir: URL
    public let supportDir: URL

    public init(configDir: URL = AccountFiles.defaultConfigDir, supportDir: URL = AccountFiles.defaultSupportDir) {
        self.configDir = configDir
        self.supportDir = supportDir
    }

    public static var defaultConfigDir: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".higgsfield-usage-widget", isDirectory: true)
    }

    public static var defaultSupportDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("HiggsfieldUsage", isDirectory: true)
    }

    public var registryURL: URL { configDir.appendingPathComponent("accounts.json") }
    public var corruptRegistryURL: URL { configDir.appendingPathComponent("accounts.json.corrupt") }
    public var accountsRoot: URL { supportDir.appendingPathComponent("accounts", isDirectory: true) }

    public func cliHome(for id: String) -> URL { accountsRoot.appendingPathComponent(id, isDirectory: true) }

    public func historyDir(for id: String) -> URL {
        configDir.appendingPathComponent("accounts", isDirectory: true).appendingPathComponent(id, isDirectory: true)
    }

    // The single-account layout from before accounts existed.
    public var legacyCLIHome: URL { supportDir.appendingPathComponent("cli-home", isDirectory: true) }
    public var legacyTransactions: URL { configDir.appendingPathComponent("transactions.json") }
    public var legacyBalance: URL { configDir.appendingPathComponent("balance-history.json") }

    private static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }

    private static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    /// Nil when there is no registry yet. A registry that no longer decodes
    /// is moved aside rather than deleted: nothing is lost, and the app still
    /// starts instead of failing on it every launch.
    public func load() -> AccountRegistry? {
        guard let data = try? Data(contentsOf: registryURL) else { return nil }
        if let registry = try? Self.decoder.decode(AccountRegistry.self, from: data) { return registry }
        let fm = FileManager.default
        try? fm.removeItem(at: corruptRegistryURL)
        try? fm.moveItem(at: registryURL, to: corruptRegistryURL)
        return nil
    }

    public func save(_ registry: AccountRegistry) {
        try? FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
        guard let data = try? Self.encoder.encode(registry) else { return }
        try? data.write(to: registryURL, options: .atomic)
    }

    /// Signing out deletes the session and the history: the CLI's own
    /// `auth logout` does no more than delete the token file either.
    public func removeData(for id: String) {
        try? FileManager.default.removeItem(at: cliHome(for: id))
        try? FileManager.default.removeItem(at: historyDir(for: id))
    }
}

// MARK: - Bootstrap

public struct FileMove: Equatable {
    public let from: URL
    public let to: URL

    public init(from: URL, to: URL) {
        self.from = from
        self.to = to
    }
}

public enum AccountBootstrap {
    /// Moves that turn the legacy single-account layout into account `id`.
    /// Empty when there is no legacy session to carry over.
    public static func migrationMoves(files: AccountFiles, id: String, exists: (URL) -> Bool) -> [FileMove] {
        guard exists(files.legacyCLIHome) else { return [] }
        var moves = [FileMove(from: files.legacyCLIHome, to: files.cliHome(for: id))]
        let history = files.historyDir(for: id)
        for file in [files.legacyTransactions, files.legacyBalance] where exists(file) {
            moves.append(FileMove(from: file, to: history.appendingPathComponent(file.lastPathComponent)))
        }
        return moves
    }

    /// The registry to start with, in order of preference: the saved one;
    /// the legacy session migrated into a first account (so upgrading needs
    /// no new sign-in); account folders found on disk without a registry;
    /// otherwise empty.
    public static func loadOrMigrate(files: AccountFiles,
                                     makeID: (AccountRegistry) -> String = { $0.makeID() }) -> AccountRegistry {
        if let saved = files.load() { return saved }
        let fm = FileManager.default

        let id = makeID(AccountRegistry())
        let moves = migrationMoves(files: files, id: id) { fm.fileExists(atPath: $0.path) }
        if !moves.isEmpty {
            for move in moves {
                try? fm.createDirectory(at: move.to.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? fm.moveItem(at: move.from, to: move.to)
            }
            let registry = AccountRegistry().adding(Account(id: id))
            files.save(registry)
            return registry
        }

        let orphans = ((try? fm.contentsOfDirectory(atPath: files.accountsRoot.path)) ?? [])
            .filter { !$0.hasPrefix(".") }
            .sorted()
        guard !orphans.isEmpty else { return AccountRegistry() }
        let adopted = orphans.reduce(AccountRegistry()) { $0.adding(Account(id: $1), activate: false) }
        files.save(adopted)
        return adopted
    }
}
```

- [ ] **Step 4: Run all tests**

Run: `swift test 2>&1 | grep -E "Executed|error:" | tail -3`
Expected: all pass.

- [ ] **Step 5: Commit**

```bash
git add Sources/HiggsfieldUsageCore/Accounts.swift Tests/HiggsfieldUsageCoreTests/AccountsTests.swift
git commit -m "feat: account registry, per-account storage and legacy migration"
```

---

### Task 4: Snapshot fields

**Files:**
- Replace: `Tests/HiggsfieldUsageCoreTests/SnapshotTests.swift`
- Replace: `Sources/HiggsfieldUsageCore/Snapshot.swift`

- [ ] **Step 1: Write the failing tests**

<!-- file: Tests/HiggsfieldUsageCoreTests/SnapshotTests.swift -->
```swift
import XCTest
@testable import HiggsfieldUsageCore

final class SnapshotTests: XCTestCase {
    private func makeSnapshot(credits: Double = 2451.5) -> CreditsSnapshot {
        CreditsSnapshot(
            credits: credits, plan: "creator",
            topModels: [CreditsSnapshot.Model(name: "Nano Banana Pro", credits: 486, generations: 243)],
            windowLabel: "7d", warnBelow: 500,
            updatedAt: Date(timeIntervalSince1970: 1_785_239_275), error: nil)
    }

    private func tempDir() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("hf-snap-\(UUID().uuidString)", isDirectory: true)
    }

    func testDiskRoundtrip() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("credits-snapshot.json")

        SharedStore.write(makeSnapshot(), to: url)
        let back = try XCTUnwrap(SharedStore.read(from: url))
        XCTAssertEqual(back.credits, 2451.5)
        XCTAssertEqual(back.plan, "creator")
        XCTAssertEqual(back.topModels.first?.generations, 243)
        XCTAssertEqual(back.updatedAt, Date(timeIntervalSince1970: 1_785_239_275))
    }

    func testNewFieldsRoundtrip() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("credits-snapshot.json")
        var snap = makeSnapshot()
        snap.todaySpent = 0.25
        snap.runwayDays = 2.4
        snap.ringFraction = 0.02
        snap.accountLabel = "renelt"

        SharedStore.write(snap, to: url)
        let back = try XCTUnwrap(SharedStore.read(from: url))
        XCTAssertEqual(back.todaySpent, 0.25)
        XCTAssertEqual(back.runwayDays, 2.4)
        XCTAssertEqual(back.ringFraction, 0.02)
        XCTAssertEqual(back.accountLabel, "renelt")
    }

    func testSnapshotFromOlderBuildStillDecodes() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("credits-snapshot.json")
        let legacy = #"{"credits":11.78,"plan":"creator","topModels":[],"windowLabel":"All","warnBelow":500,"updatedAt":"2026-10-12T10:52:39Z"}"#
        try Data(legacy.utf8).write(to: url)

        let back = try XCTUnwrap(SharedStore.read(from: url))
        XCTAssertEqual(back.credits, 11.78)
        XCTAssertNil(back.todaySpent)
        XCTAssertNil(back.runwayDays)
        XCTAssertNil(back.ringFraction)
        XCTAssertNil(back.accountLabel)
    }

    func testWriteCreatesMissingDirectory() {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("credits-snapshot.json")

        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.path))
        SharedStore.write(makeSnapshot(), to: url)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
    }

    func testWriteOverwrites() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("credits-snapshot.json")

        SharedStore.write(makeSnapshot(credits: 100), to: url)
        SharedStore.write(makeSnapshot(credits: 42), to: url)
        XCTAssertEqual(try XCTUnwrap(SharedStore.read(from: url)).credits, 42)
    }

    func testReadMissingFileReturnsNil() {
        let url = tempDir().appendingPathComponent("credits-snapshot.json")
        XCTAssertNil(SharedStore.read(from: url))
    }

    func testReadCorruptFileReturnsNil() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("credits-snapshot.json")
        try Data("not json".utf8).write(to: url)

        XCTAssertNil(SharedStore.read(from: url))
    }

    func testSnapshotURLLivesInContainer() {
        XCTAssertEqual(SharedStore.snapshotURL.lastPathComponent, "credits-snapshot.json")
        XCTAssertEqual(SharedStore.snapshotURL.deletingLastPathComponent().path,
                       SharedStore.containerURL.path)
    }
}
```

- [ ] **Step 2: Run to verify failure**

Run: `swift test --filter SnapshotTests 2>&1 | tail -5`
Expected: compile error `value of type 'CreditsSnapshot' has no member 'todaySpent'`.

- [ ] **Step 3: Implement**

<!-- file: Sources/HiggsfieldUsageCore/Snapshot.swift -->
```swift
import Foundation

// Written by the main app after every fetch, read by the WidgetKit extension
// through the shared App Group container.

public let appGroupID = "group.com.higgsfield.usage-widget"

public struct CreditsSnapshot: Codable {
    public struct Model: Codable {
        public var name: String
        public var credits: Double
        public var generations: Int
        public init(name: String, credits: Double, generations: Int) {
            self.name = name
            self.credits = credits
            self.generations = generations
        }
    }

    public var credits: Double
    public var plan: String
    public var topModels: [Model]
    public var windowLabel: String
    public var warnBelow: Double
    public var updatedAt: Date
    public var error: String?
    // Added with the redesign. Optional, so a snapshot written by an older
    // build still decodes until the app writes the next one.
    public var todaySpent: Double?
    public var runwayDays: Double?
    public var ringFraction: Double?
    public var accountLabel: String?

    public init(credits: Double, plan: String, topModels: [Model], windowLabel: String,
                warnBelow: Double, updatedAt: Date, error: String?,
                todaySpent: Double? = nil, runwayDays: Double? = nil,
                ringFraction: Double? = nil, accountLabel: String? = nil) {
        self.credits = credits
        self.plan = plan
        self.topModels = topModels
        self.windowLabel = windowLabel
        self.warnBelow = warnBelow
        self.updatedAt = updatedAt
        self.error = error
        self.todaySpent = todaySpent
        self.runwayDays = runwayDays
        self.ringFraction = ringFraction
        self.accountLabel = accountLabel
    }

    public static let placeholder = CreditsSnapshot(
        credits: 2451, plan: "creator",
        topModels: [
            Model(name: "Seedance 2.5", credits: 486, generations: 12),
            Model(name: "Nano Banana Pro", credits: 240, generations: 120),
            Model(name: "Kling 3.0", credits: 180, generations: 9),
        ],
        windowLabel: "7D", warnBelow: 500, updatedAt: Date(), error: nil,
        todaySpent: 42, runwayDays: 18, ringFraction: 0.62, accountLabel: "studio")
}

public enum SharedStore {
    /// `containerURL(...)` works when the calling binary carries the app-group
    /// entitlement (the sandboxed widget); the non-sandboxed main app falls
    /// back to the literal path, which is the same folder.
    public static var containerURL: URL {
        if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) {
            return url
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Group Containers/\(appGroupID)", isDirectory: true)
    }

    public static var snapshotURL: URL { containerURL.appendingPathComponent("credits-snapshot.json") }

    private static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }
    private static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    public static func write(_ snapshot: CreditsSnapshot) {
        write(snapshot, to: snapshotURL)
    }

    public static func read() -> CreditsSnapshot? {
        read(from: snapshotURL)
    }

    /// URL-taking variants exist so the disk path is testable without writing
    /// into the real App Group container.
    static func write(_ snapshot: CreditsSnapshot, to url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        guard let data = try? encoder.encode(snapshot) else { return }
        try? data.write(to: url, options: .atomic)
    }

    static func read(from url: URL) -> CreditsSnapshot? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? decoder.decode(CreditsSnapshot.self, from: data)
    }
}
```

- [ ] **Step 4: Run all tests**

Run: `swift test 2>&1 | grep -E "Executed|error:" | tail -3`
Expected: all pass.

- [ ] **Step 5: Commit**

```bash
git add Sources/HiggsfieldUsageCore/Snapshot.swift Tests/HiggsfieldUsageCoreTests/SnapshotTests.swift
git commit -m "feat: widget snapshot carries today, runway, ring and account"
```

---

### Task 5: Fonts

**Files:**
- Create: `Fonts/Inter-Variable.ttf`, `Fonts/IBMPlexMono-Regular.ttf`, `Fonts/IBMPlexMono-Medium.ttf`, `Fonts/LICENSE-Inter.txt`, `Fonts/LICENSE-IBMPlexMono.txt`

User approved downloading these (OFL-licensed, Google Fonts repository).

- [ ] **Step 1: Download into a fresh directory, then copy into `Fonts/`**

```bash
DL="$SCRATCH/fonts-dl"; mkdir -p "$DL"
curl -fsSL -o "$DL/Inter-Variable.ttf" "https://github.com/google/fonts/raw/main/ofl/inter/Inter%5Bopsz,wght%5D.ttf"
curl -fsSL -o "$DL/LICENSE-Inter.txt" "https://github.com/google/fonts/raw/main/ofl/inter/OFL.txt"
curl -fsSL -o "$DL/IBMPlexMono-Regular.ttf" "https://github.com/google/fonts/raw/main/ofl/ibmplexmono/IBMPlexMono-Regular.ttf"
curl -fsSL -o "$DL/IBMPlexMono-Medium.ttf" "https://github.com/google/fonts/raw/main/ofl/ibmplexmono/IBMPlexMono-Medium.ttf"
curl -fsSL -o "$DL/LICENSE-IBMPlexMono.txt" "https://github.com/google/fonts/raw/main/ofl/ibmplexmono/OFL.txt"
file "$DL"/*.ttf
```
Expected: three `TrueType Font data` lines.

- [ ] **Step 2: Verify family and PostScript names match `UI/Theme.swift`**

Run a Swift snippet (scratchpad) that prints `CTFontManagerCreateFontDescriptorsFromURL` family/PostScript names.
Expected: family `Inter`; PostScript `IBMPlexMono` and `IBMPlexMono-Medium`. If they differ, update the name constants in `UI/Theme.swift`.

- [ ] **Step 3: Copy and commit**

```bash
mkdir -p Fonts && cp "$DL"/* Fonts/
git add Fonts
git commit -m "chore: bundle Inter and IBM Plex Mono (OFL)"
```

---

### Task 6: App layer

**Files:** create `UI/Theme.swift`, `UI/Components.swift`, `UI/CreditRing.swift`, `UI/StatTiles.swift`, `UI/ModelSpend.swift`, `UI/AccountChip.swift`, `UI/SetupCards.swift`, `UI/PanelView.swift`, `UI/SettingsView.swift`, `Panel.swift`, `CLI.swift`, `Session.swift`, `MenuBarController.swift`; replace `AppSupport.swift`, `Store.swift`, `main.swift`, `build.sh`; delete `Views.swift`.

The app layer has no unit-test target (AppKit/SwiftUI, compiled by `build.sh`); verification is the build plus the manual checks in Task 8.

- [ ] **Step 1: Theme**

<!-- file: UI/Theme.swift -->
```swift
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
```

- [ ] **Step 2: Components**

<!-- file: UI/Components.swift -->
```swift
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
```

- [ ] **Step 3: Ring, tiles, model spend**

<!-- file: UI/CreditRing.swift -->
```swift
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
                .stroke(HF.surface, lineWidth: Self.stroke)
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
```

<!-- file: UI/StatTiles.swift -->
```swift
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
```

<!-- file: UI/ModelSpend.swift -->
```swift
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
```

- [ ] **Step 4: Account chip and menu**

<!-- file: UI/AccountChip.swift -->
```swift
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
```

- [ ] **Step 5: Setup cards**

<!-- file: UI/SetupCards.swift -->
```swift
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
```

- [ ] **Step 6: Panel view**

<!-- file: UI/PanelView.swift -->
```swift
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
```

- [ ] **Step 7: Settings window**

<!-- file: UI/SettingsView.swift -->
```swift
import AppKit
import SwiftUI

final class SettingsWindowController {
    private var window: NSWindow?
    private let store: CreditsStore
    private let onSave: (AppConfig) -> Void

    init(store: CreditsStore, onSave: @escaping (AppConfig) -> Void) {
        self.store = store
        self.onSave = onSave
    }

    func show() {
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate()
            return
        }
        let view = SettingsView(config: store.config, store: store) { [weak self] config in
            self?.onSave(config)
            self?.window?.close()
            self?.window = nil
        }
        let w = NSWindow(contentViewController: NSHostingController(rootView: view))
        w.title = store.t("settings.window_title")
        w.styleMask = [.titled, .closable, .fullSizeContentView]
        w.titlebarAppearsTransparent = true
        w.appearance = NSAppearance(named: .darkAqua)
        w.backgroundColor = NSColor(HF.page)
        w.isReleasedWhenClosed = false
        w.center()
        w.makeKeyAndOrderFront(nil)
        NSApp.activate()
        window = w
    }
}

struct SettingsView: View {
    @ObservedObject var store: CreditsStore
    @State private var refreshMinutes: Double
    @State private var warnBelow: Double
    @State private var autoStart: Bool
    @State private var autoStartError: String?
    @State private var language: Lang
    let onSave: (AppConfig) -> Void

    init(config: AppConfig, store: CreditsStore, onSave: @escaping (AppConfig) -> Void) {
        self.store = store
        _refreshMinutes = State(initialValue: config.refreshInterval / 60.0)
        _warnBelow = State(initialValue: config.warnBelowCredits)
        _autoStart = State(initialValue: LoginItem.isEnabled)
        _language = State(initialValue: Lang(rawValue: config.language) ?? .en)
        self.onSave = onSave
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                BrandMark(height: 18)
                Text(store.t("settings.title"))
                    .font(HFFont.ui(18, .semibold))
                    .foregroundStyle(HF.textPrimary)
            }
            .padding(.top, 26)
            .padding(.bottom, 4)

            section {
                HStack {
                    title(store.t("settings.language"))
                    Spacer()
                    PillSwitch(options: Lang.allCases.map { PillOption(value: $0, label: $0.displayName) },
                               selection: $language)
                }
            }

            section {
                HStack {
                    title(store.t("settings.interval"))
                    Spacer()
                    value("\(Int(refreshMinutes)) \(store.t("settings.min"))")
                }
                Slider(value: $refreshMinutes, in: 1...15, step: 1)
                    .tint(HF.lime)
            }

            section {
                HStack {
                    title(store.t("settings.warn"))
                    Spacer()
                    value(CreditFormat.credits(warnBelow, locale: store.locale), color: HF.danger)
                }
                Slider(value: $warnBelow, in: 0...2000, step: 50)
                    .tint(HF.lime)
                hint(store.t("settings.warn_hint"))
            }

            section {
                Toggle(isOn: $autoStart) {
                    VStack(alignment: .leading, spacing: 2) {
                        title(store.t("settings.autostart"))
                        hint(store.t("settings.autostart_hint"))
                    }
                }
                .toggleStyle(.switch)
                .tint(HF.lime)
                .onChange(of: autoStart) { _, newValue in
                    do {
                        try LoginItem.set(newValue)
                        autoStartError = nil
                    } catch {
                        autoStart = LoginItem.isEnabled
                        autoStartError = error.localizedDescription
                    }
                }
                if let err = autoStartError {
                    Text(err)
                        .font(HFFont.ui(11))
                        .foregroundStyle(HF.danger)
                }
            }

            HStack {
                hint(store.t("settings.data_source"))
                Spacer()
                Button(store.t("settings.save"), action: save)
                    .buttonStyle(HFPrimaryButtonStyle())
                    .frame(width: 130)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 6)
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 22)
        .frame(width: 440)
        .background(HF.page)
        .environment(\.colorScheme, .dark)
        .onChange(of: language) { _, newLang in
            store.language = newLang
        }
    }

    private func save() {
        var config = store.config
        config.refreshInterval = refreshMinutes * 60
        config.warnBelowCredits = warnBelow
        config.language = language.rawValue
        config.save()
        onSave(config)
    }

    private func section<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8, content: content)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .hfCard()
    }

    private func title(_ text: String) -> some View {
        Text(text)
            .font(HFFont.ui(13, .medium))
            .foregroundStyle(HF.textPrimary)
    }

    private func value(_ text: String, color: Color = HF.textPrimary) -> some View {
        Text(text)
            .font(HFFont.mono(13))
            .foregroundStyle(color)
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(HFFont.ui(11))
            .foregroundStyle(HF.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
```

- [ ] **Step 8: Panel window**

<!-- file: Panel.swift -->
```swift
import AppKit
import SwiftUI

/// Borderless window for the panel. NSPopover would be less code, but macOS
/// 26 renders popovers as glass and tints what sits on them — Higgsfield's
/// graphite would turn into a blue-grey smear.
final class FloatingPanel: NSPanel {
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: HF.panelWidth, height: 420),
                   styleMask: [.borderless],
                   backing: .buffered,
                   defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .statusBar
        isMovable = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
    }

    // Borderless windows refuse key status by default; the pill switch and
    // Esc need it.
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Shows, anchors and dismisses the panel.
final class PanelController: NSObject, NSWindowDelegate {
    private let panel = FloatingPanel()
    private var monitors: [Any] = []
    private var topLeft = NSPoint.zero
    private var lastClosed = Date.distantPast

    /// Returns true when it consumed Esc (e.g. by closing the account menu).
    var onEscape: (() -> Bool)?
    var onClose: (() -> Void)?

    var isVisible: Bool { panel.isVisible }

    /// A click on the status item while the panel is open can arrive after
    /// the outside-click handling already closed it; without this grace
    /// period that same click would reopen it at once.
    var closedJustNow: Bool { Date().timeIntervalSince(lastClosed) < 0.3 }

    override init() {
        super.init()
        panel.delegate = self
    }

    func show<Content: View>(_ content: Content, below anchor: NSRect?) {
        let hosting = NSHostingView(rootView: content)
        panel.contentView = hosting
        let size = hosting.fittingSize
        topLeft = Self.topLeft(for: size, below: anchor)
        panel.setContentSize(size)
        panel.setFrameTopLeftPoint(topLeft)
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        let panel = self.panel
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.14
            panel.animator().alphaValue = 1
        }
        startMonitors()
    }

    func close() {
        guard panel.isVisible else { return }
        stopMonitors()
        lastClosed = Date()
        panel.orderOut(nil)
        // Drop the SwiftUI tree so the next open starts fresh and the ring
        // animates in again.
        panel.contentView = nil
        onClose?()
    }

    /// Centred under the anchor, kept on screen with a margin. Without an
    /// anchor: top right of the main screen, where status items live.
    static func topLeft(for size: NSSize, below anchor: NSRect?) -> NSPoint {
        let screen = anchor.flatMap { a in
            NSScreen.screens.first { $0.frame.contains(NSPoint(x: a.midX, y: a.midY)) }
        } ?? NSScreen.main ?? NSScreen.screens[0]
        let visible = screen.visibleFrame
        let margin: CGFloat = 8
        let gap: CGFloat = 6
        let centreX = anchor?.midX ?? (visible.maxX - size.width / 2 - margin)
        let x = min(max(centreX - size.width / 2, visible.minX + margin), visible.maxX - size.width - margin)
        let top = min(anchor?.minY ?? visible.maxY, visible.maxY) - gap
        return NSPoint(x: x, y: top)
    }

    // MARK: NSWindowDelegate

    /// SwiftUI resizes the window from its bottom edge; pin the top so the
    /// panel grows down from the menu bar instead of up into it.
    func windowDidResize(_ notification: Notification) {
        guard panel.isVisible else { return }
        panel.setFrameTopLeftPoint(topLeft)
        panel.invalidateShadow()
    }

    func windowDidResignKey(_ notification: Notification) {
        close()
    }

    // MARK: Monitors

    private func startMonitors() {
        stopMonitors()
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            self?.close()
        }) {
            monitors.append(m)
        }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            guard let self, self.panel.isKeyWindow, event.keyCode == 53 else { return event } // 53 = Esc
            if self.onEscape?() != true { self.close() }
            return nil
        }) {
            monitors.append(m)
        }
    }

    private func stopMonitors() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
    }
}
```

- [ ] **Step 9: CLI runner and installer**

<!-- file: CLI.swift -->
```swift
import Foundation

/// Finds node-based binaries for a GUI app, which inherits launchd's PATH and
/// therefore sees none of the Homebrew or version-manager prefixes a shell
/// would. Hits are cached because lookups run on every refresh; misses are not,
/// so installing the CLI in a terminal is picked up without a restart.
enum NodeToolchain {
    private static var cache: [String: String] = [:]

    /// npm can be pointed at any global prefix (`npm config set prefix`), which
    /// no fixed list can predict — so after an install we ask npm where it put
    /// things and remember that directory across launches.
    static var learnedBinDirectory: String? {
        get { UserDefaults.standard.string(forKey: "npmGlobalBin") }
        set { UserDefaults.standard.set(newValue, forKey: "npmGlobalBin") }
    }

    static func locate(_ tool: String) -> String? {
        let fm = FileManager.default
        if let hit = cache[tool], fm.isExecutableFile(atPath: hit) { return hit }
        let hit = searchDirectories()
            .lazy
            .map { "\($0)/\(tool)" }
            .first { fm.isExecutableFile(atPath: $0) }
        // Assigning nil removes the key, so only hits stay cached.
        cache[tool] = hit
        return hit
    }

    static func forgetCachedPaths() { cache.removeAll() }

    private static func searchDirectories() -> [String] {
        let fm = FileManager.default
        var dirs = CLIInstall.binDirectories(home: fm.homeDirectoryForCurrentUser.path) { root in
            (try? fm.contentsOfDirectory(atPath: root)) ?? []
        }
        if let learned = learnedBinDirectory { dirs.insert(learned, at: 0) }
        return dirs
    }

    /// PATH for spawning node-based tools: the directory node actually lives in
    /// first, since a CLI resolved under nvm cannot run against a PATH that
    /// only knows Homebrew.
    static func searchPath(base: String?) -> String {
        var dirs: [String] = []
        if let node = locate("node") {
            dirs.append((node as NSString).deletingLastPathComponent)
        }
        if let learned = learnedBinDirectory { dirs.append(learned) }
        dirs += CLIInstall.systemBinDirectories
        dirs.append(base ?? "/usr/bin:/bin")
        return dirs.joined(separator: ":")
    }
}

/// The `higgsfield` CLI, run against one account's private home.
///
/// The CLI derives its credential path from `$HOME` and rotates the refresh
/// token on every use. Two parties sharing one credentials file — two
/// accounts, or the app and a terminal — would keep invalidating each other,
/// after which the CLI deletes the file outright. So every account gets its
/// own home and nothing here ever touches the user's real one.
final class HiggsfieldCLI {
    let home: URL

    init(home: URL) {
        self.home = home
    }

    static func find() -> String? {
        NodeToolchain.locate("higgsfield")
    }

    enum CLIError: LocalizedError {
        case missing
        case failed(String)
        var errorDescription: String? {
            switch self {
            case .missing: return "error.cli_missing"
            case .failed(let msg): return msg
            }
        }
    }

    // MARK: Sign-in

    /// `auth login` opens a browser and blocks until the OAuth loopback
    /// callback arrives. Run from a terminal, closing that terminal sends
    /// SIGHUP and the token is never written. Owning the process here avoids
    /// that: the app outlives the browser round-trip.
    private var loginProcess: Process?
    var isLoggingIn: Bool { loginProcess?.isRunning ?? false }

    /// Fails the login after this long so a closed browser tab cannot leave
    /// the UI spinning forever.
    static let loginTimeout: TimeInterval = 300

    func login(completion: @escaping (Result<Void, Error>) -> Void) {
        guard !isLoggingIn else { return }
        guard let bin = Self.find() else {
            completion(.failure(CLIError.missing))
            return
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: bin)
        p.arguments = ["auth", "login", "--no-color"]
        p.environment = environment()
        let err = Pipe()
        p.standardOutput = Pipe()
        p.standardError = err
        do {
            try p.run()
        } catch {
            completion(.failure(error))
            return
        }
        loginProcess = p

        let deadline = DispatchTime.now() + Self.loginTimeout
        DispatchQueue.global().asyncAfter(deadline: deadline) { [weak p] in
            guard let p, p.isRunning else { return }
            p.terminate()
        }

        DispatchQueue.global().async { [weak self] in
            let errData = err.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            self?.loginProcess = nil
            if p.terminationStatus == 0 {
                completion(.success(()))
                return
            }
            let msg = String(data: errData, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            completion(.failure(CLIError.failed(msg.isEmpty ? "error.login_failed" : msg)))
        }
    }

    func cancelLogin() {
        loginProcess?.terminate()
        loginProcess = nil
    }

    private func environment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = NodeToolchain.searchPath(base: env["PATH"])
        let configDir = home.appendingPathComponent(".config/higgsfield", isDirectory: true)
        try? FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
        env["HOME"] = home.path
        return env
    }

    // MARK: Workspace selection

    /// Credits are billed per workspace, so the CLI refuses `account status`
    /// until one is picked. A freshly added account arrives with nothing
    /// selected.
    func listWorkspaces(completion: @escaping (Result<[Workspace], Error>) -> Void) {
        run(["workspace", "list"]) { result in
            completion(result.flatMap { data in
                Result { try WorkspaceState.list(from: data) }
            })
        }
    }

    /// `set` and `unset` answer with a confirmation line rather than JSON, so
    /// only the exit status carries meaning.
    func selectWorkspace(id: String, completion: @escaping (Result<Void, Error>) -> Void) {
        run(["workspace", "set", id]) { completion($0.map { _ in () }) }
    }

    /// Clears the selection, which bills against the personal account — the
    /// CLI's own suggested remedy for accounts that have no workspace.
    func usePersonalAccount(completion: @escaping (Result<Void, Error>) -> Void) {
        run(["workspace", "unset"]) { completion($0.map { _ in () }) }
    }

    // MARK: Commands

    /// Runs `higgsfield <args> --json --no-color` off the main thread.
    /// Completion fires on a background queue — callers hop to main.
    func run(_ args: [String], completion: @escaping (Result<Data, Error>) -> Void) {
        guard let bin = Self.find() else {
            completion(.failure(CLIError.missing))
            return
        }
        let env = environment()
        DispatchQueue.global().async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: bin)
            p.arguments = args + ["--json", "--no-color"]
            p.environment = env
            let out = Pipe()
            let err = Pipe()
            p.standardOutput = out
            p.standardError = err
            do {
                try p.run()
            } catch {
                completion(.failure(error))
                return
            }
            // Read to EOF BEFORE waitUntilExit — the reverse order can deadlock
            // once output exceeds the 64 KB pipe buffer.
            let data = out.fileHandleForReading.readDataToEndOfFile()
            let errData = err.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            if p.terminationStatus != 0 {
                // The CLI reports failures on stderr, but falling back to
                // stdout costs nothing and matters: the message decides which
                // recovery card is shown, and an empty one would route every
                // failure to the sign-in card.
                let streams = [errData, data].compactMap {
                    String(data: $0, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                let msg = streams.first { !$0.isEmpty } ?? ""
                completion(.failure(CLIError.failed(msg.isEmpty ? "error.auth" : msg)))
                return
            }
            completion(.success(data))
        }
    }
}

/// One-click `npm install -g @higgsfield/cli`. Unlike CLI calls this keeps
/// the real `$HOME`, so npm honours the user's own registry config and cache.
final class CLIInstaller {
    enum Outcome: Equatable {
        case installed
        /// No npm on the machine at all, so there is nothing to install with.
        case nodeMissing
        case failed(CLIInstall.Failure)
    }

    private var process: Process?
    var isInstalling: Bool { process?.isRunning ?? false }

    /// A cold npm install of a scoped package runs well under a minute; past
    /// that it is hanging on a stalled registry connection.
    static let timeout: TimeInterval = 240

    func install(completion: @escaping (Outcome) -> Void) {
        guard !isInstalling else { return }
        guard let npm = NodeToolchain.locate("npm") else {
            completion(.nodeMissing)
            return
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: npm)
        p.arguments = CLIInstall.installArguments
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = NodeToolchain.searchPath(base: env["PATH"])
        p.environment = env
        let err = Pipe()
        p.standardOutput = Pipe()
        p.standardError = err
        do {
            try p.run()
        } catch {
            completion(.failed(.other(error.localizedDescription)))
            return
        }
        process = p

        let deadline = DispatchTime.now() + Self.timeout
        DispatchQueue.global().asyncAfter(deadline: deadline) { [weak p] in
            guard let p, p.isRunning else { return }
            p.terminate()
        }

        DispatchQueue.global().async { [weak self] in
            // Read to EOF before waiting — npm is chatty enough to fill the pipe.
            let errData = err.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            self?.process = nil
            let stderr = String(data: errData, encoding: .utf8) ?? ""

            guard p.terminationStatus == 0 else {
                completion(.failed(CLIInstall.classify(stderr)))
                return
            }
            NodeToolchain.forgetCachedPaths()
            if HiggsfieldCLI.find() != nil {
                completion(.installed)
                return
            }
            // Installed, but into no directory we search: a custom prefix.
            // Ask npm and remember the answer.
            NodeToolchain.learnedBinDirectory = Self.npmGlobalBin(npm: npm, env: env)
            NodeToolchain.forgetCachedPaths()
            completion(HiggsfieldCLI.find() != nil ? .installed : .failed(.other(CLIInstall.summarize(stderr))))
        }
    }

    /// `npm prefix -g` prints the global prefix; binaries land in its `bin`.
    private static func npmGlobalBin(npm: String, env: [String: String]) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: npm)
        p.arguments = ["prefix", "-g"]
        p.environment = env
        let out = Pipe()
        p.standardOutput = out
        p.standardError = Pipe()
        guard (try? p.run()) != nil else { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0,
              let prefix = String(data: data, encoding: .utf8)?
                  .trimmingCharacters(in: .whitespacesAndNewlines),
              !prefix.isEmpty
        else { return nil }
        return "\(prefix)/bin"
    }
}
```

- [ ] **Step 10: App support (l10n, config, assets)**

<!-- file: AppSupport.swift -->
```swift
import AppKit
import ServiceManagement

// MARK: - Login Item

enum LoginItem {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }
    static func set(_ enabled: Bool) throws {
        let svc = SMAppService.mainApp
        if enabled {
            if svc.status != .enabled { try svc.register() }
        } else {
            if svc.status == .enabled { try svc.unregister() }
        }
    }
}

// MARK: - Assets

enum AppAssets {
    /// The Higgsfield glyph as a vector PDF, so it stays crisp at any menu bar
    /// or Retina scale. Loaded once; nil if the resource is missing from the
    /// bundle, in which case callers fall back to an SF Symbol.
    static let logo: NSImage? = {
        guard let url = Bundle.main.url(forResource: "MenuBarIcon", withExtension: "pdf") else { return nil }
        return NSImage(contentsOf: url)
    }()

    /// Menu bar glyphs sit around 15pt in a 22pt bar. Template mode lets macOS
    /// invert it for light/dark menu bars instead of us guessing.
    static func menuBarIcon(height: CGFloat = 15, badged: Bool = false) -> NSImage? {
        guard let img = logo?.copy() as? NSImage else { return nil }
        let aspect = img.size.height > 0 ? img.size.width / img.size.height : 1
        img.size = NSSize(width: height * aspect, height: height)
        img.isTemplate = true
        return badged ? withBadge(img) : img
    }

    /// The glyph with a solid dot at its top-right corner, still a template:
    /// the menu bar on macOS 26 hides any status item that carries colour.
    private static func withBadge(_ glyph: NSImage) -> NSImage {
        let dot: CGFloat = 6
        let size = NSSize(width: glyph.size.width + dot / 2, height: glyph.size.height)
        let badged = NSImage(size: size, flipped: false) { _ in
            glyph.draw(in: NSRect(origin: .zero, size: glyph.size))
            let ring = NSRect(x: size.width - dot - 1, y: size.height - dot - 1, width: dot + 2, height: dot + 2)
            // Punch a gap around the dot so it reads as a badge, not a blob.
            NSGraphicsContext.current?.compositingOperation = .clear
            NSBezierPath(ovalIn: ring).fill()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            NSColor.black.setFill()
            NSBezierPath(ovalIn: ring.insetBy(dx: 1, dy: 1)).fill()
            return true
        }
        badged.isTemplate = true
        return badged
    }
}

// MARK: - Localization

enum Lang: String, CaseIterable, Identifiable {
    case en, de
    var id: String { rawValue }
    var displayName: String {
        switch self { case .en: return "English"; case .de: return "Deutsch" }
    }
    var localeIdentifier: String {
        switch self { case .en: return "en_US"; case .de: return "de_DE" }
    }
}

enum L10n {
    static let strings: [String: [Lang: String]] = [
        "app.name":                [.en: "Higgsfield Usage", .de: "Higgsfield Usage"],
        "label.credits":           [.en: "Credits", .de: "Credits"],
        "label.updated":           [.en: "Updated %@", .de: "Aktualisiert %@"],
        "label.stale":             [.en: "As of %@", .de: "Stand %@"],
        "label.loading":           [.en: "Loading credits…", .de: "Lade Credits…"],
        "label.no_data":           [.en: "No spend in this window", .de: "Kein Verbrauch in diesem Zeitraum"],
        "label.coverage":          [.en: "History starts %@ — shorter than this window", .de: "Verlauf beginnt %@ — kürzer als dieser Zeitraum"],
        "label.stale_breakdown":   [.en: "Couldn't refresh model spend — showing the last known figures.", .de: "Model-Verbrauch nicht aktualisiert — zeigt den letzten Stand."],
        "section.models":          [.en: "Spend by model", .de: "Verbrauch nach Modell"],
        "tile.today":              [.en: "Today", .de: "Heute"],
        "tile.week":               [.en: "7 days", .de: "7 Tage"],
        "tile.runway":             [.en: "Runway", .de: "Reicht"],
        "runway.under_day":        [.en: "<1 day", .de: "<1 Tag"],
        "runway.day":              [.en: "~%d day", .de: "~%d Tag"],
        "runway.days":             [.en: "~%d days", .de: "~%d Tage"],
        "runway.over":             [.en: "%d+ days", .de: "%d+ Tage"],
        "window.7d":               [.en: "7D", .de: "7T"],
        "window.30d":              [.en: "30D", .de: "30T"],
        "window.all":              [.en: "All", .de: "Alle"],
        "action.refresh":          [.en: "Refresh", .de: "Aktualisieren"],
        "action.settings":         [.en: "Settings", .de: "Einstellungen"],
        "action.quit":             [.en: "Quit", .de: "Beenden"],
        "account.add":             [.en: "Add account", .de: "Account hinzufügen"],
        "account.hint":            [.en: "Uses whoever is signed in to higgsfield.ai in your browser — switch accounts there first.", .de: "Nimmt den Account, der im Browser bei higgsfield.ai eingeloggt ist — dort vorher wechseln."],
        "account.signout":         [.en: "Sign out %@", .de: "%@ abmelden"],
        "account.signout_confirm": [.en: "Click again to sign out", .de: "Nochmal klicken zum Abmelden"],
        "account.fallback":        [.en: "Account %d", .de: "Account %d"],
        "account.duplicate":       [.en: "%@ is already connected.", .de: "%@ ist bereits verbunden."],
        "settings.title":          [.en: "Settings", .de: "Einstellungen"],
        "settings.window_title":   [.en: "Higgsfield Usage – Settings", .de: "Higgsfield Usage – Einstellungen"],
        "settings.interval":       [.en: "Refresh interval", .de: "Aktualisierungs-Intervall"],
        "settings.min":            [.en: "min", .de: "Min"],
        "settings.warn":           [.en: "Warn below", .de: "Warnung unter"],
        "settings.warn_hint":      [.en: "Below this the ring turns red and the menu bar glyph gets a dot.", .de: "Darunter wird der Ring rot und das Menüleisten-Symbol bekommt einen Punkt."],
        "settings.autostart":      [.en: "Launch at login", .de: "Beim Login automatisch starten"],
        "settings.autostart_hint": [.en: "Higgsfield Usage opens at every system start", .de: "Higgsfield Usage öffnet sich bei jedem Systemstart"],
        "settings.language":       [.en: "Language", .de: "Sprache"],
        "settings.save":           [.en: "Save", .de: "Speichern"],
        "settings.data_source":    [.en: "Data via higgsfield CLI", .de: "Daten via higgsfield CLI"],
        "error.cli_missing":       [.en: "higgsfield CLI not found", .de: "higgsfield CLI nicht gefunden"],
        "error.auth":              [.en: "Not signed in", .de: "Nicht angemeldet"],
        "error.invalid_json":      [.en: "Invalid JSON from CLI", .de: "Ungültiges JSON vom CLI"],
        "error.login_failed":      [.en: "Sign-in did not complete", .de: "Anmeldung nicht abgeschlossen"],
        "auth.title":              [.en: "Not signed in", .de: "Nicht angemeldet"],
        "auth.body":               [.en: "Higgsfield Usage needs access to your Higgsfield account.", .de: "Higgsfield Usage braucht Zugriff auf dein Higgsfield-Konto."],
        "auth.button":             [.en: "Sign in to Higgsfield", .de: "Bei Higgsfield anmelden"],
        "auth.waiting_title":      [.en: "Finish in your browser", .de: "Im Browser abschließen"],
        "auth.waiting":            [.en: "Waiting for browser — finish sign-in there, then this updates on its own.", .de: "Warte auf den Browser — schließe die Anmeldung dort ab, danach aktualisiert sich das hier von selbst."],
        "auth.cancel":             [.en: "Cancel", .de: "Abbrechen"],
        "cli.title":               [.en: "One step left", .de: "Nur noch ein Schritt"],
        "cli.body":                [.en: "Higgsfield Usage reads your credits through the higgsfield CLI. Install it once and this card disappears.", .de: "Higgsfield Usage liest deine Credits über die higgsfield CLI. Einmal installieren, dann verschwindet diese Karte."],
        "cli.button":              [.en: "Install higgsfield CLI", .de: "higgsfield CLI installieren"],
        "cli.installing":          [.en: "Installing @higgsfield/cli — this takes up to a minute.", .de: "Installiere @higgsfield/cli — das dauert bis zu einer Minute."],
        "cli.retry":               [.en: "Try again", .de: "Erneut versuchen"],
        "cli.copy":                [.en: "Copy command", .de: "Befehl kopieren"],
        "cli.copied":              [.en: "Copied", .de: "Kopiert"],
        "cli.node_title":          [.en: "Node.js required", .de: "Node.js erforderlich"],
        "cli.node_body":           [.en: "The CLI ships as an npm package, so Node.js has to be installed first. Install it, then come back here.", .de: "Die CLI ist ein npm-Paket, deshalb muss zuerst Node.js installiert werden. Installieren, dann hierher zurückkommen."],
        "cli.node_button":         [.en: "Open nodejs.org", .de: "nodejs.org öffnen"],
        "cli.node_brew":           [.en: "With Homebrew instead:", .de: "Alternativ mit Homebrew:"],
        "cli.privileges":          [.en: "npm may not write to its global folder. Run this in Terminal, then try again:", .de: "npm darf nicht in seinen globalen Ordner schreiben. Führe das im Terminal aus, dann erneut versuchen:"],
        "cli.offline":             [.en: "No connection to the npm registry. Check your internet, then try again.", .de: "Keine Verbindung zur npm-Registry. Prüfe dein Internet und versuche es erneut."],
        "cli.failed":              [.en: "Install failed: %@", .de: "Installation fehlgeschlagen: %@"],
        "ws.title":                [.en: "No workspace selected", .de: "Kein Workspace ausgewählt"],
        "ws.body":                 [.en: "Credits are billed per workspace. Pick the one this widget should track.", .de: "Credits werden pro Workspace abgerechnet. Wähle den, den dieses Widget anzeigen soll."],
        "ws.button":               [.en: "Choose workspace", .de: "Workspace auswählen"],
        "ws.loading":              [.en: "Loading workspaces…", .de: "Lade Workspaces…"],
        "ws.pick":                 [.en: "Pick the workspace to track:", .de: "Wähle den Workspace zum Anzeigen:"],
        "ws.personal":             [.en: "Personal account", .de: "Persönliches Konto"],
        "ws.credits":              [.en: "%@ credits", .de: "%@ Credits"],
        "ws.failed":               [.en: "Could not load workspaces: %@", .de: "Workspaces konnten nicht geladen werden: %@"],
        "ws.retry":                [.en: "Try again", .de: "Erneut versuchen"],
    ]
}

// MARK: - Configuration

struct AppConfig: Codable {
    var refreshInterval: TimeInterval
    var warnBelowCredits: Double
    var language: String    // "en" | "de"
    var statsWindow: String // StatsWindow rawValue

    static let `default` = AppConfig(
        refreshInterval: 120,
        warnBelowCredits: 500,
        language: "en",
        statsWindow: "days7"
    )

    static var configDir: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return "\(home)/.higgsfield-usage-widget"
    }
    static var configPath: String { "\(configDir)/config.json" }

    static func load() -> AppConfig {
        if let data = FileManager.default.contents(atPath: configPath),
           let decoded = try? JSONDecoder().decode(AppConfig.self, from: data) {
            return decoded
        }
        return .default
    }

    func save() {
        try? FileManager.default.createDirectory(atPath: AppConfig.configDir, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = .prettyPrinted
        if let data = try? enc.encode(self) {
            FileManager.default.createFile(atPath: AppConfig.configPath, contents: data)
        }
    }
}

// MARK: - Edit menu

/// An accessory app has no menu bar, so ⌘C in the panel's command rows has
/// nothing to route through. A hidden main menu provides the key equivalents.
func installEditMenu(quitTitle: String) {
    let mainMenu = NSMenu()
    let appItem = NSMenuItem()
    let appMenu = NSMenu()
    appMenu.addItem(withTitle: quitTitle, action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    appItem.submenu = appMenu
    mainMenu.addItem(appItem)
    let editItem = NSMenuItem()
    let editMenu = NSMenu(title: "Edit")
    editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
    editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
    editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
    editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
    editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
    editItem.submenu = editMenu
    mainMenu.addItem(editItem)
    NSApp.mainMenu = mainMenu
}
```

- [ ] **Step 11: Store**

<!-- file: Store.swift -->
```swift
import SwiftUI
import Combine
import WidgetKit

/// Observable state: the account registry plus every figure for the active
/// account. Mutated on the main queue only.
final class CreditsStore: ObservableObject {
    // MARK: Accounts
    @Published var registry = AccountRegistry() {
        didSet { if registry != oldValue { accountFiles.save(registry) } }
    }
    @Published var isAccountMenuOpen = false
    /// A short confirmation such as "already connected".
    @Published var notice: String?

    // MARK: Active account
    @Published var credits: Double?
    @Published var plan = ""
    @Published var email = ""
    @Published var transactions: [Transaction] = []
    @Published var balancePoints: [BalancePoint] = []
    @Published var window: StatsWindow = .days7 { didSet { persistWindow() } }
    @Published var lastUpdated: Date?
    @Published var isStale = true
    @Published var breakdownStale = false
    @Published var isLoading = false
    @Published var errorMessage: String?
    @Published var needsAuth = false
    @Published var isSigningIn = false
    @Published var needsCLI = false
    @Published var isInstallingCLI = false
    @Published var cliIssue: CLIIssue?
    @Published var needsWorkspace = false
    @Published var workspaces: [Workspace] = []
    @Published var isWorkspaceBusy = false
    @Published var workspaceError: String?
    @Published var language: Lang = .en

    /// A failed install attempt, in the shape the card renders. Separate from
    /// `errorMessage` because each case has its own remedy, not just text.
    enum CLIIssue: Equatable {
        case nodeMissing
        case needsPrivileges
        case offline
        case other(String)
    }

    var config = AppConfig.load() {
        didSet { language = Lang(rawValue: config.language) ?? .en }
    }
    let accountFiles: AccountFiles
    private var history: HistoryFiles?

    init(accountFiles: AccountFiles = AccountFiles()) {
        self.accountFiles = accountFiles
    }

    // MARK: Text

    func t(_ key: String, _ args: CVarArg...) -> String {
        let template = L10n.strings[key]?[language] ?? L10n.strings[key]?[.en] ?? key
        if args.isEmpty { return template }
        return String(format: template, arguments: args)
    }

    /// CLI errors arrive either as l10n keys or as raw CLI text.
    func localized(_ raw: String) -> String {
        L10n.strings[raw] != nil ? t(raw) : raw
    }

    var locale: Locale { Locale(identifier: language.localeIdentifier) }

    func relativeTime(_ date: Date, now: Date) -> String {
        let f = RelativeDateTimeFormatter()
        f.locale = locale
        f.unitsStyle = .short
        f.dateTimeStyle = .named
        return f.localizedString(for: date, relativeTo: now)
    }

    // MARK: Accounts, derived

    func label(for account: Account) -> String {
        account.shortEmail ?? t("account.fallback", (registry.index(of: account.id) ?? 0) + 1)
    }

    func initial(for account: Account) -> String {
        String(label(for: account).prefix(1)).uppercased()
    }

    var activeLabel: String { registry.active.map(label(for:)) ?? t("auth.title") }
    var activeInitial: String { registry.active.map(initial(for:)) ?? "?" }

    // MARK: Figures, derived

    var breakdown: [ModelStat] { Aggregation.modelBreakdown(transactions, window: window) }
    var todaySpent: Double { Metrics.spentToday(transactions) }
    var weekSpent: Double { Metrics.spentLastWeek(transactions) }

    var runwayDays: Double? {
        credits.flatMap { Metrics.runwayDays(credits: $0, transactions: transactions) }
    }

    var ringFraction: Double {
        credits.map { Metrics.ringFraction(credits: $0, transactions: transactions, balances: balancePoints) } ?? 0
    }

    var runwayText: String {
        switch CreditFormat.runway(runwayDays) {
        case .unknown: return "—"
        case .underOneDay: return t("runway.under_day")
        case .days(let n): return t(n == 1 ? "runway.day" : "runway.days", n)
        case .overMonth: return t("runway.over", CreditFormat.runwayCap)
        }
    }

    var ringCaption: String {
        plan.isEmpty ? t("label.credits") : "\(t("label.credits")) · \(plan.capitalized)"
    }

    /// Shown when the selected window reaches further back than the data does,
    /// which is why 7d/30d/All can read identically on a fresh install.
    var coverageNote: String? {
        guard let c = Aggregation.coverage(transactions), c.isTruncated(for: window) else { return nil }
        let f = DateFormatter()
        f.locale = locale
        f.dateFormat = c.days < 1 ? "HH:mm" : "d. MMM"
        return t("label.coverage", f.string(from: c.oldest))
    }

    var menuBarTitle: String {
        guard let c = credits else { return " –" }
        return " \(Int(c.rounded()))"
    }

    var isLow: Bool {
        guard let c = credits else { return false }
        return c < config.warnBelowCredits
    }

    func windowLabel(_ w: StatsWindow) -> String {
        switch w {
        case .days7: return t("window.7d")
        case .days30: return t("window.30d")
        case .all: return t("window.all")
        }
    }

    // MARK: State transitions

    /// Points every per-account field at the active account, showing its
    /// cached figures at once (marked stale) while the refresh runs.
    func loadActive() {
        credits = nil
        plan = ""
        email = ""
        transactions = []
        balancePoints = []
        lastUpdated = nil
        isStale = true
        breakdownStale = false
        isLoading = false
        errorMessage = nil
        needsAuth = false
        needsWorkspace = false
        workspaces = []
        workspaceError = nil
        isWorkspaceBusy = false

        guard let account = registry.active else {
            history = nil
            needsAuth = true
            publishSnapshot()
            return
        }
        let files = HistoryFiles(dir: accountFiles.historyDir(for: account.id))
        history = files
        transactions = files.loadTransactions()
        balancePoints = files.loadBalance()
        credits = balancePoints.last?.credits ?? account.lastCredits
        lastUpdated = balancePoints.last?.timestamp ?? account.lastUpdated
        plan = account.plan ?? ""
        email = account.email ?? ""
    }

    func showSignedOut() {
        isLoading = false
        needsAuth = true
    }

    func apply(status: AccountStatus) {
        credits = status.credits
        plan = status.subscriptionPlanType
        email = status.email
        lastUpdated = Date()
        isStale = false
        errorMessage = nil
        needsAuth = false
        needsCLI = false
        cliIssue = nil
        needsWorkspace = false
        workspaceError = nil
        if let id = registry.activeID {
            registry = registry.updating(id, status: status, at: Date())
        }
        let pts = BalanceHistory.appendPrune(
            balancePoints,
            adding: BalancePoint(timestamp: Date(), credits: status.credits))
        balancePoints = pts
        history?.saveBalance(pts)
    }

    func apply(newTransactions: [Transaction]) {
        let merged = HistoryMerge.merge(existing: transactions, new: newTransactions)
        transactions = merged
        history?.saveTransactions(merged)
    }

    func fail(_ message: String) {
        isLoading = false
        isStale = true
        let msg = localized(message)
        // A missing CLI, an unselected workspace and an auth failure are all
        // recoverable in-app, via their own buttons — so each gets its own UI
        // state instead of a generic error box the user cannot act on.
        needsCLI = message == "error.cli_missing"
        needsWorkspace = !needsCLI && WorkspaceState.isMissingSelection(message)
        needsAuth = !needsCLI && !needsWorkspace && AuthState.isAuthFailure(message)
        errorMessage = (needsCLI || needsWorkspace || needsAuth) ? nil : msg
        if let id = registry.activeID {
            registry = registry.failing(id, message: msg)
        }
        publishSnapshot(error: msg)
    }

    // MARK: Widget snapshot

    func publishSnapshot(error: String? = nil) {
        let top = breakdown.prefix(3).map {
            CreditsSnapshot.Model(name: $0.name, credits: $0.creditsSpent, generations: $0.generations)
        }
        let hasFigures = credits != nil
        let snap = CreditsSnapshot(
            credits: credits ?? 0,
            plan: plan,
            topModels: Array(top),
            windowLabel: windowLabel(window),
            warnBelow: config.warnBelowCredits,
            updatedAt: lastUpdated ?? Date(),
            error: error,
            todaySpent: hasFigures ? todaySpent : nil,
            runwayDays: runwayDays,
            ringFraction: hasFigures ? ringFraction : nil,
            accountLabel: registry.active.map(label(for:)))
        SharedStore.write(snap)
        WidgetCenter.shared.reloadAllTimelines()
    }

    private func persistWindow() {
        config.statsWindow = window.rawValue
        config.save()
        publishSnapshot()
    }
}
```

- [ ] **Step 12: Session**

<!-- file: Session.swift -->
```swift
import Foundation

/// Every CLI round-trip the app makes, per account. Each account runs
/// against its own CLI home (see `HiggsfieldCLI`), so their sessions never
/// trample each other.
final class UsageSession {
    private let store: CreditsStore
    private let files: AccountFiles
    private let installer = CLIInstaller()
    private var clis: [String: HiggsfieldCLI] = [:]

    private var loginCLI: HiggsfieldCLI?
    private var loginAccountID: String?
    private var didCancelSignIn = false
    /// A just-created account whose browser sign-in has not finished. It is
    /// discarded again if the sign-in fails or is cancelled.
    private var pendingAccountID: String?
    private var accountBeforeAdding: String?

    /// Page size is capped at 100 by the API. A busy day can fill that in
    /// hours, which makes the 7d/30d/All windows collapse onto identical
    /// numbers — so walk the cursor until the history is deep enough to make
    /// the widest window meaningful.
    static let pageSize = 100
    static let targetHistoryDays: Double = 35
    static let maxPages = 12
    static let noticeDuration: TimeInterval = 6

    init(store: CreditsStore, files: AccountFiles) {
        self.store = store
        self.files = files
    }

    private func cli(_ id: String) -> HiggsfieldCLI {
        if let existing = clis[id] { return existing }
        let created = HiggsfieldCLI(home: files.cliHome(for: id))
        clis[id] = created
        return created
    }

    // MARK: - Refresh

    /// The active account gets its full figures; the others only their
    /// balance, which is all the account menu shows.
    func refreshAll() {
        guard let active = store.registry.active else {
            if HiggsfieldCLI.find() == nil {
                store.fail("error.cli_missing")
            } else {
                store.showSignedOut()
            }
            return
        }
        // Mid sign-in the account has no token yet; a refresh would only
        // flash a failure under the waiting card.
        if !(store.isSigningIn && loginAccountID == active.id) {
            refreshActive(active.id)
        }
        for account in store.registry.accounts where account.id != active.id {
            refreshBalance(account.id)
        }
    }

    private func refreshActive(_ id: String) {
        store.isLoading = true
        cli(id).run(["account", "status"]) { [weak self] result in
            DispatchQueue.main.async {
                // A switch while the call ran makes this answer irrelevant.
                guard let self, self.store.registry.activeID == id else { return }
                switch result {
                case .success(let data):
                    guard let status = try? APIDecode.status(from: data) else {
                        self.store.fail("error.invalid_json")
                        return
                    }
                    if self.mergeIfDuplicate(id, email: status.email) { return }
                    self.store.apply(status: status)
                    self.fetchTransactionPage(id, cursor: nil, page: 1, collected: [])
                case .failure(let error):
                    self.store.fail(error.localizedDescription)
                }
            }
        }
    }

    private func refreshBalance(_ id: String) {
        cli(id).run(["account", "status"]) { [weak self] result in
            DispatchQueue.main.async {
                guard let self, self.store.registry.index(of: id) != nil else { return }
                switch result {
                case .success(let data):
                    if let status = try? APIDecode.status(from: data) {
                        self.store.registry = self.store.registry.updating(id, status: status, at: Date())
                    }
                case .failure(let error):
                    self.store.registry = self.store.registry.failing(
                        id, message: self.store.localized(error.localizedDescription))
                }
            }
        }
    }

    /// `--cursor` takes whatever the previous page handed back; the API still
    /// treats it as a row offset, but it is passed through opaquely.
    private func fetchTransactionPage(_ id: String, cursor: String?, page: Int, collected: [Transaction]) {
        var args = ["account", "transactions", "--size", "\(Self.pageSize)"]
        if let cursor { args += ["--cursor", cursor] }

        cli(id).run(args) { [weak self] result in
            DispatchQueue.main.async {
                guard let self, self.store.registry.activeID == id else { return }
                guard case .success(let data) = result,
                      let fetched = try? APIDecode.transactionPage(from: data) else {
                    // A failed first page means no fresh breakdown at all; a
                    // failed later page just means less depth than hoped.
                    self.finishTransactions(collected, stale: collected.isEmpty)
                    return
                }

                let merged = HistoryMerge.merge(existing: collected, new: fetched.items)
                // Stop on a short page (end of history), on a page that added
                // nothing new (guards against a cursor the API ignores, which
                // would otherwise loop forever), once the history is deep
                // enough, or at the page ceiling.
                let gainedRows = merged.count > collected.count
                let deepEnough = (Aggregation.coverage(merged)?.days ?? 0) >= Self.targetHistoryDays
                // Legacy bare-array responses carry no cursor; paging only
                // continues past full pages, so their offset is page * size.
                let next = fetched.nextCursor ?? "\(page * Self.pageSize)"
                guard fetched.items.count == Self.pageSize,
                      gainedRows,
                      !deepEnough,
                      page < Self.maxPages
                else {
                    self.finishTransactions(merged, stale: false)
                    return
                }
                self.fetchTransactionPage(id, cursor: next, page: page + 1, collected: merged)
            }
        }
    }

    private func finishTransactions(_ txs: [Transaction], stale: Bool) {
        store.isLoading = false
        if !txs.isEmpty { store.apply(newTransactions: txs) }
        store.breakdownStale = stale
        store.publishSnapshot()
    }

    // MARK: - Accounts

    /// Signs in the active account again (expired session), or creates the
    /// first account when there is none.
    func signIn() {
        guard let active = store.registry.active else {
            addAccount()
            return
        }
        login(active.id)
    }

    func addAccount() {
        guard !store.isSigningIn else { return }
        let id = store.registry.makeID()
        accountBeforeAdding = store.registry.activeID
        pendingAccountID = id
        store.isAccountMenuOpen = false
        store.registry = store.registry.adding(Account(id: id))
        store.loadActive()
        login(id)
    }

    func switchAccount(to id: String) {
        store.isAccountMenuOpen = false
        guard id != store.registry.activeID, !store.isSigningIn else { return }
        store.registry = store.registry.activating(id)
        store.loadActive()
        refreshActive(id)
    }

    func signOut(_ id: String) {
        store.isAccountMenuOpen = false
        let wasActive = store.registry.activeID == id
        discard(id)
        if wasActive {
            store.loadActive()
            refreshAll()
        }
    }

    /// Owning the OAuth process here is the whole point: run from a terminal,
    /// `auth login` dies with the terminal before the callback lands.
    private func login(_ id: String) {
        guard !store.isSigningIn else { return }
        store.isSigningIn = true
        store.errorMessage = nil
        let runner = cli(id)
        loginCLI = runner
        loginAccountID = id
        runner.login { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                self.store.isSigningIn = false
                self.loginCLI = nil
                self.loginAccountID = nil
                switch result {
                case .success:
                    if self.pendingAccountID == id { self.pendingAccountID = nil }
                    self.refreshAll()
                case .failure(let error):
                    // Cancelling terminates the process, which reports
                    // failure — not worth an error box.
                    let cancelled = self.didCancelSignIn
                    self.didCancelSignIn = false
                    if self.pendingAccountID == id { self.abandonPendingAccount() }
                    guard !cancelled else { return }
                    let raw = error.localizedDescription
                    if raw == "error.cli_missing" {
                        self.store.fail(raw)
                    } else {
                        self.store.errorMessage = self.store.localized(raw)
                    }
                }
            }
        }
    }

    func cancelSignIn() {
        guard store.isSigningIn else { return }
        didCancelSignIn = true
        // The login completion then runs with a failure and cleans up.
        loginCLI?.cancelLogin()
    }

    /// An account added twice — the browser was still signed in to one that
    /// is already connected — collapses into the existing entry.
    private func mergeIfDuplicate(_ id: String, email: String) -> Bool {
        guard let existing = store.registry.existingAccount(email: email, excluding: id) else { return false }
        discard(id)
        store.registry = store.registry.activating(existing.id)
        store.loadActive()
        showNotice(store.t("account.duplicate", store.label(for: existing)))
        refreshActive(existing.id)
        return true
    }

    private func abandonPendingAccount() {
        guard let id = pendingAccountID else { return }
        pendingAccountID = nil
        discard(id)
        if let previous = accountBeforeAdding, store.registry.index(of: previous) != nil {
            store.registry = store.registry.activating(previous)
        }
        accountBeforeAdding = nil
        store.loadActive()
        refreshAll()
    }

    private func discard(_ id: String) {
        files.removeData(for: id)
        clis[id] = nil
        if pendingAccountID == id { pendingAccountID = nil }
        store.registry = store.registry.removing(id)
    }

    private func showNotice(_ text: String) {
        store.notice = text
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.noticeDuration) { [weak self] in
            guard let self, self.store.notice == text else { return }
            self.store.notice = nil
        }
    }

    // MARK: - Workspace

    /// Resolves "No workspace selected" in as few clicks as the account
    /// allows: one workspace is chosen outright, several are offered as a
    /// list, and an account with none falls back to the personal context.
    func chooseWorkspace() {
        guard let id = store.registry.activeID, !store.isWorkspaceBusy else { return }
        store.isWorkspaceBusy = true
        store.workspaceError = nil
        cli(id).listWorkspaces { [weak self] result in
            DispatchQueue.main.async {
                guard let self, self.store.registry.activeID == id else { return }
                switch result {
                case .success(let list) where list.count == 1:
                    self.pickWorkspace(list[0])
                case .success(let list) where list.isEmpty:
                    self.applyPersonalAccount(id)
                case .success(let list):
                    self.store.isWorkspaceBusy = false
                    self.store.workspaces = list
                case .failure(let error):
                    self.store.isWorkspaceBusy = false
                    self.store.workspaceError = self.store.localized(error.localizedDescription)
                }
            }
        }
    }

    func pickWorkspace(_ workspace: Workspace) {
        guard let id = store.registry.activeID else { return }
        store.isWorkspaceBusy = true
        store.workspaceError = nil
        cli(id).selectWorkspace(id: workspace.id) { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                self.store.isWorkspaceBusy = false
                switch result {
                case .success:
                    // The refresh clears needsWorkspace, which removes the card.
                    self.store.workspaces = []
                    self.refreshAll()
                case .failure(let error):
                    self.store.workspaceError = self.store.localized(error.localizedDescription)
                }
            }
        }
    }

    private func applyPersonalAccount(_ id: String) {
        cli(id).usePersonalAccount { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                self.store.isWorkspaceBusy = false
                switch result {
                case .success: self.refreshAll()
                case .failure(let error): self.store.workspaceError = self.store.localized(error.localizedDescription)
                }
            }
        }
    }

    // MARK: - CLI install

    /// On success the refresh clears `needsCLI`, which removes the card.
    func installCLI() {
        guard !store.isInstallingCLI else { return }
        store.isInstallingCLI = true
        store.cliIssue = nil
        installer.install { [weak self] outcome in
            DispatchQueue.main.async {
                guard let self else { return }
                self.store.isInstallingCLI = false
                switch outcome {
                case .installed:
                    self.store.needsCLI = false
                    self.refreshAll()
                case .nodeMissing:
                    self.store.cliIssue = .nodeMissing
                case .failed(.needsPrivileges):
                    self.store.cliIssue = .needsPrivileges
                case .failed(.offline):
                    self.store.cliIssue = .offline
                case .failed(.other(let msg)):
                    self.store.cliIssue = .other(msg)
                }
            }
        }
    }
}
```

- [ ] **Step 13: Menu bar controller and entry point**

<!-- file: MenuBarController.swift -->
```swift
import AppKit
import SwiftUI
import Combine

/// The status item, the refresh timer and the panel behind the item.
final class MenuBarController: NSObject {
    private let statusItem: NSStatusItem
    private let store: CreditsStore
    private let session: UsageSession
    private let panel = PanelController()
    private var settingsController: SettingsWindowController?
    private var refreshTimer: Timer?
    private var cancellables = Set<AnyCancellable>()

    /// Opening the panel refreshes when the figures are older than this.
    private static let staleOnOpen: TimeInterval = 60

    init(store: CreditsStore, session: UsageSession) {
        self.store = store
        self.session = session
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()

        if let btn = statusItem.button {
            btn.image = AppAssets.menuBarIcon()
                ?? NSImage(systemSymbolName: "bolt.fill", accessibilityDescription: "Higgsfield Credits")
            btn.image?.accessibilityDescription = "Higgsfield Credits"
            btn.imagePosition = .imageLeft
            btn.title = store.menuBarTitle
            btn.action = #selector(togglePanel)
            btn.target = self
        }
        panel.onEscape = { [weak store] in
            guard let store, store.isAccountMenuOpen else { return false }
            withAnimation(HF.spring) { store.isAccountMenuOpen = false }
            return true
        }
        panel.onClose = { [weak store] in store?.isAccountMenuOpen = false }

        observeStore()
        startTimer()
        session.refreshAll()
    }

    private func observeStore() {
        store.objectWillChange
            .debounce(for: .milliseconds(200), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.updateStatusItem() }
            .store(in: &cancellables)
    }

    private func updateStatusItem() {
        guard let btn = statusItem.button else { return }
        btn.title = store.menuBarTitle
        // macOS 26 drops a status item from the menu bar outright as soon as
        // it carries colour (tint or attributed text) — so the low-credit
        // warning has to be a monochrome badge instead.
        btn.image = AppAssets.menuBarIcon(badged: store.isLow) ?? btn.image
    }

    func startTimer() {
        refreshTimer?.invalidate()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: store.config.refreshInterval, repeats: true) { [weak self] _ in
            self?.session.refreshAll()
        }
    }

    // MARK: Panel

    @objc func togglePanel() {
        if panel.isVisible {
            panel.close()
            return
        }
        guard !panel.closedJustNow else { return }
        showPanel(anchor: statusAnchor(trustMouse: true))
    }

    /// Opened from Finder or Spotlight while running — also the way back in
    /// should the menu bar ever hide the item again.
    func showPanelFromReopen() {
        guard !panel.isVisible else { return }
        showPanel(anchor: statusAnchor(trustMouse: false))
    }

    private func showPanel(anchor: NSRect?) {
        store.isAccountMenuOpen = false
        NSApp.activate()
        panel.show(PanelView(store: store, actions: actions), below: anchor)
        let age = store.lastUpdated.map { Date().timeIntervalSince($0) } ?? .infinity
        if age > Self.staleOnOpen && !store.isLoading && !store.isSigningIn {
            session.refreshAll()
        }
    }

    /// The status button's frame on screen. On macOS 26 status items are
    /// drawn by Control Center and the button's own window geometry is not
    /// always real, so only a rect that touches the top of a screen is
    /// trusted. Failing that, a click on the item is where the item is.
    private func statusAnchor(trustMouse: Bool) -> NSRect? {
        if let btn = statusItem.button, let window = btn.window {
            let rect = window.convertToScreen(btn.convert(btn.bounds, to: nil))
            let plausible = rect.width > 0 && NSScreen.screens.contains { screen in
                screen.frame.contains(NSPoint(x: rect.midX, y: rect.midY))
                    && screen.frame.maxY - rect.maxY < 60
            }
            if plausible { return rect }
        }
        guard trustMouse else { return nil }
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) else { return nil }
        let barHeight = screen.frame.maxY - screen.visibleFrame.maxY
        return NSRect(x: mouse.x - 1, y: screen.visibleFrame.maxY, width: 2, height: barHeight)
    }

    private var actions: PanelActions {
        PanelActions(
            refresh: { [weak self] in self?.session.refreshAll() },
            openSettings: { [weak self] in self?.showSettings() },
            quit: { NSApp.terminate(nil) },
            signIn: { [weak self] in self?.session.signIn() },
            cancelSignIn: { [weak self] in self?.session.cancelSignIn() },
            installCLI: { [weak self] in self?.session.installCLI() },
            chooseWorkspace: { [weak self] in self?.session.chooseWorkspace() },
            pickWorkspace: { [weak self] ws in self?.session.pickWorkspace(ws) },
            switchAccount: { [weak self] id in self?.session.switchAccount(to: id) },
            addAccount: { [weak self] in self?.session.addAccount() },
            signOut: { [weak self] id in self?.session.signOut(id) }
        )
    }

    // MARK: Settings

    func showSettings() {
        panel.close()
        if settingsController == nil {
            settingsController = SettingsWindowController(store: store) { [weak self] config in
                guard let self else { return }
                self.store.config = config
                self.startTimer()
                self.updateStatusItem()
                self.store.publishSnapshot()
            }
        }
        settingsController?.show()
    }
}
```

<!-- file: main.swift -->
```swift
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: MenuBarController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        HFFont.register()
        let config = AppConfig.load()
        let files = AccountFiles()
        let store = CreditsStore(accountFiles: files)
        store.config = config
        store.language = Lang(rawValue: config.language) ?? .en
        store.window = StatsWindow(rawValue: config.statsWindow) ?? .days7
        // Upgrading from the single-account layout turns the existing
        // session into the first account, so nobody has to sign in again.
        store.registry = AccountBootstrap.loadOrMigrate(files: files)
        store.loadActive()
        installEditMenu(quitTitle: store.t("action.quit"))
        controller = MenuBarController(store: store, session: UsageSession(store: store, files: files))
        NSApp.setActivationPolicy(.accessory)
    }

    /// Launching the app again from Finder or Spotlight opens the panel.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        controller?.showPanelFromReopen()
        return false
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
```

- [ ] **Step 14: Build script**

<!-- file: build.sh -->
```bash
#!/bin/bash
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="Higgsfield Usage"
BUILD_DIR="$SCRIPT_DIR/build"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
APP_ID="com.higgsfield.usage-widget"
WIDGET_ID="$APP_ID.HiggsfieldUsageWidget"
TARGET="arm64-apple-macos14"
VERSION="2.0.0"
CORE=("$SCRIPT_DIR/Sources/HiggsfieldUsageCore/"*.swift)

echo "Building $APP_NAME..."

rm -rf "$BUILD_DIR"
mkdir -p "$BUILD_DIR"

# --- Compile main app (main.swift has top-level code) ---
swiftc "$SCRIPT_DIR/main.swift" \
    "$SCRIPT_DIR/MenuBarController.swift" \
    "$SCRIPT_DIR/Session.swift" \
    "$SCRIPT_DIR/Panel.swift" \
    "$SCRIPT_DIR/AppSupport.swift" \
    "$SCRIPT_DIR/CLI.swift" \
    "$SCRIPT_DIR/Store.swift" \
    "$SCRIPT_DIR/UI/"*.swift \
    "${CORE[@]}" \
    -framework AppKit \
    -framework SwiftUI \
    -framework Combine \
    -framework WidgetKit \
    -framework CoreText \
    -target "$TARGET" \
    -O \
    -o "$BUILD_DIR/HiggsfieldUsage"
echo "App binary compiled."

# --- Compile widget extension: shares only the theme and the core ---
swiftc "$SCRIPT_DIR/HiggsfieldWidget.swift" \
    "$SCRIPT_DIR/UI/Theme.swift" \
    "${CORE[@]}" \
    -framework WidgetKit \
    -framework SwiftUI \
    -framework AppKit \
    -framework CoreText \
    -target "$TARGET" \
    -O \
    -o "$BUILD_DIR/HiggsfieldUsageWidgetExt"
echo "Widget binary compiled."

# --- Assemble .app bundle ---
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources/Fonts"
cp "$BUILD_DIR/HiggsfieldUsage" "$APP_BUNDLE/Contents/MacOS/HiggsfieldUsage"

# Brand glyph, loaded at runtime as a template image for the menu bar
cp "$SCRIPT_DIR/MenuBarIcon.pdf" "$APP_BUNDLE/Contents/Resources/MenuBarIcon.pdf"
# Inter + IBM Plex Mono, picked up via ATSApplicationFontsPath
cp "$SCRIPT_DIR/Fonts/"*.ttf "$APP_BUNDLE/Contents/Resources/Fonts/"

# App icon: regenerate the .icns whenever the 1024px master is present
if [ -f "$SCRIPT_DIR/AppIcon.png" ]; then
    ISET="$BUILD_DIR/AppIcon.iconset"
    rm -rf "$ISET"
    mkdir -p "$ISET"
    SIZES=(16 16x16 32 16x16@2x 32 32x32 64 32x32@2x 128 128x128 256 128x128@2x 256 256x256 512 256x256@2x 512 512x512 1024 512x512@2x)
    for ((i=0; i<${#SIZES[@]}; i+=2)); do
        sips -z "${SIZES[$i]}" "${SIZES[$i]}" "$SCRIPT_DIR/AppIcon.png" \
            --out "$ISET/icon_${SIZES[$((i+1))]}.png" >/dev/null
    done
    iconutil -c icns "$ISET" -o "$SCRIPT_DIR/AppIcon.icns"
fi
if [ -f "$SCRIPT_DIR/AppIcon.icns" ]; then
    cp "$SCRIPT_DIR/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
fi

cat > "$APP_BUNDLE/Contents/Info.plist" << PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>Higgsfield Usage</string>
    <key>CFBundleDisplayName</key>
    <string>Higgsfield Usage</string>
    <key>CFBundleIdentifier</key>
    <string>$APP_ID</string>
    <key>CFBundleVersion</key>
    <string>$VERSION</string>
    <key>CFBundleShortVersionString</key>
    <string>$VERSION</string>
    <key>CFBundleExecutable</key>
    <string>HiggsfieldUsage</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>ATSApplicationFontsPath</key>
    <string>Fonts</string>
</dict>
</plist>
PLIST

# --- Assemble widget extension (.appex) inside Contents/PlugIns ---
APPEX="$APP_BUNDLE/Contents/PlugIns/HiggsfieldUsageWidget.appex"
mkdir -p "$APPEX/Contents/MacOS"
mkdir -p "$APPEX/Contents/Resources/Fonts"
cp "$BUILD_DIR/HiggsfieldUsageWidgetExt" "$APPEX/Contents/MacOS/HiggsfieldUsageWidgetExt"
# The extension resolves Bundle.main against itself, so it needs its own copies
cp "$SCRIPT_DIR/MenuBarIcon.pdf" "$APPEX/Contents/Resources/MenuBarIcon.pdf"
cp "$SCRIPT_DIR/Fonts/"*.ttf "$APPEX/Contents/Resources/Fonts/"

cat > "$APPEX/Contents/Info.plist" << PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>HiggsfieldUsageWidget</string>
    <key>CFBundleDisplayName</key>
    <string>Higgsfield Usage</string>
    <key>CFBundleIdentifier</key>
    <string>$WIDGET_ID</string>
    <key>CFBundleVersion</key>
    <string>$VERSION</string>
    <key>CFBundleShortVersionString</key>
    <string>$VERSION</string>
    <key>CFBundleExecutable</key>
    <string>HiggsfieldUsageWidgetExt</string>
    <key>CFBundlePackageType</key>
    <string>XPC!</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>ATSApplicationFontsPath</key>
    <string>Fonts</string>
    <key>NSExtension</key>
    <dict>
        <key>NSExtensionPointIdentifier</key>
        <string>com.apple.widgetkit-extension</string>
    </dict>
</dict>
</plist>
PLIST

# --- Code sign (ad-hoc). Inner extension first, then the app bundle. ---
codesign --force --sign - \
    --entitlements "$SCRIPT_DIR/widget.entitlements" \
    --identifier "$WIDGET_ID" \
    "$APPEX"
echo "Widget extension signed (ad-hoc)."

codesign --force --sign - \
    --entitlements "$SCRIPT_DIR/app.entitlements" \
    --identifier "$APP_ID" \
    "$APP_BUNDLE"
echo "App bundle signed (ad-hoc)."

echo "App bundle created: $APP_BUNDLE"
echo ""
echo "To install, run: ./install.sh"
echo "Or open directly: open \"$APP_BUNDLE\""
```

- [ ] **Step 15: Delete `Views.swift`, build until green**

```bash
git rm -q Views.swift
./build.sh 2>&1 | grep -E "error|warning: |compiled|signed"
```
Expected: no `error`; "App binary compiled." Note: the widget still compiles from the old `HiggsfieldWidget.swift`, which defines its own private `hfLime`; if it clashes with `UI/Theme.swift`, do Task 7 Step 1 before rebuilding.

- [ ] **Step 16: Commit**

```bash
git add -A UI Panel.swift CLI.swift AppSupport.swift Store.swift Session.swift MenuBarController.swift main.swift build.sh
git commit -m "feat: CI redesign of panel and settings, multi-account session"
```

---

### Task 7: Widget

**Files:**
- Replace: `HiggsfieldWidget.swift`

- [ ] **Step 1: Rewrite**

<!-- file: HiggsfieldWidget.swift -->
```swift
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
                Text(CreditFormat.credits(snapshot.credits))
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
            Text(CreditFormat.credits(snapshot.credits))
                .font(HFFont.mono(30))
                .foregroundStyle(isLow(snapshot) ? HF.danger : HF.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            Text(WidgetText.runway(snapshot.runwayDays))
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
                Text(WidgetText.runway(snapshot.runwayDays))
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
```

- [ ] **Step 2: Build**

Run: `./build.sh 2>&1 | grep -E "error|warning: |compiled|signed"`
Expected: both binaries compiled, both signed.

- [ ] **Step 3: Commit**

```bash
git add HiggsfieldWidget.swift
git commit -m "feat: CI widget with ring, runway and account initial"
```

---

### Task 8: Install, verify, document

- [ ] **Step 1: Back up user data, install**

```bash
cp -R ~/.higgsfield-usage-widget "$SCRATCH/backup-config"
cp -R ~/Library/Application\ Support/HiggsfieldUsage "$SCRATCH/backup-support"
pkill -x HiggsfieldUsage; sleep 1
rm -rf "/Applications/Higgsfield Usage.app" && cp -R "build/Higgsfield Usage.app" /Applications/
LSR=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
$LSR -u "build/Higgsfield Usage.app"; $LSR -f "/Applications/Higgsfield Usage.app"; killall chronod 2>/dev/null || true
open "/Applications/Higgsfield Usage.app"
```

- [ ] **Step 2: Verify migration**

Check `~/.higgsfield-usage-widget/accounts.json` has one active account with the email filled in after the first refresh, `cli-home` moved under `accounts/<id>`, history under `~/.higgsfield-usage-widget/accounts/<id>/`.

- [ ] **Step 3: Verify UI with screenshots**

Menu bar item visible with badge and credits; click it (or `open` the app again for the reopen path) and screenshot the panel; open the account chip; open settings. Check: graphite surfaces, lime accents, Inter and Plex Mono rendering (not SF), ring centred alone, tiles, model bars, footer. Fix anything off, rebuild, repeat.

- [ ] **Step 4: Verify widget**

Screenshot the desktop widget if placed; otherwise confirm `credits-snapshot.json` contains `todaySpent`, `runwayDays`, `ringFraction`, `accountLabel`.

- [ ] **Step 5: README**

Update the feature summary (ring, today / 7 days / runway, net model spend, multiple accounts), replace the "Click the bolt" line, and document the per-account paths and migration.

- [ ] **Step 6: Final checks and commit**

```bash
swift test 2>&1 | grep -E "Executed" | tail -1
git add README.md
git commit -m "docs: README for redesign and accounts"
```
