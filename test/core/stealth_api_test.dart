import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/core/api_client.dart';
import 'package:fuzevpn_ios/core/connection_timing.dart';

class _Transport extends ApiHttpTransport {
  int statusCode = 200;
  String body = '';
  Map<String, String> headers = const <String, String>{
    'cache-control': 'no-store',
  };
  final List<ApiHttpRequest> requests = <ApiHttpRequest>[];

  void answer(
    int status,
    Object? json, {
    Map<String, String> headers = const <String, String>{
      'cache-control': 'no-store',
    },
  }) {
    statusCode = status;
    body = json == null ? '' : jsonEncode(json);
    this.headers = headers;
  }

  @override
  Future<ApiHttpResponse> send(ApiHttpRequest value) async {
    requests.add(value);
    return ApiHttpResponse(
      statusCode: statusCode,
      headers: headers,
      body: body,
    );
  }
}

const String _uuid = '3f9a0c4e-5b1d-4e2a-9c7b-0d1e2f3a4b5c';
const String _publicKey = 'Q2hhbmdlTWVDaGFuZ2VNZUNoYW5nZU1lQ2hhbmdlTWU';
const String _shortId = '0a1b2c3d';
const String _path = '/fz-entry';

Map<String, Object?> _raw({Map<String, Object?> extra = const {}}) =>
    <String, Object?>{
      'type': 'vless-reality-raw',
      'uuid': _uuid,
      'server_name': 'www.exemple-voisin.test',
      'public_key': _publicKey,
      'short_id': _shortId,
      'fingerprint': 'chrome',
      ...extra,
    };

Map<String, Object?> _xhttp({Map<String, Object?> extra = const {}}) =>
    <String, Object?>{
      ..._raw(),
      'type': 'vless-reality-xhttp',
      'path': _path,
      'mode': 'auto',
      ...extra,
    };

Map<String, Object?> _entry({
  String id = 'ent_3f9a0c4e5b1d4e2a9c7b0d1e',
  Map<String, Object?> extra = const {},
  List<Object?>? transports,
}) => <String, Object?>{
  'entry_id': id,
  'address': '203.0.113.24',
  'address_ipv6': '2001:db8::24',
  'port': 443,
  'transports': transports ?? <Object?>[_raw(), _xhttp()],
  ...extra,
};

Map<String, Object?> _entries({
  String deviceId = 'dev_0123456789',
  List<Object?>? entries,
  Map<String, Object?> extra = const {},
}) => <String, Object?>{
  'device_id': deviceId,
  'wireguard': <String, Object?>{'persistent_keepalive': 25},
  'entries': entries ?? <Object?>[_entry()],
  'policy': <String, Object?>{
    'max_parallel_connections': 3,
    'order': 'as_listed',
  },
  'refresh_after': '2026-12-05T10:00:00Z',
  'valid_until': '2026-12-16T10:00:00Z',
  ...extra,
};

const Map<String, Object?> _offered = <String, Object?>{
  'available': true,
  'location_ids': <String>['frankfurt-01', 'warsaw-01'],
  'transports': <String>['vless-reality-raw', 'vless-reality-xhttp'],
  'engine': <String, Object?>{'name': 'xray-core', 'min_version': '26.11.9'},
};

void main() {
  late _Transport transport;
  late ApiClient client;
  final StealthEngineVersion engine = StealthEngineVersion.tryParse('26.11.9')!;

  setUp(() {
    transport = _Transport();
    client = ApiClient(transport: transport);
  });

  tearDown(() => client.close());

  Future<StealthEntries> entries({String deviceId = 'dev_0123456789'}) =>
      client.stealthEntries(
        token: 'session-token',
        deviceId: deviceId,
        transports: stealthKnownTransports,
        engineVersion: engine,
      );

  Matcher apiFailure(int status, String code, {int? retryAfter}) =>
      isA<ApiException>()
          .having((ApiException e) => e.statusCode, 'statusCode', status)
          .having((ApiException e) => e.errorCode, 'errorCode', code)
          .having(
            (ApiException e) => e.retryAfterSeconds,
            'retryAfterSeconds',
            retryAfter,
          );

  group('GET /v1/me/stealth', () {
    test('lit le mode proposé avec le jeton de session', () async {
      transport.answer(200, _offered);

      final StealthAvailability availability = await client.stealthAvailability(
        'session-token',
      );

      expect(availability.available, isTrue);
      expect(availability.locationIds, <String>['frankfurt-01', 'warsaw-01']);
      expect(availability.transports, stealthKnownTransports);
      expect(availability.engineMinVersion.toString(), '26.11.9');
      expect(availability.acceptsEngine(engine), isTrue);
      expect(
        availability.acceptsEngine(StealthEngineVersion.tryParse('26.11.8')!),
        isFalse,
      );
      final ApiHttpRequest request = transport.requests.single;
      expect(request.method, 'GET');
      expect(request.uri.path, '/v1/me/stealth');
      expect(request.uri.query, isEmpty);
      expect(request.headers['authorization'], 'Bearer session-token');
      expect(request.body, isNull);
    });

    test(
      '{"available":false} exactement : le mode n est pas proposé',
      () async {
        transport.answer(200, <String, Object?>{'available': false});

        final StealthAvailability availability = await client
            .stealthAvailability('session-token');

        expect(availability.available, isFalse);
        expect(availability.locationIds, isEmpty);
        expect(availability.engineMinVersion, isNull);
        expect(availability.acceptsEngine(engine), isFalse);
      },
    );

    test('refuse une réponse hors du contrat', () async {
      Map<String, Object?> offered(String key, Object? value) =>
          <String, Object?>{..._offered, key: value};
      for (final Object response in <Object>[
        // available:false porte exactement un champ.
        <String, Object?>{'available': false, 'location_ids': <String>[]},
        <String, Object?>{'available': false, 'engine': null},
        <String, Object?>{'available': 'false'},
        <String, Object?>{'available': null},
        const <String, Object?>{},
        <String, Object?>{'available': true},
        offered('location_ids', null),
        offered('location_ids', 'frankfurt-01'),
        offered('location_ids', <Object?>['frankfurt-01', 7]),
        offered('location_ids', <String>['frankfurt-01', 'frankfurt-01']),
        offered('location_ids', <String>['../x']),
        offered('transports', null),
        offered('transports', <String>['VLESS']),
        offered('transports', <String>[
          'vless-reality-raw',
          'vless-reality-raw',
        ]),
        offered('engine', null),
        offered('engine', <String, Object?>{
          'name': 'sing-box',
          'min_version': '26.11.9',
        }),
        offered('engine', <String, Object?>{'name': 'xray-core'}),
        offered('engine', <String, Object?>{
          'name': 'xray-core',
          'min_version': '26.11',
        }),
        offered('engine', <String, Object?>{
          'name': 'xray-core',
          'min_version': 'v26.11.9',
        }),
        offered('engine', <String, Object?>{
          'name': 'xray-core',
          'min_version': '2026.11.9',
        }),
        const <Object?>[false],
      ]) {
        transport.answer(200, response);
        await expectLater(
          client.stealthAvailability('session-token'),
          throwsA(isA<ApiProtocolException>()),
          reason: '$response',
        );
      }
    });

    test('accepte des transports inconnus bien formés et une liste vide '
        'd emplacements', () async {
      transport.answer(200, <String, Object?>{
        ..._offered,
        'location_ids': <String>[],
        'transports': <String>['vless-reality-raw', 'hysteria2'],
      });

      final StealthAvailability availability = await client.stealthAvailability(
        'session-token',
      );

      expect(availability.available, isTrue);
      expect(availability.locationIds, isEmpty);
      expect(availability.transports, <String>[
        'vless-reality-raw',
        'hysteria2',
      ]);
    });

    test('refuse une réponse qu un cache peut garder', () async {
      transport.answer(200, _offered, headers: const <String, String>{});

      await expectLater(
        client.stealthAvailability('session-token'),
        throwsA(isA<ApiProtocolException>()),
      );
    });

    test('404 sans JSON garde son statut : API antérieure au mode', () async {
      transport
        ..statusCode = 404
        ..body = '<html><body>Not Found</body></html>'
        ..headers = const <String, String>{'content-type': 'text/html'};

      await expectLater(
        client.stealthAvailability('session-token'),
        throwsA(apiFailure(404, 'api_error')),
      );

      transport.answer(404, <String, Object?>{'error': 'not_found'});
      await expectLater(
        client.stealthAvailability('session-token'),
        throwsA(apiFailure(404, 'not_found')),
      );
    });

    test('409, 429 sans Retry-After et 500 restent des ApiException', () async {
      for (final (int status, String code) in <(int, String)>[
        (409, 'account_login_required'),
        (409, 'account_changed_concurrently'),
        (429, 'rate_limited'),
        (500, 'server_error'),
      ]) {
        transport.answer(status, <String, Object?>{'error': code});
        await expectLater(
          client.stealthAvailability('session-token'),
          throwsA(apiFailure(status, code)),
          reason: code,
        );
      }
    });
  });

  group('POST /v1/devices/{id}/stealth', () {
    test('envoie le corps exact du contrat et garde le corps brut', () async {
      transport.answer(200, _entries());

      final StealthEntries result = await entries();

      final ApiHttpRequest request = transport.requests.single;
      expect(request.method, 'POST');
      expect(request.uri.path, '/v1/devices/dev_0123456789/stealth');
      expect(request.headers['authorization'], 'Bearer session-token');
      expect(jsonDecode(request.body!), <String, Object?>{
        'transports': <String>['vless-reality-raw', 'vless-reality-xhttp'],
        'engine_version': '26.11.9',
      });
      expect(result.deviceId, 'dev_0123456789');
      expect(result.payload, transport.body);
      expect(result.entryCount, 1);
      expect(result.transports, stealthKnownTransports);
      expect(result.refreshAfter, DateTime.utc(2026, 12, 5, 10));
      expect(result.validUntil, DateTime.utc(2026, 12, 16, 10));
      for (final String secret in <String>[
        _uuid,
        _publicKey,
        _shortId,
        _path,
      ]) {
        expect(result.toString(), isNot(contains(secret)));
      }
    });

    test('accepte les variantes permises par le contrat', () async {
      for (final Map<String, Object?> body in <Map<String, Object?>>[
        // refresh_after peut égaler valid_until.
        _entries(
          extra: <String, Object?>{'refresh_after': '2026-12-16T10:00:00Z'},
        ),
        // Sans IPv6, sans XHTTP, short_id vide, trois entrées.
        _entries(
          entries: <Object?>[
            <String, Object?>{
              ..._entry(
                transports: <Object?>[
                  _raw(extra: <String, Object?>{'short_id': ''}),
                ],
              ),
            }..remove('address_ipv6'),
            _entry(id: 'ent_b'),
            _entry(id: 'ent_c'),
          ],
        ),
        // Un transport inconnu bien formé est ignoré.
        _entries(
          entries: <Object?>[
            _entry(
              transports: <Object?>[
                _raw(),
                <String, Object?>{'type': 'hysteria2', 'password': 'x'},
              ],
            ),
          ],
        ),
      ]) {
        transport.answer(200, body);
        await expectLater(entries(), completes, reason: '$body');
      }
    });

    test('saute une entrée sans transport connu', () async {
      transport.answer(
        200,
        _entries(
          entries: <Object?>[
            _entry(
              id: 'ent_future',
              transports: <Object?>[
                <String, Object?>{'type': 'hysteria2'},
              ],
            ),
            _entry(transports: <Object?>[_raw()]),
          ],
        ),
      );

      final StealthEntries result = await entries();

      expect(result.entryCount, 1);
      expect(result.transports, <String>['vless-reality-raw']);
    });

    test('refuse un device_id qui n est pas celui demandé', () async {
      transport.answer(200, _entries(deviceId: 'dev_other'));

      await expectLater(entries(), throwsA(isA<ApiProtocolException>()));
    });

    test('refuse refresh_after après valid_until', () async {
      transport.answer(
        200,
        _entries(
          extra: <String, Object?>{'refresh_after': '2026-12-16T10:00:01Z'},
        ),
      );

      await expectLater(entries(), throwsA(isA<ApiProtocolException>()));
    });

    test('refuse une réponse hors du contrat', () async {
      Map<String, Object?> withEntry(Map<String, Object?> entry) =>
          _entries(entries: <Object?>[entry]);
      Map<String, Object?> withTransport(Map<String, Object?> transport) =>
          withEntry(_entry(transports: <Object?>[transport]));
      final List<Map<String, Object?>> invalid = <Map<String, Object?>>[
        _entries(entries: <Object?>[]),
        _entries(
          entries: <Object?>[
            _entry(id: 'ent_a'),
            _entry(id: 'ent_b'),
            _entry(id: 'ent_c'),
            _entry(id: 'ent_d'),
          ],
        ),
        _entries(entries: <Object?>[_entry(), _entry()]),
        _entries(
          entries: <Object?>[
            _entry(
              transports: <Object?>[
                <String, Object?>{'type': 'hysteria2'},
              ],
            ),
          ],
        ),
        _entries(extra: <String, Object?>{'device_id': null}),
        _entries(extra: <String, Object?>{'wireguard': null}),
        _entries(
          extra: <String, Object?>{
            'wireguard': <String, Object?>{'persistent_keepalive': 0},
          },
        ),
        _entries(
          extra: <String, Object?>{
            'wireguard': <String, Object?>{'persistent_keepalive': '25'},
          },
        ),
        _entries(
          extra: <String, Object?>{
            'policy': <String, Object?>{
              'max_parallel_connections': 3,
              'order': 'random',
            },
          },
        ),
        _entries(
          extra: <String, Object?>{
            'policy': <String, Object?>{
              'max_parallel_connections': 0,
              'order': 'as_listed',
            },
          },
        ),
        _entries(extra: <String, Object?>{'refresh_after': null}),
        _entries(
          extra: <String, Object?>{'refresh_after': '2026-12-05T10:00:00.5Z'},
        ),
        _entries(
          extra: <String, Object?>{'valid_until': '2026-12-16T11:00:00+01:00'},
        ),
        _entries(extra: <String, Object?>{'valid_until': 1765879200}),
        withEntry(_entry(extra: <String, Object?>{'entry_id': ''})),
        withEntry(_entry(extra: <String, Object?>{'address': '2001:db8::24'})),
        withEntry(_entry(extra: <String, Object?>{'address': 'relay.test'})),
        withEntry(_entry(extra: <String, Object?>{'address': '203.0.113.024'})),
        withEntry(
          _entry(extra: <String, Object?>{'address_ipv6': '203.0.113.24'}),
        ),
        withEntry(_entry(extra: <String, Object?>{'address_ipv6': null})),
        withEntry(_entry(extra: <String, Object?>{'port': 0})),
        withEntry(_entry(extra: <String, Object?>{'port': 65536})),
        withEntry(_entry(extra: <String, Object?>{'port': '443'})),
        withEntry(_entry(transports: <Object?>[])),
        withEntry(_entry(transports: <Object?>[_raw(), _raw()])),
        withEntry(
          _entry(
            transports: <Object?>[
              <String, Object?>{'type': 'Raw'},
            ],
          ),
        ),
        withTransport(_raw(extra: <String, Object?>{'fingerprint': 'firefox'})),
        withTransport(
          _raw(extra: <String, Object?>{'uuid': _uuid.toUpperCase()}),
        ),
        withTransport(
          _raw(
            extra: <String, Object?>{
              'uuid': '00000000-0000-0000-0000-000000000000',
            },
          ),
        ),
        withTransport(
          _raw(extra: <String, Object?>{'public_key': _publicKey.substring(1)}),
        ),
        withTransport(
          _raw(
            extra: <String, Object?>{
              'public_key': '${_publicKey.substring(0, 42)}B',
            },
          ),
        ),
        withTransport(_raw(extra: <String, Object?>{'short_id': 'abc'})),
        withTransport(_raw(extra: <String, Object?>{'short_id': '0A1B'})),
        withTransport(
          _raw(extra: <String, Object?>{'short_id': '0123456789abcdef01'}),
        ),
        withTransport(_raw(extra: <String, Object?>{'server_name': '1.2.3.4'})),
        withTransport(
          _raw(extra: <String, Object?>{'server_name': 'Exemple.test'}),
        ),
        withTransport(_raw(extra: <String, Object?>{'server_name': 'local'})),
        withTransport(_raw(extra: <String, Object?>{'path': _path})),
        withTransport(_raw(extra: <String, Object?>{'mode': 'auto'})),
        withTransport(<String, Object?>{..._xhttp()}..remove('path')),
        withTransport(_xhttp(extra: <String, Object?>{'path': 'fz-entry'})),
        withTransport(_xhttp(extra: <String, Object?>{'mode': 'packet-up'})),
      ];
      for (final Map<String, Object?> body in invalid) {
        transport.answer(200, body);
        await expectLater(
          entries(),
          throwsA(isA<ApiProtocolException>()),
          reason: jsonEncode(body),
        );
      }
    });

    test('refuse une réponse qu un cache peut garder', () async {
      transport.answer(200, _entries(), headers: const <String, String>{});

      await expectLater(entries(), throwsA(isA<ApiProtocolException>()));
    });

    test('404 sans JSON : appareil inconnu ou API antérieure', () async {
      transport
        ..statusCode = 404
        ..body = 'not found'
        ..headers = const <String, String>{};

      await expectLater(entries(), throwsA(apiFailure(404, 'api_error')));
    });

    test('chaque code 409 du contrat reste lisible', () async {
      for (final String code in <String>[
        'stealth_unavailable',
        'stealth_engine_outdated',
        'device_not_wireguard',
        'account_changed_concurrently',
        'account_login_required',
      ]) {
        transport.answer(409, <String, Object?>{'error': code});
        await expectLater(
          entries(),
          throwsA(apiFailure(409, code)),
          reason: code,
        );
      }
    });

    test('les refus 400, 403 et 500 gardent leur code', () async {
      for (final (int status, String code) in <(int, String)>[
        (400, 'invalid_json'),
        (400, 'invalid_stealth_request'),
        (403, 'subscription_required'),
        (500, 'server_error'),
      ]) {
        transport.answer(status, <String, Object?>{'error': code});
        await expectLater(
          entries(),
          throwsA(apiFailure(status, code)),
          reason: code,
        );
      }
    });

    test('429 porte son Retry-After', () async {
      transport.answer(
        429,
        <String, Object?>{'error': 'rate_limited'},
        headers: const <String, String>{
          'cache-control': 'no-store',
          'retry-after': '7',
        },
      );

      await expectLater(
        entries(),
        throwsA(apiFailure(429, 'rate_limited', retryAfter: 7)),
      );
    });

    test('n envoie jamais une demande que l API refuserait', () async {
      for (final List<String> transports in <List<String>>[
        <String>[],
        <String>['vless-reality-raw', 'vless-reality-raw'],
        <String>['VLESS'],
        List<String>.generate(9, (int index) => 'transport-$index'),
      ]) {
        await expectLater(
          client.stealthEntries(
            token: 'session-token',
            deviceId: 'dev_0123456789',
            transports: transports,
            engineVersion: engine,
          ),
          throwsArgumentError,
          reason: '$transports',
        );
      }
      expect(transport.requests, isEmpty);
    });
  });

  test('les étapes de mesure ne nomment ni l appareil ni un secret', () async {
    final List<String> lines = <String>[];
    transport.answer(200, _offered);
    await ConnectionTiming.run(
      'connection',
      () => client.stealthAvailability('session-token'),
      sink: lines.add,
    );
    transport.answer(200, _entries());
    await ConnectionTiming.run('connection', entries, sink: lines.add);

    final List<Object?> stages = lines
        .map(
          (String line) =>
              (jsonDecode(line.substring('FuzeVpnTiming '.length))
                  as Map<String, dynamic>)['stage'],
        )
        .toList();
    expect(stages, contains('api.stealth.read'));
    expect(stages, contains('api.stealth.entries'));
    final String output = lines.join('\n');
    for (final String sensitive in <String>[
      'session-token',
      'dev_0123456789',
      _uuid,
      _publicKey,
      _shortId,
    ]) {
      expect(output, isNot(contains(sensitive)));
    }
  });

  test('les versions du moteur se comparent nombre par nombre', () {
    StealthEngineVersion version(String value) =>
        StealthEngineVersion.tryParse(value)!;
    expect(version('26.11.10').isAtLeast(version('26.11.9')), isTrue);
    expect(version('26.11.9').isAtLeast(version('26.11.10')), isFalse);
    expect(version('26.11.9'), version('026.011.009'));
    expect(version('27.0.0').compareTo(version('26.12.31')), greaterThan(0));
    for (final Object? invalid in <Object?>[
      null,
      26,
      '26.11',
      '26.11.9.1',
      '1000.0.0',
      ' 26.11.9',
      '26.11.9-beta',
    ]) {
      expect(
        StealthEngineVersion.tryParse(invalid),
        isNull,
        reason: '$invalid',
      );
    }
  });
}
