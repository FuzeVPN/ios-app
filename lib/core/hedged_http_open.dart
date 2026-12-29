import 'dart:async';

import 'connection_timing.dart';

typedef _OpeningFailure = ({Object error, StackTrace stackTrace});

/// Races only connection setup. The returned value is selected before callers
/// can write headers or a request body, so it never retries an HTTP request.
class HedgedHttpOpen {
  const HedgedHttpOpen({this.hedgeDelay = const Duration(seconds: 1)});

  final Duration hedgeDelay;

  Future<T> open<T>({
    required Future<T> Function() primary,
    required Future<T> Function() alternate,
    required void Function(T value) abort,
    required Duration timeout,
    void Function()? cancelPrimary,
    void Function()? cancelAlternate,
    // When both openings fail, the error ranked higher is reported; ties and
    // an absent ranking keep the primary's.
    int Function(Object error)? errorRank,
  }) {
    final Completer<T> result = Completer<T>();
    Timer? hedgeTimer;
    Timer? timeoutTimer;
    _OpeningFailure? primaryFailure;
    _OpeningFailure? alternateFailure;
    var alternateStarted = false;
    var finished = false;

    void cancel(void Function()? action) {
      try {
        action?.call();
      } catch (_) {}
    }

    void finishSuccess(T value, {required bool isPrimary}) {
      if (finished) {
        try {
          abort(value);
        } catch (_) {}
        return;
      }
      finished = true;
      hedgeTimer?.cancel();
      timeoutTimer?.cancel();
      cancel(isPrimary ? cancelAlternate : cancelPrimary);
      result.complete(value);
    }

    void finishError(Object error, [StackTrace? stackTrace]) {
      if (finished) return;
      finished = true;
      hedgeTimer?.cancel();
      timeoutTimer?.cancel();
      cancel(cancelPrimary);
      cancel(cancelAlternate);
      result.completeError(error, stackTrace);
    }

    int rank(Object error) {
      try {
        return errorRank?.call(error) ?? 0;
      } catch (_) {
        return 0;
      }
    }

    void finishBothFailures() {
      final first = primaryFailure;
      final second = alternateFailure;
      if (first == null || second == null) return;
      final chosen = rank(first.error) >= rank(second.error) ? first : second;
      finishError(chosen.error, chosen.stackTrace);
    }

    void observe(Future<T> future, {required bool isPrimary}) {
      future.then(
        (value) => finishSuccess(value, isPrimary: isPrimary),
        onError: (Object error, StackTrace stackTrace) {
          if (finished) return;
          if (!alternateStarted) {
            finishError(error, stackTrace);
            return;
          }
          final failure = (error: error, stackTrace: stackTrace);
          if (isPrimary) {
            primaryFailure = failure;
          } else {
            alternateFailure = failure;
          }
          finishBothFailures();
        },
      );
    }

    void startAlternate() {
      if (finished || alternateStarted) return;
      alternateStarted = true;
      final Future<T> future = ConnectionTiming.measure(
        'http.open.alternate',
        () => Future<T>.sync(alternate),
      );
      observe(future, isPrimary: false);
    }

    final Future<T> first = ConnectionTiming.measure(
      'http.open.primary',
      () => Future<T>.sync(primary),
    );
    observe(first, isPrimary: true);
    hedgeTimer = Timer(hedgeDelay, startAlternate);
    timeoutTimer = Timer(timeout, () {
      finishError(TimeoutException('HTTP open timed out', timeout));
    });
    return result.future;
  }
}
