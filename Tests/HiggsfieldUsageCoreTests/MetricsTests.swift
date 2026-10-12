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
