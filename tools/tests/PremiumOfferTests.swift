import Foundation
import StoreKit

/// Exercise the same Foundation objects used by Flutter's standard message codec.
@main
struct PremiumOfferTests {
    static let account = "d98f557e-d4af-4e31-bff1-870dfdb867a6"

    static func main() {
        precondition(PremiumDuration.productIDs == [
            "com.fuzevpn.premium.monthly", "com.fuzevpn.premium.yearly",
        ])
        for duration in PremiumDuration.allCases {
            check(duration, trial: false)
            check(duration, trial: true)
        }
        precondition(BillingFailure.classify(StoreKitError.userCancelled) == .cancelled)
        precondition(BillingFailure.classify(URLError(.timedOut)) == .network)
        precondition(BillingFailure.classify(BillingFailure.alreadyOwned).rawValue == "already_owned")
        precondition(BillingFailure.classify(BillingFailure.accountMismatch).rawValue == "account_mismatch")
        checkCheckoutBlock()
        checkFamilySharing()
        checkRevocations()
        let instant = Date(timeIntervalSince1970: 1_700_000_000.125)
        precondition(StoreReceipt.purchaseDateMillis(instant) == 1_700_000_000_125)
        checkReceiptSignatures()
        print("StoreKit selection and receipt checks passed")
    }

    /// An active chain of another account token is refused as such, never as
    /// this account's own subscription to restore.
    private static func checkCheckoutBlock() {
        let buyer = UUID(uuidString: account)!
        let other = UUID()
        precondition(BillingFailure.checkoutBlock(owners: [], buyer: buyer) == nil)
        precondition(BillingFailure.checkoutBlock(owners: [buyer], buyer: buyer) == .alreadyOwned)
        precondition(BillingFailure.checkoutBlock(owners: [other], buyer: buyer) == .accountMismatch)
        precondition(BillingFailure.checkoutBlock(owners: [nil], buyer: buyer) == .accountMismatch)
        precondition(BillingFailure.checkoutBlock(owners: [buyer, other], buyer: buyer) == .accountMismatch)
    }

    /// A family-shared subscription is another member's
    /// purchase. It is never evidence for this account, so it is neither
    /// verified nor restored, and it never refuses a checkout. The updates
    /// listener finishes it without publishing it. A purchase of this Apple
    /// Account without a token (offer code) still refuses a checkout.
    private static func checkFamilySharing() {
        let buyer = UUID(uuidString: account)!
        let shared = Transaction.OwnershipType.familyShared
        let yearly = PremiumDuration.yearly.productID
        for includeUpgraded in [false, true] {
            func evidence(_ held: HeldTransaction) -> Bool {
                StoreReceipt.isEvidence(held, includeUpgraded: includeUpgraded)
            }
            precondition(evidence(HeldTransaction()))
            precondition(evidence(HeldTransaction(productID: yearly)))
            precondition(!evidence(HeldTransaction(ownershipType: shared)))
            precondition(!evidence(HeldTransaction(productID: yearly, ownershipType: shared)))
            precondition(!evidence(HeldTransaction(isUpgraded: true, ownershipType: shared)))
            precondition(!evidence(HeldTransaction(revocationDate: Date())))
            precondition(evidence(HeldTransaction(isUpgraded: true)) == includeUpgraded)
            precondition(!evidence(HeldTransaction(productType: .nonRenewable)))
            precondition(!evidence(HeldTransaction(productID: "com.fuzevpn.premium.weekly")))
        }

        // Only a shared premium subscription is finished without publication;
        // a purchase of this Apple Account waits for server verification.
        precondition(StoreReceipt.isFamilyShared(HeldTransaction(ownershipType: shared)))
        precondition(StoreReceipt.isFamilyShared(HeldTransaction(productID: yearly, ownershipType: shared)))
        precondition(StoreReceipt.isFamilyShared(HeldTransaction(revocationDate: Date(), ownershipType: shared)))
        precondition(!StoreReceipt.isFamilyShared(HeldTransaction()))
        precondition(!StoreReceipt.isFamilyShared(HeldTransaction(appAccountToken: buyer)))
        let other = HeldTransaction(productID: "com.example.other", ownershipType: shared)
        precondition(!StoreReceipt.isFamilyShared(other))
        for held in [HeldTransaction(), HeldTransaction(ownershipType: shared)] {
            precondition(StoreReceipt.isFamilyShared(held) != StoreReceipt.isEvidence(held, includeUpgraded: true))
        }

        // `StoreReceipt.owned()` keeps evidence only, through `StoreReceipt.init`,
        // and the checkout reads the account tokens it returns. A `Transaction`
        // cannot be built outside StoreKit, so this composition is repeated
        // here. No shared transaction reaches `owned()`, `finish()` or the
        // updates listener in these checks (see docs/APP_STORE.md).
        func block(_ held: [HeldTransaction]) -> BillingFailure? {
            let owners = held.filter { StoreReceipt.isEvidence($0, includeUpgraded: false) }.map(\.appAccountToken)
            return BillingFailure.checkoutBlock(owners: owners, buyer: buyer)
        }
        // Shared by the organizer, with their token or without one.
        precondition(block([HeldTransaction(ownershipType: shared)]) == nil)
        precondition(block([HeldTransaction(ownershipType: shared, appAccountToken: UUID())]) == nil)
        precondition(block([HeldTransaction(ownershipType: shared, appAccountToken: buyer)]) == nil)
        // An offer code redeemed in the App Store carries no token: refused.
        precondition(block([HeldTransaction()]) == .accountMismatch)
        precondition(block([HeldTransaction(), HeldTransaction(ownershipType: shared)]) == .accountMismatch)
        precondition(block([
            HeldTransaction(appAccountToken: buyer),
            HeldTransaction(ownershipType: shared, appAccountToken: UUID()),
        ]) == .alreadyOwned)
    }

    private static func checkRevocations() {
        let buyer = UUID(uuidString: account)!
        let revoked = Date()
        for duration in PremiumDuration.allCases {
            let held = HeldTransaction(productID: duration.productID, revocationDate: revoked, appAccountToken: buyer)
            precondition(StoreReceipt.revocationEvent(held) == ["type": "revoked", "obfuscatedAccountId": account])
            precondition(!StoreReceipt.isEvidence(held, includeUpgraded: true))
        }
        for held in [
            HeldTransaction(appAccountToken: buyer),
            HeldTransaction(revocationDate: revoked),
            HeldTransaction(productType: .nonRenewable, revocationDate: revoked, appAccountToken: buyer),
            HeldTransaction(productID: "com.example.other", revocationDate: revoked, appAccountToken: buyer),
            HeldTransaction(revocationDate: revoked, ownershipType: .familyShared, appAccountToken: buyer),
        ] {
            precondition(StoreReceipt.revocationEvent(held) == nil)
        }
    }

    private static func checkReceiptSignatures() {
        let owner = UUID(uuidString: account)!
        let product = PremiumDuration.monthly.productID
        let old = StoreReceipt.Identity(id: 1, productID: product, owner: owner)
        let renewal = StoreReceipt.Identity(id: 2, productID: product, owner: owner)
        var signatures = ReceiptSignatures()
        let history = (1...40).map { number in
            ("signed-\(number)", StoreReceipt.Identity(id: UInt64(number), productID: product, owner: owner))
        }
        signatures.replaceSnapshot(history)
        for number in 1...40 {
            signatures.remember("event-\(number)", identity: history[number - 1].1)
        }
        // A re-signed proof must still match the exact period and account.
        signatures.remember("resigned", identity: old)
        precondition(signatures.identity(for: "signed-1") == old)
        precondition(signatures.identity(for: "resigned") == old)
        precondition(signatures.identity(for: "signed-1") != renewal)
        precondition(signatures.identity(for: "signed-1") != StoreReceipt.Identity(
            id: old.id, productID: product, owner: UUID()
        ))
        precondition(signatures.identity(for: "signed-1") != StoreReceipt.Identity(
            id: old.id, productID: PremiumDuration.yearly.productID, owner: owner
        ))
        precondition(signatures.identity(for: "unseen") == nil)
        signatures.remove(old)
        precondition(signatures.identity(for: "resigned") == nil)
        precondition(signatures.identity(for: "signed-1") == nil)
        precondition(signatures.identity(for: "signed-2") == renewal)
        signatures.replaceSnapshot([])
        precondition(signatures.identity(for: "signed-2") == nil)
    }

    private static func check(_ duration: PremiumDuration, trial: Bool) {
        let period = duration == .monthly ? "P1M" : "P1Y"
        let price = duration == .monthly ? "3,99 €" : "46,99 €"
        let amount = NSNumber(value: duration == .monthly ? 3_990_000 : 46_990_000)
        let paid: [String: Any] = [
            "formattedPrice": price, "priceAmountMicros": amount, "currencyCode": "EUR",
            "billingPeriod": period, "billingCycleCount": 0, "recurrenceMode": 1,
        ]
        let free: [String: Any] = [
            "formattedPrice": "0,00 €", "priceAmountMicros": 0, "currencyCode": "EUR",
            "billingPeriod": "P2W", "billingCycleCount": 1, "recurrenceMode": 2,
        ]
        let offer: Any = trial ? "freetest" as Any : NSNull()
        let arguments: [String: Any] = [
            "obfuscatedAccountId": account, "basePlanId": duration.rawValue,
            "offerToken": duration.productID + (trial ? "#intro" : ""), "offerId": offer,
            "formattedPrice": price, "priceAmountMicros": amount, "currencyCode": "EUR",
            "billingPeriod": period, "pricingPhases": trial ? [free, paid] : [paid],
        ]
        guard let selected = PremiumSelection(arguments) else { fatalError("Rejected valid selection") }
        precondition(selected.owner.uuidString.lowercased() == account)
        var current = arguments
        current.removeValue(forKey: "obfuscatedAccountId")
        current["productId"] = "premium"
        current["priceAmountMicros"] = amount.int64Value
        precondition(selected.matches(current))
        current["offerToken"] = duration.productID + "#new"
        precondition(!selected.matches(current))
        precondition(PremiumSelection(nil) == nil)
        for key in arguments.keys {
            var omitted = arguments
            omitted.removeValue(forKey: key)
            precondition(PremiumSelection(omitted) == nil)
        }
        func reject(_ key: String, _ replacement: Any) {
            var modified = arguments
            modified[key] = replacement
            precondition(PremiumSelection(modified) == nil, "Accepted invalid \(key)")
        }
        reject("extra", "ignored")
        reject("obfuscatedAccountId", "ordinary-play-account")
        reject("obfuscatedAccountId", account.uppercased())
        reject("offerToken", " ")
        reject("offerToken", String(repeating: "a", count: 4097))
        reject("formattedPrice", "8,99 €")
        reject("priceAmountMicros", amount.doubleValue)
        reject("billingPeriod", "P1W")
        reject("currencyCode", "eur")
        reject("pricingPhases", [])
        reject("pricingPhases", [free, free, paid])
        reject("pricingPhases", trial ? [paid] : [free, paid])
        var badPaid = paid
        badPaid["recurrenceMode"] = true
        reject("pricingPhases", trial ? [free, badPaid] : [badPaid])
        badPaid = paid
        badPaid["unexpected"] = 1
        reject("pricingPhases", trial ? [free, badPaid] : [badPaid])
        if trial {
            var changed = free
            changed["billingPeriod"] = "P7D"
            reject("pricingPhases", [changed, paid])
            changed["billingPeriod"] = "P14D"
            var otherQuote = arguments
            otherQuote["pricingPhases"] = [changed, paid]
            precondition(PremiumSelection(otherQuote) != nil)
            changed["priceAmountMicros"] = 1
            reject("pricingPhases", [changed, paid])
        }
    }
}

/// Plain values for the fields `StoreReceipt` reads from a `Transaction`.
private struct HeldTransaction: StoreEvidence {
    var productType: Product.ProductType = .autoRenewable
    var productID = PremiumDuration.monthly.productID
    var revocationDate: Date?
    var isUpgraded = false
    var ownershipType: Transaction.OwnershipType = .purchased
    var appAccountToken: UUID?
}
