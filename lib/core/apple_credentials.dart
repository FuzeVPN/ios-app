import 'package:flutter/services.dart';

import 'google_credentials.dart';

abstract interface class AppleCredentialGateway {
  Future<AppleCredentialResult> signIn({
    required String requestId,
    required String nonce,
  });
  Future<void> cancelSignIn({required String requestId});
}

class AppleCredentialResult {
  const AppleCredentialResult({
    required this.requestId,
    required this.identityToken,
    required this.authorizationCode,
    this.firstName,
    this.lastName,
  });

  final String requestId;
  final String identityToken;
  final String authorizationCode;
  final String? firstName;
  final String? lastName;

  @override
  String toString() => 'AppleCredentialResult(redacted: true)';
}

class AppleCredentialException implements Exception {
  const AppleCredentialException(this.code);
  final String code;
  @override
  String toString() => 'AppleCredentialException(${safeCredentialError(code)})';
}

class NativeAppleCredentialGateway
    implements AppleCredentialGateway, GooglePendingAuthStore {
  NativeAppleCredentialGateway({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('com.fuzevpn/apple_auth');

  final MethodChannel _channel;
  ({String id, Object marker})? _active;

  static final _identifier = RegExp(r'^[A-Za-z0-9._-]{1,128}$');
  static void _checkId(String id) {
    if (!_identifier.hasMatch(id)) {
      throw const AppleCredentialException('invalid_request');
    }
  }

  @override
  Future<AppleCredentialResult> signIn({
    required String requestId,
    required String nonce,
  }) async {
    _checkId(requestId);
    if (nonce.isEmpty ||
        nonce.length > 1024 ||
        nonce.codeUnits.any((unit) => unit < 33 || unit > 126)) {
      throw const AppleCredentialException('invalid_request');
    }
    if (_active != null) throw const AppleCredentialException('busy');
    // A previous callback must not settle a new attempt reusing the same ID.
    final attempt = (id: requestId, marker: Object());
    _active = attempt;
    try {
      final raw = await _invoke('signIn', {
        'requestId': requestId,
        'nonce': nonce,
      });
      if (_active != attempt) throw const AppleCredentialException('cancelled');
      return _decode(requestId, raw);
    } catch (_) {
      if (_active != attempt) throw const AppleCredentialException('cancelled');
      rethrow;
    } finally {
      if (_active == attempt) _active = null;
    }
  }

  static AppleCredentialResult _decode(String requestId, Object? raw) {
    if (raw is! Map ||
        raw['requestId'] != requestId ||
        raw.keys.any(
          (key) => !const {
            'requestId',
            'identityToken',
            'authorizationCode',
            'firstName',
            'lastName',
          }.contains(key),
        )) {
      throw const AppleCredentialException('invalid_response');
    }
    String? field(String name, {bool optional = false}) {
      final value = raw[name];
      if (optional &&
          (value == null || value is String && value.trim().isEmpty)) {
        return null;
      }
      if (value is! String ||
          value.isEmpty ||
          !optional && value.codeUnits.any((unit) => unit < 33 || unit > 126) ||
          value.length > (optional ? 1024 : 65536)) {
        throw const AppleCredentialException('invalid_response');
      }
      return value;
    }

    return AppleCredentialResult(
      requestId: requestId,
      identityToken: field('identityToken')!,
      authorizationCode: field('authorizationCode')!,
      firstName: field('firstName', optional: true),
      lastName: field('lastName', optional: true),
    );
  }

  @override
  Future<void> cancelSignIn({required String requestId}) async {
    _checkId(requestId);
    if (_active?.id == requestId) _active = null;
    await _invoke('cancelSignIn', {'requestId': requestId});
  }

  @override
  Future<String?> readPendingAuthentication() async {
    final raw = await _invoke('readPendingAuthentication');
    if (raw == null) return null;
    if (raw is! String || !validPendingAuthentication(raw, apple: true)) {
      throw const AppleCredentialException('secure_storage_corrupt');
    }
    return raw;
  }

  @override
  Future<void> writePendingAuthentication(String payload) async {
    if (!validPendingAuthentication(payload, apple: true)) {
      throw const AppleCredentialException('invalid_pending_authentication');
    }
    await _invoke('writePendingAuthentication', {'payload': payload});
  }

  @override
  Future<void> clearPendingAuthentication() async {
    await _invoke('clearPendingAuthentication');
  }

  Future<Object?> _invoke(String method, [Map<String, String>? fields]) async {
    try {
      return await _channel.invokeMethod<Object?>(method, fields);
    } on PlatformException catch (error) {
      throw AppleCredentialException(safeCredentialError(error.code));
    } on MissingPluginException {
      throw const AppleCredentialException('unavailable');
    } catch (_) {
      throw const AppleCredentialException('provider_error');
    }
  }
}
