import 'dart:async';
import 'package:flutter/foundation.dart';
import 'core/api_exception.dart';
import 'core/play_billing.dart';

class BillingAccount {
  const BillingAccount({
    required this.userId,
    required this.accessToken,
    required this.scope,
    this.allowAutoRestore = true,
    this.lineage,
    this.deleting = false,
  });
  final String userId, accessToken;
  final Object scope;
  // Token renewal changes scope but keeps this account session's lineage.
  final Object? lineage;
  final bool deleting;
  final bool allowAutoRestore;
}

/// One transaction's retry budget and server delay. A renewal and an older
/// unfinished period can be processing at the same time.
class _ProcessingPurchase {
  _ProcessingPurchase(this.evidence);

  PlayPurchase evidence;
  // Swift indexes the signature of the open entry. A current entitlement
  // already marked acknowledged may carry a different, unindexed JWS.
  String? openToken;
  int attempts = 0;
  Duration? serverDelay;
  Timer? timer;
  bool due = false;

  void cancelTimer() {
    timer?.cancel();
    timer = null;
    due = false;
  }
}

/// One native launch, including the interval before the method channel
/// acknowledges presentation. A new launch can have exactly the same owner.
class _PaymentSheet {
  _PaymentSheet(this.owner, this.previousTransactions);
  final String owner;
  final int startedAtMillis = DateTime.now().millisecondsSinceEpoch;
  final Set<String> previousTransactions;
  PlayBillingEvent? queuedResult;
}

// Only retain the result for this inventory. A later Transaction.updates
// notification can identify the approval even after finish() has been sent.
typedef _HistoricalResult = ({
  int sequence,
  BillingVerification? answer,
  String? refusal,
});

// A later StoreKit read can expose the open transaction before or after
// the server's verification. Join both facts within one account and read.
class _StoreKitConfirmation {
  bool verified = false;
  bool requested = false;
  String? openToken;
}

class _StoreKitRead {
  _StoreKitRead({this.startup = false, this.deferred = const {}});
  final bool startup;
  // These transactions keep their retry deadline. Only an actual observation
  // in this inventory or a live update puts them in seen.
  final Set<String> deferred;
  final seen = <String>{};
  final confirmations = <(String, String?), _StoreKitConfirmation>{};
  final historical = <String, _HistoricalResult>{};
  final startupPending = <String>{};
  Set<String>? owned;
  List<PlayPurchase>? queued;
  bool queueComplete = true;

  Future<void> readQueue(StoreKitGateway store) async {
    if (queued != null) return;
    try {
      queued = await store.queryUnfinishedPurchases();
    } on IncompleteStoreKitInventory catch (partial) {
      queued = partial.purchases;
      queueComplete = false;
    } catch (_) {
      queued = const [];
      queueComplete = false;
    }
  }
}

/// The verification in flight for one purchase token, shared by every caller
/// that asks for that token meanwhile.
class _BillingVerificationRequest {
  _BillingVerificationRequest(this.purchaseState);

  /// Play state of the purchase whose verification started this request.
  final String purchaseState;
  // StoreKit may publish an approval after the unfinished queue supplied
  // the same transaction. Keep its live status alongside the original JWS.
  PlayPurchase? liveUpdate;
  int? sequence;
  late final Future<BillingVerification> result;
}

/// The purchase context of the current account, with when it was read and the
/// entitlement applied at that time.
class _PurchaseContextRead {
  const _PurchaseContextRead(
    this.context,
    this.readAt,
    this.entitlementSequence,
  );
  final BillingPurchaseContext? context;
  final DateTime readAt;
  final int entitlementSequence;
}

/// An operation started by the application or the user. Each one starts only
/// while the controller is not busy, so at most one runs at a time. The
/// verification of a Play event is not one of them: it may overlap any.
enum _BillingOperation {
  loadingCatalog,
  checkingAccess,
  purchasing,
  restoring,
  retryingProcessing,
}

/// Only an explicit user gesture may present the system's sync prompt.
enum _RestoreReason { startup, resume, user, reconcile }

/// Why Google Play refuses a new checkout for the current account.
enum PlayCheckoutBlock {
  none,

  /// The account's Play subscription is on hold or paused (payment issue).
  paymentIssue,

  /// A premium receipt exists on the device's Play account but gives this
  /// FuzeVPN account no access: unknown owner, another owner, or inactive.
  existingReceipt,
}

/// The server entitlement observed together with a Play receipt read.
typedef _EntitlementBasis = (String, bool, String?, DateTime?);

/// What the latest read of the device's Play receipts found for this scope.
sealed class _PlayReceipts {
  const _PlayReceipts();
}

/// No read yet, or the linked receipt it found has lapsed since.
final class _UnknownReceipts extends _PlayReceipts {
  const _UnknownReceipts();
}

final class _NoReceipts extends _PlayReceipts {
  const _NoReceipts();
}

/// Only receipts that give this account no access.
final class _UnlinkedReceipts extends _PlayReceipts {
  const _UnlinkedReceipts();
}

/// A receipt of this account.
final class _LinkedReceipt extends _PlayReceipts {
  const _LinkedReceipt({
    required this.suspended,
    required this.foreign,
    required this.basis,
  });

  /// On hold or paused in Play.
  final bool suspended;

  /// A receipt of another owner was seen in the same read.
  final bool foreign;

  /// The server entitlement observed with that read.
  final _EntitlementBasis? basis;
}

/// Purchase tokens stay in memory. Only the authenticated API grants access.
class BillingController extends ChangeNotifier {
  BillingController({
    required this._gateway,
    required this._api,
    required this._currentAccount,
    this._autoRestore = false,
    this._networkMessage,
    List<Duration> processingRetryDelays = const [
      Duration(seconds: 2),
      Duration(seconds: 4),
      Duration(seconds: 8),
      Duration(seconds: 12),
      Duration(seconds: 16),
    ],
  }) : _processingRetryDelays = List.unmodifiable(processingRetryDelays) {
    if (processingRetryDelays.length > 5 ||
        processingRetryDelays.any((delay) => delay.isNegative)) {
      throw ArgumentError('invalid_processing_retry_delays');
    }
    syncAccount();
    _events = _gateway.events.listen(
      (event) {
        syncAccount();
        _queueEvent(event);
      },
      onError: (Object _) {
        if (!_disposed && _waitingSheet != null) {
          _waitingSheet = null;
          messageKey = 'billing.purchaseError';
          _emit();
        }
      },
    );
  }
  final PlayBillingGateway _gateway;
  StoreKitGateway? get _storeKit =>
      BillingStore.current == BillingStore.appStore &&
          _gateway is StoreKitGateway
      ? _gateway
      : null;
  final BillingApiRepository _api;
  final BillingAccount? Function() _currentAccount;
  final bool _autoRestore;

  /// The message that says what the phone's network shows after a failure
  /// that may come from it, or null (no future) when it cannot say more.
  final Future<String?>? Function(Object error)? _networkMessage;
  final List<Duration> _processingRetryDelays;
  late final StreamSubscription<PlayBillingEvent> _events;
  Future<void> _eventQueue = Future.value();
  Future<void> _entitlementQueue = Future.value();
  int _entitlementSequence = 0;
  int _appliedEntitlementSequence = 0;
  // Changes on a new server answer, even when it returns the same object.
  int get subscriptionRevision => _appliedEntitlementSequence;
  BillingAccount? _account;
  // A renewed account keeps its selection. A different login never does.
  Object? get accountIdentity => _account?.lineage ?? _account?.scope;
  // The purchase context last read successfully for this account. A new read
  // or an account change drops it, so it never describes another account.
  _PurchaseContextRead? _contextRead;
  BillingPurchaseContext? get _context => _contextRead?.context;
  BillingSubscription? subscription;
  List<PlaySubscriptionPlan> plans = const [];
  int accountRevision = 0;
  int _entitlementRevision = 0;
  int _subscriptionReadRevision = 0;
  int _appliedSubscriptionReadRevision = 0;
  bool catalogLoaded = false;
  _BillingOperation? _operation;
  bool _eventWorking = false;
  final Set<String> _unsettledTokens = {};
  // The message of the server's final refusal of each transaction that
  // blocks checkout, until a verification or a store read
  // settles it: the card keeps the reason once the message is cleared.
  final Map<String, String> _storeRefusals = {};
  // Unfinished transactions of this account that the server has not verified
  // yet. They neither show anything nor block a checkout: they only prove that
  // this account paid.
  final Set<String> _unverifiedUnfinished = {};
  // Both inventories must have completed during the same reconciliation.
  bool _inventoryComplete = false;
  // This account asked for an approval. An explicit restore dismisses the
  // pending indication, but nothing ever tells that the answer was no.
  _PaymentSheet? _approvalSheet;
  bool get _approvalAsked => _approvalSheet != null;
  final _knownTransactions = <String>{};
  final Map<String, _ProcessingPurchase> _processingPurchases = {};
  // Only one restore can run at a time. While it reads Play, callbacks for
  // this account can supply newer evidence, independently for each token.
  Map<String, PlayPurchase>? _restoreUpdates;
  // Deduplicate StoreKit updates, entitlements and unfinished transactions
  // for this restore only. A subsequent restore may retry a failed finish.
  _StoreKitRead? _storeKitRead;
  bool _foreground = true;
  // Null: no lifecycle report since the last resume (direct callers restore
  // as before). False: only inactive since then. True: the app left the screen.
  bool? _leftScreenSinceResume;
  // [_leftScreenSinceResume] when the relay reported the last resumed state,
  // until [onAppResumed] takes it: work awaited before that call cannot let
  // a later inactive state (a payment sheet) inherit an earlier return.
  ({bool? leftScreen})? _reportedResume;
  // Ask to Buy can return before a transaction or receipt exists.
  bool _deferred = false;
  bool get _unsettledPurchase => _deferred || _unsettledTokens.isNotEmpty;
  bool _disposed = false;
  bool _activated = false;
  _PaymentSheet? _waitingSheet;
  bool _revocationPending = false;
  String? _pendingIntent;
  PlayPurchase? _unclaimed;

  /// Changes when the user gives up the purchase being prepared. Whoever
  /// prepares one compares it before asking for the payment sheet.
  int purchasePreparation = 0;
  String? _messageKey;
  int _messageRevision = 0;

  /// How many times the server's answer was read while the message on screen
  /// was not to be kept: each one ends a failure to reach it.
  int get answersRead => _answersRead;
  int _answersRead = 0;

  /// Messages that only concern an account without the access: its opening,
  /// here or elsewhere, ends them.
  static bool endedByAccess(String? message) => const {
    playPaymentIssueMessageKey,
    playExistingReceiptMessageKey,
    appleAccountMismatchMessageKey,
    'billing.catalogError',
    'billing.comingSoon',
    'billing.inactive',
    'billing.offerChanged',
    'billing.otherPaymentDue',
    'billing.purchaseError',
    'billing.purchaseRefused',
    'billing.restoreEmpty',
    'billing.restoreError',
    'billing.storeUnavailable',
    'billing.unavailable',
  }.contains(message);

  /// Failures to reach the service: its next answer ends them.
  static bool endedByAnswer(String? message) => const {
    'guest.serviceUnavailable',
    'network.apiUnreachable',
    'network.captivePortal',
    'network.offline',
    'network.unvalidated',
  }.contains(message);
  _PlayReceipts _playReceipts = const _UnknownReceipts();
  final Map<String, _BillingVerificationRequest> _verificationInFlight = {};

  static const playPaymentIssueMessageKey = 'billing.playOnHold';
  static const playExistingReceiptMessageKey = 'billing.playReceiptUnlinked';
  static const appleAccountMismatchMessageKey = 'billing.appleAccountMismatch';
  static const testPurchaseRejectedMessageKey = 'billing.testPurchaseRejected';

  String? get messageKey => _messageKey;
  set messageKey(String? value) {
    _messageKey = value;
    _messageRevision++;
  }

  // An unsolicited update on Welcome keeps the pending-payment reminder.
  // When returning from Offers, retain the failure the user has just seen
  // until a newer billing result or a change of account supersedes it.
  int? _returnedErrorRevision;
  bool get returnedVerificationError =>
      _returnedErrorRevision == _messageRevision &&
      messageKey == 'billing.verificationError' &&
      hasUnsettledPurchase;

  void returnFromOffers() {
    if (_disposed || messageKey != 'billing.verificationError') return;
    _returnedErrorRevision = _messageRevision;
    notifyListeners();
  }

  PlaySubscriptionPlan? offeredPlan(PlaySubscriptionPlan? selection) =>
      selection == null ? null : plans.where(selection.sameOffer).firstOrNull;

  /// Only a choice from the current catalogue answers an offer change.
  bool confirmOffer(PlaySubscriptionPlan plan) {
    if (isBusy ||
        !catalogLoaded ||
        subscription?.hasAccess == true ||
        offeredPlan(plan) == null) {
      return false;
    }
    if (messageKey == 'billing.offerChanged') {
      messageKey = null;
      _emit();
    }
    return true;
  }

  bool get isLoadingCatalog => _operation == _BillingOperation.loadingCatalog;
  bool get isRestoring => _operation == _BillingOperation.restoring;
  bool get isCheckingAccess => _operation == _BillingOperation.checkingAccess;
  // The store owns a single presentation, even across a change of account.
  Completer<void>? _management;
  bool get isManaging => _management != null;

  /// Fire TV and Amazon Appstore installs can read the common entitlement,
  /// but cannot query receipts, open Play or sell a subscription.
  bool get supportsPlay =>
      _gateway is! UnavailablePlayBillingGateway ||
      _gateway.code != UnavailablePlayBillingGateway.otherStoreCode;

  bool get isBusy =>
      _operation != null ||
      _eventWorking ||
      _waitingSheet != null ||
      isManaging;

  /// A StoreKit update can grant access while a sheet still awaits its own
  /// answer. Keep checkout, restore and deletion fenced, but let the user
  /// retry the server read if the VPN right could not be loaded.
  bool get canRefreshSubscription =>
      !isBusy ||
      (_waitingSheet != null &&
          _storeKit != null &&
          _operation == null &&
          !_eventWorking &&
          subscription?.hasAccess == true);

  /// Ends [operation] if it is the one running: an operation never ends
  /// another one. Only then is the access known, whatever a read found before
  /// the check of a receipt: a purchase or a restoration is no longer told as
  /// successful without it.
  void _endOperation(_BillingOperation operation) {
    if (_operation != operation) return;
    _operation = null;
    if (subscription?.hasAccess == false &&
        const {
          'billing.restored',
          'billing.success',
          'billing.active',
          'billing.playManaged',
          'billing.webManaged',
        }.contains(_messageKey)) {
      _messageKey = null;
    }
  }

  /// Whether the UI may offer a purchase. Play itself still decides.
  bool get purchaseAllowed => _purchaseAllowedByServer && !playCheckoutBlocked;

  bool get deletingAccount => _account?.deleting == true;

  /// An open payment sheet or a request still awaiting a parent's answer.
  /// An explicit successful restore can dismiss an unanswered request.
  bool get awaitingPaymentDecision => _waitingSheet != null || _deferred;

  /// Both the offers and the welcome page can relay the last receipt result.
  /// Only a successful empty read can retire a store-specific block.
  bool receiptMessageEnded(String? key) => switch (key) {
    'billing.pending' ||
    'billing.verifying' ||
    'billing.verificationError' => !hasUnsettledPurchase,
    playExistingReceiptMessageKey ||
    appleAccountMismatchMessageKey ||
    playPaymentIssueMessageKey ||
    testPurchaseRejectedMessageKey =>
      _playReceipts is _NoReceipts &&
          _storeRefusals.isEmpty &&
          !_unsettledPurchase,
    _ => false,
  };

  /// A purchase of this account waits for its confirmation (pending,
  /// processing or not verified yet): no other purchase is offered meanwhile.
  bool get hasUnsettledPurchase => _account != null && _unsettledPurchase;

  /// This account asked for an approval, which may still be given: restores
  /// without a receipt dismiss its indication, not the request.
  bool get approvalAsked => _account != null && _approvalAsked;

  bool get _purchaseAllowedByServer =>
      supportsPlay &&
      !deletingAccount &&
      !_unsettledPurchase &&
      _account != null &&
      _context?.purchaseAllowed == true &&
      subscription?.hasAccess == false &&
      !otherPaymentDue;

  /// The subscription taken elsewhere waits for a payment that its provider
  /// still tries to collect: a second one here could be charged as well.
  bool get otherPaymentDue =>
      _account != null &&
      subscription?.status == 'past_due' &&
      subscription?.hasAccess == false &&
      subscription?.managedByLocalStore == false;

  /// What the server's answer says when it refuses a purchase.
  String get _purchaseRefusedMessageKey =>
      otherPaymentDue ? 'billing.otherPaymentDue' : 'billing.purchaseRefused';

  /// Why this account, without access, is offered no purchase while no receipt
  /// of the store explains it; null when one is offered, or while the server's
  /// answer is being read again. Loading the plans again asks for a new answer.
  String? get purchaseBlockedMessageKey {
    if (!supportsPlay ||
        deletingAccount ||
        _account == null ||
        isBusy ||
        subscription?.hasAccess == true ||
        _unsettledPurchase ||
        playCheckoutBlocked ||
        _purchaseAllowedByServer) {
      return null;
    }
    return _context == null
        ? 'guest.serviceUnavailable'
        : _purchaseRefusedMessageKey;
  }

  /// Play refuses a new checkout while any premium receipt exists on the
  /// device's Play account (`already_owned`), whatever its owner or
  /// suspension. StoreKit also blocks a receipt refused by the service,
  /// independently of any changes to the account's Web subscription.
  PlayCheckoutBlock get playCheckoutBlock {
    final current = subscription;
    final receipts = _playReceipts;
    if (!supportsPlay ||
        _account == null ||
        current?.hasAccess == true ||
        _unsettledPurchase) {
      return PlayCheckoutBlock.none;
    }
    if (_storeRefusals.isNotEmpty) return PlayCheckoutBlock.existingReceipt;
    if (receipts is _NoReceipts) return PlayCheckoutBlock.none;
    final serverHold =
        current?.managedByLocalStore == true && current?.status == 'past_due';
    if (serverHold || (receipts is _LinkedReceipt && receipts.suspended)) {
      return PlayCheckoutBlock.paymentIssue;
    }
    return receipts is _UnknownReceipts
        ? PlayCheckoutBlock.none
        : PlayCheckoutBlock.existingReceipt;
  }

  bool get playCheckoutBlocked => playCheckoutBlock != PlayCheckoutBlock.none;

  /// The latest read found receipts, none of them for this account, and this
  /// account neither buys nor paid anything the server could still confirm.
  /// A different Apple Account can hide a pending payment, even with both
  /// inventories complete. The service must also allow a new purchase.
  bool get holdsOnlyForeignReceipts =>
      _playReceipts is _UnlinkedReceipts &&
      _purchaseAllowedByServer &&
      (_storeKit == null || _inventoryComplete) &&
      !_approvalAsked &&
      _storeRefusals.values.every(
        (key) => key == appleAccountMismatchMessageKey,
      ) &&
      _unverifiedUnfinished.isEmpty &&
      _verificationInFlight.isEmpty &&
      !isBusy;

  String? get playCheckoutBlockedMessageKey => switch (playCheckoutBlock) {
    PlayCheckoutBlock.none => null,
    PlayCheckoutBlock.paymentIssue => playPaymentIssueMessageKey,
    PlayCheckoutBlock.existingReceipt => _existingReceiptMessageKey,
  };

  /// A refused test transaction is not a subscription of another account:
  /// it keeps its own reason, unless a receipt of another owner was seen.
  String get _existingReceiptMessageKey {
    if (storeAccountMismatch) return appleAccountMismatchMessageKey;
    final receipts = _playReceipts;
    final testOnly =
        _storeRefusals.isNotEmpty &&
        _storeRefusals.values.every(
          (key) => key == testPurchaseRejectedMessageKey,
        ) &&
        receipts is! _UnlinkedReceipts &&
        !(receipts is _LinkedReceipt && receipts.foreign);
    return testOnly
        ? testPurchaseRejectedMessageKey
        : playExistingReceiptMessageKey;
  }

  /// Try a different login or a fresh guest secret first. Only the guest
  /// restore endpoint can establish that this receipt cannot be recovered.
  bool get storeAccountMismatch =>
      _storeKit != null &&
      !hasUnlinkedGuestReceipt &&
      (_storeRefusals.containsValue(appleAccountMismatchMessageKey) ||
          _playReceipts is _UnlinkedReceipts);

  /// Play management resolves a hold or shows the receipt that blocks
  /// checkout, even without access.
  bool get canManagePlaySubscription =>
      supportsPlay &&
      _account != null &&
      !storeAccountMismatch &&
      (subscription?.managedByLocalStore == true || playCheckoutBlocked);

  void syncAccount() {
    if (_disposed) return;
    final next = _currentAccount();
    if (next?.userId == _account?.userId &&
        identical(next?.scope, _account?.scope)) {
      final changed = _account?.deleting != next?.deleting;
      if (_pendingIntent != null &&
          _account?.allowAutoRestore == false &&
          next?.allowAutoRestore == true) {
        scheduleMicrotask(_tryIntent);
      }
      _account = next;
      if (changed) {
        if (deletingAccount) cancelPurchasePreparation();
        _emit();
      }
      return;
    }
    final renewed =
        next != null &&
        next.userId == _account?.userId &&
        next.lineage != null &&
        identical(next.lineage, _account?.lineage);
    if (!renewed && _account != null) _pendingIntent = null;
    _account = next;
    accountRevision++;
    // New-session events must not wait for an old session's network request.
    // The abandoned queue still checks accountRevision before applying results.
    _eventQueue = Future.value();
    _entitlementQueue = Future.value();
    _entitlementSequence = 0;
    _appliedEntitlementSequence = 0;
    _entitlementRevision = 0;
    _subscriptionReadRevision = 0;
    _appliedSubscriptionReadRevision = 0;
    _invalidateNativePreparation();
    _contextRead = null;
    // The verified right remains readable while the same guest awaits the
    // direct answer. Waiting for that answer would also block auto-restore.
    final sameStoreSession = renewed && _storeKit != null;
    if (!sameStoreSession ||
        _waitingSheet == null ||
        subscription?.hasAccess != true) {
      subscription = null;
    }
    plans = const [];
    catalogLoaded = false;
    _operation = null;
    _eventWorking = false;
    if (!sameStoreSession) {
      _cancelProcessingTimers();
      _processingPurchases.clear();
      _unsettledTokens.clear();
      _storeRefusals.clear();
      _unverifiedUnfinished.clear();
      _knownTransactions.clear();
    }
    _restoreUpdates = null;
    _storeKitRead = null;
    _inventoryComplete = false;
    for (final entry in _processingPurchases.entries) {
      final item = entry.value;
      (item.evidence.unfinishedOnly ? _unverifiedUnfinished : _unsettledTokens)
          .add(entry.key);
      _scheduleProcessingRetry(item);
    }
    // Ask to Buy belongs to the account session, not its current access token.
    // The old token's requests and receipt snapshots are still discarded.
    if (!renewed) {
      _approvalSheet = null;
      _deferred = false;
      _unlinkedGuestReceipt = null;
    }
    _playReceipts = const _UnknownReceipts();
    if (!renewed || _storeKit == null) _waitingSheet = null;
    _activated = _waitingSheet != null;
    // The result may already be queued behind a verification using the old
    // token. The old queue is invalid, but StoreKit will not resend pending.
    if (_waitingSheet?.queuedResult case final result?) _queueEvent(result);
    _revocationPending = false;
    messageKey = null;
    _verificationInFlight.clear();
    if (_autoRestore && next != null && next.allowAutoRestore) {
      final revision = accountRevision;
      final management = _management;
      scheduleMicrotask(() async {
        // A presentation belonging to the previous account must not consume
        // the new account's first restore.
        if (management != null) await management.future;
        if (!_current(revision)) return;
        unawaited(_restorePurchases(_RestoreReason.startup));
      });
    }
    // Login may outlast the presence of the receipt in the local inventory.
    // Join the normal startup read, which deduplicates re-signed evidence.
    final unclaimed = _unclaimed;
    if (unclaimed != null && next?.allowAutoRestore == true) {
      _unclaimed = null;
      _queueEvent(PlayBillingEvent(type: 'purchases', purchases: [unclaimed]));
    }
    _emit();
  }

  /// Native code drops a checkout whose sheet is not open yet.
  void _invalidateNativePreparation() {
    final gateway = _gateway;
    if (gateway is! BillingSessionGateway) return;
    unawaited(
      (gateway as BillingSessionGateway).invalidateAccount().catchError(
        (Object _) {},
      ),
    );
  }

  bool _current(int revision) {
    syncAccount();
    return !_disposed && revision == accountRevision && _account != null;
  }

  bool _catalogCurrent(int revision) {
    syncAccount();
    return !_disposed && revision == accountRevision;
  }

  /// Asks the store to refresh the receipts. A failure or a closed password
  /// prompt is returned, not thrown: the receipts already on the device are
  /// read anyway, and it is reported only if they hold nothing.
  static Future<PlayBillingException?> _syncReceipts(
    StoreKitGateway store,
  ) async {
    try {
      await store.syncPurchases();
      return null;
    } on PlayBillingException catch (error) {
      return error;
    }
  }

  // A receipt without a recoverable guest can still be managed after a failed
  // presentation. Only an inventory or an identity change retires that proof.
  String? _unlinkedGuestReceipt;
  bool get hasUnlinkedGuestReceipt => _unlinkedGuestReceipt != null;

  void rememberUnlinkedGuestReceipt(PlayPurchase purchase) {
    _unlinkedGuestReceipt = purchase.verificationKey;
    if (messageKey == appleAccountMismatchMessageKey) {
      messageKey = playExistingReceiptMessageKey;
    }
  }

  /// Anonymous recovery reported 409 app_store_purchase_unclaimed. Do not
  /// submit the receipt until login or explicit guest adoption.
  void rememberUnclaimedPurchase(PlayPurchase? purchase) {
    if (_storeKit != null) _unclaimed = purchase;
  }

  void _reconcileGuestReceipt(List<PlayPurchase> purchases) {
    final key = _unlinkedGuestReceipt;
    if (key != null && !purchases.any((p) => p.verificationKey == key)) {
      _unlinkedGuestReceipt = null;
    }
  }

  /// Anonymous recovery only discovers receipts. The guest endpoint verifies
  /// ownership before the application adopts a session or grants any access.
  Future<List<PlayPurchase>> queryRecoveryPurchases({
    bool userInitiated = false,
  }) async {
    final store = _storeKit;
    PlayBillingException? unsynced;
    final revision = accountRevision;
    if (userInitiated && store != null) {
      unsynced = await _syncReceipts(store);
      if (!_catalogCurrent(revision)) {
        throw const PlayBillingException('cancelled');
      }
    }
    final purchases = await _gateway.queryOwnedPurchases();
    if (!_catalogCurrent(revision)) {
      throw const PlayBillingException('cancelled');
    }
    final premium = purchases.where((p) => p.productId == 'premium').toList();
    if (premium.isEmpty && unsynced != null) throw unsynced;
    _reconcileGuestReceipt(premium);
    return premium;
  }

  void _observeConfirmation(
    PlayPurchase purchase,
    _StoreKitRead? read, {
    bool verified = false,
  }) {
    final store = _storeKit;
    if (store == null || purchase.state != 'purchased') return;
    final key = (purchase.verificationKey, purchase.obfuscatedAccountId);
    final confirmation =
        read?.confirmations.putIfAbsent(key, _StoreKitConfirmation.new) ??
        _StoreKitConfirmation();
    if (verified) confirmation.verified = true;
    if (!purchase.acknowledged) {
      confirmation.openToken ??= purchase.purchaseToken;
    } else if (verified) {
      final item = _processingPurchases[purchase.verificationKey];
      if (item?.evidence.obfuscatedAccountId == purchase.obfuscatedAccountId) {
        confirmation.openToken ??= item?.openToken;
      }
    }
    final token = confirmation.openToken;
    if (token == null || !confirmation.verified || confirmation.requested) {
      return;
    }
    confirmation.requested = true;
    // A finish failure leaves the transaction available for a later restore.
    // It cannot invalidate an entitlement already confirmed by the server.
    store.finishTransaction(token).ignore();
  }

  void acceptRecoveredSubscription({
    required BillingSubscription recovered,
    required String purchaseStatus,
    required PlayPurchase purchase,
  }) {
    syncAccount();
    if (_disposed || _account == null) return;
    // The guest endpoint supplied the subscription, not approval to finish
    // a StoreKit transaction. Keep its snapshot until purchases/verify replies.
    _appliedEntitlementSequence = ++_entitlementSequence;
    _entitlementRevision++;
    subscription = recovered;
    _rememberTransaction(purchase);
    _storeRefusals.remove(purchase.verificationKey);
    _rememberLinkedReceipt(suspended: purchase.suspended, foreign: false);
    _activated = true;
    if (purchaseStatus == 'pending') {
      _unsettledTokens.add(purchase.verificationKey);
      messageKey = 'billing.pending';
    } else {
      messageKey = recovered.hasAccess
          ? 'billing.restored'
          : purchase.suspended
          ? playPaymentIssueMessageKey
          : 'billing.inactive';
    }
    if (_storeKit != null) unawaited(submitUnclaimedPurchase(purchase));
    _emit();
  }

  /// The client has selected and adopted a session following guest recovery.
  /// A 201 or an unclaimed receipt must go through the normal verification.
  Future<void> submitUnclaimedPurchase(PlayPurchase purchase) async {
    syncAccount();
    final store = _storeKit;
    if (_disposed ||
        _account == null ||
        store == null ||
        _processingPurchases.containsKey(purchase.verificationKey)) {
      return;
    }
    if (_unclaimed?.verificationKey == purchase.verificationKey) {
      _unclaimed = null;
    }
    final revision = accountRevision;
    final replay =
        _autoRestore && !_account!.allowAutoRestore && _storeKitRead == null;
    if (replay) _storeKitRead = _StoreKitRead();
    _restoreUpdates?[purchase.verificationKey] = purchase;
    await _verify([purchase], revision, restoring: true);
    if (!_current(revision)) return;
    if (replay) {
      await _replayUnfinished(store, revision, guest: true);
    } else {
      _emit();
    }
  }

  void _emit() {
    if (!_disposed) notifyListeners();
    // Let a running checkout or restore finish. Its receipt callbacks must
    // remain free to run while this account waits for the next rights read.
    if (!_disposed && !isBusy && _revocationPending) {
      _revocationPending = false;
      final revision = accountRevision;
      scheduleMicrotask(() => _refreshSubscription(silentRevision: revision));
    }
    // A timer may have fired while a sheet, a restore or another retry was
    // busy. Keep its deadline instead of waiting the entire delay again.
    if (!_disposed &&
        _foreground &&
        !isBusy &&
        _processingPurchases.values.any((item) => item.due)) {
      final revision = accountRevision;
      scheduleMicrotask(() => _retryProcessing(revision));
    }
    if (_pendingIntent != null && !_disposed && !isBusy) {
      scheduleMicrotask(_tryIntent);
    }
  }

  static _EntitlementBasis? _basisOf(BillingSubscription? value) =>
      value == null
      ? null
      : (value.status, value.hasAccess, value.provider, value.expiresAt);

  /// Remembers a receipt of this account with the entitlement now applied.
  void _rememberLinkedReceipt({
    required bool suspended,
    required bool foreign,
  }) {
    _playReceipts = _LinkedReceipt(
      suspended: suspended,
      foreign: foreign,
      basis: _basisOf(subscription),
    );
  }

  /// A linked receipt is this account's own subscription. Once a newer server
  /// entitlement differs from the one observed with that read (expiry, refund,
  /// end of a hold), Play may no longer hold it: forget it until the next
  /// read. A receipt of another owner seen in the same read still blocks.
  void _forgetLapsedLinkedReceipt() {
    final receipts = _playReceipts;
    if (receipts is! _LinkedReceipt ||
        _basisOf(subscription) == receipts.basis) {
      return;
    }
    _playReceipts = receipts.foreign
        ? const _UnlinkedReceipts()
        : const _UnknownReceipts();
  }

  /// H-R11-01-01: an operation's late outcome never replaces a message
  /// published after it started, such as a newer Play event verification.
  /// Returns the revision to compare for the same operation's next outcome.
  int _publishOutcome(int since, String key) {
    if (since != _messageRevision) return -1;
    messageKey = key;
    return _messageRevision;
  }

  void _cancelProcessingTimers() {
    for (final item in _processingPurchases.values) {
      item.cancelTimer();
    }
  }

  void _deferVerification(PlayPurchase evidence, Duration? delay) {
    final key = evidence.verificationKey;
    final item = _processingPurchases.putIfAbsent(
      key,
      () => _ProcessingPurchase(evidence),
    );
    item.cancelTimer();
    item.evidence = evidence;
    item.serverDelay =
        delay != null &&
            delay >= const Duration(seconds: 1) &&
            (_storeKit != null || delay <= const Duration(seconds: 60))
        ? delay
        : null;
    _scheduleProcessingRetry(item);
  }

  void _scheduleProcessingRetry(_ProcessingPurchase item) {
    final exhausted = item.attempts >= _processingRetryDelays.length;
    if ((!_foreground && _storeKit == null) ||
        item.timer != null ||
        item.due ||
        (exhausted && (_storeKit == null || item.serverDelay == null))) {
      return;
    }
    item.timer = Timer(
      item.serverDelay ?? _processingRetryDelays[item.attempts],
      () {
        item.timer = null;
        // Even after the last automatic attempt, a manual restore must
        // respect the final Retry-After or rate-limit window.
        if (exhausted) {
          item.serverDelay = null;
          return;
        }
        item.due = true;
        // A token renewal preserves this deadline. A different session
        // cancels the timer before it can fire.
        unawaited(_retryProcessing(accountRevision));
      },
    );
  }

  Future<void> _retryProcessing(int revision) async {
    if (!_current(revision) || !_foreground || isBusy) return;
    final item = _processingPurchases.values.where((p) => p.due).firstOrNull;
    if (item == null) return;
    item.due = false;
    item.attempts++;
    _operation = _BillingOperation.retryingProcessing;
    _emit();
    try {
      await _verify([item.evidence], revision, restoring: false);
    } finally {
      if (_current(revision) &&
          _operation == _BillingOperation.retryingProcessing) {
        _operation = null;
        _emit();
      }
    }
  }

  /// What the phone's network shows after [error], when the request may
  /// have failed on it: the operation then says that rather than its own
  /// message. Null (no future) without an error or a probe.
  Future<String?>? _networkFailure(Object? error) {
    if (error == null) return null;
    return _networkMessage
        ?.call(error)
        ?.then<String?>((String? key) => key, onError: (Object _) => null);
  }

  /// The message of a failed entitlement or context read when the phone's
  /// network explains nothing. Only a missing route (404), or a build without
  /// a billing service, means that subscriptions are not offered yet: any
  /// other failure is an outage.
  static String _contextFailureKey(Object? error) => switch (error) {
    ApiFailure(statusCode: 404) ||
    PlayBillingException() => 'billing.comingSoon',
    _ => 'guest.serviceUnavailable',
  };

  /// The latest read confirmed the access and only the purchase context is
  /// missing: this account needs none, so nobody is told. A restore still
  /// tells it, because it cannot recognise a receipt without that context.
  bool get _accessJustConfirmed =>
      subscription?.hasAccess == true &&
      _appliedSubscriptionReadRevision == _subscriptionReadRevision;

  /// [onFailure] receives the error of a request that failed. [keepMessage]:
  /// the message on screen is not compared with the answer.
  Future<bool> _refreshContext(
    int revision, {
    void Function(Object error)? onFailure,
    bool keepMessage = false,
  }) async {
    _contextRead = null;
    final readRevision = ++_subscriptionReadRevision;
    try {
      final read = _queueEntitlement(revision, () async {
        final sequence = ++_entitlementSequence;
        final entitlementRevision = _entitlementRevision;
        final subscriptionResult = await _api.getSubscription(
          _account!.accessToken,
        );
        if (!_current(revision)) return false;
        // Recovery can publish an already verified snapshot outside this queue.
        if (entitlementRevision == _entitlementRevision &&
            readRevision > _appliedSubscriptionReadRevision) {
          subscription = subscriptionResult;
          _appliedSubscriptionReadRevision = readRevision;
          _appliedEntitlementSequence = sequence;
          _forgetLapsedLinkedReceipt();
        }
        return true;
      });
      if (!await read || !_current(revision)) return false;
      BillingPurchaseContext? contextResult;
      if (supportsPlay) {
        contextResult = await _api.getPurchaseContext(_account!.accessToken);
        if (!_current(revision) ||
            !validBillingAccountId(contextResult.obfuscatedAccountId)) {
          return false;
        }
      }
      _contextRead = _PurchaseContextRead(
        contextResult,
        DateTime.now(),
        _appliedEntitlementSequence,
      );
      if (!keepMessage) _dropOutdatedMessage();
      return true;
    } catch (error) {
      onFailure?.call(error);
      return false;
    }
  }

  /// Withdraws a message that the answer just read contradicts, such as a
  /// refusal met at the last moment once the purchase is allowed. The revision
  /// stays: an outcome still awaited is published.
  void _dropOutdatedMessage() {
    _answersRead++;
    if (endedByAnswer(_messageKey) ||
        subscription?.hasAccess == true && endedByAccess(_messageKey) ||
        _purchaseAllowedByServer &&
            const [
              'billing.purchaseRefused',
              'billing.otherPaymentDue',
            ].contains(_messageKey)) {
      _messageKey = null;
    }
  }

  /// [keepMessage]: the plans are read again without the outcome on screen
  /// being erased or replaced.
  Future<void> loadPlans({bool keepMessage = false}) async {
    syncAccount();
    if (isBusy) return;
    _activated = true;
    final revision = accountRevision;
    _operation = _BillingOperation.loadingCatalog;
    if (!keepMessage) messageKey = null;
    var messageRevision = messageKey == null ? _messageRevision : -1;
    _emit();
    try {
      final result = await _gateway.queryPlans();
      if (!_catalogCurrent(revision)) return;
      // Validate even injected gateways; keep the SDK's exact display text.
      if (result.any(
            (p) =>
                p.productId != 'premium' ||
                !const ['monthly', 'yearly'].contains(p.basePlanId),
          ) ||
          result.map((p) => p.basePlanId).toSet().length != result.length) {
        throw const PlayBillingException('invalid_response');
      }
      plans = List.unmodifiable(result);
      catalogLoaded = true;
      // Without an account, the plans are the only answer read.
      if (_account == null && !keepMessage) _answersRead++;
      Object? failure;
      if (_account != null &&
          !await _refreshContext(
            revision,
            keepMessage: keepMessage,
            onFailure: (Object error) => failure = error,
          ) &&
          !_accessJustConfirmed) {
        final Future<String?>? network = _networkFailure(failure);
        final String? networkMessage = network == null ? null : await network;
        if (_current(revision)) {
          messageRevision = _publishOutcome(
            messageRevision,
            networkMessage ?? _contextFailureKey(failure),
          );
        }
      }
      if (_catalogCurrent(revision) && plans.isEmpty) {
        _publishOutcome(messageRevision, 'billing.unavailable');
      }
    } catch (error) {
      if (_catalogCurrent(revision)) {
        plans = const [];
        catalogLoaded = true;
        _publishOutcome(messageRevision, switch (error) {
          PlayBillingException(
            code: UnavailablePlayBillingGateway.otherStoreCode,
          ) =>
            'billing.otherStore',
          // The network, or a store that did not answer in time: this
          // iPhone can buy, and the plans can be asked again.
          PlayBillingException(code: 'network') => 'billing.catalogError',
          _ => 'billing.storeUnavailable',
        });
      }
    } finally {
      if (_catalogCurrent(revision)) {
        _endOperation(_BillingOperation.loadingCatalog);
        _emit();
      }
    }
  }

  /// For a visit of the account tab: a subscription read in the last minute
  /// for this account is kept, so the tab does not show its check every time,
  /// unless an entitlement change (purchase, recovery) was applied since: only
  /// a fresh server context may then allow checkout again. The refresh button
  /// still reads it every time.
  Future<void> refreshSubscriptionIfStale() {
    syncAccount();
    final read = _contextRead;
    if (read != null &&
        read.entitlementSequence == _appliedEntitlementSequence &&
        DateTime.now().difference(read.readAt) < const Duration(minutes: 1)) {
      // Only the read is skipped: a visit still clears the previous message,
      // as a refresh does (an automatic restore may have published one).
      if (!isBusy) {
        messageKey = null;
        _emit();
      }
      return Future<void>.value();
    }
    return refreshSubscription();
  }

  Future<void> refreshSubscription() => _refreshSubscription();

  Future<void> _refreshSubscription({int? silentRevision}) async {
    syncAccount();
    if (_disposed || _account == null) return;
    final silent = silentRevision != null;
    if (silent && silentRevision != accountRevision) return;
    if (!canRefreshSubscription) {
      if (silent) _revocationPending = true;
      return;
    }
    _activated = true;
    final revision = accountRevision;
    _operation = _BillingOperation.checkingAccess;
    if (!silent) messageKey = null;
    final messageRevision = _messageRevision;
    _emit();
    Object? failure;
    final answered =
        await _refreshContext(
          revision,
          onFailure: (Object error) => failure = error,
        ) ||
        _accessJustConfirmed;
    final Future<String?>? network = answered || silent
        ? null
        : _networkFailure(failure);
    final String? networkMessage = network == null ? null : await network;
    if (!_current(revision)) return;
    _endOperation(_BillingOperation.checkingAccess);
    if (!answered && !silent) {
      _publishOutcome(
        messageRevision,
        networkMessage ?? _contextFailureKey(failure),
      );
    }
    _emit();
  }

  /// The user left before the payment sheet opened: the purchase being
  /// prepared must not open it any more. An open sheet keeps its own outcome.
  /// Nothing is notified here: a page calls it while it is being removed.
  void cancelPurchasePreparation() {
    purchasePreparation++;
    if (!_disposed && _operation == _BillingOperation.purchasing) {
      _invalidateNativePreparation();
    }
  }

  void _tryIntent() {
    syncAccount();
    final intent = _pendingIntent;
    if (_disposed ||
        intent == null ||
        !_foreground ||
        isBusy ||
        _account?.allowAutoRestore != true) {
      return;
    }
    _pendingIntent = null;
    unawaited(_purchase(null, intent: intent));
  }

  Future<void> purchase(PlaySubscriptionPlan plan) => _purchase(plan);

  Future<void> _purchase(PlaySubscriptionPlan? plan, {String? intent}) async {
    syncAccount();
    if (isBusy ||
        deletingAccount ||
        _account == null ||
        (intent == null && offeredPlan(plan) == null)) {
      return;
    }
    final revision = accountRevision;
    final preparation = purchasePreparation;
    // An explicit choice in the app replaces a pending App Store promotion.
    _pendingIntent = null;
    _operation = _BillingOperation.purchasing;
    messageKey = null;
    final messageRevision = _messageRevision;
    _emit();
    try {
      Object? failure;
      if (!await _refreshContext(
            revision,
            onFailure: (Object error) => failure = error,
          ) ||
          !_current(revision)) {
        final Future<String?>? network = _networkFailure(failure);
        final String? networkMessage = network == null ? null : await network;
        if (_current(revision)) {
          _publishOutcome(
            messageRevision,
            networkMessage ?? _contextFailureKey(failure),
          );
        }
        return;
      }
      if (deletingAccount) return;
      // A promoted purchase supplies a plan name, never a trusted product
      // or account binding. Read the current price only after authorization.
      if (intent != null && _purchaseAllowedByServer) {
        final catalogue = await _gateway.queryPlans();
        if (!_current(revision) || deletingAccount) return;
        plan = catalogue
            .where(
              (item) =>
                  item.productId == 'premium' && item.basePlanId == intent,
            )
            .firstOrNull;
      }
      // A known Play receipt does not refuse locally: it may be stale, and
      // the native pre-check reads the receipts again before any payment.
      if (!_purchaseAllowedByServer) {
        _publishOutcome(
          messageRevision,
          _unsettledPurchase
              ? 'billing.pending'
              : subscription?.hasAccess == true
              ? subscription?.managedByLocalStore == true
                    ? 'billing.playManaged'
                    : _storeKit != null && subscription?.provider != 'sumup'
                    ? 'billing.active'
                    : 'billing.webManaged'
              : _purchaseRefusedMessageKey,
        );
        return;
      }
      if (preparation != purchasePreparation) {
        _publishOutcome(messageRevision, 'billing.cancelled');
        return;
      }
      // The tap may predate a server refusal received during preparation.
      // Unlike an ordinary receipt snapshot, this decision requires a new
      // store read or a new verification before another checkout.
      if (_storeRefusals.isNotEmpty) {
        _publishOutcome(messageRevision, _existingReceiptMessageKey);
        return;
      }
      if (plan == null) {
        _publishOutcome(messageRevision, 'billing.offerChanged');
        return;
      }
      final sheet = _PaymentSheet(
        _context!.obfuscatedAccountId,
        Set.of(_knownTransactions),
      );
      _waitingSheet = sheet;
      try {
        await _gateway.launchSubscription(
          plan: plan,
          obfuscatedAccountId: sheet.owner,
        );
      } catch (_) {
        // A token renewal cancels a preparation but not an open sheet. If
        // native code rejects this launch there will be no further event.
        if (identical(_waitingSheet, sheet)) {
          _waitingSheet = null;
          if (!_current(revision)) _emit();
        }
        rethrow;
      }
      // Acceptance of the Play sheet does not prove payment or entitlement.
    } on PlayBillingException catch (error) {
      if (!_current(revision)) return;
      // An active store subscription of another FuzeVPN account blocks the
      // checkout: first offer recovery when StoreKit can restore a guest.
      if (error.code == 'account_mismatch') {
        _playReceipts = const _UnlinkedReceipts();
      }
      _publishOutcome(messageRevision, switch (error.code) {
        'cancelled' => 'billing.cancelled',
        'price_changed' => 'billing.offerChanged',
        'account_mismatch' => _existingReceiptMessageKey,
        _ => 'billing.purchaseError',
      });
      if (error.code == 'price_changed') {
        plans = const [];
        catalogLoaded = false;
      }
      if (error.code == 'already_owned') {
        // The purchase ends here and hands over to a restore, which only
        // starts while the controller is not busy.
        _endOperation(_BillingOperation.purchasing);
        await restorePurchases();
      }
    } catch (error) {
      final Future<String?>? network = _networkFailure(error);
      final String? networkMessage = network == null ? null : await network;
      if (_current(revision)) {
        _publishOutcome(
          messageRevision,
          networkMessage ?? 'billing.purchaseError',
        );
      }
    } finally {
      if (_current(revision)) {
        _endOperation(_BillingOperation.purchasing);
        _emit();
      }
    }
  }

  void _queueEvent(PlayBillingEvent event) {
    if (event.type == 'purchaseIntent') {
      if (_storeKit != null &&
          const ['monthly', 'yearly'].contains(event.basePlanId)) {
        _pendingIntent = event.basePlanId;
        scheduleMicrotask(_tryIntent);
      }
      return;
    }
    final revision = accountRevision;
    final sheet = _waitingSheet;
    if (_storeKit != null &&
        sheet != null &&
        event.type != 'revoked' &&
        event.obfuscatedAccountId == sheet.owner) {
      sheet.queuedResult = event;
    }
    _eventQueue = _eventQueue
        .then((_) async {
          if (_current(revision)) await _handleEvent(event);
        })
        .catchError((Object _) {});
  }

  void _rememberTransaction(PlayPurchase purchase) {
    final id = purchase.storeKitTransactionId;
    if (id == null) return;
    _knownTransactions.add(id);
    final sheet = _approvalSheet;
    final date = purchase.storeKitPurchaseDateMillis;
    // The first inventory can fail. The signed purchase date still identifies
    // an older renewal delivered later by Transaction.updates.
    if (sheet != null && date != null && date < sheet.startedAtMillis) {
      sheet.previousTransactions.add(id);
    }
  }

  bool _predatesApproval(String key) =>
      _approvalSheet?.previousTransactions.contains(key) == true;

  // StoreKit can expose a queued transaction as current during Retry-After.
  // Merge what the store knows without consuming a retry or granting access.
  bool _observeProcessing(PlayPurchase purchase) {
    final key = purchase.verificationKey;
    final item = _processingPurchases[key];
    if (item == null ||
        purchase.state != 'purchased' ||
        item.evidence.obfuscatedAccountId != purchase.obfuscatedAccountId) {
      return false;
    }
    final previous = item.evidence;
    if (purchase.unfinishedOnly) {
      if (!purchase.acknowledged) item.openToken = purchase.purchaseToken;
      return false;
    }
    // Keep an open entry observed in this read. A later complete inventory
    // may instead confirm that another device already finished it.
    final confirmation =
        _storeKitRead?.confirmations[(key, purchase.obfuscatedAccountId)];
    item.evidence = purchase;
    item.openToken = confirmation?.openToken;
    if (!previous.unfinishedOnly || _predatesApproval(key)) return false;
    _unverifiedUnfinished.remove(key);
    return _unsettledTokens.add(key);
  }

  void _resolveApproval() {
    _deferred = false;
    _approvalSheet = null;
  }

  void _refuseReceipt(String key, String refusal, {String? owner}) {
    if (owner == null || owner == _approvalSheet?.owner) _resolveApproval();
    _unsettledTokens.remove(key);
    _storeRefusals[key] = refusal;
  }

  // A verified, previously unfinished receipt has already been finished.
  // Reconcile its live status without submitting it again or rolling back
  // the server entitlement published by a more recent verification.
  void _reconcileLateUpdate(String key, _HistoricalResult result) {
    if (_predatesApproval(key)) return;
    final answer = result.answer;
    final current = result.sequence >= _appliedEntitlementSequence;
    if (answer != null && answer.purchaseStatus == 'verified') {
      if (!answer.subscription.hasAccess) return;
      _resolveApproval();
      if (subscription?.hasAccess == true &&
          (current ||
              messageKey == 'billing.pending' ||
              messageKey == 'billing.restoreEmpty')) {
        messageKey = 'billing.success';
      }
    } else if (result.refusal case final refusal?) {
      _refuseReceipt(key, refusal);
      if (current) messageKey = refusal;
    } else {
      _unverifiedUnfinished.remove(key);
      _unsettledTokens.add(key);
      if (current) {
        messageKey = switch (answer?.purchaseStatus) {
          'processing' => 'billing.verifying',
          'pending' => 'billing.pending',
          _ => 'billing.verificationError',
        };
      }
    }
    _emit();
  }

  Future<void> _handleEvent(PlayBillingEvent event) async {
    syncAccount();
    if (_disposed || _account == null) return;
    final revision = accountRevision;
    if (event.type == 'revoked') {
      final owner = event.obfuscatedAccountId;
      if (_storeKit == null) return;
      if (owner == null) {
        await _refreshSubscription(silentRevision: revision);
        return;
      }
      if (!validBillingAccountId(owner)) return;
      // The signed owner must match the server's binding for this session.
      // Only a new server answer may revoke access, even after a refund.
      final context =
          _context ?? await _api.getPurchaseContext(_account!.accessToken);
      if (_current(revision) && context.obfuscatedAccountId == owner) {
        await _refreshSubscription(silentRevision: revision);
      }
      return;
    }
    // StoreKit only sets the event-level owner for the result of the sheet.
    // Transaction.updates can carry a receipt of that same account meanwhile.
    final sheet = _waitingSheet;
    final fromSheet = sheet != null && event.obfuscatedAccountId == sheet.owner;
    if (event.type != 'purchases') {
      if (!fromSheet) return;
      _waitingSheet = null;
      _deferred = event.type == 'pending' && _storeKit != null;
      if (_deferred) _approvalSheet = sheet;
      messageKey = _deferred
          ? 'billing.pending'
          : event.type == 'cancelled'
          ? 'billing.cancelled'
          : 'billing.purchaseError';
      _emit();
      return;
    }
    if (_storeKit == null &&
        _context == null &&
        !await _refreshContext(revision)) {
      return;
    }
    if (!_current(revision)) return;
    final owner = _context?.obfuscatedAccountId;
    final owned = <PlayPurchase>[];
    var promoted = false;
    for (final purchase in event.purchases) {
      if (!_mayVerify(purchase, owner)) continue;
      final token = purchase.verificationKey;
      final processing = _processingPurchases[token];
      if (_storeKit != null && purchase.state == 'purchased') {
        _rememberTransaction(purchase);
        _verificationInFlight[token]?.liveUpdate = purchase;
        if (_observeProcessing(purchase)) promoted = true;
      }
      // Even a duplicate confirms that Play still holds this purchase. Once
      // retries are spent, a fresh restore owns the next verification.
      if (processing == null ||
          processing.attempts < _processingRetryDelays.length) {
        final read = _storeKitRead;
        if (read != null && !read.seen.add(token)) {
          _observeConfirmation(purchase, read);
          final previous = read.historical.remove(token);
          if (previous != null) _reconcileLateUpdate(token, previous);
          continue;
        }
        _restoreUpdates?[token] = purchase;
      }
      if (processing == null) owned.add(purchase);
    }
    if (owned.isEmpty) {
      // Only a result for the open sheet ends that presentation.
      if (fromSheet) _waitingSheet = null;
      if (fromSheet || promoted) _emit();
      return;
    }
    if (fromSheet || _storeKit == null) _waitingSheet = null;
    _eventWorking = true;
    if (owned.any((p) => !_predatesApproval(p.verificationKey))) {
      messageKey = 'billing.verifying';
    }
    _emit();
    try {
      await _verify(owned, revision, restoring: false, replayOwner: owner);
    } finally {
      if (_current(revision)) {
        _eventWorking = false;
        _emit();
      }
    }
  }

  bool _hasAccountMismatch(PlayPurchase purchase) =>
      _storeRefusals[purchase.verificationKey] ==
      appleAccountMismatchMessageKey;

  // A live refusal covers one payment, not the whole Apple account. Confirm
  // what the device still holds before offering a switch. This read must not
  // prompt, submit another verification or finish a transaction.
  Future<void> _confirmForeignReceipts(
    StoreKitGateway store,
    int revision,
    List<PlayPurchase> observed,
  ) async {
    bool eligible() =>
        _current(revision) &&
        _storeKitRead == null &&
        _purchaseAllowedByServer &&
        subscription?.status == 'inactive' &&
        !_approvalAsked &&
        _waitingSheet == null &&
        observed.every(_hasAccountMismatch);
    if (!eligible()) return;

    final refused = {
      for (final p in observed)
        if (p.state == 'purchased') (p.verificationKey, p.obfuscatedAccountId),
    };
    bool confirmed(PlayPurchase p) =>
        p.productId == 'premium' &&
        p.state == 'purchased' &&
        refused.contains((p.verificationKey, p.obfuscatedAccountId));

    try {
      final current = await store.queryOwnedPurchases();
      if (!eligible() ||
          !current.any((p) => !p.unfinishedOnly) ||
          !current.every(confirmed)) {
        return;
      }
      final unfinished = await store.queryUnfinishedPurchases();
      if (!eligible() || !unfinished.every(confirmed)) return;
    } catch (_) {
      // Partial inventories also throw. A full restore can try again later.
      return;
    }
    _playReceipts = const _UnlinkedReceipts();
    _inventoryComplete = true;
  }

  Future<T> _queueEntitlement<T>(int revision, Future<T> Function() operation) {
    // Reads and every purchase token share one server entitlement. Keep both
    // request execution and snapshot application in this scope's queue.
    final result = _entitlementQueue.then((_) {
      if (!_current(revision)) {
        throw const PlayBillingException('cancelled');
      }
      return operation();
    });
    _entitlementQueue = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  _BillingVerificationRequest _queueVerification(
    PlayPurchase purchase,
    int revision,
  ) {
    final request = _BillingVerificationRequest(purchase.state);
    final read = _storeKitRead;
    request.result = _queueEntitlement(revision, () async {
      // Order by actual server invocation, including a queued request emitted
      // after an accepted recovery response.
      request.sequence = ++_entitlementSequence;
      final result = await _api.verifyPurchase(
        token: _account!.accessToken,
        purchaseToken: purchase.purchaseToken,
      );
      if (!_current(revision)) return result;
      if (!const [
        'verified',
        'pending',
        'processing',
      ].contains(result.purchaseStatus)) {
        throw const FormatException('invalid_verification');
      }
      if (result.purchaseStatus == 'verified') {
        _observeConfirmation(purchase, read, verified: true);
      }
      final sequence = request.sequence!;
      if (sequence >= _appliedEntitlementSequence) {
        _appliedEntitlementSequence = sequence;
        // Apply before resolving this future or admitting a later read/write.
        // A shared waiter must never reapply this snapshot after a newer one.
        _entitlementRevision++;
        subscription = result.subscription;
        _forgetLapsedLinkedReceipt();
      }
      return result;
    });
    return request;
  }

  /// The verification in flight for this purchase token, started if there is
  /// none.
  _BillingVerificationRequest _sharedVerification(
    PlayPurchase purchase,
    int revision,
  ) => _verificationInFlight.putIfAbsent(
    purchase.verificationKey,
    () => _queueVerification(purchase, revision),
  );

  /// Forgets [verification] if it is still the one in flight for its token.
  void _releaseVerification(
    String purchaseToken,
    _BillingVerificationRequest? verification,
  ) {
    if (!identical(_verificationInFlight[purchaseToken], verification)) return;
    _verificationInFlight.remove(purchaseToken)?.result.ignore();
  }

  // StoreKit has already verified the signed transaction on the device.
  // Only the API can identify its owner (including a tokenless purchase).
  bool _mayVerify(PlayPurchase purchase, String? owner) =>
      purchase.productId == 'premium' &&
      (_storeKit != null ||
          owner != null && purchase.obfuscatedAccountId == owner);

  /// [announceRestore]: false while an automatic restore finds access that
  /// was already granted; it then keeps the message on screen, except for a
  /// purchase of this session that only now settles, a final refusal or an
  /// access lost meanwhile. [quietFailure]: a check that nobody asked for keeps
  /// its own passing failure to itself while the access stands.
  Future<void> _verify(
    List<PlayPurchase> purchases,
    int revision, {
    required bool restoring,
    String? replayOwner,
    bool announceRestore = true,
    bool quietFailure = false,
  }) async {
    // A concurrent catalog refresh can temporarily clear _context while this
    // batch waits for the server. Its admitted owner still belongs to the scope.
    final batchOwner = replayOwner ?? _context?.obfuscatedAccountId;
    var freshConflicts = 0;
    for (final purchase in purchases) {
      if (!_current(revision)) return;
      final key = purchase.verificationKey;
      // A failed context refresh must not discard the account binding already
      // established for a processing token in this session's memory.
      final expectedOwner =
          batchOwner ?? _processingPurchases[key]?.evidence.obfuscatedAccountId;
      if (!_mayVerify(purchase, expectedOwner)) continue;
      _rememberTransaction(purchase);
      final read = _storeKitRead;
      if (read != null) _observeConfirmation(purchase, read);
      if (restoring && read != null) _observeProcessing(purchase);
      if (restoring && read?.seen.add(key) == false) continue;
      if (restoring && read?.deferred.contains(key) == true) continue;
      final wasUnsettled = _unsettledTokens.contains(key);
      _BillingVerificationRequest? verification;
      try {
        verification = _sharedVerification(purchase, revision);
        final initialState = verification.purchaseState;
        var result = await verification.result;
        if (!_current(revision)) return;
        // A purchased callback must not be consumed by an older pending lookup.
        // Start one fresh lookup after the shared request, never concurrently.
        if (initialState == 'pending' &&
            purchase.state == 'purchased' &&
            result.purchaseStatus == 'pending') {
          _releaseVerification(key, verification);
          verification = _sharedVerification(purchase, revision);
          result = await verification.result;
        }
        if (!_current(revision)) return;
        // A shared same-token waiter can resume after another token's result.
        // Keep its token bookkeeping without rolling back the common entitlement.
        final sequence = verification.sequence!;
        // A live approval can join a historical read during verification.
        // Its status matters to the UI, but verification and finish must
        // still use the one original receipt sent to the server.
        final update = purchase.unfinishedOnly ? verification.liveUpdate : null;
        final evidence = update ?? purchase;
        if (evidence.unfinishedOnly) {
          read?.historical[key] = (
            sequence: sequence,
            answer: result,
            refusal: null,
          );
        }
        final historical = evidence.unfinishedOnly || _predatesApproval(key);
        final latestResult =
            !historical && sequence >= _appliedEntitlementSequence;
        // Any server result replaces a previous final refusal.
        _storeRefusals.remove(key);
        if (result.purchaseStatus == 'verified') {
          if (_unlinkedGuestReceipt == key) _unlinkedGuestReceipt = null;
          if (!historical &&
              _storeKit != null &&
              _playReceipts is _UnlinkedReceipts) {
            _rememberLinkedReceipt(
              suspended: purchase.suspended,
              foreign: false,
            );
          }
          _processingPurchases.remove(key)?.cancelTimer();
          _unsettledTokens.remove(key);
          _unverifiedUnfinished.remove(key);
          if (purchase.unfinishedOnly && !result.subscription.hasAccess) {
            continue;
          }
          if (!historical) _resolveApproval();
          if (latestResult) {
            final key = result.subscription.hasAccess
                ? !restoring || update != null
                      ? 'billing.success'
                      : announceRestore
                      ? 'billing.restored'
                      : wasUnsettled
                      ? 'billing.success'
                      : null
                : purchase.suspended
                ? playPaymentIssueMessageKey
                : 'billing.inactive';
            if (key != null) messageKey = key;
          }
        } else {
          (historical ? _unverifiedUnfinished : _unsettledTokens).add(key);
          if (!historical &&
              read != null &&
              read.startup &&
              !restoring &&
              result.purchaseStatus == 'pending' &&
              !purchase.suspended) {
            read.startupPending.add(key);
          }
          if (result.purchaseStatus == 'processing') {
            _deferVerification(evidence, result.retryAfter);
          } else {
            _processingPurchases.remove(key)?.cancelTimer();
          }
          if (latestResult) {
            messageKey = result.purchaseStatus == 'pending'
                ? 'billing.pending'
                : 'billing.verifying';
          }
        }
      } catch (error) {
        if (_current(revision)) {
          final seconds = switch (error) {
            ApiFailure(statusCode: 429) => 60,
            ApiFailure(statusCode: 503, :final retryAfterSeconds) =>
              retryAfterSeconds,
            _ => null,
          };
          if (_storeKit != null && seconds != null) {
            _deferVerification(
              verification?.liveUpdate ?? purchase,
              Duration(seconds: seconds),
            );
          } else {
            _processingPurchases.remove(key)?.cancelTimer();
          }
          // A refused transaction stays open. It can be verified again in
          // another session, or after an explicit restore.
          final (refusal, freshConflict) = _storeRefusalMessageKey(key, error);
          if (freshConflict) freshConflicts++;
          if (refusal != null) _unverifiedUnfinished.remove(key);
          final unfinished =
              purchase.unfinishedOnly && verification?.liveUpdate == null;
          if (unfinished) {
            read?.historical[key] = (
              sequence: verification?.sequence ?? -1,
              answer: null,
              refusal: refusal,
            );
          }
          if (unfinished || _predatesApproval(key)) {
            if (refusal == null) _unverifiedUnfinished.add(key);
            continue;
          }
          // A silent check of a receipt already settled failed for the
          // moment: the access stands, so neither the message nor the
          // receipt's state changes.
          if (refusal == null &&
              quietFailure &&
              !wasUnsettled &&
              verification?.liveUpdate == null &&
              subscription?.hasAccess == true) {
            continue;
          }
          if (refusal != null) {
            _refuseReceipt(key, refusal, owner: purchase.obfuscatedAccountId);
          } else {
            _unsettledTokens.add(key);
            _storeRefusals.remove(key);
          }
          final sequence = verification?.sequence;
          if (sequence == null || sequence >= _appliedEntitlementSequence) {
            if (sequence != null) {
              _appliedEntitlementSequence = sequence;
            }
            messageKey = refusal ?? 'billing.verificationError';
          }
        }
      } finally {
        if (_current(revision)) {
          _releaseVerification(key, verification);
        }
      }
    }
    // Restores already own both inventory reads. A sheet result or a retry
    // after processing can reach the same refusal outside a restore.
    final store = _storeKit;
    if (!restoring &&
        store != null &&
        _current(revision) &&
        _storeKitRead == null &&
        purchases.any(_hasAccountMismatch)) {
      // A cached refusal still blocks checkout after an outage, but cannot
      // establish ownership of a later signature for the same transaction.
      _inventoryComplete = false;
      if (freshConflicts == purchases.length) {
        await _confirmForeignReceipts(store, revision, purchases);
      }
    }
  }

  // Only a new receipt decision supersedes a final refusal. An outage during
  // a later restore does not turn a rejected transaction into a pending one.
  (String?, bool) _storeRefusalMessageKey(String key, Object error) =>
      switch (error) {
        ApiFailure(statusCode: 409, code: 'app_store_account_mismatch') =>
          _storeKit == null
              ? (playExistingReceiptMessageKey, false)
              : (appleAccountMismatchMessageKey, true),
        ApiFailure(
          statusCode: 409,
          code: 'app_store_test_purchase_not_allowed',
        ) =>
          (testPurchaseRejectedMessageKey, false),
        ApiException(statusCode: 400 || 409) => (null, false),
        _ => (_storeRefusals[key], false),
      };

  /// [onAccessRefused] reports a refusal of the initial authenticated read,
  /// before any store prompt or verification. The guest action owning the
  /// session can then renew it and retry the restore once.
  Future<void> restorePurchases({
    bool userInitiated = false,
    VoidCallback? onAccessRefused,
  }) => _restorePurchases(
    userInitiated ? _RestoreReason.user : _RestoreReason.reconcile,
    onAccessRefused: onAccessRefused,
  );

  /// Resume preserves the message on screen and suppresses empty results.
  /// Startup and resume suppress transient failures while access stands.
  Future<void> _restorePurchases(
    _RestoreReason reason, {
    VoidCallback? onAccessRefused,
  }) async {
    syncAccount();
    if (isBusy || _account == null) return;
    if (!supportsPlay) {
      return reason == _RestoreReason.resume && subscription?.hasAccess == true
          ? _refreshSubscription(silentRevision: accountRevision)
          : refreshSubscription();
    }
    final userInitiated = reason == _RestoreReason.user;
    final announce = reason != _RestoreReason.resume;
    final startup = reason == _RestoreReason.startup;
    _activated = true;
    final revision = accountRevision;
    final updates = <String, PlayPurchase>{};
    final store = _storeKit;
    final hadAccess = subscription?.hasAccess == true;
    final preserving = <String>{};
    if (store != null) {
      _inventoryComplete = false;
      // Inventory reads may discover a new period. They do not
      // consume, reset or bring forward the retries of an existing one.
      for (final entry in _processingPurchases.entries) {
        if (entry.value.attempts < _processingRetryDelays.length ||
            entry.value.timer != null) {
          preserving.add(entry.key);
        }
      }
      _storeKitRead = _StoreKitRead(startup: startup, deferred: preserving);
    }
    _restoreUpdates = updates;
    _operation = _BillingOperation.restoring;
    if (announce) messageKey = null;
    final messageRevision = _messageRevision;
    _emit();
    void publish(String key) {
      // An account with the access, which asked for nothing, misses nothing.
      if (startup &&
          key == 'billing.restoreEmpty' &&
          subscription?.hasAccess == true) {
        return;
      }
      final accessStands = hadAccess && subscription?.hasAccess == true;
      if (announce ||
          (key != 'billing.restoreEmpty' &&
              messageKey == null &&
              !accessStands)) {
        _publishOutcome(messageRevision, key);
      }
    }

    // Whoever did not ask learns of a failure only if the access is missing.
    final unasked = startup || !announce;
    var dismissDeferred = false;
    void publishFailure(String key) {
      if (!unasked || subscription?.hasAccess != true) publish(key);
    }

    try {
      Object? failure;
      if (!await _refreshContext(
        revision,
        onFailure: (Object error) => failure = error,
      )) {
        final Future<String?>? network = _networkFailure(failure);
        final String? networkMessage = network == null ? null : await network;
        if (_current(revision)) {
          if (failure
              case ApiFailure(statusCode: 401) ||
                  ApiFailure(code: 'unauthorized')) {
            onAccessRefused?.call();
          }
          publishFailure(networkMessage ?? _contextFailureKey(failure));
        }
        return;
      }
      if (!_current(revision)) return;
      PlayBillingException? unsynced;
      if (userInitiated && store != null) {
        unsynced = await _syncReceipts(store);
        if (!_current(revision)) return;
      }
      if (startup && store != null) {
        // Subscribe first, then inspect unfinished entries before current
        // rights. Match both signatures before deciding which are historical.
        await _storeKitRead!.readQueue(store);
        if (!_current(revision)) return;
      }
      final purchases = await _gateway.queryOwnedPurchases();
      if (!_current(revision)) return;
      final premium = purchases.where((p) => p.productId == 'premium').toList();
      if (premium.isEmpty && updates.isEmpty && unsynced != null) {
        throw unsynced;
      }
      _reconcileGuestReceipt(premium);
      _restoreUpdates = null;
      final owned = premium
          .where((p) => _mayVerify(p, _context!.obfuscatedAccountId))
          .toList();
      _storeKitRead?.owned = owned.map((p) => p.verificationKey).toSet();
      final foreign = premium.length > owned.length;
      // Only a successful Play read replaces the previous retry budget.
      // An older read cannot drop a callback's token or reverify it early.
      _processingPurchases.removeWhere((token, item) {
        if (updates.containsKey(token) || preserving.contains(token)) {
          return false;
        }
        item.cancelTimer();
        return true;
      });
      final readKeys = {
        ...owned.map((p) => p.verificationKey),
        ...updates.keys,
        ...preserving,
      };
      // The visible store may have changed since we submitted a payment.
      // Keep that evidence until the service permits checkout again or
      // returns a subscription decision.
      final keepPending =
          store != null &&
          !_context!.purchaseAllowed &&
          subscription?.status == 'inactive' &&
          _unsettledTokens.any((key) => !readKeys.contains(key));
      if (!keepPending) _unsettledTokens.retainAll(readKeys);
      _storeRefusals.removeWhere((token, _) => !readKeys.contains(token));
      if (owned.isEmpty && updates.isEmpty) {
        // A declined approval has no transaction update. Let an explicit
        // sync with no receipt dismiss the pending indication.
        // Defer this decision until both StoreKit reads are complete.
        dismissDeferred = _deferred && userInitiated && unsynced == null;
        // Any premium receipt makes the native pre-check refuse a checkout.
        _playReceipts = premium.isNotEmpty
            ? const _UnlinkedReceipts()
            : const _NoReceipts();
        // A successful silent read can retire a receipt. A failed read or
        // a still unanswered approval cannot contradict its previous status.
        if (_messageRevision == messageRevision &&
            receiptMessageEnded(_messageKey)) {
          _messageKey = null;
        }
        // A receipt of another owner that blocks checkout is explained with
        // the card's own reason, never as "none". With access, it blocks
        // nothing this account would buy: the baseline result stays.
        if (!dismissDeferred) {
          publish(
            _deferred || keepPending
                ? 'billing.pending'
                : playCheckoutBlockedMessageKey ?? 'billing.restoreEmpty',
          );
        }
      } else {
        final toVerify = owned.where((purchase) {
          final update = updates[purchase.verificationKey];
          // A purchased state advances a pending callback even if its query
          // started earlier. Processing still owns its scheduled retries.
          return update == null ||
              (update.state == 'pending' &&
                  purchase.state == 'purchased' &&
                  !_processingPurchases.containsKey(purchase.verificationKey));
        }).toList();
        final read = _storeKitRead;
        if (startup && read != null) {
          toVerify.insertAll(
            0,
            read.queued!.where(
              (p) =>
                  p.state == 'purchased' &&
                  !p.acknowledged &&
                  !read.owned!.contains(p.verificationKey),
            ),
          );
        }
        if (toVerify.isNotEmpty) {
          await _verify(
            toVerify,
            revision,
            restoring: true,
            announceRestore: announce || !hadAccess,
            quietFailure: unasked,
          );
        }
        // The read is remembered with the entitlement its verification set.
        if (_current(revision)) {
          final suspended =
              updates.values.any((p) => p.suspended) ||
              toVerify.any((p) => p.suspended);
          if (store != null &&
              [...owned, ...updates.values].every(_hasAccountMismatch)) {
            _playReceipts = const _UnlinkedReceipts();
            dismissDeferred = _deferred && userInitiated && unsynced == null;
          } else {
            _rememberLinkedReceipt(suspended: suspended, foreign: foreign);
          }
        }
      }
    } on IncompleteStoreKitInventory catch (partial) {
      if (!_current(revision)) return;
      // Positive evidence is usable. Do not remove prior receipts or mark
      // this as a successful ownership read, even if the second read works.
      await _verify(
        partial.purchases,
        revision,
        restoring: true,
        announceRestore: announce || !hadAccess,
        quietFailure: unasked,
      );
      if (_current(revision)) {
        publishFailure(_deferred ? 'billing.pending' : 'billing.restoreError');
      }
    } catch (error) {
      if (userInitiated &&
          _storeKit != null &&
          error is PlayBillingException &&
          error.code == 'cancelled') {
        // Only the sync prompt was closed. It says nothing about a purchase.
        if (_current(revision) && _unsettledPurchase) {
          publish('billing.pending');
        }
        return;
      }
      final Future<String?>? network = _networkFailure(error);
      final String? networkMessage = network == null ? null : await network;
      if (_current(revision)) {
        publishFailure(networkMessage ?? 'billing.restoreError');
      }
    } finally {
      // The ownership lookup may have failed, or returned only a newer
      // renewal. Neither outcome tells us which transactions need finish().
      if (store != null && _current(revision) && _context != null) {
        await _replayUnfinished(
          store,
          revision,
          announceRestore: announce || !hadAccess,
        );
      }
      if (_current(revision)) {
        if (dismissDeferred && _deferred) {
          if (_inventoryComplete) _deferred = false;
          publish(
            _unsettledPurchase
                ? 'billing.pending'
                : playCheckoutBlockedMessageKey ?? 'billing.restoreEmpty',
          );
        }
        _storeKitRead = null;
        _restoreUpdates = null;
        _endOperation(_BillingOperation.restoring);
        _emit();
      }
    }
  }

  // StoreKit can deliver an old unfinished period through Transaction.updates
  // during login. Only treat it as historical if a fresh, successful read
  // confirms it is not current and the service still allows checkout.
  Future<void> _reconcileStartup(
    _StoreKitRead read,
    List<PlayPurchase> unfinished,
    String owner,
    int revision,
  ) async {
    bool eligible() =>
        _current(revision) &&
        identical(read, _storeKitRead) &&
        read.owned != null &&
        !_approvalAsked &&
        _waitingSheet == null &&
        subscription?.hasAccess == false &&
        _context?.purchaseAllowed == true &&
        _context?.obfuscatedAccountId == owner;
    if (read.startupPending.isEmpty || !eligible()) return;
    final candidates = {
      for (final p in unfinished)
        if (_mayVerify(p, owner) &&
            p.unfinishedOnly &&
            !p.acknowledged &&
            read.startupPending.contains(p.verificationKey) &&
            !read.owned!.contains(p.verificationKey))
          p.verificationKey,
    };
    if (candidates.isEmpty) return;
    final current = await _gateway.queryOwnedPurchases();
    if (!eligible()) return;
    candidates.removeAll(current.map((p) => p.verificationKey));
    if (candidates.isEmpty) return;
    // The initial context predated verification. A pending payment may now
    // forbid a second checkout even though StoreKit has no current period.
    final context = await _api.getPurchaseContext(_account!.accessToken);
    if (!eligible() ||
        context.obfuscatedAccountId != owner ||
        !context.purchaseAllowed) {
      return;
    }
    _unsettledTokens.removeAll(candidates);
    _unverifiedUnfinished.addAll(candidates);
    if (!_unsettledPurchase && _messageKey == 'billing.pending') {
      _messageKey = null;
    }
    if (!current.any((p) => _mayVerify(p, owner))) {
      _playReceipts = current.isEmpty
          ? const _NoReceipts()
          : const _UnlinkedReceipts();
    }
  }

  // A revocation notification has no transaction ID. Retire only outstanding
  // retries absent from both complete inventories and from concurrent updates.
  void _reconcileWithdrawn(_StoreKitRead read, List<PlayPurchase> unfinished) {
    final current = subscription;
    if (!_inventoryComplete ||
        current == null ||
        !current.managedByLocalStore ||
        current.status != 'withdrawn' ||
        current.hasAccess) {
      return;
    }
    final missing = read.deferred.difference(read.seen)
      ..removeAll(read.owned!)
      ..removeAll(unfinished.map((p) => p.verificationKey));
    for (final key in missing) {
      _processingPurchases.remove(key)?.cancelTimer();
      _unverifiedUnfinished.remove(key);
      _unsettledTokens.remove(key);
      if (receiptMessageEnded(_messageKey)) _messageKey = null;
    }
  }

  Future<void> _replayUnfinished(
    StoreKitGateway store,
    int revision, {
    bool guest = false,
    bool announceRestore = true,
  }) async {
    final read = _storeKitRead;
    if (read == null) return;
    _inventoryComplete = false;
    try {
      final context = guest
          ? await _api.getPurchaseContext(_account!.accessToken)
          : _context;
      if (!_current(revision) ||
          !identical(read, _storeKitRead) ||
          context == null ||
          !validBillingAccountId(context.obfuscatedAccountId)) {
        return;
      }
      await read.readQueue(store);
      final pending = read.queued!;
      if (!_current(revision) || !identical(read, _storeKitRead)) return;
      if (read.queueComplete && read.owned != null) {
        // A guest's earlier payment can still settle at its deadline, even
        // if the device now presents another store account's receipts.
        _unverifiedUnfinished.retainAll({
          ...pending.map((p) => p.verificationKey),
          ..._processingPurchases.keys,
        });
      }
      await _verify(
        pending
            .where((p) => !p.acknowledged && p.state == 'purchased')
            .toList(),
        revision,
        restoring: true,
        replayOwner: context.obfuscatedAccountId,
        announceRestore: announceRestore,
      );
      if (read.queueComplete &&
          _current(revision) &&
          identical(read, _storeKitRead)) {
        await _reconcileStartup(
          read,
          pending,
          context.obfuscatedAccountId,
          revision,
        );
        if (_current(revision) && identical(read, _storeKitRead)) {
          _inventoryComplete = read.owned != null;
          _reconcileWithdrawn(read, pending);
        }
      }
    } catch (_) {
      // The next authenticated restore will read the unfinished queue again.
      // A failure here does not invalidate a successful entitlement lookup.
    } finally {
      if (guest && _current(revision) && identical(read, _storeKitRead)) {
        _storeKitRead = null;
        _emit();
      }
    }
  }

  Future<void> openManagement() async {
    syncAccount();
    if (isBusy || !canManagePlaySubscription) return;
    final revision = accountRevision;
    final opened = await openStoreManagement();
    if (!_current(revision)) return;
    if (!opened || messageKey == 'billing.managementError') {
      messageKey = opened ? null : 'billing.managementError';
      _emit();
    }
  }

  /// Shared with anonymous recovery. Reserve the presentation synchronously,
  /// before any listener or another gesture can ask the store to open it.
  Future<bool> openStoreManagement() async {
    if (_disposed || isBusy || !supportsPlay) return false;
    final management = _management = Completer<void>();
    _emit();
    try {
      await _gateway.openSubscriptionManagement();
      return true;
    } on PlayBillingException catch (error) {
      return error.code == 'cancelled';
    } catch (_) {
      return false;
    } finally {
      _management = null;
      management.complete();
      _emit();
    }
  }

  Future<void> onAppResumed() async {
    syncAccount();
    _foreground = true;
    if (_pendingIntent != null) scheduleMicrotask(_tryIntent);
    if (_processingPurchases.values.any((item) => item.due)) {
      scheduleMicrotask(() => _retryProcessing(accountRevision));
    }
    final report = _reportedResume;
    _reportedResume = null;
    final bool? leftScreen;
    if (report != null) {
      leftScreen = report.leftScreen;
    } else {
      leftScreen = _leftScreenSinceResume;
      _leftScreenSinceResume = null;
    }
    for (final item in _processingPurchases.values) {
      _scheduleProcessingRetry(item);
    }
    // The processing retries own the verification while their budget lasts.
    // A purchase still processing after the last one is restored, and so
    // verified again, like any other purchase still unsettled.
    if (_storeKit == null &&
        _processingPurchases.values.any(
          (item) => item.attempts < _processingRetryDelays.length,
        )) {
      return;
    }
    // A system sheet (StoreKit payment, notification shade) only makes the app
    // inactive: its return is not a visit elsewhere and restores nothing.
    if (leftScreen == false) return;
    if (!_activated || _account == null || isBusy) return;
    await _restorePurchases(_RestoreReason.resume);
  }

  void onAppPaused() {
    _foreground = false;
    // Keep the StoreKit deadline, but never start a request in background.
    if (_storeKit == null) _cancelProcessingTimers();
  }

  /// Reported by the lifecycle relay for every state other than resumed:
  /// [hidden] when the app left the screen, false while it is only inactive.
  void onAppLifecycleLeft({required bool hidden}) {
    _leftScreenSinceResume = hidden || (_leftScreenSinceResume ?? false);
  }

  /// Reported by the lifecycle relay as soon as the app is resumed, before
  /// [onAppResumed] (which may be called later, or not at all).
  void onAppLifecycleResumed() {
    _reportedResume = (leftScreen: _leftScreenSinceResume);
    _leftScreenSinceResume = null;
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelProcessingTimers();
    _events.cancel();
    _gateway.dispose();
    _verificationInFlight.clear();
    _processingPurchases.clear();
    _unsettledTokens.clear();
    _storeRefusals.clear();
    super.dispose();
  }
}
