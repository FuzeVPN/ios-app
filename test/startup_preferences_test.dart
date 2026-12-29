import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/native_vpn_bridge.dart';

import 'session/support/session_harness.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/startup-preferences');
  const snapshot = 'storageReadStartupPreferences';
  const fields = [
    'storageReadThemeMode',
    'storageReadLocale',
    'storageReadProtocol',
    'storageReadLocation',
  ];
  final read = <String>[];
  late SessionApi api;
  late VpnAppController controller;
  late Map<String, Object?> replies;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    read.clear();
    replies = {};
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      if (call.method == snapshot || fields.contains(call.method)) {
        expect(call.arguments, isNull);
        read.add(call.method);
      }
      final value = replies[call.method];
      if (value is Exception) throw value;
      return value;
    });
    final tunnel = SessionTunnel();
    addTearDown(tunnel.close);
    api = SessionApi();
    controller = VpnAppController(
      api: api,
      sessionStore: SessionStore(tunnel, nativeModel: true),
      preferences: NativeVpnBridge(channel: channel),
      tunnel: tunnel,
    );
  });

  tearDown(() {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    debugDefaultTargetPlatformOverride = null;
  });

  Future<void> start() {
    addTearDown(controller.dispose);
    return controller.initialize();
  }

  test(
    'one iOS snapshot restores all four choices before publication',
    () async {
      replies[snapshot] = {
        'theme': 'dark',
        'locale': 'fr',
        'protocol': 'stealth',
        'location': paris.id,
      };
      await start();
      expect(read, [snapshot]);
      expect(controller.themeMode, ThemeMode.dark);
      expect(controller.locale, const Locale('fr'));
      expect(controller.protocolPreference.storageValue, 'stealth');
      expect(controller.selectedLocation, same(paris));
      expect(api.locationCalls, 1);
    },
  );

  test('unset choices are complete data and use the defaults', () async {
    replies[snapshot] = {
      'theme': null,
      'locale': null,
      'protocol': null,
      'location': null,
    };
    await start();
    expect(read, [snapshot]);
    expect(controller.themeMode, ThemeMode.system);
    expect(controller.locale, isNull);
    expect(controller.protocolPreference.storageValue, 'automatic');
    expect(controller.selectedLocation, same(frankfurt));
  });

  for (final (label, response) in <(String, Object?)>[
    ('missing', null),
    ('incomplete', {'theme': 'light', 'locale': null, 'protocol': null}),
    (
      'malformed',
      {'theme': null, 'locale': null, 'protocol': 3, 'location': null},
    ),
    ('unreadable', PlatformException(code: 'secure_storage_read_failed')),
  ]) {
    test('snapshot fallback uses independent reads when $label', () async {
      replies[snapshot] = response;
      replies[fields[0]] = 'dark';
      replies[fields[1]] = 'de';
      replies[fields[2]] = PlatformException(
        code: 'secure_storage_read_failed',
      );
      replies[fields[3]] = paris.id;
      await start();
      expect(read, [snapshot, ...fields]);
      expect(controller.themeMode, ThemeMode.dark);
      expect(controller.locale, const Locale('de'));
      expect(controller.protocolSaveFailed, isTrue);
      expect(controller.selectedLocation, same(paris));
    });
  }

  test('the Android bridge keeps the individual reads', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await start();
    expect(read, fields);
  });

  test('a late reply after disposal starts no fallback or catalogue', () async {
    final pending = Completer<Object?>();
    replies[snapshot] = pending.future;
    final startup = controller.initialize();
    await Future<void>.delayed(Duration.zero);
    expect(read, [snapshot]);
    controller.dispose();
    pending.complete(null);
    await startup;
    expect(read, [snapshot]);
    expect(api.locationCalls, 0);
  });
}
