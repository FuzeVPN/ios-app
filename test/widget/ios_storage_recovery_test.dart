import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/models.dart';
import 'package:fuzevpn_ios/core/repositories.dart';
import 'package:fuzevpn_ios/l10n/app_copy.dart';
import 'package:fuzevpn_ios/l10n/generated/app_localizations_fr.dart';
import 'package:fuzevpn_ios/native_vpn_bridge.dart';

const _corrupt = 'secure_storage_corrupt';
const _readFailed = 'secure_storage_read_failed';
const _writeFailed = 'secure_storage_write_failed';

void main() {
  final ios = TargetPlatformVariant.only(TargetPlatform.iOS);
  Finder label(String key) =>
      find.text(AppCopy.resolve(AppLocalizationsFr(), key));
  final reset = label('session.resetStorage');
  final confirm = find.descendant(
    of: find.byType(FilledButton),
    matching: reset,
  );
  final warning = label('session.resetStorageWarning');
  final retry = label('session.retryCleanup');
  final welcome = find.byKey(const ValueKey('welcome-page'));

  testWidgets('only a confirmed reset leaves the corrupt store cleanup page', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 568));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final storage = _Storage();
    final controller = await storage.start(tester);
    expect(storage.clears, 1);
    expect(welcome, findsNothing);
    await _tap(tester, retry);
    expect(storage.clears, 2);
    expect(storage.resets, isEmpty);
    expect(controller.sessionTermination?.storageError, _corrupt);

    await _tap(tester, reset);
    expect(warning, findsOneWidget);
    await _tap(tester, label('action.cancel'));
    expect(storage.resets, isEmpty);
    expect(retry, findsOneWidget);

    await _tap(tester, reset);
    expect(storage.resets, isEmpty);
    await _tap(tester, confirm);
    expect(storage.resets.single.arguments, containsPair('confirmed', true));
    expect(storage.clears, 2);
    expect(controller.sessionTermination, isNull);
    expect(welcome, findsOneWidget);
  }, variant: ios);

  testWidgets('platforms without native recovery keep the ordinary retry', (
    tester,
  ) async {
    final storage = _Storage();
    final controller = await storage.start(tester);
    expect(retry, findsOneWidget);
    expect(reset, findsNothing);
    await controller.resetCorruptStorage(controller.sessionTermination!);
    expect(storage.resets, isEmpty);
    expect(storage.clears, 1);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('confirmation cannot carry over to another failed cleanup', (
    tester,
  ) async {
    final storage = _Storage();
    final controller = await storage.start(tester);
    await _tap(tester, reset);
    await controller.retrySessionTermination();
    expect(controller.canResetCorruptStorage, isTrue);
    await _tap(tester, confirm);
    expect(storage.resets, isEmpty);
    expect(controller.sessionTermination?.storageError, _corrupt);
  }, variant: ios);

  testWidgets(
    'retry after an unsuccessful reset attempts only a session purge',
    (tester) async {
      final storage = _Storage()..resetError = _writeFailed;
      final controller = await storage.start(tester);
      await _tap(tester, reset);
      await _tap(tester, confirm);
      expect(controller.sessionTermination?.storageError, _writeFailed);
      expect(reset, findsNothing);
      expect(welcome, findsNothing);
      await _tap(tester, retry);
      expect(storage.clears, 2);
      expect(storage.resets, hasLength(1));
      expect(reset, findsOneWidget);
    },
    variant: ios,
  );

  testWidgets('a temporary read failure keeps the session for restoration', (
    tester,
  ) async {
    final storage = _Storage()..readError = _readFailed;
    final controller = await storage.start(tester);
    expect(controller.hasPendingAccountRestoration, isTrue);
    expect(storage.clears, 0);
    expect(storage.resets, isEmpty);
    expect(reset, findsNothing);
  }, variant: ios);

  for (final (error, stopped) in [
    (_readFailed, true),
    (_writeFailed, true),
    (_corrupt, false),
  ]) {
    testWidgets('no reset for $error when tunnelStopped=$stopped', (
      tester,
    ) async {
      final storage = _Storage()
        ..clearError = error
        ..tunnelStopped = stopped;
      final controller = await storage.start(tester);
      expect(stopped ? retry : label('session.retryStop'), findsOneWidget);
      expect(reset, findsNothing);
      await controller.resetCorruptStorage(controller.sessionTermination!);
      expect(storage.resets, isEmpty);
      expect(storage.clears, 1);
    }, variant: ios);
  }
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

class _Storage {
  String readError = _corrupt;
  String clearError = _corrupt;
  String? resetError;
  bool tunnelStopped = true;
  int clears = 0;
  final resets = <MethodCall>[];

  Future<Object?> _handle(MethodCall call) async {
    switch (call.method) {
      case 'storageReadLocale':
        return 'fr';
      case 'storageReadSession':
        throw PlatformException(code: readError);
      case 'storageClearSession':
        clears++;
        return {
          'tunnel_stopped': tunnelStopped,
          'session_cleared': false,
          'storage_error': clearError,
          'stop_error': tunnelStopped ? null : 'tunnel_stop_timeout',
        };
      case 'storageResetCorruptStore':
        resets.add(call);
        return {
          'tunnel_stopped': true,
          'session_cleared': resetError == null,
          'storage_error': resetError,
        };
      default:
        return null;
    }
  }

  Future<VpnAppController> start(WidgetTester tester) async {
    const channel = MethodChannel('test/ios_storage_recovery');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, _handle);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final bridge = NativeVpnBridge(channel: channel);
    final controller = VpnAppController(
      api: _Api(),
      preferences: bridge,
      sessionStore: NativeSecureStore(bridge),
      tunnel: _Tunnel(),
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    await tester.pumpWidget(
      FuzeVpnApp(controller: controller, autoInitialize: false),
    );
    await tester.pumpAndSettle();
    return controller;
  }
}

class _Api extends Fake implements VpnApiRepository {
  @override
  Future<List<Location>> locations() async => const [];
}

class _Tunnel extends Fake implements VpnTunnelGateway {
  @override
  Stream<VpnRuntimeState> get states => const Stream.empty();

  @override
  Future<VpnRuntimeState> getState() async =>
      const VpnRuntimeState(phase: VpnRuntimePhase.idle);
}
