import XCTest
@testable import PaywallKit

final class PaywallMathTests: XCTestCase {
    func testYearlyCheaperThanMonthly() {
        // $59.99/yr vs $9.99/mo ($119.88/yr) → 50%
        XCTAssertEqual(PaywallMath.savingsPercent(yearlyPrice: 59.99, monthlyPrice: 9.99), 50)
    }

    func testYearlyNotCheaper() {
        XCTAssertNil(PaywallMath.savingsPercent(yearlyPrice: 120, monthlyPrice: 10))
        XCTAssertNil(PaywallMath.savingsPercent(yearlyPrice: 130, monthlyPrice: 10))
    }

    func testSavingsRoundToNearestPercent() {
        // $79.99/yr vs $119.88/yr full price → 33.27% → 33
        XCTAssertEqual(PaywallMath.savingsPercent(yearlyPrice: 79.99, monthlyPrice: 9.99), 33)
    }

    func testZeroMonthlyPrice() {
        XCTAssertNil(PaywallMath.savingsPercent(yearlyPrice: 10, monthlyPrice: 0))
    }
}
