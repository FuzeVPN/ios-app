import Flutter
import Foundation
import StoreKit
import UIKit

private extension BillingFailure {
    var channelError: FlutterError {
        FlutterError(code: rawValue, message: rawValue, details: nil)
    }
}

/// Flutter dispatches this channel on its default platform (main) thread.
private final class BillingEvents: NSObject, FlutterStreamHandler {
    private(set) var sink: FlutterEventSink?

    func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
        sink = events
        return nil
    }

    func onCancel(withArguments arguments: Any?) -> FlutterError? {
        sink = nil
        return nil
    }
}

@MainActor
final class BillingBridge {
    private struct Operation {
        let reply: FlutterResult
        let task: Task<Void, Never>
        let timeout: Task<Void, Never>?
    }

    private let methods: FlutterMethodChannel
    private let eventChannel: FlutterEventChannel
    private let events = BillingEvents()
    private let receipts = ReceiptConfirmation()
    private var updates: Task<Void, Never>?
    private var operations: [UUID: Operation] = [:]
    private var preparing: UUID?
    private static var presentation: UUID?

    init(messenger: FlutterBinaryMessenger) {
        methods = FlutterMethodChannel(name: "com.fuzevpn/billing", binaryMessenger: messenger)
        eventChannel = FlutterEventChannel(name: "com.fuzevpn/billing/events", binaryMessenger: messenger)
        eventChannel.setStreamHandler(events)
        methods.setMethodCallHandler { [weak self] call, result in
            guard let self else {
                result(BillingFailure.unavailable.channelError)
                return
            }
            self.handle(call, result: result)
        }
        updates = Task { [weak self] in
            for await result in Transaction.updates {
                guard !Task.isCancelled else { return }
                // A family member's shared subscription belongs to no account
                // here and is never published. Finishing it stops StoreKit from
                // delivering it again at every launch.
                if case .verified(let transaction) = result, StoreReceipt.isFamilyShared(transaction) {
                    await transaction.finish()
                    continue
                }
                if case .verified(let transaction) = result,
                   let event = StoreReceipt.revocationEvent(transaction) {
                    self?.events.sink?(event)
                    continue
                }
                guard let receipt = StoreReceipt(result) else { continue }
                // An approval on another device can arrive after the ownership
                // read but before a newly selected price has been revalidated.
                if let id = self?.preparing { self?.cancel(id, reason: .alreadyOwned) }
                // This covers approvals, external purchases and renewals. A later
                // restore reads the same evidence if Flutter is not listening yet.
                self?.publish(receipt)
            }
        }
    }

    deinit { updates?.cancel() }

    private var activeScene: UIWindowScene? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive && $0.windows.contains(where: { $0.isKeyWindow }) }
    }

    private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        if call.method == "invalidateAccount" {
            guard call.arguments == nil else {
                result(BillingFailure.invalidRequest.channelError)
                return
            }
            // A sheet that is already open stays bound to its original owner.
            if let id = preparing { cancel(id, reason: .cancelled) }
            result(nil)
            return
        }

        guard operations.count < 16 else {
            result(BillingFailure.busy.channelError)
            return
        }
        let id = UUID()
        var selection: PremiumSelection?
        var token: String?
        var interactive = false
        switch call.method {
        case "queryPremiumPlans", "queryOwnedPurchases":
            break
        case "queryUnfinishedPurchases":
            guard call.arguments == nil else {
                result(BillingFailure.invalidRequest.channelError)
                return
            }
        case "finishTransaction":
            guard let values = call.arguments as? [String: Any], values.count == 1,
                  let jws = values["purchaseToken"] as? String, !jws.isEmpty else {
                result(BillingFailure.invalidRequest.channelError)
                return
            }
            token = jws
        case "launchSubscription":
            guard let request = PremiumSelection(call.arguments) else {
                result(BillingFailure.invalidRequest.channelError)
                return
            }
            selection = request
            interactive = true
        case "openSubscriptionManagement", "syncPurchases":
            guard call.arguments == nil else {
                result(BillingFailure.invalidRequest.channelError)
                return
            }
            interactive = true
        default:
            result(FlutterMethodNotImplemented)
            return
        }
        if interactive {
            guard Self.presentation == nil else {
                result(BillingFailure.busy.channelError)
                return
            }
            guard activeScene != nil else {
                result(BillingFailure.unavailable.channelError)
                return
            }
            Self.presentation = id
            if selection != nil { preparing = id }
        }

        let task = Task {
            do {
                try Task.checkCancellation()
                let value: Any?
                if let selection {
                    try await launch(selection, id: id)
                    return
                } else if let token {
                    try await receipts.finish(token)
                    value = nil
                } else {
                    switch call.method {
                    case "queryPremiumPlans":
                        value = try await PremiumOffer.available().map(\.channelValue)
                    case "queryOwnedPurchases":
                        value = try await StoreReceipt.owned().map(receipts.project)
                    case "queryUnfinishedPurchases":
                        let unfinished = try await StoreReceipt.unfinished()
                        try Task.checkCancellation()
                        value = receipts.projectUnfinished(unfinished)
                    case "syncPurchases":
                        // Only the explicit restore action may prompt for Apple Account credentials.
                        try await AppStore.sync()
                        value = nil
                    case "openSubscriptionManagement":
                        try await manageSubscriptions()
                        value = nil
                    default:
                        throw BillingFailure.invalidRequest
                    }
                }
                complete(id, with: value)
            } catch {
                complete(id, with: BillingFailure.classify(error).channelError)
            }
        }
        // Bound store lookups and checkout preparation, never a user's time on a system sheet.
        var timeout: Task<Void, Never>?
        if !interactive || selection != nil {
            timeout = Task { [weak self] in
                do { try await Task.sleep(nanoseconds: 20_000_000_000) } catch { return }
                self?.cancel(id, reason: .network)
            }
        }
        operations[id] = Operation(reply: result, task: task, timeout: timeout)
    }

    private func cancel(_ id: UUID, reason: BillingFailure) {
        operations[id]?.task.cancel()
        complete(id, with: reason.channelError)
    }

    private func complete(_ id: UUID, with value: Any?) {
        guard let operation = operations.removeValue(forKey: id) else { return }
        operation.timeout?.cancel()
        if preparing == id { preparing = nil }
        if Self.presentation == id { Self.presentation = nil }
        operation.reply(value)
    }

    private func launch(_ selection: PremiumSelection, id: UUID) async throws {
        // StoreKit keeps one renewal chain per group. An active chain owned by
        // another account token is refused here with its own explanation. A
        // family-shared subscription is not read as owned and blocks nothing.
        let owners = try await StoreReceipt.owned().map { $0.transaction.appAccountToken }
        if let block = BillingFailure.checkoutBlock(owners: owners, buyer: selection.owner) { throw block }
        try Task.checkCancellation()
        let offers = try await PremiumOffer.available()
        guard let offer = offers.first(where: { selection.matches($0.channelValue) }) else {
            throw BillingFailure.priceChanged
        }
        try Task.checkCancellation()
        guard let scene = activeScene, AppStore.canMakePayments else { throw BillingFailure.unavailable }
        guard preparing == id, Self.presentation == id,
              let operation = operations.removeValue(forKey: id) else { throw BillingFailure.cancelled }
        preparing = nil
        operation.timeout?.cancel()
        operation.reply(nil)
        defer { if Self.presentation == id { Self.presentation = nil } }

        let owner = selection.owner.uuidString.lowercased()
        let options: Set<Product.PurchaseOption> = [.appAccountToken(selection.owner)]
        do {
            let outcome: Product.PurchaseResult
            if #available(iOS 17.0, *) {
                outcome = try await offer.product.purchase(confirmIn: scene, options: options)
            } else {
                outcome = try await offer.product.purchase(options: options)
            }
            switch outcome {
            case .success(let verification):
                guard let receipt = StoreReceipt(verification),
                      receipt.transaction.productID == offer.product.id else {
                    throw BillingFailure.unavailable
                }
                publish(receipt, launchingOwner: owner)
            case .pending:
                // Ask to Buy does not issue a receipt until the request is approved.
                events.sink?(["type": "pending", "obfuscatedAccountId": owner])
            case .userCancelled:
                throw BillingFailure.cancelled
            @unknown default:
                throw BillingFailure.unavailable
            }
        } catch {
            let failure = BillingFailure.classify(error)
            events.sink?([
                "type": failure == .cancelled ? "cancelled" : "error",
                "code": failure.rawValue, "obfuscatedAccountId": owner,
            ])
        }
    }

    private func publish(_ receipt: StoreReceipt, launchingOwner: String? = nil) {
        guard let sink = events.sink else { return }
        var event: [String: Any] = ["type": "purchases", "purchases": [receipts.project(receipt)]]
        // The signed receipt's account token is authoritative, even if absent.
        if let owner = launchingOwner { event["obfuscatedAccountId"] = owner }
        sink(event)
    }

    private func manageSubscriptions() async throws {
        guard let scene = activeScene else { throw BillingFailure.unavailable }
        do {
            if ProcessInfo.processInfo.isiOSAppOnMac { throw BillingFailure.unavailable }
            try await AppStore.showManageSubscriptions(in: scene)
        } catch {
            if BillingFailure.classify(error) == .cancelled { return }
            guard let url = URL(string: "https://apps.apple.com/account/subscriptions"),
                  await UIApplication.shared.open(url) else { throw BillingFailure.unavailable }
        }
    }
}
