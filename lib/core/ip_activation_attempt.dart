import 'api_exception.dart';
import 'session_lifecycle.dart';

/// One explicit action, shared by enrollment, profile creation and renewal.
class IpActivationAttempt {
  IpActivationAttempt({
    required this.matches,
    required this.deviceId,
    required this.deviceEpoch,
  });
  final bool Function(IpActivationAttempt) matches;
  String? deviceId;
  int deviceEpoch;
  bool requestIpv6 = false;
  bool fellBack = false;

  void check() {
    if (!matches(this)) throw const SessionOperationCancelled();
  }

  /// [send] with `false` leaves the families out: the API keeps those of a
  /// device it knows, and refuses to serve IPv6 where it is down.
  /// [sendIpv4], the same request naming IPv4 alone, gives the device's IPv6
  /// up: it is sent only after that refusal, and by what follows in this
  /// attempt.
  Future<T> request<T>(
    Future<T> Function(bool ipv6) send, {
    Future<T> Function()? sendIpv4,
    void Function()? checkIdentity,
  }) async {
    void guard() {
      check();
      checkIdentity?.call();
    }

    guard();
    try {
      final result = await (fellBack && sendIpv4 != null
          ? sendIpv4()
          : send(requestIpv6));
      guard();
      return result;
    } on ApiFailure catch (error) {
      guard();
      if (fellBack ||
          (!requestIpv6 && sendIpv4 == null) ||
          error.statusCode != 503 ||
          error.code != 'ipv6_unavailable') {
        rethrow;
      }
      requestIpv6 = false;
      fellBack = true;
      try {
        final result = await (sendIpv4 == null ? send(false) : sendIpv4());
        guard();
        return result;
      } catch (_) {
        guard();
        rethrow;
      }
    } catch (_) {
      guard();
      rethrow;
    }
  }
}
