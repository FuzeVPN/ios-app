# FuzeVPN for iOS

[Français](README.fr.md) · [Documentation](docs/README.md) · [Build on macOS](docs/IOS.md#première-compilation-sur-mac) · [Contributing](CONTRIBUTING.md)

A Flutter VPN client for **iPhone and iPad running iOS 16 or later**.
Automatic mode tries WireGuard, AmneziaWG 3.1 and Stealth with Xray on the
same server. You can also choose any of these modes or OpenVPN 3 Core manually.

> **Pre-release.** The app is not available on the App Store. This repository
> contains the client and its packet tunnel extension. The API and VPN servers
> run separately. See the [service contracts and device checks](docs/README.md#services-et-appareil).

The app supports 70 interface languages, guest accounts, saved VPN profiles,
SmartDNS and local diagnostics. Registered users can also
[opt in to sharing diagnostics](docs/IOS.md#envoi-des-diagnostics).
The [package manifest](pubspec.yaml) records
the version and build number.

## Build without signing

Start in the repository root on a Mac with Xcode 26 or later. The first run
downloads the pinned toolchains and dependencies.

```bash
bash tools/bootstrap-ios.sh
source .toolchain/env.sh
bash tools/build-ios.sh
```

Use `bash tools/build-ios.sh --simulator` for a simulator build. In a new
terminal, reload `source .toolchain/env.sh`. See the [build guide](docs/IOS.md)
for signing and local configuration. Before distributing a build with
Google sign-in, review the [login options for iOS](docs/IOS.md#google-et-turnstile).

## Where to start

| Task | Reference |
|---|---|
| Run Flutter, Swift and Go checks | [Test instructions](CONTRIBUTING.md#run-the-checks) and [GitHub Actions](.github/workflows/ios.yml) |
| Trace a connection from Flutter to the extension | [Source layout](#source-layout) and [iOS engines](docs/IOS.md#moteurs-et-stockage) |
| Integrate purchases or restore a guest subscription | [App Store contract](docs/APP_STORE.md) |
| Understand account deletion and local cleanup | [Account deletion](docs/ACCOUNT_DELETION.md) |
| Report a security issue privately | [Security policy](SECURITY.md) |

Most technical guides are in French. The [documentation index](docs/README.md)
separates iOS instructions from the material retained from the
[Android project](https://github.com/FuzeVPN/android-app).

## Source layout

| Directory | Contents |
|---|---|
| `lib/` | Flutter interface, channel contracts and API client |
| `ios/Runner/` | Swift bridges, sessions, encrypted storage, StoreKit 2 and VPN authorization |
| `ios/PacketTunnel/` | Network extension, routing and OpenVPN adapter |
| `ios/Shared/` | App and extension messaging protocol |
| `ios/engine/` | Go engine for WireGuard, AmneziaWG and Stealth |
| `tools/` | Native builds, Xcode project generation and validation |

## License

Original code is available under [MPL-2.0](LICENSE), subject to any
file-specific terms. Third-party components, fonts, artwork and trademarks
retain their own terms. See [LICENSING.md](LICENSING.md) and
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
