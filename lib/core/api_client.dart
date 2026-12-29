import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart'
    show debugPrintSynchronously, kDebugMode;

import 'amneziawg.dart';
import 'api_exception.dart';
import 'api_socket_open.dart';
import 'apple_credentials.dart';
import 'connection_timing.dart';
import 'dns_filter.dart';
import 'google_auth.dart';
import 'guest_accounts.dart';
import 'hedged_http_open.dart';
import 'models.dart';
import 'play_billing.dart';
import 'repositories.dart';
import 'smart_dns.dart';
import 'stealth.dart';

export 'amneziawg.dart';
export 'api_exception.dart';
export 'dns_filter.dart';
export 'google_auth.dart';
export 'guest_accounts.dart';
export 'models.dart';
export 'repositories.dart';
export 'smart_dns.dart';
export 'stealth.dart';

part 'apple_auth_api.dart';

/// A small injectable HTTP request type so API tests do not need a live server
/// or an additional package.
class ApiHttpRequest {
  ApiHttpRequest({
    required this.method,
    required this.uri,
    required Map<String, String> headers,
    this.body,
    this.ipv4Only = false,
    Set<int> statusOnly = const {},
  }) : headers = Map<String, String>.unmodifiable(headers),
       statusOnly = statusOnly.isEmpty
           ? const {}
           : Set.unmodifiable(statusOnly);

  final String method;
  final Uri uri;
  final Map<String, String> headers;
  final String? body;

  /// Only these success statuses complete the operation at the headers.
  /// Other responses still need a business payload or an error envelope.
  final Set<int> statusOnly;

  /// The request must reach the API over IPv4: the service reads the public
  /// IPv4 it comes from (SmartDNS). The owned HTTPS transport then uses only
  /// the addresses that reach the host in IPv4 (NAT64 included), on a new
  /// connection each time; without any, it goes through the host name and
  /// the service answers that IPv4 is required.
  final bool ipv4Only;
}

/// An HTTP response. Its body must only be used by [ApiClient] while
/// parsing a documented public response shape; it is never placed in errors.
class ApiHttpResponse {
  ApiHttpResponse({
    required this.statusCode,
    required Map<String, String> headers,
    required this.body,
  }) : headers = Map<String, String>.unmodifiable(
         headers.map(
           (String key, String value) =>
               MapEntry<String, String>(key.toLowerCase(), value),
         ),
       );

  final int statusCode;
  final Map<String, String> headers;
  final String body;

  String? header(String name) => headers[name.toLowerCase()];
}

/// Injectable transport. Its implementation must never log request bodies or
/// response bodies because they can carry sessions and VPN activation material.
abstract class ApiHttpTransport {
  Future<ApiHttpResponse> send(ApiHttpRequest request);

  /// See [ApiConnectionReuse].
  void dropIdleConnections() {}

  void close() {}
}

/// A shorter deadline for one API call. Only the IO transport can cancel an
/// opening, distinguish a write from an opening, or preserve refusal headers.
/// Keep that decision inside the transport, isolated from concurrent calls.
final class ApiRequestDeadline {
  ApiRequestDeadline._(this._timeout);

  static final Object _key = Object();
  static final Object _writeKey = Object();
  static final Object _preparationKey = Object();
  final Duration _timeout;
  final Stopwatch _elapsed = Stopwatch()..start();
  bool _bound = false;
  bool _closed = false;

  /// Commit the local intent as late as possible, once the socket is open.
  /// A repository without the IO transport has no later observable boundary.
  static Future<T> prepareBeforeWrite<T>(
    VpnApiRepository api,
    Future<T> Function() send, {
    required Future<void> Function() prepare,
  }) async {
    if (api is! ApiClient || api._transport is! IoApiHttpTransport) {
      await prepare();
      return send();
    }
    Future<void>? pending;
    Future<void> prepareOnce() => pending ??= prepare();
    try {
      return await runZoned(send, zoneValues: {_preparationKey: prepareOnce});
    } finally {
      // A transport timeout can race a storage commit. Join it before the
      // caller restores the previous record or releases its per-key queue.
      await pending;
    }
  }

  /// Revalidate a mutation after the asynchronous opening. Throwing
  /// [SessionOperationCancelled] aborts it without a network failure or retry.
  static Future<T> guarded<T>(
    Future<T> Function() send, {
    required void Function() beforeWrite,
  }) {
    final inherited = _writeGuard;
    void guard() {
      inherited?.call();
      beforeWrite();
    }

    return runZoned(send, zoneValues: {_writeKey: guard});
  }

  static void Function()? get _writeGuard =>
      Zone.current[_writeKey] as void Function()?;

  static Future<T> run<T>(
    Duration timeout,
    Future<T> Function() send, {
    void Function()? beforeWrite,
  }) async {
    final scope = ApiRequestDeadline._(timeout);
    try {
      final request = runZoned(
        () => beforeWrite == null
            ? send()
            : guarded(send, beforeWrite: beforeWrite),
        zoneValues: {_key: scope},
      );
      if (scope._bound) return await request;
      // Repositories without IO still need a limit. If IO starts after an
      // asynchronous preamble, let it settle its own remaining budget.
      return await request.timeout(
        timeout - scope._elapsed.elapsed,
        onTimeout: () {
          if (scope._bound) return request;
          throw const ApiNetworkException(code: 'network_timeout');
        },
      );
    } finally {
      scope._closed = true;
    }
  }

  static Duration _limit(Duration transportTimeout) {
    final scope = Zone.current[_key] as ApiRequestDeadline?;
    if (scope == null) return transportTimeout;
    if (scope._closed) return Duration.zero;
    scope._bound = true;
    final remaining = scope._timeout - scope._elapsed.elapsed;
    return remaining < transportTimeout ? remaining : transportTimeout;
  }
}

/// Dart IO transport used on Android and iOS.
class IoApiHttpTransport extends ApiHttpTransport {
  /// The owned clients use cancellable sockets with platform TLS and
  /// environment proxy routing. An injected client keeps its factory, proxy,
  /// trust settings and connections; its connector must provide cancellation
  /// of pending TLS.
  IoApiHttpTransport({
    HttpClient? client,
    this.requestTimeout = const Duration(seconds: 20),
    HedgedHttpOpen? opener,
  }) : _injectedClient = client,
       _opener = opener ?? const HedgedHttpOpen() {
    // Also bound the IO client's TCP wait. The owned socket factory closes a
    // retained raw socket when TLS is still pending; connectionTimeout alone
    // cannot reliably cancel that phase in the SDK.
    if (client != null) {
      final Duration? existingTimeout = client.connectionTimeout;
      if (existingTimeout == null || existingTimeout > requestTimeout) {
        client.connectionTimeout = requestTimeout;
      }
    }
  }

  static const int _maximumResponseBytes = 1024 * 1024;

  final HttpClient? _injectedClient;
  final Map<String, HttpClient> _ownedClients = {};
  // A request can outlive several route changes. Keep each client within
  // reach of close() until the last request using it has settled.
  final Map<HttpClient, int> _inFlight = Map.identity();
  var _closed = false;
  final HedgedHttpOpen _opener;
  final Duration requestTimeout;

  HttpClient _clientFor(Uri uri, {required bool ipv4Only}) {
    if (_closed) throw const HttpException('API transport closed');
    final HttpClient? injected = _injectedClient;
    if (injected != null) return injected;
    if (uri.scheme != 'https') {
      return _ownedClients.putIfAbsent(
        uri.scheme,
        () => HttpClient()
          ..connectionFactory = openApiSocket
          ..connectionTimeout = requestTimeout,
      );
    }
    final configuration = HttpClient.findProxyFromEnvironment(uri);
    // IPv4-only requests have their own client: a kept-alive connection of
    // the other one may be an IPv6 connection.
    final key = ipv4Only ? 'ipv4 $configuration' : configuration;
    return _ownedClients.putIfAbsent(key, () {
      // The raw factory performs the configured proxy route and CONNECT.
      // Disabling the SDK's second CONNECT does not bypass the network proxy.
      return HttpClient()
        ..findProxy = ((_) => 'DIRECT')
        ..connectionFactory = ((target, _, _) =>
            openApiSocketWithProxyConfiguration(
              target,
              configuration,
              ipv4Only: ipv4Only,
            ))
        ..connectionTimeout = requestTimeout;
    });
  }

  @override
  Future<ApiHttpResponse> send(ApiHttpRequest request) async {
    final Duration budget = ApiRequestDeadline._limit(requestTimeout);
    final beforeWrite = ApiRequestDeadline._writeGuard;
    final prepareWrite =
        Zone.current[ApiRequestDeadline._preparationKey]
            as Future<void> Function()?;
    final Stopwatch elapsed = Stopwatch()..start();
    HttpClientRequest? selectedRequest;
    final primaryOpening = ApiSocketOpenAttempt();
    // The alternate opening of an IPv4-only request starts from another
    // address of the host than the primary.
    final alternateOpening = ApiSocketOpenAttempt(firstAddress: 1);
    StreamIterator<List<int>>? responseBody;
    // A non-2xx response whose headers arrived before the deadline, without
    // its body: what is returned when that body cannot be read in time.
    ApiHttpResponse? withoutBody;
    var expired = false;
    var mayHaveSent = false;
    HttpClient? requestClient;
    // Diagnostics only: the address family of the selected connection.
    String? openedFamily;

    bool deadlineReached() => expired || elapsed.elapsed >= budget;

    void checkDeadline() {
      if (deadlineReached()) {
        expired = true;
        throw TimeoutException('HTTP request deadline exceeded');
      }
    }

    void beginWrite() {
      beforeWrite?.call();
      checkDeadline();
      mayHaveSent = true;
    }

    void cancelBody() {
      final StreamIterator<List<int>>? iterator = responseBody;
      responseBody = null;
      if (iterator != null) {
        // abort() cannot stop a body once the response headers have arrived.
        // Observe cleanup errors without extending the request deadline.
        unawaited(iterator.cancel().then<void>((_) {}, onError: (Object _) {}));
      }
    }

    void cancelPending() {
      primaryOpening.cancel();
      alternateOpening.cancel();
      try {
        selectedRequest?.abort();
      } catch (_) {
        // Cleanup must not replace the public failure.
      }
      cancelBody();
    }

    HttpClient acquireClient() {
      final client = _clientFor(request.uri, ipv4Only: request.ipv4Only);
      _inFlight[client] = (_inFlight[client] ?? 0) + 1;
      return client;
    }

    Future<HttpClientRequest> open(ApiSocketOpenAttempt attempt) async {
      try {
        // A hedge queued before suspension may run after the deadline.
        checkDeadline();
        return await attempt.run(() {
          final client = requestClient ??= acquireClient();
          return client.openUrl(request.method, request.uri);
        });
      } finally {
        attempt.release();
      }
    }

    Future<ApiHttpResponse> perform() async {
      var succeeded = false;
      try {
        checkDeadline();
        final HttpClientRequest outgoing = await ConnectionTiming.measure(
          'http.open',
          () => _opener.open<HttpClientRequest>(
            primary: () => open(primaryOpening),
            alternate: () => open(alternateOpening),
            cancelPrimary: primaryOpening.cancel,
            cancelAlternate: alternateOpening.cancel,
            abort: (HttpClientRequest pending) => pending.abort(),
            timeout: budget - elapsed.elapsed,
            errorRank: _openingRank,
          ),
        );
        selectedRequest = outgoing;
        openedFamily = _connectionFamily(outgoing);
        // Control-plane credentials and response budgets belong to the API
        // origin. Implicit redirects can copy custom authentication headers
        // elsewhere and drain intermediate bodies outside our byte limit.
        outgoing.followRedirects = false;
        // A connection stays on the network it was opened on: kept alive, it
        // would show the service the address of the network left since.
        if (request.ipv4Only) outgoing.persistentConnection = false;
        // A late connection must never send headers or a business request.
        checkDeadline();
        request.headers.forEach((String name, String value) {
          outgoing.headers.set(name, value);
        });
        if (prepareWrite != null) {
          beforeWrite?.call();
          await prepareWrite();
          // beginWrite rechecks the guard and deadline after storage.
        }
        final String? body = request.body;
        if (body != null) {
          final bytes = utf8.encode(body);
          beginWrite();
          outgoing.add(bytes);
        }
        checkDeadline();
        final HttpClientResponse incoming = await ConnectionTiming.measure(
          'http.response',
          () {
            // For a bodyless request close() is the first possible HTTP write.
            if (!mayHaveSent) beginWrite();
            return outgoing.close();
          },
        );
        ConnectionTiming.event('http.response', status: incoming.statusCode);
        final int status = incoming.statusCode;
        final bool payload = status >= 200 && status < 300;
        final Map<String, String> headers = <String, String>{};
        incoming.headers.forEach((String name, List<String> values) {
          headers[name] = values.join(',');
        });
        if (payload && request.statusOnly.contains(status)) {
          // The server already accepted this operation. An optional body
          // must neither delay it nor turn a broken stream into a failure.
          try {
            checkDeadline();
          } finally {
            unawaited(_discardBody(incoming));
          }
          succeeded = true;
          return ApiHttpResponse(
            statusCode: status,
            headers: headers,
            body: '',
          );
        }
        // A business payload stays strict. If an error envelope is unreadable
        // or times out, preserve the status and Retry-After received in time.
        if (!payload && !deadlineReached()) {
          withoutBody = ApiHttpResponse(
            statusCode: status,
            headers: headers,
            body: '',
          );
        }
        List<int> bytes;
        try {
          bytes = await ConnectionTiming.measure('http.body', () async {
            final StreamIterator<List<int>> iterator = StreamIterator(incoming);
            responseBody = iterator;
            // Start listening even if headers arrive after expiration so cancel
            // also releases that late response stream.
            final Future<bool> firstChunk = iterator.moveNext();
            if (deadlineReached()) {
              expired = true;
              cancelPending();
            }
            final List<int> received = <int>[];
            var length = 0;
            var hasChunk = await firstChunk;
            while (hasChunk) {
              checkDeadline();
              final List<int> chunk = iterator.current;
              length += chunk.length;
              if (length > _maximumResponseBytes) {
                // A 2xx payload must be complete. Any other body is at most
                // an error envelope: stop reading at the budget (also after
                // decompression) and keep the status and headers without it.
                if (payload) throw ApiProtocolException(statusCode: status);
                cancelBody();
                return const <int>[];
              }
              received.addAll(chunk);
              hasChunk = await iterator.moveNext();
            }
            checkDeadline();
            return received;
          });
        } on FormatException {
          // The SDK could not undo the announced Content-Encoding.
          if (payload) throw ApiProtocolException(statusCode: status);
          bytes = const <int>[];
        } on IOException {
          // Truncated body, broken chunked framing or closed connection.
          if (withoutBody == null) rethrow;
          cancelBody();
          bytes = const <int>[];
        } on TimeoutException {
          if (withoutBody == null) rethrow;
          cancelBody();
          bytes = const <int>[];
        }
        String text;
        try {
          text = utf8.decode(bytes);
        } on FormatException {
          if (payload) throw ApiProtocolException(statusCode: status);
          text = utf8.decode(bytes, allowMalformed: true);
        }
        final ApiHttpResponse response = ApiHttpResponse(
          statusCode: status,
          headers: headers,
          body: text,
        );
        if (withoutBody == null) checkDeadline();
        succeeded = true;
        return response;
      } finally {
        if (!succeeded) cancelPending();
      }
    }

    try {
      return await perform().timeout(
        budget - elapsed.elapsed,
        onTimeout: () {
          expired = true;
          cancelPending();
          final ApiHttpResponse? response = withoutBody;
          if (response != null) return response;
          throw TimeoutException('HTTP request deadline exceeded');
        },
      );
    } on SessionOperationCancelled {
      rethrow;
    } on ApiNetworkException catch (error) {
      // An injected opener may already have normalized the socket error.
      if (mayHaveSent || error.definitelyNotSent) rethrow;
      throw ApiNetworkException(
        code: error.code,
        stage: error.stage,
        family: error.family,
        definitelyNotSent: true,
      );
    } on ApiFailure {
      rethrow;
    } on TimeoutException {
      throw ApiNetworkException(
        code: 'network_timeout',
        definitelyNotSent: !mayHaveSent,
      );
    } on FormatException {
      throw const ApiProtocolException();
    } catch (error) {
      if (!_isTransportError(error)) {
        throw ApiNetworkException(
          stage: 'client',
          definitelyNotSent: !mayHaveSent,
        );
      }
      // An opening reports the layer it reached; any later failure is HTTP.
      if (selectedRequest != null) {
        throw ApiNetworkException(
          stage: 'http',
          family: openedFamily,
          definitelyNotSent: !mayHaveSent,
        );
      }
      final opening = apiSocketOpenFailure(error);
      throw ApiNetworkException(
        stage: opening?.stage,
        family: opening?.family,
        definitelyNotSent: true,
      );
    } finally {
      final client = requestClient;
      if (client != null) {
        final count = _inFlight[client] ?? 0;
        if (count > 1) {
          _inFlight[client] = count - 1;
        } else {
          _inFlight.remove(client);
        }
      }
    }
  }

  static Future<void> _discardBody(HttpClientResponse response) async {
    try {
      await response.listen(null, onError: (Object _) {}).cancel();
    } catch (_) {
      // Releasing an unused stream cannot invalidate the received status.
    }
  }

  /// The next request uses a new client, so it can never take a connection of
  /// the previous ones. Without idle time, those close at once when idle, and
  /// as soon as their request in flight ends otherwise.
  @override
  void dropIdleConnections() {
    if (_ownedClients.isEmpty) return;
    for (final client in _ownedClients.values) {
      client.idleTimeout = Duration.zero;
    }
    _ownedClients.clear();
  }

  @override
  void close() {
    _closed = true;
    final clients = Set<HttpClient>.identity()
      ..addAll(_ownedClients.values)
      ..addAll(_inFlight.keys);
    if (_injectedClient != null) clients.add(_injectedClient);
    for (final client in clients) {
      client.close(force: true);
    }
    _ownedClients.clear();
    _inFlight.clear();
  }
}

/// Public control-plane client. It is intentionally state-free: callers own
/// the session token and pass it only to the one request that needs it.
class ApiClient
    with _IdentityRequests
    implements
        VpnApiRepository,
        EmailChallengeRepository,
        AccountDeletionRepository,
        AmneziaApiRepository,
        Ipv4EnrollmentRepository,
        BillingApiRepository,
        GuestApiRepository,
        GoogleAuthApiRepository,
        DnsFilterApiRepository,
        SmartDnsApiRepository,
        StealthApiRepository,
        ApiConnectionReuse {
  ApiClient({Uri? baseUri, ApiHttpTransport? transport})
    : baseUri = _normalizedBaseUri(baseUri ?? productionBaseUri),
      _transport = transport ?? IoApiHttpTransport();

  static final Uri productionBaseUri = Uri.parse('https://api.fuzevpn.com/');

  final Uri baseUri;
  final ApiHttpTransport _transport;

  @override
  ApiClient get _client => this;

  @override
  void dropIdleConnections() => _transport.dropIdleConnections();

  @override
  Future<void> requestAccountDeletion(String token) async {
    await _request(
      'POST',
      'v1/me/deletion-requests',
      token: token,
      body: const {'confirm': true},
      expectedStatusCodes: const {202, 204},
      statusOnly: true,
    );
  }

  @override
  Future<void> deleteAccount(
    String token, {
    required String currentPassword,
  }) async {
    await _request(
      'POST',
      'v1/account/delete',
      token: token,
      body: <String, Object?>{'current_password': currentPassword},
      expectedStatusCodes: const {202},
      statusOnly: true,
    );
  }

  @override
  Future<GoogleAuthResult> verifyGoogleCredential({
    required GoogleBrowserContext browserContext,
    required String contextToken,
    required String challengeId,
    required String credential,
  }) async {
    final response = await _identityRequest(
      'POST',
      'v1/auth/google/verify',
      token: contextToken,
      extraHeaders: _IdentityRequests._googleContextHeaders(browserContext),
      body: <String, Object?>{
        'challenge_id': challengeId,
        'credential': credential,
      },
      expectedStatusCodes: const {200, 201},
    );
    return _parseObject(
      response,
      (json) =>
          GoogleAuthResult.fromJson(json, statusCode: response.statusCode),
    );
  }

  @override
  Future<GuestSessionResult> createGuestSession({
    required String guestCredential,
    bool termsAccepted = false,
    bool privacyAccepted = false,
  }) async {
    final elapsed = Stopwatch()..start();
    final response = await _request(
      'POST',
      'v1/auth/guest',
      body: <String, Object?>{
        'guest_credential': guestCredential,
        if (BillingStore.current == BillingStore.appStore) 'store': 'app_store',
        'terms_accepted': termsAccepted,
        'privacy_accepted': privacyAccepted,
      },
      expectedStatusCodes: const <int>{201},
      requireNoStore: true,
    );
    return _parseObject(
      response,
      (json) => GuestSessionResult.fromJson(
        json,
        serverClock: _guestClock(response, elapsed),
      ),
    );
  }

  @override
  Future<GuestRestoreResult> restoreGuestSession({
    required String purchaseToken,
    required String guestCredential,
  }) async {
    final elapsed = Stopwatch()..start();
    final response = await _request(
      'POST',
      'v1/auth/guest/${BillingStore.current.route}/restore',
      body: <String, Object?>{
        'purchase_token': purchaseToken,
        'guest_credential': guestCredential,
      },
      expectedStatusCodes: const <int>{201},
      requireNoStore: true,
    );
    return _parseObject(
      response,
      (json) => GuestRestoreResult.fromJson(
        json,
        serverClock: _guestClock(response, elapsed),
      ),
    );
  }

  // HTTP Date has one-second precision. Charge the full request and round
  // up to avoid granting extra time while /me and storage are pending.
  static DateTime Function()? _guestClock(
    ApiHttpResponse response,
    Stopwatch elapsed,
  ) {
    final raw = response.header('date')?.trim();
    if (raw == null || raw.length != 29) return null;
    try {
      final date = HttpDate.parse(raw);
      if (HttpDate.format(date) != raw) return null;
      final upperBound = date.add(const Duration(seconds: 1));
      return () => upperBound.add(elapsed.elapsed);
    } on HttpException {
      return null;
    }
  }

  @override
  Future<GuestClaimResult> claimGuestAccount({
    required String token,
    required String email,
    required String password,
  }) async {
    final response = await _request(
      'POST',
      'v1/auth/guest/claim',
      token: token,
      body: <String, Object?>{'email': email, 'password': password},
      expectedStatusCodes: const <int>{200},
      requireNoStore: true,
    );
    return _parseObject(response, GuestClaimResult.fromJson);
  }

  @override
  Future<BillingSubscription> getSubscription(String token) async {
    final response = await _request(
      'GET',
      'v1/billing/subscription',
      token: token,
      expectedStatusCodes: const {200},
      requireNoStore: true,
    );
    return _parseObject(response, BillingSubscription.fromJson);
  }

  @override
  Future<BillingPurchaseContext> getPurchaseContext(String token) async {
    final response = await _request(
      'GET',
      'v1/billing/providers/${BillingStore.current.route}/purchase-context',
      token: token,
      expectedStatusCodes: const {200},
      requireNoStore: true,
    );
    return _parseObject(response, BillingPurchaseContext.fromJson);
  }

  @override
  Future<BillingVerification> verifyPurchase({
    required String token,
    required String purchaseToken,
  }) async {
    final response = await _request(
      'POST',
      'v1/billing/providers/${BillingStore.current.route}/purchases/verify',
      token: token,
      body: <String, Object?>{'purchase_token': purchaseToken},
      expectedStatusCodes: const {200, 202},
      requireNoStore: true,
    );
    final result = _parseObject(response, BillingVerification.fromJson);
    if ((response.statusCode == 202) !=
        (result.purchaseStatus == 'processing')) {
      throw ApiProtocolException(statusCode: response.statusCode);
    }
    final retryAfterSeconds = ApiRetryAfter.parseHeader(
      response.header('retry-after'),
      dateHeader: response.header('date'),
    );
    return BillingVerification(
      purchaseStatus: result.purchaseStatus,
      subscription: result.subscription,
      retryAfter:
          result.purchaseStatus == 'processing' &&
              retryAfterSeconds != null &&
              retryAfterSeconds >= 1 &&
              (BillingStore.current == BillingStore.appStore ||
                  retryAfterSeconds <= 60)
          ? Duration(seconds: retryAfterSeconds)
          : null,
    );
  }

  @override
  Future<AuthSession> login({
    required String email,
    required String password,
    String? turnstileToken,
  }) async {
    final ApiHttpResponse response = await _request(
      'POST',
      'v1/auth/login',
      body: <String, Object?>{
        'email': email,
        'password': password,
        if (turnstileToken != null) 'turnstile_token': turnstileToken,
      },
      expectedStatusCodes: const <int>{201},
    );
    return _parseObject(response, AuthSession.fromJson);
  }

  @override
  Future<RegistrationResult> register(RegisterAccountRequest request) async {
    final ApiHttpResponse response = await _request(
      'POST',
      'v1/auth/register',
      body: request.toJson(),
      expectedStatusCodes: const <int>{201},
    );
    return _parseObject(response, RegistrationResult.fromJson);
  }

  @override
  Future<void> logout(String token) async {
    await _request(
      'POST',
      'v1/auth/logout',
      token: token,
      expectedStatusCodes: const <int>{204},
    );
  }

  @override
  Future<void> resendVerification(String token) async {
    await _request(
      'POST',
      'v1/auth/email/resend',
      token: token,
      expectedStatusCodes: const <int>{204},
    );
  }

  @override
  Future<bool> verifyEmail(String token) async {
    final ApiHttpResponse response = await _request(
      'POST',
      'v1/auth/email/verify',
      body: <String, Object?>{'token': token},
      expectedStatusCodes: const <int>{200},
    );
    final Map<String, dynamic> json = _jsonObject(response);
    if (json['email_verified'] != true) {
      throw ApiProtocolException(statusCode: response.statusCode);
    }
    return true;
  }

  @override
  Future<void> requestPasswordReset(
    String email, {
    String? turnstileToken,
  }) async {
    await _request(
      'POST',
      'v1/auth/password/reset/request',
      body: <String, Object?>{
        'email': email,
        if (turnstileToken != null) 'turnstile_token': turnstileToken,
      },
      expectedStatusCodes: const <int>{202},
      statusOnly: true,
    );
  }

  @override
  Future<void> confirmPasswordReset({
    required String token,
    required String password,
  }) async {
    await _request(
      'POST',
      'v1/auth/password/reset/confirm',
      body: <String, Object?>{'token': token, 'password': password},
      expectedStatusCodes: const <int>{204},
    );
  }

  @override
  Future<UserProfile> me(String token) async {
    final ApiHttpResponse response = await _request(
      'GET',
      'v1/me',
      token: token,
      expectedStatusCodes: const <int>{200},
    );
    return _parseObject(response, UserProfile.fromJson);
  }

  @override
  Future<UserProfile> updateMe({
    required String token,
    required UpdateProfileRequest request,
  }) async {
    final ApiHttpResponse response = await _request(
      'PUT',
      'v1/me',
      token: token,
      body: request.toJson(),
      expectedStatusCodes: const <int>{200},
    );
    return _parseObject(response, UserProfile.fromJson);
  }

  @override
  Future<DnsFilterSettings> dnsFilter(String token) async {
    final ApiHttpResponse response = await _request(
      'GET',
      'v1/me/dns-filter',
      token: token,
      expectedStatusCodes: const <int>{200},
      requireNoStore: true,
    );
    return _parseObject(response, DnsFilterSettings.fromJson);
  }

  @override
  Future<DnsFilterSettings> updateDnsFilter({
    required String token,
    required bool adBlocking,
  }) async {
    final ApiHttpResponse response = await _request(
      'PUT',
      'v1/me/dns-filter',
      token: token,
      body: <String, Object?>{'ad_blocking': adBlocking},
      expectedStatusCodes: const <int>{200},
      requireNoStore: true,
    );
    return _parseObject(response, DnsFilterSettings.fromJson);
  }

  @override
  Future<SmartDnsStatus> smartDns(String token) =>
      _smartDns('GET', 'v1/me/smartdns', token);

  @override
  Future<SmartDnsStatus> chooseSmartDnsNode({
    required String token,
    required String node,
  }) {
    // A request the API would refuse (400) is never sent.
    if (node != SmartDnsStatus.defaultChoice &&
        !SmartDnsStatus.validNodeId(node)) {
      throw ArgumentError.value(node, 'node');
    }
    return _smartDns(
      'PUT',
      'v1/me/smartdns/node',
      token,
      body: <String, Object?>{'node': node},
    );
  }

  @override
  Future<SmartDnsStatus> authorizeSmartDnsIp(
    String token, {
    required String expectedSourceIp,
    required String? expectedIp,
  }) => _smartDns(
    'PUT',
    'v1/me/smartdns/ip',
    token,
    body: <String, Object?>{
      'confirm': true,
      'expected_source_ip': expectedSourceIp,
      // An omitted field would allow replacing an address added elsewhere.
      'expected_ip': expectedIp ?? '',
    },
  );

  @override
  Future<SmartDnsStatus> removeSmartDnsIp(
    String token, {
    required String expectedIp,
  }) => _smartDns(
    'DELETE',
    // Older servers reject the query. A new server requires the body even
    // if an intermediary dropped it. Never retry an unconditional DELETE.
    'v1/me/smartdns/ip?conditional=1',
    token,
    body: <String, Object?>{'expected_ip': expectedIp},
  );

  /// Every SmartDNS request leaves in IPv4: each answer carries the address
  /// the request came from, which the service reads in IPv4 only.
  Future<SmartDnsStatus> _smartDns(
    String method,
    String path,
    String token, {
    Map<String, Object?>? body,
  }) async {
    final ApiHttpResponse response = await _request(
      method,
      path,
      token: token,
      body: body,
      expectedStatusCodes: const <int>{200},
      requireNoStore: true,
      ipv4Only: true,
    );
    return _parseObject(response, SmartDnsStatus.fromJson);
  }

  @override
  Future<StealthAvailability> stealthAvailability(String token) async {
    final ApiHttpResponse response = await _request(
      'GET',
      'v1/me/stealth',
      token: token,
      expectedStatusCodes: const <int>{200},
      requireNoStore: true,
    );
    return _parseObject(response, StealthAvailability.fromJson);
  }

  /// The raw body is kept for native code; it is checked here first, and its
  /// `device_id` must be the one asked for.
  @override
  Future<StealthEntries> stealthEntries({
    required String token,
    required String deviceId,
    required List<String> transports,
    required StealthEngineVersion engineVersion,
  }) async {
    // A request the API would refuse (400) is never sent.
    if (transports.isEmpty ||
        transports.length > 8 ||
        transports.toSet().length != transports.length ||
        !transports.every(RegExp(r'^[a-z0-9][a-z0-9-]{0,39}$').hasMatch)) {
      throw ArgumentError.value(transports, 'transports');
    }
    final ApiHttpResponse response = await _request(
      'POST',
      'v1/devices/${Uri.encodeComponent(deviceId)}/stealth',
      token: token,
      body: <String, Object?>{
        'transports': transports,
        'engine_version': engineVersion.toString(),
      },
      expectedStatusCodes: const <int>{200},
      requireNoStore: true,
    );
    final StealthEntries entries = _parseObject(
      response,
      (Map<String, dynamic> json) => StealthEntries.parse(response.body, json),
    );
    if (entries.deviceId != deviceId) {
      throw ApiProtocolException(statusCode: response.statusCode);
    }
    return entries;
  }

  @override
  Future<List<Location>> locations() async {
    final ApiHttpResponse response = await _request(
      'GET',
      'v1/locations',
      expectedStatusCodes: const <int>{200},
    );
    final Object? rawLocations = _jsonObject(response)['locations'];
    if (rawLocations is! List) {
      throw ApiProtocolException(statusCode: response.statusCode);
    }
    final List<Location> locations = <Location>[];
    final Set<String> locationIds = <String>{};
    try {
      for (final Object? item in rawLocations) {
        if (item is! Map<String, dynamic>) {
          throw const FormatException('Emplacement VPN invalide.');
        }
        final Location location;
        try {
          location = Location.fromJson(item);
        } on UnsupportedLocationException catch (unsupported) {
          // Not offered (for example a label the native layer refuses), so it
          // can never reach an activation; it still counts as a duplicate.
          if (!locationIds.add(unsupported.locationId)) {
            throw const FormatException('Emplacement VPN dupliqué.');
          }
          continue;
        }
        if (!locationIds.add(location.id)) {
          throw const FormatException('Emplacement VPN dupliqué.');
        }
        locations.add(location);
      }
    } on FormatException {
      throw ApiProtocolException(statusCode: response.statusCode);
    }
    return List<Location>.unmodifiable(locations);
  }

  @override
  Future<DeviceConfiguration> registerDevice({
    required String token,
    required String name,
    required String publicKey,
    required String locationId,
    bool requestIpv6 = false,
  }) => _registerDevice(
    token: token,
    name: name,
    publicKey: publicKey,
    locationId: locationId,
    families: requestIpv6 ? _dualStack : null,
  );

  @override
  Future<DeviceConfiguration> registerIpv4Device({
    required String token,
    required String name,
    required String publicKey,
    required String locationId,
  }) => _registerDevice(
    token: token,
    name: name,
    publicKey: publicKey,
    locationId: locationId,
    families: _ipv4Only,
  );

  static const List<String> _dualStack = <String>['ipv4', 'ipv6'];
  static const List<String> _ipv4Only = <String>['ipv4'];

  /// [families]: null leaves them to the API, which keeps those of a device
  /// it knows. [_ipv4Only] takes its IPv6 away.
  Future<DeviceConfiguration> _registerDevice({
    required String token,
    required String name,
    required String publicKey,
    required String locationId,
    required List<String>? families,
  }) async {
    final ApiHttpResponse response = await _request(
      'POST',
      'v1/devices',
      token: token,
      body: <String, Object?>{
        'name': name,
        'public_key': publicKey,
        'location_id': locationId,
        'ip_families': ?families,
      },
      expectedStatusCodes: const <int>{201},
      requireNoStore: true,
    );
    return _parseObject(response, DeviceConfiguration.fromJson);
  }

  @override
  Future<AmneziaProfile> createAmneziaDevice({
    required String token,
    required String name,
    required String locationId,
    required String publicKey,
    bool requestIpv6 = false,
  }) => _amneziaProfile(
    token: token,
    locationId: locationId,
    name: name,
    publicKey: publicKey,
    requestIpv6: requestIpv6,
  );

  @override
  Future<AmneziaProfile> attachAmneziaProfile({
    required String token,
    required String deviceId,
    required String publicKey,
    bool requestIpv6 = false,
  }) => _amneziaProfile(
    token: token,
    deviceId: deviceId,
    publicKey: publicKey,
    requestIpv6: requestIpv6,
  );

  @override
  Future<AmneziaProfile> getAmneziaProfile({
    required String token,
    required String deviceId,
  }) => _amneziaProfile(token: token, deviceId: deviceId);

  static String _profilePath(String deviceId, VpnProtocol protocol) {
    if (!isVpnIdentifier(deviceId)) {
      throw const ApiProtocolException();
    }
    return 'v1/devices/$deviceId/profiles/${protocol.apiValue}';
  }

  static Map<String, Object> _enrollment(
    String publicKey,
    List<String>? families,
  ) {
    if (!AmneziaProfile.validKey(publicKey)) {
      throw const ApiProtocolException();
    }
    return {'public_key': publicKey, 'ip_families': ?families};
  }

  Future<AmneziaProfile> _amneziaProfile({
    required String token,
    String? deviceId,
    String? name,
    String? locationId,
    String? publicKey,
    bool requestIpv6 = false,
  }) async {
    const protocol = VpnProtocol.amneziaWg;
    if (locationId != null && !isVpnIdentifier(locationId)) {
      throw const ApiProtocolException();
    }
    final reading = publicKey == null;
    final response = await _request(
      reading ? 'GET' : 'POST',
      deviceId == null ? 'v1/devices' : _profilePath(deviceId, protocol),
      token: token,
      body: publicKey == null
          ? null
          : {
              if (deviceId == null) ...{
                'protocol': protocol.apiValue,
                'name': name,
                'location_id': locationId,
              },
              ..._enrollment(publicKey, requestIpv6 ? _dualStack : _ipv4Only),
              'protocol_version': amneziaProtocolVersion,
            },
      expectedStatusCodes: reading ? const {200} : const {200, 201, 202},
      requireNoStore: true,
    );
    final profile = _parseObject(
      response,
      (json) => AmneziaProfile.fromJson(
        json,
        retryAfterSeconds: ApiRetryAfter.parseHeader(
          response.header('retry-after'),
          dateHeader: response.header('date'),
        ),
      ),
    );
    // The polling URI always comes from the authenticated device identity.
    // Never follow a server-supplied URL with the session bearer.
    final expectedReady = response.statusCode != 202;
    final location = response.header('location');
    if ((deviceId != null && profile.deviceId != deviceId) ||
        (locationId != null && profile.locationId != locationId) ||
        (!reading && profile.isReady != expectedReady) ||
        (!expectedReady &&
            location != null &&
            location != '/${_profilePath(profile.deviceId, protocol)}') ||
        (profile.isReady && requestIpv6 && !profile.dualStack)) {
      throw ApiProtocolException(statusCode: response.statusCode);
    }
    return profile;
  }

  @override
  Future<void> revokeAmneziaProfile({
    required String token,
    required String deviceId,
  }) async {
    await _request(
      'DELETE',
      _profilePath(deviceId, VpnProtocol.amneziaWg),
      token: token,
      expectedStatusCodes: const {204},
      requireNoStore: true,
    );
  }

  @override
  Future<DeviceConfiguration> attachWireGuardProfile({
    required String token,
    required String deviceId,
    required String publicKey,
    bool requestIpv6 = false,
  }) => _attachWireGuard(
    token: token,
    deviceId: deviceId,
    publicKey: publicKey,
    families: requestIpv6 ? _dualStack : null,
  );

  @override
  Future<DeviceConfiguration> attachIpv4WireGuardProfile({
    required String token,
    required String deviceId,
    required String publicKey,
  }) => _attachWireGuard(
    token: token,
    deviceId: deviceId,
    publicKey: publicKey,
    families: _ipv4Only,
  );

  Future<DeviceConfiguration> _attachWireGuard({
    required String token,
    required String deviceId,
    required String publicKey,
    required List<String>? families,
  }) async {
    final response = await _request(
      'POST',
      _profilePath(deviceId, VpnProtocol.wireGuard),
      token: token,
      body: _enrollment(publicKey, families),
      expectedStatusCodes: const {200, 201},
      requireNoStore: true,
    );
    final configuration = _parseObject(response, DeviceConfiguration.fromJson);
    if (configuration.deviceId != deviceId ||
        (identical(families, _dualStack) && !configuration.network.dualStack)) {
      throw ApiProtocolException(statusCode: response.statusCode);
    }
    return configuration;
  }

  @override
  Future<DeviceList> listDevices(String token) async {
    final ApiHttpResponse response = await _request(
      'GET',
      'v1/devices',
      token: token,
      expectedStatusCodes: const <int>{200},
      requireNoStore: true,
    );
    return _parseObject(response, DeviceList.fromJson);
  }

  /// Compatibility alias for code ported from the Windows application.
  Future<DeviceList> devices(String token) => listDevices(token);

  @override
  Future<DeviceLocationMigration> startLocationMigration({
    required String token,
    required String deviceId,
    required String locationId,
  }) async {
    final ApiHttpResponse response = await _request(
      'POST',
      'v1/devices/${Uri.encodeComponent(deviceId)}/location-migrations',
      token: token,
      body: <String, Object?>{'location_id': locationId},
      expectedStatusCodes: const <int>{200, 202},
      requireNoStore: true,
    );
    return _parseLocationMigration(response, expectedDeviceId: deviceId);
  }

  @override
  Future<DeviceLocationMigration> getLocationMigration({
    required String token,
    required String deviceId,
    required String migrationId,
  }) async {
    final ApiHttpResponse response = await _request(
      'GET',
      'v1/devices/${Uri.encodeComponent(deviceId)}/location-migrations/${Uri.encodeComponent(migrationId)}',
      token: token,
      expectedStatusCodes: const <int>{200},
      requireNoStore: true,
    );
    final DeviceLocationMigration migration = _parseLocationMigration(
      response,
      expectedDeviceId: deviceId,
    );
    if (migration.migrationId != migrationId) {
      throw ApiProtocolException(statusCode: response.statusCode);
    }
    return migration;
  }

  @override
  Future<void> revokeDevice({
    required String token,
    required String deviceId,
  }) async {
    await _request(
      'DELETE',
      'v1/devices/${Uri.encodeComponent(deviceId)}',
      token: token,
      expectedStatusCodes: const <int>{204},
      requireNoStore: true,
    );
  }

  @override
  Future<DeviceProfiles> deviceProfiles({
    required String token,
    required String deviceId,
  }) async {
    final ApiHttpResponse response = await _request(
      'GET',
      'v1/devices/${Uri.encodeComponent(deviceId)}/profiles',
      token: token,
      expectedStatusCodes: const <int>{200},
      requireNoStore: true,
    );
    final profiles = _parseObject(response, DeviceProfiles.fromJson);
    if (profiles.deviceId != deviceId) {
      throw ApiProtocolException(statusCode: response.statusCode);
    }
    return profiles;
  }

  @override
  Future<OpenVpnActivation> createOpenVpnProfile({
    required String token,
    required String deviceId,
    required String csrPem,
    bool requestIpv6 = false,
  }) => _openVpnActivation(
    path: 'v1/devices/${Uri.encodeComponent(deviceId)}/profiles/openvpn',
    token: token,
    deviceId: deviceId,
    csrPem: csrPem,
    requestIpv6: requestIpv6,
  );

  @override
  Future<OpenVpnActivation> renewOpenVpnProfile({
    required String token,
    required String deviceId,
    required String csrPem,
    bool requestIpv6 = false,
  }) => _openVpnActivation(
    path: 'v1/devices/${Uri.encodeComponent(deviceId)}/profiles/openvpn/renew',
    token: token,
    deviceId: deviceId,
    csrPem: csrPem,
    requestIpv6: requestIpv6,
  );

  @override
  Future<void> revokeOpenVpnProfile({
    required String token,
    required String deviceId,
  }) async {
    await _request(
      'DELETE',
      'v1/devices/${Uri.encodeComponent(deviceId)}/profiles/openvpn',
      token: token,
      expectedStatusCodes: const <int>{204},
      requireNoStore: true,
    );
  }

  Future<OpenVpnActivation> _openVpnActivation({
    required String path,
    required String token,
    required String deviceId,
    required String csrPem,
    required bool requestIpv6,
  }) async {
    final ApiHttpResponse response = await _request(
      'POST',
      path,
      token: token,
      body: <String, Object?>{
        'csr_pem': csrPem,
        if (requestIpv6) 'ip_families': const ['ipv4', 'ipv6'],
      },
      expectedStatusCodes: const <int>{201},
      requireNoStore: true,
    );
    return _parseObject(
      response,
      (json) => OpenVpnActivation.fromJson(json, expectedDeviceId: deviceId),
    );
  }

  DeviceLocationMigration _parseLocationMigration(
    ApiHttpResponse response, {
    required String expectedDeviceId,
  }) => _parseObject(response, (json) {
    final migration = DeviceLocationMigration.fromJson(
      json,
      expectedDeviceId: expectedDeviceId,
    );
    // The server has accepted or reported this migration: an unreadable
    // delay is ignored and an excessive one bounded, never a rejection.
    final headerRetryAfter = ApiRetryAfter.parseHeader(
      response.header('retry-after'),
      dateHeader: response.header('date'),
      maximum: DeviceLocationMigration.maximumRetryAfterSeconds,
    );
    return headerRetryAfter == null
        ? migration
        : migration.withRetryAfterSeconds(headerRetryAfter);
  });

  Future<ApiHttpResponse> _request(
    String method,
    String relativePath, {
    String? token,
    Map<String, String>? extraHeaders,
    Map<String, Object?>? body,
    required Set<int> expectedStatusCodes,
    bool statusOnly = false,
    bool requireNoStore = false,
    bool ipv4Only = false,
  }) async {
    final Map<String, String> headers = <String, String>{
      'accept': 'application/json',
      'cache-control': 'no-store',
    };
    if (token != null) headers['authorization'] = 'Bearer $token';
    if (extraHeaders != null) headers.addAll(extraHeaders);
    final String? encodedBody;
    if (body == null) {
      encodedBody = null;
    } else {
      headers['content-type'] = 'application/json; charset=utf-8';
      encodedBody = jsonEncode(body);
    }
    final String? timingStage = _connectionApiTimingStage(method, relativePath);
    final Stopwatch elapsed = Stopwatch()..start();
    final ApiHttpResponse response;
    try {
      Future<ApiHttpResponse> send() => _transport.send(
        ApiHttpRequest(
          method: method,
          uri: baseUri.resolve(relativePath),
          headers: headers,
          body: encodedBody,
          ipv4Only: ipv4Only,
          statusOnly: statusOnly ? expectedStatusCodes : const {},
        ),
      );
      response = timingStage == null
          ? await send()
          : await ConnectionTiming.measure(timingStage, send);
    } on SessionOperationCancelled {
      rethrow;
    } on ApiFailure catch (failure) {
      _debugApiFailure(method, relativePath, failure, elapsed);
      rethrow;
    } catch (error) {
      final ApiNetworkException failure = _isTransportError(error)
          ? const ApiNetworkException()
          : const ApiNetworkException(stage: 'client');
      _debugApiFailure(method, relativePath, failure, elapsed);
      throw failure;
    }
    if (timingStage != null) {
      ConnectionTiming.event(timingStage, status: response.statusCode);
    }
    if (!expectedStatusCodes.contains(response.statusCode)) {
      throw ApiException.fromResponse(
        statusCode: response.statusCode,
        body: response.body,
        retryAfterHeader: response.header('retry-after'),
        dateHeader: response.header('date'),
      );
    }
    if (requireNoStore && !_hasNoStore(response.header('cache-control'))) {
      throw ApiProtocolException(statusCode: response.statusCode);
    }
    return response;
  }

  Map<String, dynamic> _jsonObject(ApiHttpResponse response) {
    try {
      final dynamic decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Expected JSON object.');
      }
      return decoded;
    } on FormatException {
      throw ApiProtocolException(statusCode: response.statusCode);
    }
  }

  T _parseObject<T>(
    ApiHttpResponse response,
    T Function(Map<String, dynamic> json) parser,
  ) {
    try {
      return parser(_jsonObject(response));
    } on ApiProtocolException {
      rethrow;
    } on FormatException {
      throw ApiProtocolException(statusCode: response.statusCode);
    }
  }

  static Uri _normalizedBaseUri(Uri value) {
    if (!value.hasScheme || value.host.isEmpty) {
      throw ArgumentError('Une URL API absolue est requise.');
    }
    final String path = value.path.endsWith('/')
        ? value.path
        : '${value.path}/';
    return value.replace(path: path, query: null, fragment: null);
  }

  static bool _hasNoStore(String? cacheControl) =>
      cacheControl
          ?.toLowerCase()
          .split(',')
          .map((String item) => item.trim())
          .contains('no-store') ??
      false;

  /// Releases a transport owned by this API client. It is safe to call when
  /// the application exits; individual requests should not call it.
  void close() => _transport.close();
}

/// Returns only fixed, non-sensitive names. Dynamic paths, identifiers and
/// query parameters are deliberately never passed to connection timing.
String? _connectionApiTimingStage(String method, String relativePath) {
  final List<String> parts = relativePath.split('/');
  if (method == 'GET' && _sameParts(parts, const <String>['v1', 'locations'])) {
    return 'api.locations';
  }
  if (method == 'GET' && _sameParts(parts, const <String>['v1', 'me'])) {
    return 'api.me';
  }
  if (method == 'GET' &&
      _sameParts(parts, const <String>['v1', 'me', 'stealth'])) {
    return 'api.stealth.read';
  }
  if (method == 'GET' && _sameParts(parts, const <String>['v1', 'devices'])) {
    return 'api.devices.list';
  }
  if (method == 'POST' && _sameParts(parts, const <String>['v1', 'devices'])) {
    return 'api.device.register';
  }
  if (parts.length >= 4 &&
      parts[0] == 'v1' &&
      parts[1] == 'devices' &&
      parts[2].isNotEmpty &&
      parts[3] == 'location-migrations') {
    if (method == 'POST' && parts.length == 4) return 'api.migration.start';
    if (method == 'GET' && parts.length == 5 && parts[4].isNotEmpty) {
      return 'api.migration.poll';
    }
  }
  if (method == 'POST' &&
      parts.length == 4 &&
      parts[0] == 'v1' &&
      parts[1] == 'devices' &&
      parts[2].isNotEmpty &&
      parts[3] == 'stealth') {
    return 'api.stealth.entries';
  }
  if (parts.length >= 5 &&
      parts[0] == 'v1' &&
      parts[1] == 'devices' &&
      parts[2].isNotEmpty &&
      parts[3] == 'profiles' &&
      parts[4] == 'openvpn' &&
      method == 'POST') {
    if (parts.length == 5) return 'api.openvpn.create';
    if (parts.length == 6 && parts[5] == 'renew') return 'api.openvpn.renew';
  }
  return null;
}

bool _sameParts(List<String> actual, List<String> expected) {
  if (actual.length != expected.length) return false;
  for (var index = 0; index < expected.length; index++) {
    if (actual[index] != expected[index]) return false;
  }
  return true;
}

/// Only a socket, IO or timeout failure is a network failure. Anything else,
/// a Dart Error in particular, is a client defect and must not look like one.
bool _isTransportError(Object error) =>
    error is IOException || error is OSError || error is TimeoutException;

/// When both hedged openings fail, the one that went furthest is reported.
int _openingRank(Object error) => switch (apiSocketOpenFailure(error)?.stage) {
  'tls' => 3,
  'connect' => 2,
  'dns' => 1,
  _ => 0,
};

/// Address family of an opened request, or `null` when it has no socket.
String? _connectionFamily(HttpClientRequest request) {
  try {
    return apiAddressFamily(request.connectionInfo?.remoteAddress);
  } catch (_) {
    return null;
  }
}

final RegExp _fixedPathSegment = RegExp(r'^[a-z]+(?:-[a-z]+)*$');

/// [relativePath] with identifiers and queries removed: device and migration
/// identifiers, and any segment that is not a fixed lowercase name.
String _apiPathTemplate(String relativePath) {
  final List<String> parts = relativePath.split('?').first.split('/');
  for (var index = 1; index < parts.length; index++) {
    final String previous = parts[index - 1];
    if (previous == 'devices' ||
        previous == 'location-migrations' ||
        !_fixedPathSegment.hasMatch(parts[index])) {
      parts[index] = ':id';
    }
  }
  return parts.join('/');
}

/// Debug builds only: one line per failed request with its method, path
/// template, failing layer and duration. No host, address, identifier, query
/// or token is ever written.
void _debugApiFailure(
  String method,
  String relativePath,
  ApiFailure failure,
  Stopwatch elapsed,
) {
  if (!kDebugMode) return;
  final (String? stage, String? family) = switch (failure) {
    ApiNetworkException(:final stage, :final family) => (stage, family),
    _ => (null, null),
  };
  final Map<String, Object?> record = <String, Object?>{
    'method': method,
    'path': _apiPathTemplate(relativePath),
    'code': failure.code,
    if (stage != null) 'stage': stage,
    if (family != null) 'family': family,
    'elapsed_ms': elapsed.elapsedMilliseconds,
  };
  debugPrintSynchronously('FuzeVpnApi ${jsonEncode(record)}');
}

mixin _IdentityRequests implements IdentityAuthApi {
  ApiClient get _client;
  bool get _apple => false;
  String get _provider => _apple ? 'apple' : 'google';
  Map<String, String> get _profileNames => const {};

  void _validateTicket(String token) {
    if (_apple != token.startsWith('act_') ||
        token == 'act_' ||
        token.startsWith('art_')) {
      throw const ApiProtocolException(code: 'invalid_auth_context');
    }
  }

  @override
  Future<GoogleBrowserContext> createGoogleBrowserContext({
    String? token,
    String? browserContextToken,
  }) async {
    final response = await _identityRequest(
      'POST',
      'v1/auth/browser/context',
      token: token,
      extraHeaders: browserContextToken == null
          ? null
          : <String, String>{
              'x-fuze-browser-context': _googleHeaderValue(browserContextToken),
            },
      body: const <String, Object?>{},
      expectedStatusCodes: const {200},
    );
    return _client._parseObject(response, GoogleBrowserContext.fromJson);
  }

  @override
  Future<GoogleAuthChallenge> createGoogleChallenge({
    required GoogleBrowserContext browserContext,
    required String purpose,
    String? token,
  }) async {
    if ((!googleAuthPurposes.contains(purpose) &&
            !(_apple && purpose == 'delete')) ||
        (purpose == 'authenticate' ? token != null : token == null)) {
      throw const ApiProtocolException(code: 'invalid_google_auth_request');
    }
    final response = await _identityRequest(
      'POST',
      'v1/auth/$_provider/challenge',
      token: token,
      extraHeaders: _googleContextHeaders(browserContext),
      body: <String, Object?>{
        'purpose': purpose,
        if (_apple) 'client': 'native',
      },
      expectedStatusCodes: const {201},
    );
    final challenge = _client._parseObject(
      response,
      GoogleAuthChallenge.fromJson,
    );
    _validateTicket(challenge.contextToken);
    return challenge;
  }

  @override
  Future<GoogleAuthContext> getGoogleContext({
    required GoogleBrowserContext browserContext,
    required String contextToken,
  }) async {
    final response = await _identityRequest(
      'GET',
      'v1/auth/$_provider/context',
      token: contextToken,
      extraHeaders: _googleContextHeaders(browserContext),
      expectedStatusCodes: const {200},
    );
    return _client._parseObject(response, GoogleAuthContext.fromJson);
  }

  @override
  Future<GoogleAuthenticatedResult> registerGoogleAccount({
    required GoogleBrowserContext browserContext,
    required String contextToken,
    required String countryCode,
    required bool termsAccepted,
    required bool privacyAccepted,
    String? turnstileToken,
  }) async {
    final response = await _identityRequest(
      'POST',
      'v1/auth/$_provider/register',
      token: contextToken,
      extraHeaders: _googleContextHeaders(browserContext),
      body: _googleRegistrationBody(
        countryCode: countryCode,
        termsAccepted: termsAccepted,
        privacyAccepted: privacyAccepted,
        turnstileToken: turnstileToken,
      ),
      expectedStatusCodes: const {201},
    );
    return _client._parseObject(response, GoogleAuthenticatedResult.fromJson);
  }

  @override
  Future<GoogleGuestClaimResult> claimGuestWithGoogle({
    required GoogleBrowserContext browserContext,
    required String contextToken,
    required String countryCode,
    required bool termsAccepted,
    required bool privacyAccepted,
    String? turnstileToken,
  }) async {
    final response = await _identityRequest(
      'POST',
      'v1/auth/$_provider/claim',
      token: contextToken,
      extraHeaders: _googleContextHeaders(browserContext),
      body: _googleRegistrationBody(
        countryCode: countryCode,
        termsAccepted: termsAccepted,
        privacyAccepted: privacyAccepted,
        turnstileToken: turnstileToken,
      ),
      expectedStatusCodes: const {200},
    );
    return _client._parseObject(response, GoogleGuestClaimResult.fromJson);
  }

  @override
  Future<GoogleAuthenticatedResult> linkGoogleWithPassword({
    required GoogleBrowserContext browserContext,
    required String contextToken,
    required String currentPassword,
  }) async {
    final response = await _identityRequest(
      'POST',
      'v1/auth/$_provider/link',
      token: contextToken,
      extraHeaders: _googleContextHeaders(browserContext),
      body: <String, Object?>{'current_password': currentPassword},
      expectedStatusCodes: const {201},
    );
    return _client._parseObject(response, GoogleAuthenticatedResult.fromJson);
  }

  @override
  Future<void> requestGoogleLinkEmail({
    required GoogleBrowserContext browserContext,
    required String contextToken,
  }) async {
    await _identityRequest(
      'POST',
      'v1/auth/$_provider/link/email/request',
      token: contextToken,
      extraHeaders: _googleContextHeaders(browserContext),
      body: const <String, Object?>{},
      expectedStatusCodes: const {202},
      statusOnly: true,
    );
  }

  @override
  Future<GoogleAuthenticatedResult> confirmGoogleLinkEmail({
    required GoogleBrowserContext browserContext,
    required String contextToken,
    required String code,
  }) async {
    final response = await _identityRequest(
      'POST',
      'v1/auth/$_provider/link/email/confirm',
      token: contextToken,
      extraHeaders: _googleContextHeaders(browserContext),
      body: <String, Object?>{'code': code},
      expectedStatusCodes: const {201},
    );
    return _client._parseObject(response, GoogleAuthenticatedResult.fromJson);
  }

  @override
  Future<void> cancelGoogleAuth({
    required GoogleBrowserContext browserContext,
    required String contextToken,
    String? challengeId,
  }) async {
    await _identityRequest(
      'POST',
      'v1/auth/$_provider/cancel',
      token: contextToken,
      extraHeaders: _googleContextHeaders(browserContext),
      body: <String, Object?>{
        if (challengeId != null) 'challenge_id': challengeId,
      },
      expectedStatusCodes: const {204},
    );
  }

  @override
  Future<AuthSession> loginWithAuthContext({
    required GoogleBrowserContext browserContext,
    required String email,
    required String password,
  }) async {
    final response = await _identityRequest(
      'POST',
      'v1/auth/login',
      extraHeaders: _googleContextHeaders(browserContext),
      body: <String, Object?>{'email': email, 'password': password},
      expectedStatusCodes: const {201},
    );
    return _client._parseObject(response, AuthSession.fromJson);
  }

  Future<ApiHttpResponse> _identityRequest(
    String method,
    String path, {
    String? token,
    Map<String, String>? extraHeaders,
    Map<String, Object?>? body,
    required Set<int> expectedStatusCodes,
    bool statusOnly = false,
  }) async {
    if (token != null) {
      _googleHeaderValue(token);
      if (path.startsWith('v1/auth/$_provider/') &&
          !path.endsWith('/challenge')) {
        _validateTicket(token);
      }
    }
    try {
      return await _client._request(
        method,
        path,
        token: token,
        extraHeaders: extraHeaders,
        body: body,
        expectedStatusCodes: expectedStatusCodes,
        statusOnly: statusOnly,
        requireNoStore: true,
      );
    } on ApiException catch (failure) {
      const knownErrors = <String>{
        'google_invalid_identity',
        'google_context_expired',
        'google_context_consumed',
        'account_context_changed',
        'google_identity_conflict',
        'google_unavailable',
        'rate_limited',
        'invalid_registration',
        'invalid_current_password',
        'google_invalid_email_code',
        'google_auth_disabled',
        'account_login_required',
        'email_exists',
        'guest_claim_pending',
        'guest_checkout_pending',
        'unauthorized',
        'invalid_credentials',
        'turnstile_required',
        'turnstile_invalid',
        'turnstile_unavailable',
      };
      if (knownErrors.contains(failure.code) ||
          (_apple &&
              (failure.code == 'apple_email_required' ||
                  (failure.code.startsWith('apple_') &&
                      knownErrors.contains(
                        failure.code.replaceFirst('apple_', 'google_'),
                      ))))) {
        rethrow;
      }
      throw ApiException(
        statusCode: failure.statusCode,
        errorCode: 'api_error',
        retryAfterSeconds: failure.retryAfterSeconds,
      );
    }
  }

  static Map<String, String> _googleContextHeaders(
    GoogleBrowserContext context,
  ) {
    if (context.authGeneration < 1) {
      throw const ApiProtocolException(code: 'invalid_google_auth_request');
    }
    return <String, String>{
      'x-fuze-browser-context': _googleHeaderValue(context.browserContextToken),
      'x-fuze-auth-generation': context.authGeneration.toString(),
    };
  }

  static String _googleHeaderValue(String value) {
    if (!RegExp(r'^[\x21-\x7E]{1,8192}$').hasMatch(value)) {
      throw const ApiProtocolException(code: 'invalid_google_auth_request');
    }
    return value;
  }

  Map<String, Object?> _googleRegistrationBody({
    required String countryCode,
    required bool termsAccepted,
    required bool privacyAccepted,
    String? turnstileToken,
  }) {
    if (!RegExp(r'^[A-Z]{2}$').hasMatch(countryCode)) {
      throw const ApiProtocolException(code: 'invalid_google_auth_request');
    }
    if (turnstileToken != null &&
        turnstileToken.isNotEmpty &&
        (turnstileToken.length > 2048 ||
            !RegExp(r'^[\x21-\x7e]+$').hasMatch(turnstileToken) ||
            turnstileToken.contains('\n'))) {
      throw const ApiProtocolException(code: 'invalid_google_auth_request');
    }
    return <String, Object?>{
      ..._profileNames,
      'country_code': countryCode,
      'terms_accepted': termsAccepted,
      'privacy_accepted': privacyAccepted,
      if (turnstileToken?.isNotEmpty == true) 'turnstile_token': turnstileToken,
    };
  }
}
