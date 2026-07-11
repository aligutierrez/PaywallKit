import Observation
import StoreKit

/// Display model consumed by the paywall templates. Real plans are built by
/// `PaywallStore.load()`; hand-built ones drive SwiftUI previews and screenshots.
public struct PaywallPlan: Identifiable, Equatable {
    public let id: String
    public var name: String
    public var price: String
    public var periodLabel: String?
    public var trialLabel: String?
    public var trialDays: Int?
    public var savingsBadge: String?

    public init(
        id: String,
        name: String,
        price: String,
        periodLabel: String? = nil,
        trialLabel: String? = nil,
        trialDays: Int? = nil,
        savingsBadge: String? = nil
    ) {
        self.id = id
        self.name = name
        self.price = price
        self.periodLabel = periodLabel
        self.trialLabel = trialLabel
        self.trialDays = trialDays
        self.savingsBadge = savingsBadge
    }
}

/// Owns products, purchases, and entitlements. Create one per app and share it.
@MainActor
@Observable
public final class PaywallStore {
    public private(set) var plans: [PaywallPlan] = []
    public private(set) var purchasedProductIDs: Set<String> = []
    public private(set) var isLoading = false
    public private(set) var lastError: String?

    /// True when the user owns any of the configured products. Gate content on this.
    public var hasEntitlement: Bool { !purchasedProductIDs.isEmpty }

    private let productIDs: [String]
    private var products: [Product] = []
    @ObservationIgnored private var updatesTask: Task<Void, Never>?
    @ObservationIgnored private var intentsTask: Task<Void, Never>?

    /// UserDefaults key for the entitlement cache. `Transaction.currentEntitlements`
    /// can flake to empty (offline, ASDErrorDomain 500), so verified entitlements are
    /// cached and survive until a real revocation arrives via `Transaction.updates`.
    static let cacheKey = "PaywallKit.purchasedProductIDs"

    public init(productIDs: [String]) {
        self.productIDs = productIDs
        if !productIDs.isEmpty {
            purchasedProductIDs = Set(UserDefaults.standard.stringArray(forKey: Self.cacheKey) ?? [])
        }
        updatesTask = Task { [weak self] in
            for await update in Transaction.updates {
                await self?.handle(update)
            }
        }
        if #available(iOS 16.4, macOS 14.4, *) {
            // App Store-promoted in-app purchases land here.
            intentsTask = Task { [weak self] in
                for await intent in PurchaseIntent.intents {
                    await self?.purchase(intent.product)
                }
            }
        }
    }

    /// A store with fixed plans and no App Store connection, for SwiftUI
    /// previews and screenshots. Purchases are no-ops.
    public static func preview(plans: [PaywallPlan]) -> PaywallStore {
        let store = PaywallStore(productIDs: [])
        store.plans = plans
        return store
    }

    deinit {
        updatesTask?.cancel()
        intentsTask?.cancel()
    }

    /// Fetches products (preserving the order of `productIDs`) and current entitlements.
    public func load() async {
        guard plans.isEmpty, !productIDs.isEmpty else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let fetched = try await Product.products(for: productIDs)
            products = productIDs.compactMap { id in fetched.first { $0.id == id } }
            plans = Self.makePlans(from: products)
            await refreshEntitlements()
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// Returns true when the purchase succeeded and was verified.
    @discardableResult
    public func purchase(planID: String) async -> Bool {
        guard let product = products.first(where: { $0.id == planID }) else { return false }
        return await purchase(product)
    }

    @discardableResult
    public func purchase(_ product: Product) async -> Bool {
        guard AppStore.canMakePayments else {
            lastError = "Purchases are disabled on this device."
            return false
        }
        do {
            switch try await product.purchase() {
            case .success(let verification):
                await handle(verification)
                return purchasedProductIDs.contains(product.id)
            case .pending:
                // Ask to Buy: approval arrives later via Transaction.updates.
                lastError = "Purchase pending approval."
                return false
            case .userCancelled:
                return false
            @unknown default:
                return false
            }
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    public func restore() async {
        try? await AppStore.sync()
        await refreshEntitlements()
    }

    public func refreshEntitlements() async {
        var owned = Set<String>()
        for await entitlement in Transaction.currentEntitlements {
            if case .verified(let transaction) = entitlement, transaction.revocationDate == nil {
                owned.insert(transaction.productID)
            }
        }
        // ponytail: an empty result may be a StoreKit flake, not a lost entitlement —
        // keep the cache; real refunds still clear it via Transaction.updates.
        if owned.isEmpty, !purchasedProductIDs.isEmpty { return }
        purchasedProductIDs = owned
        persistEntitlements()
    }

    private static func makePlans(from products: [Product]) -> [PaywallPlan] {
        let yearly = products.first { $0.subscription?.subscriptionPeriod.unit == .year }
        let monthly = products.first {
            $0.subscription?.subscriptionPeriod.unit == .month && $0.subscription?.subscriptionPeriod.value == 1
        }
        return products.map { product in
            var badge: String?
            if let yearly, let monthly, product.id == yearly.id,
               let percent = PaywallMath.savingsPercent(yearlyPrice: yearly.price, monthlyPrice: monthly.price) {
                badge = "Save \(percent)%"
            }
            return PaywallPlan(
                id: product.id,
                name: product.displayName,
                price: product.displayPrice,
                periodLabel: product.periodLabel,
                trialLabel: product.trialLabel,
                trialDays: product.trialDays,
                savingsBadge: badge
            )
        }
    }

    private func handle(_ verification: VerificationResult<Transaction>) async {
        guard case .verified(let transaction) = verification else { return }
        if transaction.revocationDate == nil {
            purchasedProductIDs.insert(transaction.productID)
        } else {
            purchasedProductIDs.remove(transaction.productID)
        }
        persistEntitlements()
        await transaction.finish()
    }

    private func persistEntitlements() {
        guard !productIDs.isEmpty else { return }  // never let previews touch the cache
        UserDefaults.standard.set(Array(purchasedProductIDs), forKey: Self.cacheKey)
    }
}
