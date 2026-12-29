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
    var listeningChanged: ((Bool) -> Void)?
    private(set) var sink: FlutterEventSink? {
        didSet { listeningChanged?(sink != nil) }
    }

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
    private var intents: Task<Void, Never>?
    private var operations: [UUID: Operation] = [:]
    private var preparing: (id: UUID, buyer: UUID)?
    private var expiredUpdate: Transaction?
    private static var presentation: UUID?

    init(messenger: FlutterBinaryMessenger) {
        methods = FlutterMethodChannel(name: "com.fuzevpn/billing", binaryMessenger: messenger)
        eventChannel = FlutterEventChannel(name: "com.fuzevpn/billing/events", binaryMessenger: messenger)
        events.listeningChanged = { [weak self] in self?.listen($0) }
        eventChannel.setStreamHandler(events)
        methods.setMethodCallHandler { [weak self] call, result in
            guard let self else {
                result(BillingFailure.unavailable.channelError)
                return
            }
            self.handle(call, result: result)
        }
    }

    // The disabled store never subscribes. An intent is only a request for
    // the plan: Flutter waits for a selected session and a fresh, allowed
    // purchase context before invoking the same checkout as the paywall.
    private func listen(_ enabled: Bool) {
        updates?.cancel()
        intents?.cancel()
        guard enabled else { return }
        if #available(iOS 16.4, *) {
            intents = Task { [weak self] in
                for await intent in PurchaseIntent.intents {
                    guard !Task.isCancelled else { return }
                    guard let plan = PremiumDuration.allCases.first(where: { $0.matches(intent.product) }) else {
                        continue
                    }
                    self?.events.sink?(plan.purchaseIntent)
                }
            }
        }
        updates = Task { [weak self] in
            for await result in Transaction.updates {
                guard !Task.isCancelled else { return }
                if case .verified(let transaction) = result,
                   let event = StoreReceipt.revocationEvent(transaction) {
                    self?.events.sink?(event)
                    continue
                }
                if case .unverified = result, let id = self?.preparing?.id {
                    self?.cancel(id, reason: .unavailable)
                    continue
                }
                guard let receipt = StoreReceipt(result, includeUpgraded: true) else { continue }
                // An approval on another device can arrive after the ownership
                // read but before a newly selected price has been revalidated.
                if let (id, buyer) = self?.preparing {
                    if receipt.transaction.isUpgraded || receipt.transaction.expirationDate.map({ $0 <= Date() }) == true {
                        // Expiration alone proves neither ownership nor its absence.
                        // Recheck the group for grace or billing retry before launch.
                        self?.expiredUpdate = receipt.transaction
                    } else if let block = BillingFailure.checkoutBlock(
                        owners: [receipt.transaction.appAccountToken], buyer: buyer) {
                        self?.cancel(id, reason: block)
                    }
                }
                // This covers approvals, external purchases and renewals. A later
                // restore reads the same evidence if Flutter is not listening yet.
                self?.publish(receipt)
            }
        }
    }

    deinit {
        updates?.cancel()
        intents?.cancel()
    }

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
            if let id = preparing?.id { cancel(id, reason: .cancelled) }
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
            if let selection { preparing = (id, selection.owner) }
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
                        let inventory = try await StoreReceipt.owned()
                        try Task.checkCancellation()
                        value = project(inventory, unfinished: false)
                    case "queryUnfinishedPurchases":
                        let unfinished = try await StoreReceipt.unfinished()
                        try Task.checkCancellation()
                        value = project(unfinished, unfinished: true)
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

    private func project(_ inventory: StoreReceipt.Inventory, unfinished: Bool) -> Any {
        // A partial inventory must never look like a successful empty read.
        // Do not replace the last complete signature snapshot on such a read.
        if !inventory.complete {
            return ["complete": false, "purchases": inventory.receipts.map(receipts.project)] as [String: Any]
        }
        return unfinished ? receipts.projectUnfinished(inventory.receipts) : inventory.receipts.map(receipts.project)
    }

    private func cancel(_ id: UUID, reason: BillingFailure) {
        operations[id]?.task.cancel()
        complete(id, with: reason.channelError)
    }

    private func complete(_ id: UUID, with value: Any?) {
        guard let operation = operations.removeValue(forKey: id) else { return }
        operation.timeout?.cancel()
        if preparing?.id == id {
            preparing = nil
            expiredUpdate = nil
        }
        if Self.presentation == id { Self.presentation = nil }
        operation.reply(value)
    }

    private func checkOwnership(for buyer: UUID, group: String? = nil) async throws {
        // StoreKit keeps one renewal chain per group. An active chain owned by
        // another account token is refused here with its own explanation. A
        // family-shared subscription is not read as owned and blocks nothing.
        let inventory = try await StoreReceipt.owned(recheckingGroup: group)
        try Task.checkCancellation()
        let owners = inventory.receipts.map { $0.transaction.appAccountToken }
        if let block = BillingFailure.checkoutBlock(owners: owners, buyer: buyer) { throw block }
        guard inventory.complete else { throw BillingFailure.unavailable }
    }

    private func launch(_ selection: PremiumSelection, id: UUID) async throws {
        try await checkOwnership(for: selection.owner)
        let offers = try await PremiumOffer.available()
        guard let offer = offers.first(where: { selection.matches($0.channelValue) }) else {
            throw BillingFailure.priceChanged
        }
        try Task.checkCancellation()
        while let update = expiredUpdate {
            expiredUpdate = nil
            try await checkOwnership(for: selection.owner, group: update.subscriptionGroupID)
            try Task.checkCancellation()
        }
        guard let scene = activeScene, AppStore.canMakePayments else { throw BillingFailure.unavailable }
        guard preparing?.id == id, Self.presentation == id,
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
        // Keep the initiating sheet separate from the optional receipt token.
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
