import CryptoKit
import Foundation
import StoreKit

/// Local evidence for server verification. No entitlement is granted here.
struct StoreReceipt {
    let transaction: Transaction
    let jws: String
    let suspended: Bool
    var acknowledged = false

    init?(_ result: VerificationResult<Transaction>, suspended: Bool = false) {
        guard case .verified(let transaction) = result,
              transaction.productType == .autoRenewable,
              PremiumDuration.productIDs.contains(transaction.productID),
              transaction.revocationDate == nil, !transaction.isUpgraded else { return nil }
        self.transaction = transaction
        self.jws = result.jwsRepresentation
        self.suspended = suspended
    }

    var channelValue: [String: Any] {
        var value: [String: Any] = [
            "productId": "premium", "purchaseToken": jws, "state": "purchased",
            "acknowledged": acknowledged, "suspended": suspended,
        ]
        if let owner = transaction.appAccountToken {
            value["obfuscatedAccountId"] = owner.uuidString.lowercased()
        }
        return value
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

/// StoreKit can re-sign the same transaction between query and confirmation.
/// Remember only a bounded set of digests of verified payloads sent to Flutter.
@MainActor
final class ReceiptConfirmation {
    private var outstanding: [SHA256.Digest: UInt64] = [:]

    func project(_ receipt: StoreReceipt) -> [String: Any] {
        if !receipt.acknowledged {
            if outstanding.count >= 32, let key = outstanding.keys.first {
                outstanding.removeValue(forKey: key)
            }
            outstanding[SHA256.hash(data: Data(receipt.jws.utf8))] = receipt.transaction.id
        }
        return receipt.channelValue
    }

    /// Called only after the backend has verified the transaction for its owner.
    func finish(_ token: String) async throws {
        let key = SHA256.hash(data: Data(token.utf8))
        let id = outstanding[key]
        for await result in Transaction.unfinished {
            try Task.checkCancellation()
            guard let receipt = StoreReceipt(result),
                  receipt.jws == token || receipt.transaction.id == id else { continue }
            await receipt.transaction.finish()
            outstanding = outstanding.filter { $0.value != receipt.transaction.id }
            return
        }
        // A duplicated confirmation or a transaction finished on another device is settled.
        outstanding.removeValue(forKey: key)
    }
}
