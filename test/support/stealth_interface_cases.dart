part of '../app_controller_test.dart';

// Stealth contract §3.4: the protocol options of the home page, each with
// what it brings, always the same five in the same order (one that cannot be
// offered is shown as unavailable), and the protocol in effect in the banner
// and the subtitles.

Future<void> _showProtocolOptions(
  WidgetTester tester,
  VpnAppController controller, {
  Locale locale = const Locale('fr'),
  double textScale = 1,
  double width = 800,
  bool television = false,
}) async {
  tester.view.physicalSize = Size(width, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: FuzeVpnTheme.light(),
      builder: (_, child) => DeviceProfileScope(
        profile: DeviceProfile(television: television),
        child: child!,
      ),
      locale: locale,
      localizationsDelegates: AppLocalizationDelegates.all,
      supportedLocales: AppLocalizations.supportedLocales,
      home: MediaQuery.withClampedTextScaling(
        minScaleFactor: textScale,
        maxScaleFactor: textScale,
        child: Scaffold(
          body: ListenableBuilder(
            listenable: controller,
            builder: (context, _) => SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TunnelHero(controller: controller, onBrowseLocations: () {}),
                  const SizedBox(height: 16),
                  ProtocolOptions(controller: controller),
                  const SizedBox(height: 16),
                  TunnelMetricsCard(controller: controller),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  final options = find.byKey(
    const PageStorageKey<String>('connection-options'),
  );
  await tester.ensureVisible(options);
  await tester.pumpAndSettle();
  await tester.tap(options);
  await tester.pumpAndSettle();
}

Finder _protocolOption(String value) =>
    find.byKey(ValueKey<String>('protocol-option-$value'));

ProtocolOptionTile _protocolTile(WidgetTester tester, String value) =>
    tester.widget<ProtocolOptionTile>(_protocolOption(value));

/// The options shown, in their order, as their storage values.
List<String> _protocolOptionsShown(WidgetTester tester) => tester
    .widgetList<ProtocolOptionTile>(find.byType(ProtocolOptionTile))
    .map(
      (tile) => (tile.key! as ValueKey<String>).value.substring(
        'protocol-option-'.length,
      ),
    )
    .toList();

void stealthInterfaceTests() {
  const automatic =
      'Recommandé. FuzeVPN utilise la connexion la plus rapide et ne change '
      'de protocole que si votre réseau la bloque. Vous n’avez rien à régler.';
  const stealthHint =
      'En dernier recours, pour les réseaux qui bloquent tous les VPN. Plus '
      'lent que les autres protocoles : à utiliser seulement si aucun autre '
      'ne se connecte.';
  group('stealth: protocol options', () {
    testWidgets('without the mode: the five choices, each with its '
        'description, AmneziaWG and Stealth unavailable', (tester) async {
      final h = await _signedInHarness();
      addTearDown(h.close);
      final semantics = tester.ensureSemantics();
      await _showProtocolOptions(tester, h.controller);

      expect(_protocolOptionsShown(tester), <String>[
        'automatic',
        'wireguard',
        'openvpn',
        'amneziawg',
        'stealth',
      ]);
      // The option, and the subtitle of the connection details.
      expect(find.text('Automatique'), findsNWidgets(2));
      for (final description in const <String>[
        automatic,
        'Le plus rapide. Connexion quasi instantanée et débits élevés, avec '
            'un chiffrement moderne : le bon choix au quotidien, pour le '
            'streaming et les jeux.',
        'La valeur sûre. Un protocole éprouvé depuis plus de vingt ans, '
            'audité à plusieurs reprises et reconnu pour sa fiabilité.',
        'Pour les réseaux qui bloquent WireGuard. À choisir seulement si la '
            'connexion échoue autrement.',
        stealthHint,
      ]) {
        expect(find.text(description), findsOneWidget);
      }
      for (final (value, label) in const [
        ('amneziawg', 'AmneziaWG indisponible'),
        ('stealth', 'Furtif indisponible'),
      ]) {
        expect(_protocolTile(tester, value).label, label);
        expect(_protocolTile(tester, value).onSelected, isNull);
        expect(_protocolTile(tester, value).selected, isFalse);
      }
      expect(_protocolTile(tester, 'automatic').selected, isTrue);
      expect(_protocolTile(tester, 'wireguard').selected, isFalse);
      expect(find.text('Protocole · Automatique'), findsNWidgets(2));
      expect(
        tester.getSemantics(_protocolOption('automatic')),
        isSemantics(
          label: 'Automatique\n$automatic',
          isButton: true,
          hasSelectedState: true,
          isSelected: true,
          isInMutuallyExclusiveGroup: true,
          hasEnabledState: true,
          isEnabled: true,
        ),
      );
      expect(
        tester.getSemantics(_protocolOption('openvpn')),
        isSemantics(
          hasSelectedState: true,
          isSelected: false,
          isInMutuallyExclusiveGroup: true,
        ),
      );

      await tester.tap(_protocolOption('wireguard'));
      await tester.pumpAndSettle();
      expect(h.controller.protocolPreference, ProtocolPreference.wireGuard);
      expect(_protocolTile(tester, 'wireguard').selected, isTrue);
      expect(find.text('Protocole · WireGuard'), findsNWidgets(2));

      await tester.tap(_protocolOption('openvpn'));
      await tester.pumpAndSettle();
      expect(h.controller.protocolPreference, ProtocolPreference.openVpn);
      expect(h.controller.selectedProtocol, VpnProtocol.openVpn);

      await tester.tap(_protocolOption('automatic'));
      await tester.pumpAndSettle();
      expect(h.controller.protocolPreference, ProtocolPreference.automatic);
      expect(h.controller.selectedProtocol, VpnProtocol.wireGuard);
      semantics.dispose();
    });

    testWidgets('with the mode on offer: the same five in order, and '
        'Stealth can be chosen', (tester) async {
      final h = await tester.runAsync(_stealthHarness);
      addTearDown(() => tester.runAsync(h!.close));
      final controller = h!.controller;
      expect(controller.stealthProposable, isTrue);
      await _showProtocolOptions(tester, controller);

      expect(_protocolOptionsShown(tester), <String>[
        'automatic',
        'wireguard',
        'openvpn',
        'amneziawg',
        'stealth',
      ]);
      // Automatic says what it brings, whatever it may try.
      expect(find.text(automatic), findsOneWidget);
      expect(find.text('Furtif'), findsOneWidget);
      expect(find.text(stealthHint), findsOneWidget);
      expect(_protocolTile(tester, 'stealth').onSelected, isNotNull);

      await tester.tap(_protocolOption('stealth'));
      await tester.pumpAndSettle();
      expect(controller.protocolPreference, ProtocolPreference.stealth);
      await tester.runAsync(pumpEventQueue);
      expect(h.preferences.selectedProtocol, 'stealth');
      expect(_protocolTile(tester, 'stealth').selected, isTrue);
      expect(find.text('Protocole · Furtif'), findsNWidgets(2));
    });

    testWidgets('saved Stealth stays explicit when the service withdraws '
        'the mode and no other protocol is selected', (tester) async {
      final h = await tester.runAsync(
        () => _stealthHarness(
          preference: 'stealth',
          prepare: (api, tunnel) =>
              api.availabilityAnswer = const StealthAvailability.unavailable(),
        ),
      );
      addTearDown(() => tester.runAsync(h!.close));
      final controller = h!.controller;
      await _showProtocolOptions(tester, controller);

      expect(_protocolOptionsShown(tester), <String>[
        'automatic',
        'wireguard',
        'openvpn',
        'amneziawg',
        'stealth',
      ]);
      for (final option in _protocolOptionsShown(tester)) {
        expect(
          _protocolTile(tester, option).selected,
          option == 'stealth',
          reason: option,
        );
      }
      expect(_protocolTile(tester, 'stealth').label, 'Furtif indisponible');
      expect(_protocolTile(tester, 'stealth').onSelected, isNull);
      expect(find.text('Protocole · Furtif indisponible'), findsNWidgets(2));
      final connect = find.widgetWithText(FilledButton, 'Se connecter');
      expect(tester.widget<FilledButton>(connect).onPressed, isNull);
      // The saved choice stays as it is.
      expect(controller.protocolPreference, ProtocolPreference.stealth);
      expect(h.preferences.selectedProtocol, 'stealth');
    });

    testWidgets('tapping Automatic while Stealth is hidden saves Automatic '
        'even after the mode returns', (tester) async {
      final h = await tester.runAsync(
        () => _stealthHarness(
          preference: 'stealth',
          prepare: (api, tunnel) =>
              api.availabilityAnswer = const StealthAvailability.unavailable(),
        ),
      );
      addTearDown(() => tester.runAsync(h!.close));
      final controller = h!.controller;
      await _showProtocolOptions(tester, controller);
      expect(_protocolTile(tester, 'automatic').selected, isFalse);
      expect(_protocolTile(tester, 'automatic').onSelected, isNotNull);
      expect(controller.protocolPreference, ProtocolPreference.stealth);
      await tester.tap(_protocolOption('automatic'));
      await tester.pumpAndSettle();
      await tester.runAsync(pumpEventQueue);
      expect(h.preferences.selectedProtocol, 'automatic');
      h.api.availabilityAnswer = _stealthOffered();
      await tester.runAsync(controller.onAppResumed);
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      expect(controller.stealthProposable, isTrue);
      expect(
        controller.effectiveProtocolPreference,
        ProtocolPreference.automatic,
      );
      expect(_protocolTile(tester, 'automatic').selected, isTrue);
      expect(_protocolTile(tester, 'stealth').selected, isFalse);
    });

    testWidgets('Stealth is unavailable at a location its entries do not '
        'serve', (tester) async {
      final h = await tester.runAsync(
        () => _stealthHarness(
          prepare: (api, tunnel) =>
              api..locationsResult = const <Location>[_frankfurt, _frankfurt02],
        ),
      );
      addTearDown(() => tester.runAsync(h!.close));
      final controller = h!.controller;
      await tester.runAsync(() => controller.selectLocation(_frankfurt02));
      expect(controller.selectedLocation?.id, _frankfurt02.id);
      await _showProtocolOptions(tester, controller);

      expect(find.text('Furtif indisponible'), findsOneWidget);
      expect(_protocolTile(tester, 'stealth').onSelected, isNull);
      expect(_protocolTile(tester, 'automatic').onSelected, isNotNull);
      expect(controller.isStealthLocation(_frankfurt), isTrue);
      expect(controller.isStealthLocation(_frankfurt02), isFalse);
    });

    testWidgets('under Stealth, the locations list locks those it cannot '
        'serve', (tester) async {
      final h = await tester.runAsync(
        () => _stealthHarness(
          preference: 'stealth',
          prepare: (api, tunnel) =>
              api..locationsResult = const <Location>[_frankfurt, _frankfurt02],
        ),
      );
      addTearDown(() => tester.runAsync(h!.close));
      final controller = h!.controller;
      expect(
        controller.effectiveProtocolPreference,
        ProtocolPreference.stealth,
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: FuzeVpnTheme.light(),
          locale: const Locale('fr'),
          localizationsDelegates: AppLocalizationDelegates.all,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Column(
              children: [
                for (final location in const <Location>[
                  _frankfurt,
                  _frankfurt02,
                ])
                  LocationRow(
                    location: location,
                    controller: controller,
                    onSelected: () {},
                  ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      InkWell row(String id) => tester.widget<InkWell>(
        find.byKey(ValueKey<String>('select-location-$id')),
      );
      // The current one (already selected) and the other, which Stealth
      // cannot serve.
      expect(row(_frankfurt02.id).onTap, isNull);
      expect(find.text('Aucun serveur compatible disponible.'), findsOneWidget);

      // Automatic serves every WireGuard location.
      await tester.runAsync(
        () => controller.selectProtocolPreference(ProtocolPreference.automatic),
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        MaterialApp(
          theme: FuzeVpnTheme.light(),
          locale: const Locale('fr'),
          localizationsDelegates: AppLocalizationDelegates.all,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: LocationRow(
              location: _frankfurt02,
              controller: controller,
              onSelected: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(row(_frankfurt02.id).onTap, isNotNull);
      expect(find.text('Aucun serveur compatible disponible.'), findsNothing);
    });

    testWidgets('no option can be chosen while a connection starts', (
      tester,
    ) async {
      final h = await _signedInHarness();
      addTearDown(h.close);
      final release = Completer<void>();
      h.tunnel.hooks['connectWireGuard'] = () => release.future;
      await _showProtocolOptions(tester, h.controller);
      expect(_protocolTile(tester, 'openvpn').onSelected, isNotNull);

      final connecting = h.controller.connect();
      await tester.pump();
      expect(h.controller.isConnecting, isTrue);
      for (final value in <String>['automatic', 'wireguard', 'openvpn']) {
        expect(_protocolTile(tester, value).onSelected, isNull, reason: value);
      }
      await tester.tap(_protocolOption('openvpn'), warnIfMissed: false);
      await tester.pump();
      expect(h.controller.protocolPreference, ProtocolPreference.automatic);

      release.complete();
      await connecting;
      await tester.pumpAndSettle();
    });

    testWidgets('the banner and the subtitles name Stealth while the tunnel '
        'goes through it', (tester) async {
      final h = await _signedInHarness();
      addTearDown(h.close);
      h.controller.tunnelState = const VpnRuntimeState(
        phase: VpnRuntimePhase.connected,
        protocol: VpnProtocol.wireGuard,
        transport: VpnTransport.stealth,
      );
      await _showProtocolOptions(tester, h.controller);
      expect(find.text('Protocole · Furtif'), findsNWidgets(2));
      expect(find.text('Furtif'), findsOneWidget);
      // Automatic stays the choice: the tunnel only went through Stealth.
      expect(_protocolTile(tester, 'automatic').selected, isTrue);

      h.controller.tunnelState = const VpnRuntimeState(
        phase: VpnRuntimePhase.connected,
        protocol: VpnProtocol.wireGuard,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await _showProtocolOptions(tester, h.controller);
      expect(find.text('Protocole · WireGuard'), findsNWidgets(2));
      expect(find.text('WireGuard'), findsNWidgets(2));
    });

    testWidgets('an engine too old for the mode offers an app update', (
      tester,
    ) async {
      final h = await tester.runAsync(
        () => _stealthHarness(
          prepare: (api, tunnel) =>
              api.availabilityAnswer = _stealthOffered(minimum: '26.12.0'),
        ),
      );
      addTearDown(() => tester.runAsync(h!.close));
      final controller = h!.controller;
      expect(controller.stealthUpdateRequired, isTrue);
      await _showProtocolOptions(tester, controller);

      expect(_protocolTile(tester, 'stealth').label, 'Furtif indisponible');
      expect(_protocolTile(tester, 'stealth').onSelected, isNull);
      expect(find.byKey(const ValueKey('stealth-update')), findsOneWidget);
      expect(find.text('Mettre à jour'), findsOneWidget);
      expect(find.text('Mise à jour nécessaire pour Furtif'), findsOneWidget);
      expect(find.textContaining('Google Play'), findsNothing);
    });

    testWidgets('the notice of an engine too old offers the update', (
      tester,
    ) async {
      final h = await _signedInHarness();
      addTearDown(h.close);
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      Future<void> show({bool play = false}) async {
        await tester.pumpWidget(
          MaterialApp(
            builder: (_, child) => DeviceProfileScope(
              profile: DeviceProfile(playInstall: play),
              child: child!,
            ),
            theme: FuzeVpnTheme.light(),
            locale: const Locale('fr'),
            localizationsDelegates: AppLocalizationDelegates.all,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: ListenableBuilder(
                listenable: h.controller,
                builder: (context, _) => ConnectionPage(
                  controller: h.controller,
                  onBrowseLocations: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      h.controller.notice = const AppNotice(
        titleKey: 'notice.controller.title',
        messageKey: 'notice.controller.message',
        arguments: <String, Object?>{'code': 'stealth_preference_unavailable'},
      );
      await show();
      expect(
        find.byKey(const ValueKey('connection-error-update-app')),
        findsNothing,
      );

      h.controller.notice = const AppNotice(
        titleKey: 'notice.controller.title',
        messageKey: 'notice.controller.message',
        arguments: <String, Object?>{'code': 'stealth_update_required'},
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await show();
      expect(find.text('Mise à jour nécessaire pour Furtif'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('connection-error-update-app')),
        findsOneWidget,
      );
      expect(find.text('Mettre à jour'), findsOneWidget);
      expect(find.textContaining('Google Play'), findsNothing);
      await show(play: true);
      expect(find.textContaining('Google Play'), findsOneWidget);
      expect(find.text('Mettre à jour'), findsOneWidget);
    });

    Future<void> showConnectionPage(
      WidgetTester tester,
      VpnAppController controller,
    ) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: FuzeVpnTheme.light(),
          locale: const Locale('fr'),
          localizationsDelegates: AppLocalizationDelegates.all,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: ListenableBuilder(
              listenable: controller,
              builder: (context, _) => ConnectionPage(
                controller: controller,
                onBrowseLocations: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    final connectButton = find.widgetWithText(FilledButton, 'Se connecter');

    // A connection asked while Stealth is shown and refused for want of
    // entries, with what the entries request answered.
    Future<_StealthHarness> refusedStealthConnection(
      WidgetTester tester,
      ApiFailure answer,
    ) async {
      final h = await tester.runAsync(
        () => _stealthHarness(preference: 'stealth'),
      );
      addTearDown(() => tester.runAsync(h!.close));
      final controller = h!.controller;
      h.api.entriesAnswers.add(answer);
      expect(
        controller.effectiveProtocolPreference,
        ProtocolPreference.stealth,
      );
      await tester.runAsync(controller.connect);
      expect(h.tunnel.wireGuardConnections, isEmpty);
      expect(h.tunnel.transportConnections, isEmpty);
      await showConnectionPage(tester, controller);
      return h;
    }

    testWidgets('Stealth refused for want of entries while the mode stays '
        'offered: the error, Stealth still shown, the remedy at hand', (
      tester,
    ) async {
      final controller = (await refusedStealthConnection(
        tester,
        const ApiException(statusCode: 500, errorCode: 'server_error'),
      )).controller;
      expect(controller.tunnelState.phase, VpnRuntimePhase.error);
      expect(find.text('Connexion indisponible'), findsOneWidget);
      expect(
        find.text(
          'Le VPN n’est pas connecté : votre trafic n’est pas protégé.',
        ),
        findsOneWidget,
      );
      expect(find.text('Furtif n’est pas prêt'), findsOneWidget);
      expect(
        find.text(
          'Le mode Furtif nécessite un profil WireGuard actif. Réessayez '
          'quand FuzeVPN sera joignable ou choisissez un autre protocole.',
        ),
        findsOneWidget,
      );
      expect(find.text('Protocole · Furtif'), findsWidgets);
      expect(find.text('Protocole · Automatique'), findsNothing);
      // Trying again is the main button; the update is not the remedy.
      final Finder connect = find.widgetWithText(FilledButton, 'Se connecter');
      expect(tester.widget<FilledButton>(connect).onPressed, isNotNull);
      expect(
        find.byKey(const ValueKey('connection-error-update-app')),
        findsNothing,
      );
      // Automatic can be chosen: the direct connection is the user's choice.
      expect(controller.canSelectProtocol, isTrue);
    });

    testWidgets('Stealth unavailable for now shows the error and can be tried '
        'again, without switching to Automatic', (tester) async {
      final h = await refusedStealthConnection(
        tester,
        const ApiException(statusCode: 409, errorCode: 'stealth_unavailable'),
      );
      final controller = h.controller;
      expect(controller.tunnelState.phase, VpnRuntimePhase.error);
      expect(find.text('Connexion indisponible'), findsOneWidget);
      // The title of the notice, no longer the choice itself.
      expect(find.text('Furtif indisponible'), findsOneWidget);
      expect(
        find.text(
          'Le mode Furtif est indisponible pour le moment. Réessayez ou '
          'choisissez un autre protocole.',
        ),
        findsOneWidget,
      );
      expect(find.text('Furtif n’est pas prêt'), findsNothing);
      expect(find.text('Protocole · Automatique'), findsNothing);
      expect(find.text('Protocole · Furtif'), findsWidgets);
      expect(_protocolTile(tester, 'automatic').selected, isFalse);
      expect(_protocolTile(tester, 'automatic').onSelected, isNotNull);
      expect(
        find.byKey(const ValueKey('connection-error-update-app')),
        findsNothing,
      );
      // The notice says to try again: a return to the app changes nothing to
      // it, and the button asks for the entries again.
      await tester.runAsync(() async {
        await controller.onAppResumed();
        await pumpEventQueue();
      });
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(connectButton).onPressed, isNotNull);
      await tester.ensureVisible(connectButton);
      await tester.runAsync(() async {
        await tester.tap(connectButton);
        await pumpEventQueue();
      });
      expect(h.tunnel.transportConnections, [WireGuardTransport.stealth]);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('Stealth unavailable for now can be chosen again', (
      tester,
    ) async {
      final h = await tester.runAsync(
        () => _stealthHarness(preference: 'stealth'),
      );
      addTearDown(() => tester.runAsync(h!.close));
      h!.api.entriesAnswers.add(
        const ApiException(statusCode: 409, errorCode: 'stealth_unavailable'),
      );
      await tester.runAsync(h.controller.connect);
      await tester.runAsync(
        () =>
            h.controller.selectProtocolPreference(ProtocolPreference.automatic),
      );
      await _showProtocolOptions(tester, h.controller);
      expect(_protocolTile(tester, 'stealth').label, 'Furtif');
      expect(_protocolTile(tester, 'stealth').onSelected, isNotNull);
      // Nothing suggests it meanwhile, nor uses it by itself.
      expect(h.controller.stealthProposable, isFalse);
    });

    test('an offer still being read gives up no running tunnel', () async {
      final h = await _stealthHarness(
        preference: 'stealth',
        prepare: (api, _) => api.availabilityGate = Completer<void>(),
      );
      addTearDown(h.close);
      expect(h.controller.isStealthLocation(_frankfurt), isTrue);
      h.controller.tunnelState = VpnRuntimeState(
        phase: VpnRuntimePhase.connected,
        protocol: VpnProtocol.wireGuard,
        locationId: _frankfurt.id,
      );
      expect(h.controller.isStealthLocation(_frankfurt), isFalse);
      h.api.availabilityGate?.complete();
      await pumpEventQueue();
    });

    // At startup, without anything pressed: the offer or the entries may stay
    // unknown for a whole request, or longer.
    for (final (what, prepare)
        in <(String, void Function(_PreparedApi, _PreparedTunnel))>[
          (
            'entries unavailable for now',
            (api, _) => api.entriesAnswers.add(
              const ApiException(
                statusCode: 409,
                errorCode: 'stealth_unavailable',
              ),
            ),
          ),
          (
            'an offer that could not be read',
            (api, _) => api.availabilityAnswer = const ApiNetworkException(
              stage: 'connect',
            ),
          ),
          (
            'an offer still being read',
            (api, _) => api.availabilityGate = Completer<void>(),
          ),
          (
            'entries kept on the device, the offer still being read',
            (api, tunnel) {
              tunnel.keepEntries('device-current');
              api.availabilityGate = Completer<void>();
            },
          ),
        ]) {
      testWidgets('the Stealth choice can be connected with $what', (
        tester,
      ) async {
        final h = await tester.runAsync(
          () => _preparedHarness(
            preference: ProtocolPreference.stealth,
            profiles: {VpnProtocol.wireGuard},
            prepare: prepare,
          ),
        );
        await tester.runAsync(pumpEventQueue);
        expect(h!.tunnel.starts, isEmpty);
        await showConnectionPage(tester, h.controller);
        expect(find.textContaining('Furtif indisponible'), findsNothing);
        expect(tester.widget<FilledButton>(connectButton).onPressed, isNotNull);
        // Only an answer says which locations have an entry.
        expect(
          h.controller.isStealthLocation(_frankfurt02),
          h.api.availabilityAnswer is ApiFailure ||
              h.api.availabilityGate != null,
        );
        h.api.availabilityGate?.complete();
        await tester.runAsync(pumpEventQueue);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(minutes: 1));
      });
    }

    for (final (what, prepare)
        in <(String, void Function(_StealthApi, _StealthTunnel))>[
          (
            'the service does not offer it',
            (api, _) => api.availabilityAnswer =
                const StealthAvailability.unavailable(),
          ),
          (
            'the API is older than it',
            (api, _) => api.availabilityAnswer = const ApiException(
              statusCode: 404,
              errorCode: 'not_found',
            ),
          ),
          (
            'the account must sign in',
            (api, _) => api.availabilityAnswer = const ApiException(
              statusCode: 409,
              errorCode: 'account_login_required',
            ),
          ),
          (
            'this build has no engine',
            (_, tunnel) => tunnel.engine = StealthEngineStatus.fromWire(
              const <String, Object?>{'available': false},
            ),
          ),
        ]) {
      testWidgets('the Stealth choice cannot be connected when $what', (
        tester,
      ) async {
        final h = await tester.runAsync(
          () => _stealthHarness(preference: 'stealth', prepare: prepare),
        );
        addTearDown(() => tester.runAsync(h!.close));
        await showConnectionPage(tester, h!.controller);
        expect(tester.widget<FilledButton>(connectButton).onPressed, isNull);
        expect(find.textContaining('Furtif indisponible'), findsWidgets);
      });
    }

    for (final textScale in <double>[1, 2]) {
      testWidgets('Arabic, right to left, text x$textScale: the options fit '
          'a narrow screen', (tester) async {
        final h = await tester.runAsync(_stealthHarness);
        addTearDown(() => tester.runAsync(h!.close));
        await _showProtocolOptions(
          tester,
          h!.controller,
          locale: const Locale('ar'),
          textScale: textScale,
          width: 320,
        );
        expect(tester.takeException(), isNull);
        expect(_protocolOptionsShown(tester), <String>[
          'automatic',
          'wireguard',
          'openvpn',
          'amneziawg',
          'stealth',
        ]);
        // The option, and the subtitle of the connection details.
        expect(find.text('تلقائي'), findsNWidgets(2));
        for (final value in _protocolOptionsShown(tester)) {
          final Rect tile = tester.getRect(_protocolOption(value));
          expect(tile.left, greaterThanOrEqualTo(0), reason: value);
          expect(tile.right, lessThanOrEqualTo(320), reason: value);
          // The radio mark leads the row: on the right, before the text.
          final Rect mark = tester.getRect(
            find.descendant(
              of: _protocolOption(value),
              matching: find.byType(Icon),
            ),
          );
          final Rect label = tester.getRect(
            find
                .descendant(
                  of: _protocolOption(value),
                  matching: find.byType(Text),
                )
                .first,
          );
          expect(mark.left, greaterThan(label.right - 1), reason: value);
        }
        // The descriptions wrap rather than overflow.
        final Rect stealth = tester.getRect(
          find.text(
            lookupAppLocalizations(
              const Locale('ar'),
            ).connection_protocolStealthHint,
          ),
        );
        expect(stealth.height, greaterThan(20 * textScale));
      });
    }
  });
}
