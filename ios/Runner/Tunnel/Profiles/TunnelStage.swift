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
}
