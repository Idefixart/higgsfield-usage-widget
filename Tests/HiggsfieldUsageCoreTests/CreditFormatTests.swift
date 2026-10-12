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
