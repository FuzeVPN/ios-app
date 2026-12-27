import CryptoKit
import Foundation
import StoreKit

/// The transaction fields that decide whether a receipt is evidence. Every
/// receipt is filtered through them, so the rules can be checked with plain
/// values: a `Transaction` cannot be built outside StoreKit.
protocol StoreEvidence {
    var productType: Product.ProductType { get }
    var productID: String { get }
    var revocationDate: Date? { get }
    var isUpgraded: Bool { get }
    var ownershipType: Transaction.OwnershipType { get }
    var appAccountToken: UUID? { get }
}

extension Transaction: StoreEvidence {}

/// Local evidence for server verification. No entitlement is granted here.
struct StoreReceipt {
    struct Identity: Hashable {
        let id: UInt64
        let productID: String
        let owner: UUID?
    }

    let transaction: Transaction
    let jws: String
    let suspended: Bool
    var acknowledged = false

    init?(_ result: VerificationResult<Transaction>, suspended: Bool = false, includeUpgraded: Bool = false) {
        guard case .verified(let transaction) = result,
              Self.isEvidence(transaction, includeUpgraded: includeUpgraded) else { return nil }
        self.transaction = transaction
        self.jws = result.jwsRepresentation
        self.suspended = suspended
    }

    /// Only a purchase made with this Apple Account can belong to a FuzeVPN
    /// account. A family-shared transaction is another member's purchase,
    /// with that member's account token or none: it is never sent for
    /// verification or recovery and never refuses a checkout, since Apple
    /// lets a family member buy their own subscription.
    private static func isPremiumPurchase<T: StoreEvidence>(_ transaction: T) -> Bool {
        transaction.ownershipType == .purchased && transaction.productType == .autoRenewable
            && PremiumDuration.productIDs.contains(transaction.productID)
    }

    static func isEvidence<T: StoreEvidence>(_ transaction: T, includeUpgraded: Bool) -> Bool {
        isPremiumPurchase(transaction)
            && transaction.revocationDate == nil && (includeUpgraded || !transaction.isUpgraded)
    }

    /// Only a hint to reread the owner's rights. A revoked transaction is
    /// never projected as a purchase or submitted for verification.
    static func revocationEvent<T: StoreEvidence>(_ transaction: T) -> [String: String]? {
        guard isPremiumPurchase(transaction), transaction.revocationDate != nil,
              let owner = transaction.appAccountToken else { return nil }
        return ["type": "revoked", "obfuscatedAccountId": owner.uuidString.lowercased()]
    }

    /// A premium subscription shared by a family member. It is no evidence
    /// here; finishing it only stops StoreKit from delivering it again.
    static func isFamilyShared<T: StoreEvidence>(_ transaction: T) -> Bool {
        transaction.ownershipType == .familyShared && PremiumDuration.productIDs.contains(transaction.productID)
    }

    var identity: Identity {
        Identity(id: transaction.id, productID: transaction.productID, owner: transaction.appAccountToken)
    }

    var channelValue: [String: Any] {
        var value: [String: Any] = [
            "productId": "premium", "purchaseToken": jws, "state": "purchased",
            "transactionId": String(transaction.id),
            "acknowledged": acknowledged, "suspended": suspended,
        ]
        if let owner = transaction.appAccountToken {
            value["obfuscatedAccountId"] = owner.uuidString.lowercased()
        }
        return value
    }

    /// An expired or superseded period can still need confirmation. Do not
    /// collapse by originalID or use these receipts for checkout eligibility.
    static func unfinished() async throws -> [StoreReceipt] {
        var pending: [StoreReceipt] = []
        for await result in Transaction.unfinished {
            try Task.checkCancellation()
            if let receipt = StoreReceipt(result, includeUpgraded: true) {
                pending.append(receipt)
            }
        }
        return pending
    }

    /// This read runs on session changes and foreground transitions. Never trigger a login prompt.
    static func owned() async throws -> [StoreReceipt] {
        var current: [UInt64: StoreReceipt] = [:]
        var unfinished: Set<UInt64> = []
        func insert(_ receipt: StoreReceipt) {
            let tx = receipt.transaction
            if let prior = current[tx.originalID], prior.transaction.purchaseDate > tx.purchaseDate {
                return
            }
            current[tx.originalID] = receipt
        }
        for await result in Transaction.currentEntitlements {
            try Task.checkCancellation()
            if let receipt = StoreReceipt(result) { insert(receipt) }
        }
        // A subscription in billing retry is absent from currentEntitlements.
        // The two products share one group. An active subscriber can use the
        // local evidence even when status lookups are unavailable.
        if current.isEmpty {
            var groups: Set<String> = []
            for id in PremiumDuration.productIDs {
                try Task.checkCancellation()
                guard let result = await Transaction.latest(for: id),
                      case .verified(let tx) = result,
                      let group = tx.subscriptionGroupID else { continue }
                groups.insert(group)
            }
            for group in groups {
                try Task.checkCancellation()
                for status in try await Product.SubscriptionInfo.status(for: group) {
                    let retry = status.state == .inBillingRetryPeriod
                    guard retry || status.state == .subscribed || status.state == .inGracePeriod,
                          let receipt = StoreReceipt(status.transaction, suspended: retry) else { continue }
                    insert(receipt)
                }
            }
        }
        for await result in Transaction.unfinished {
            try Task.checkCancellation()
            guard let receipt = StoreReceipt(result) else { continue }
            unfinished.insert(receipt.transaction.id)
            // An older unfinished renewal must not displace a newer entitlement
            // or turn an expired subscription into a permanent checkout block.
            if let expiry = receipt.transaction.expirationDate, expiry > Date(),
               current[receipt.transaction.originalID]?.transaction.id != receipt.transaction.id {
                insert(receipt)
            }
        }
        return current.values.map { receipt in
            var value = receipt
            value.acknowledged = !unfinished.contains(receipt.transaction.id)
            return value
        }
    }
}

/// StoreKit can re-sign a transaction between query and confirmation. Keep
/// digests for the latest unfinished snapshot independently of recent events
/// so a long subscription history cannot evict its own first receipts.
struct ReceiptSignatures {
    private var snapshot: [SHA256.Digest: StoreReceipt.Identity] = [:]
    private var recent: [SHA256.Digest: StoreReceipt.Identity] = [:]

    mutating func replaceSnapshot(_ entries: [(String, StoreReceipt.Identity)]) {
        snapshot.removeAll()
        for (token, identity) in entries {
            snapshot[SHA256.hash(data: Data(token.utf8))] = identity
        }
    }

    mutating func remember(_ token: String, identity: StoreReceipt.Identity) {
        let key = SHA256.hash(data: Data(token.utf8))
        if recent[key] == nil, recent.count >= 32, let first = recent.keys.first {
            recent.removeValue(forKey: first)
        }
        recent[key] = identity
    }

    func identity(for token: String) -> StoreReceipt.Identity? {
        let key = SHA256.hash(data: Data(token.utf8))
        return snapshot[key] ?? recent[key]
    }

    mutating func remove(_ identity: StoreReceipt.Identity) {
        snapshot = snapshot.filter { $0.value != identity }
        recent = recent.filter { $0.value != identity }
    }
}

@MainActor
final class ReceiptConfirmation {
    private var signatures = ReceiptSignatures()
    private var finishing: Set<StoreReceipt.Identity> = []

    func project(_ receipt: StoreReceipt) -> [String: Any] {
        if !receipt.acknowledged {
            signatures.remember(receipt.jws, identity: receipt.identity)
        }
        return receipt.channelValue
    }

    func projectUnfinished(_ receipts: [StoreReceipt]) -> [[String: Any]] {
        signatures.replaceSnapshot(receipts.map { ($0.jws, $0.identity) })
        return receipts.map(\.channelValue)
    }

    /// Called only after the backend has verified the transaction for its owner.
    func finish(_ token: String) async throws {
        let expected = signatures.identity(for: token)
        for await result in Transaction.unfinished {
            try Task.checkCancellation()
            guard let receipt = StoreReceipt(result, includeUpgraded: true),
                  receipt.jws == token || receipt.identity == expected else { continue }
            guard finishing.insert(receipt.identity).inserted else { return }
            defer { finishing.remove(receipt.identity) }
            await receipt.transaction.finish()
            signatures.remove(receipt.identity)
            return
        }
        // A duplicated confirmation or a transaction finished on another device is settled.
        if let expected { signatures.remove(expected) }
    }
}
