# FuzeVPN for iOS

[Français](README.fr.md) · [Mac build guide](docs/IOS.md) · [App Store contract](docs/APP_STORE.md)

> **Not released yet.** No iOS version has been published on the App Store.
> The app and its network extension build on CI. Tunnels and purchases still
> have to be tested on a signed device ([checklist](docs/IOS.md#contrôles-de-livraison)).

Flutter client for iPhone and iPad on **iOS 16 or later**, version 1.4.0
(build 80400). Automatic mode tries WireGuard, AmneziaWG 3.1 and Stealth
with Xray on the same node. Each mode and OpenVPN 3 Core can also be
selected manually.

The Android client supplies the 70-language Flutter interface, guest
accounts, prepared profiles, SmartDNS and diagnostics. Android-specific
controls such as the Quick Settings tile and per-app VPN exclusions are
hidden on iOS.

## Unsigned build

Run these commands from the repository root on a Mac with Xcode 26 or
later.

```bash
bash tools/bootstrap-ios.sh
source .toolchain/env.sh
bash tools/build-ios.sh
```

The [iOS guide](docs/IOS.md) covers simulator builds, signing, Google
configuration, automated tests and checks on a physical device. The
[macOS workflow](.github/workflows/ios.yml) builds without signing.

## Documentation

The guides, LICENSING.md and THIRD_PARTY_NOTICES.md are written in French.

| Guide | Contents |
|---|---|
| [iOS guide](docs/IOS.md) | Builds, signing, engines, tests and device checks |
| [App Store contract](docs/APP_STORE.md) | Subscriptions and the server endpoints they need |
| [Account deletion](docs/ACCOUNT_DELETION.md) | Deletion request and local cleanup |
| [Contributing](CONTRIBUTING.md) | Checks to run before a pull request |
| [Security policy](SECURITY.md) | Private vulnerability reports |

This repository starts from the sources of
[FuzeVPN for Android](https://github.com/FuzeVPN/android-app). The other files
in `docs/`, the `patches/` directory and the PowerShell and packaging scripts
in `tools/` come from that client and are kept for reference. They mention an
`android/` directory that is not part of this repository, and some of their
tests need it. The iOS build does not use them.

## Source layout

| Directory | Contents |
|---|---|
| `lib/` | Flutter interface, channel contracts and API client |
| `ios/Runner/` | Swift bridges, sessions, encrypted storage, StoreKit 2 and VPN authorization |
| `ios/PacketTunnel/` | Network extension, routing and OpenVPN adapter |
| `ios/Shared/` | App and extension messaging protocol |
| `ios/engine/` | Go engine for WireGuard, AmneziaWG and Stealth |
| `tools/` | Native builds, Xcode project generation and validation |

The API and VPN infrastructure are external services. Purchases require
the [App Store provider endpoints](docs/APP_STORE.md). Before distribution
with Google sign-in, plan for Sign in with Apple or another equivalent
option meeting [guideline 4.8](https://developer.apple.com/app-store/review/guidelines/#login-services).

## License

Original code is available under [MPL-2.0](LICENSE), subject to any
file-specific terms. Third-party components, fonts, artwork and trademarks
retain their own terms. See [LICENSING.md](LICENSING.md) and
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
