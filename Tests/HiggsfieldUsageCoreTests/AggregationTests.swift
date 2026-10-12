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
