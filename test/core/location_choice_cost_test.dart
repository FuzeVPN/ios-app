import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/core/location_grouping.dart';
import 'package:fuzevpn_ios/core/models.dart';

class _Server extends Location {
  _Server(int number)
    : super(
        id: 'server-$number',
        displayName: 'Server $number',
        city: 'Paris',
        countryCode: 'FR',
        supportedProtocols: const {VpnProtocol.wireGuard},
      );

  int reads = 0;

  @override
  String get displayName {
    reads++;
    return super.displayName;
  }
}

void main() {
  test(
    'choosing a fallback compares at most one label pair per additional server',
    () {
      final servers = List.generate(256, (i) => _Server(256 - i));
      final chosen = chooseLocationServer(
        servers,
        selectedProtocol: VpnProtocol.wireGuard,
      );
      expect(chosen, same(servers.last));
      final reads = servers.fold<int>(
        0,
        (total, server) => total + server.reads,
      );
      expect(reads, lessThanOrEqualTo(2 * (servers.length - 1)));
    },
  );
}
