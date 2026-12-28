/// SmartDNS (contract v1): streaming on a TV or a console without a VPN. The
/// account authorizes the public IPv4 of its home, the device there uses the
/// service's DNS addresses, and the listed services are reached through the
/// chosen server. Nothing of it touches this device's tunnel.
library;

/// A server that can relay the listed services.
class SmartDnsNode {
  const SmartDnsNode({
    required this.id,
    required this.displayName,
    required this.countryCode,
  });

  factory SmartDnsNode.fromJson(Object? json) {
    if (json is! Map<String, dynamic>) {
      throw const FormatException('invalid_smart_dns');
    }
    final Object? id = json['node_id'];
    final Object? displayName = json['display_name'];
    final Object? countryCode = json['country_code'];
    if (id is! String ||
        !SmartDnsStatus.validNodeId(id) ||
        displayName is! String ||
        countryCode is! String) {
      throw const FormatException('invalid_smart_dns');
    }
    return SmartDnsNode(
      id: id,
      displayName: displayName,
      countryCode: countryCode,
    );
  }

  final String id;
  final String displayName;
  final String countryCode;

  @override
  bool operator ==(Object other) =>
      other is SmartDnsNode &&
      other.id == id &&
      other.displayName == displayName &&
      other.countryCode == countryCode;

  @override
  int get hashCode => Object.hash(id, displayName, countryCode);
}

/// The account's SmartDNS as `GET /v1/me/smartdns` and every change answer
/// it. Only what this app shows is kept.
class SmartDnsStatus {
  SmartDnsStatus({
    required this.available,
    required this.eligible,
    List<String> dnsServers = const <String>[],
    this.ip,
    this.currentIp,
    this.currentIpIsIpv6 = false,
    this.changesLeft = 0,
    this.nextChangeAt,
    this.choice = defaultChoice,
    this.effectiveNode,
    this.fallback = false,
    this.defaultNode,
    List<SmartDnsNode> nodes = const <SmartDnsNode>[],
    List<String> services = const <String>[],
  }) : dnsServers = List<String>.unmodifiable(dnsServers),
       nodes = List<SmartDnsNode>.unmodifiable(nodes),
       services = List<String>.unmodifiable(services);

  factory SmartDnsStatus.fromJson(Map<String, dynamic> json) {
    final Object? available = json['available'];
    final Object? eligible = json['eligible'];
    final Object? dnsServers = json['dns_servers'];
    final Object? ip = json['ip'];
    final Object? currentIp = json['current_ip'];
    final Object? currentIpFamily = json['current_ip_family'];
    final Object? changesLeft = json['changes_left'];
    final Object? nextChangeAt = json['next_change_at'];
    final Object? choice = json['choice'];
    final Object? fallback = json['fallback'];
    final Object? nodes = json['nodes'];
    final Object? services = json['services'];
    if (available is! bool ||
        eligible is! bool ||
        dnsServers is! List ||
        dnsServers.length > 2 ||
        !dnsServers.every(_isIpv4) ||
        (ip != null && !_isIpv4(ip)) ||
        (currentIp != null && !_isIpv4(currentIp)) ||
        !const <Object?>{null, 'ipv4', 'ipv6'}.contains(currentIpFamily) ||
        (currentIp != null) != (currentIpFamily == 'ipv4') ||
        json['current_ip_matches'] is! bool ||
        changesLeft is! int ||
        changesLeft < 0 ||
        (nextChangeAt != null &&
            (nextChangeAt is! String ||
                DateTime.tryParse(nextChangeAt) == null)) ||
        choice is! String ||
        (choice != defaultChoice && !validNodeId(choice)) ||
        fallback is! bool ||
        nodes is! List ||
        services is! List) {
      throw const FormatException('invalid_smart_dns');
    }
    final List<SmartDnsNode> choices = nodes
        .map(SmartDnsNode.fromJson)
        .toList(growable: false);
    if (choices.map((SmartDnsNode node) => node.id).toSet().length !=
        choices.length) {
      throw const FormatException('invalid_smart_dns');
    }
    return SmartDnsStatus(
      available: available,
      eligible: eligible,
      dnsServers: dnsServers.cast<String>(),
      ip: ip as String?,
      currentIp: currentIp as String?,
      currentIpIsIpv6: currentIpFamily == 'ipv6',
      changesLeft: changesLeft,
      nextChangeAt: nextChangeAt == null
          ? null
          : DateTime.parse(nextChangeAt as String),
      choice: choice,
      effectiveNode: _node(json['effective_node']),
      fallback: fallback,
      defaultNode: _node(json['default_node']),
      nodes: choices,
      services: services.map(_serviceName).toList(growable: false),
    );
  }

  /// The choice that follows the server picked by the service.
  static const String defaultChoice = 'default';

  /// A server identifier this app may send back as a choice.
  static bool validNodeId(String value) =>
      value.isNotEmpty && value.length <= 128 && value != defaultChoice;

  /// SmartDNS is on and one of its DNS addresses answers now. The choice can
  /// change while it is false, unless the service turned SmartDNS off.
  final bool available;

  /// The account has an active subscription: without one the authorized
  /// address stays saved but no server serves it.
  final bool eligible;

  /// One or two IPv4 addresses, to set in this order (primary, secondary);
  /// the same for every account. Empty while none is designated.
  final List<String> dnsServers;

  /// The authorized public IPv4 of the home, or null.
  final String? ip;

  /// The public IPv4 the request that read this state came from: the address
  /// an authorization would save. Null when the request left in IPv6
  /// ([currentIpIsIpv6]) or when the service could not establish it.
  final String? currentIp;
  final bool currentIpIsIpv6;

  /// [currentIp] is the authorized address.
  bool get currentIpMatches => currentIp != null && currentIp == ip;

  /// Address changes still allowed in the rolling 24 hours, and when the
  /// next one is once none is left.
  final int changesLeft;
  final DateTime? nextChangeAt;

  /// [defaultChoice] or the identifier of the chosen server.
  final String choice;

  /// The server that serves this account now, or null.
  final SmartDnsNode? effectiveNode;

  /// The chosen server does not serve now: the default one, or none, does.
  final bool fallback;

  /// The server behind [defaultChoice] when it serves now.
  final SmartDnsNode? defaultNode;

  /// The servers that can be chosen now.
  final List<SmartDnsNode> nodes;

  /// The names of the listed services, for information.
  final List<String> services;

  /// This state with what a refused change taught about the account.
  SmartDnsStatus copyWith({
    bool? available,
    bool? eligible,
    int? changesLeft,
    DateTime? nextChangeAt,
  }) => SmartDnsStatus(
    available: available ?? this.available,
    eligible: eligible ?? this.eligible,
    dnsServers: dnsServers,
    ip: ip,
    currentIp: currentIp,
    currentIpIsIpv6: currentIpIsIpv6,
    changesLeft: changesLeft ?? this.changesLeft,
    nextChangeAt: nextChangeAt ?? this.nextChangeAt,
    choice: choice,
    effectiveNode: effectiveNode,
    fallback: fallback,
    defaultNode: defaultNode,
    nodes: nodes,
    services: services,
  );

  static SmartDnsNode? _node(Object? json) =>
      json == null ? null : SmartDnsNode.fromJson(json);

  static String _serviceName(Object? json) {
    final Object? name = json is Map<String, dynamic> ? json['name'] : null;
    if (name is! String) throw const FormatException('invalid_smart_dns');
    return name;
  }

  static final RegExp _ipv4 = RegExp(
    r'^(?:(?:25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])\.){3}'
    r'(?:25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])$',
  );

  static bool _isIpv4(Object? value) =>
      value is String && _ipv4.hasMatch(value);

  @override
  bool operator ==(Object other) =>
      other is SmartDnsStatus &&
      other.available == available &&
      other.eligible == eligible &&
      _same(other.dnsServers, dnsServers) &&
      other.ip == ip &&
      other.currentIp == currentIp &&
      other.currentIpIsIpv6 == currentIpIsIpv6 &&
      other.changesLeft == changesLeft &&
      other.nextChangeAt == nextChangeAt &&
      other.choice == choice &&
      other.effectiveNode == effectiveNode &&
      other.fallback == fallback &&
      other.defaultNode == defaultNode &&
      _same(other.nodes, nodes) &&
      _same(other.services, services);

  @override
  int get hashCode => Object.hash(
    available,
    eligible,
    Object.hashAll(dnsServers),
    ip,
    currentIp,
    currentIpIsIpv6,
    changesLeft,
    nextChangeAt,
    choice,
    effectiveNode,
    fallback,
    defaultNode,
    Object.hashAll(nodes),
    Object.hashAll(services),
  );

  static bool _same(List<Object?> a, List<Object?> b) {
    if (a.length != b.length) return false;
    for (var index = 0; index < a.length; index++) {
      if (a[index] != b[index]) return false;
    }
    return true;
  }
}

/// `GET /v1/me/smartdns`, `PUT` and `DELETE /v1/me/smartdns/ip` and
/// `PUT /v1/me/smartdns/node`, with the session's access token. The service
/// takes the home address from the connection itself, never from a value
/// this app writes, and only in IPv4: these requests leave in IPv4.
abstract interface class SmartDnsApiRepository {
  Future<SmartDnsStatus> smartDns(String token);

  /// Both the source and the address to replace must still match the
  /// displayed state. A null [expectedIp] requires an empty slot. The
  /// server checks both before consuming a change and always derives the
  /// new address from the request itself.
  Future<SmartDnsStatus> authorizeSmartDnsIp(
    String token, {
    required String expectedSourceIp,
    required String? expectedIp,
  });

  /// [node] is [SmartDnsStatus.defaultChoice] or a server identifier.
  Future<SmartDnsStatus> chooseSmartDnsNode({
    required String token,
    required String node,
  });

  /// Withdraws only the address the user confirmed, keeping the server choice.
  Future<SmartDnsStatus> removeSmartDnsIp(
    String token, {
    required String expectedIp,
  });
}
