import XCTest
@testable import PaywallKit

@MainActor
final class PaywallStoreTests: XCTestCase {
    private let plans: [PaywallPlan] = [
        .init(id: "m", name: "Monthly", price: "$9.99", periodLabel: "month", trialLabel: "7-day free trial", trialDays: 7),
        .init(id: "y", name: "Yearly", price: "$59.99", periodLabel: "year", savingsBadge: "Save 50%"),
    ]

    func testPreviewStoreExposesFixedPlans() {
        let store = PaywallStore.preview(plans: plans)
        XCTAssertEqual(store.plans, plans)
        XCTAssertFalse(store.hasEntitlement)
        XCTAssertFalse(store.isLoading)
        XCTAssertNil(store.lastError)
    }

    func testPreviewStoreLoadIsNoOp() async {
        let store = PaywallStore.preview(plans: plans)
        await store.load()
        XCTAssertEqual(store.plans, plans)
        XCTAssertNil(store.lastError)
    }

    func testLoadWithoutProductIDsIsNoOp() async {
        let store = PaywallStore(productIDs: [])
        await store.load()
        XCTAssertTrue(store.plans.isEmpty)
        XCTAssertFalse(store.isLoading)
        XCTAssertNil(store.lastError)
    }

    func testPurchaseUnknownPlanFails() async {
        let store = PaywallStore.preview(plans: plans)
        let success = await store.purchase(planID: "m")
        XCTAssertFalse(success, "preview stores have no products, so purchase must be a no-op")
        XCTAssertFalse(store.hasEntitlement)
    }
}
