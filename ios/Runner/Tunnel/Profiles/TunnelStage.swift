// SPDX-License-Identifier: MPL-2.0

/// A connect request and its non-secret session preparation. The connect
/// message is never passed in start options or in the saved VPN preferences.
struct TunnelStage {
    let accountId: String
    let deviceId: String
    let locationId: String
    let locationName: String
    let ipFamilies: [String]
    let owner: TunnelOwner
    let prepare: TunnelRequest
    let connect: TunnelRequest

    /// The filtered queue covers this network only. WireProfiles has already
    /// validated the direct pair against the same device, location and node.
    func request(automatic: Bool, pending: [TunnelStage], plan: [TunnelStage]) -> TunnelRequest {
        guard automatic, owner.isWireGuardFamily,
              let endpoint = connect.args?["endpoint"]?.stringValue else { return connect }
        let alternate: TunnelOwner = owner == .amneziawg ? .wireguard : .amneziawg
        let other = plan.first { stage in
            stage.owner == alternate &&
                stage.accountId == accountId && stage.deviceId == deviceId && stage.locationId == locationId &&
                stage.connect.args?["endpoint"]?.stringValue?.dropLast(6) == endpoint.dropLast(6) &&
                !pending.contains(where: { $0.owner == stage.owner })
        }
        if owner == .stealth { return connect.reservingAmnezia(other?.connect) }
        return connect.handingOver(pending.map { $0.connect }, onRoaming: other?.connect)
    }
}
