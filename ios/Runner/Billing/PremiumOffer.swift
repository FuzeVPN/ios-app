import CoreFoundation
import Foundation
import StoreKit

enum BillingFailure: String, Error {
    case unavailable, network, busy, cancelled
    case invalidRequest = "invalid_request"
    case alreadyOwned = "already_owned"
    case accountMismatch = "account_mismatch"
    case priceChanged = "price_changed"

    /// Avoid a duplicate charge. A tokenless subscription triggers a receipt
    /// refresh so the server can attach it to the selected session.
    static func checkoutBlock(owners: [UUID?], buyer: UUID) -> BillingFailure? {
        guard !owners.isEmpty else { return nil }
        return owners.contains { $0 != nil && $0 != buyer } ? .accountMismatch : .alreadyOwned
    }

    static func classify(_ error: Error) -> BillingFailure {
        if let failure = error as? BillingFailure { return failure }
        if error is CancellationError { return .cancelled }
        if error is URLError { return .network }
        if let failure = error as? StoreKitError {
            switch failure {
            case .networkError: return .network
            case .userCancelled: return .cancelled
            default: break
            }
        }
        return .unavailable
    }
}

/// StoreKit sells each duration as its own product in the same subscription group.
enum PremiumDuration: String, CaseIterable {
    case monthly, yearly

    var productID: String {
        switch self {
        case .monthly: return "com.fuzevpn.premium.month"
        case .yearly: return "com.fuzevpn.premium.yearly"
        }
    }
    var period: String { self == .monthly ? "P1M" : "P1Y" }
    static var productIDs: [String] { allCases.map(\.productID) }

    var purchaseIntent: [String: String] {
        ["type": "purchaseIntent", "basePlanId": rawValue]
    }

    func matches(_ product: Product) -> Bool {
        guard product.type == .autoRenewable, product.id == productID,
              let period = product.subscription?.subscriptionPeriod else { return false }
        return period.value == 1 && period.unit == (self == .monthly ? .month : .year)
    }
}

struct PremiumOffer {
    let product: Product
    let channelValue: [String: Any]

    static func available() async throws -> [PremiumOffer] {
        guard AppStore.canMakePayments else { throw BillingFailure.unavailable }
        let products = try await Product.products(for: PremiumDuration.productIDs)
        let groups = Set(products.compactMap { $0.subscription?.subscriptionGroupID })
        guard groups.count <= 1 else { throw BillingFailure.unavailable }
        var offers: [PremiumOffer] = []
        for duration in PremiumDuration.allCases {
            try Task.checkCancellation()
            guard let product = products.first(where: { duration.matches($0) }),
                  let subscription = product.subscription else { continue }
            let eligible = subscription.introductoryOffer == nil ? false : await subscription.isEligibleForIntroOffer
            guard let offer = PremiumOffer(product: product, duration: duration, eligible: eligible) else { continue }
            offers.append(offer)
        }
        return offers
    }

    private init?(product: Product, duration: PremiumDuration, eligible: Bool) {
        let currency = product.priceFormatStyle.currencyCode
        let scaled = product.price * Decimal(1_000_000)
        let micros = NSDecimalNumber(decimal: scaled).int64Value
        guard let subscription = product.subscription,
              micros > 0, Decimal(micros) == scaled,
              PremiumSelection.isCurrency(currency),
              PremiumSelection.isPrice(product.displayPrice) else { return nil }
        let paid: [String: Any] = [
            "formattedPrice": product.displayPrice, "priceAmountMicros": micros,
            "billingPeriod": duration.period, "currencyCode": currency,
            "billingCycleCount": 0, "recurrenceMode": 1,
        ]
        var phases = [paid]
        var offerID: Any = NSNull()
        var token = product.id
        if eligible, let intro = subscription.introductoryOffer {
            // StoreKit applies eligible introductory pricing automatically. Hide a
            // schedule that cannot be disclosed in full by the shared paywall.
            guard intro.paymentMode == .freeTrial, intro.price == 0, intro.periodCount == 1,
                  (intro.period.unit == .week && intro.period.value == 2) ||
                  (intro.period.unit == .day && intro.period.value == 14) else { return nil }
            let display = intro.displayPrice.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? Decimal(0).formatted(product.priceFormatStyle) : intro.displayPrice
            guard PremiumSelection.isPrice(display) else { return nil }
            phases.insert([
                "formattedPrice": display, "priceAmountMicros": 0,
                "billingPeriod": intro.period.unit == .week ? "P2W" : "P14D",
                "currencyCode": currency, "billingCycleCount": 1, "recurrenceMode": 2,
            ], at: 0)
            offerID = "freetest"
            token += "#intro"
        }
        self.product = product
        channelValue = [
            "productId": "premium", "basePlanId": duration.rawValue,
            "offerToken": token, "offerId": offerID, "pricingPhases": phases,
            "formattedPrice": product.displayPrice, "priceAmountMicros": micros,
            "billingPeriod": duration.period, "currencyCode": currency,
        ]
    }
}

/// Validate the full Flutter selection before comparing it with a new StoreKit quote.
struct PremiumSelection {
    let owner: UUID
    private let quote: [String: Any]
    private static let phaseKeys: Set<String> = [
        "formattedPrice", "priceAmountMicros", "billingPeriod", "currencyCode",
        "billingCycleCount", "recurrenceMode",
    ]

    init?(_ arguments: Any?) {
        guard var value = arguments as? [String: Any], value.count == 9,
              let account = value.removeValue(forKey: "obfuscatedAccountId") as? String,
              let owner = UUID(uuidString: account), owner.uuidString.lowercased() == account,
              let name = value["basePlanId"] as? String, let duration = PremiumDuration(rawValue: name),
              value["billingPeriod"] as? String == duration.period,
              let token = value["offerToken"] as? String, token.utf16.count <= 4096,
              !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let currency = value["currencyCode"] as? String, Self.isCurrency(currency),
              let price = value["formattedPrice"] as? String, Self.isPrice(price),
              let micros = Self.integer(value["priceAmountMicros"]), micros > 0,
              let phases = value["pricingPhases"] as? [[String: Any]],
              let paid = phases.last, Set(paid.keys) == Self.phaseKeys,
              paid["formattedPrice"] as? String == price,
              paid["currencyCode"] as? String == currency,
              paid["billingPeriod"] as? String == duration.period,
              Self.integer(paid["priceAmountMicros"]) == micros,
              Self.integer(paid["billingCycleCount"]) == 0,
              Self.integer(paid["recurrenceMode"]) == 1 else { return nil }
        if value["offerId"] is NSNull {
            guard phases.count == 1 else { return nil }
        } else {
            guard value["offerId"] as? String == "freetest", phases.count == 2,
                  let free = phases.first, Set(free.keys) == Self.phaseKeys,
                  let label = free["formattedPrice"] as? String, Self.isPrice(label),
                  free["currencyCode"] as? String == currency,
                  let period = free["billingPeriod"] as? String, ["P2W", "P14D"].contains(period),
                  Self.integer(free["priceAmountMicros"]) == 0,
                  let count = Self.integer(free["billingCycleCount"]),
                  let mode = Self.integer(free["recurrenceMode"]),
                  (mode == 2 && count == 1) || (mode == 3 && count == 0) else { return nil }
        }
        self.owner = owner
        value["productId"] = "premium"
        quote = value
    }

    func matches(_ current: [String: Any]) -> Bool {
        // Compare both sides as Foundation values, including the integer
        // price from Flutter's codec and StoreKit's native Swift Int64.
        NSDictionary(dictionary: quote).isEqual(NSDictionary(dictionary: current))
    }

    private static func integer(_ value: Any?) -> Int64? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              ["i", "l", "q", "s", "c"].contains(String(cString: number.objCType)) else { return nil }
        return number.int64Value
    }

    fileprivate static func isCurrency(_ value: String) -> Bool {
        value.utf8.count == 3 && value.utf8.allSatisfy { (65...90).contains($0) }
    }

    fileprivate static func isPrice(_ value: String) -> Bool {
        value.utf16.count <= 128 && !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
