# FuzeVPN for Android

[Français](README.fr.md)

The FuzeVPN app for Android supports WireGuard, AmneziaWG and OpenVPN tunnels,
seventy languages, Google Play subscriptions and guest access. It runs on
phones, tablets and TVs (Android TV, Google TV, Fire TV) with **Android 8.0
(API 26) or later**. Its package is `com.fuzevpn`.

This repository holds the app's source code and its reviewed native build
inputs. The FuzeVPN backend and VPN infrastructure are separate services and
are not included here.

## Version 1.4.0 (build 80400)

Version 1.4.0 adds **SmartDNS** under Account > Protection. Home devices
that cannot run a VPN (TV, console, router) use the FuzeVPN DNS addresses
once the home network’s address is authorized from the app, on the home
Wi-Fi with the VPN disconnected. On Android TV, the page is driven with the
remote. After a Stealth session, the Quick Settings tile now names Stealth,
the mode its tap starts again.

Under **Connection > Advanced options > Protocol**, the default is
**Automatic**. The app tries direct WireGuard, then AmneziaWG 3.1 where
available, then Stealth. It stops at the first successful connection to
the selected server. On the same network, it skips blocked direct protocols
for up to 24 hours. Changing networks resets the order to WireGuard first.

You can also select **WireGuard**, **AmneziaWG**, **OpenVPN** or **Stealth**.
A manual choice restricts all attempts to that mode. OpenVPN is manual
only. Stealth uses WireGuard and always tries the node’s own entry before
a relay.

As soon as the service is reachable, the app prepares the WireGuard and
AmneziaWG profiles and available Stealth entries. It keeps an encrypted
copy on the device. Both profiles use separate keys and share a single
device slot. If the service is unreachable at startup, a valid saved
session can connect to the prepared server from the account recovery screen.

An AmneziaWG profile is tied to its location. When you choose another
location, the app removes that profile itself and prepares a new one on
arrival: there is nothing to do. Other profiles stay in place.

See the [release notes](docs/RELEASE_NOTES.md) for previous changes and the
[architecture guide](docs/ARCHITECTURE.md#mode-furtif-et-protocole-automatique) for connection
checks and pending tests on live nodes.

## Download

Current version: **1.4.0** (build 80400). Find the signed APKs in the assets on
[GitHub Releases](https://github.com/FuzeVPN/android-app/releases). The
[APK guide](docs/APK.md) explains how to select and verify the right file.

If you installed FuzeVPN from Google Play, keep updating it there. Google Play
and GitHub builds use different signing keys, so one cannot update the other.

## Features

- WireGuard, AmneziaWG and OpenVPN tunnels integrated with Android VPN
  services, with Automatic and Stealth for networks that block VPNs.
- Dedicated VPN disclosure and explicit consent before Android permission,
  with an option to decline. See the [video walkthrough](docs/VPN_DISCLOSURE.md).
- Country/city locations, search, favourites and confirmed location changes.
- Apps outside the VPN (split tunneling): chosen apps use the usual network,
  while FuzeVPN itself always stays in the VPN.
- Ad blocker run by the FuzeVPN servers, switched on in Account > Protection.
- SmartDNS for the home devices that cannot run a VPN (TV, console, router),
  set up in Account > Protection.
- Android TV, Google TV and Fire TV, driven with the remote.
- Seventy languages, light/dark themes and right-to-left layouts.
- Explicit diagnostic consent and encrypted local session/device storage.
- Google Play subscriptions with localized prices and purchase restoration.
- Guest access followed by optional account creation, and Google sign-in.
- A separate sign-in dialog in guest settings: signing into another account
  replaces the session after verification; it does not claim the guest or
  transfer its subscription. Account creation remains a separate action.

Release/profile builds use the production API origin; the API override is
debug-only. See the integration guides before running network-dependent tests.

## Build from source

The reviewed toolchain is Flutter **3.47.8** (Dart **3.13.7**), JDK **17**, Android Platform **36**,
NDK **28.2.13676358** and CMake **3.22.1**. Gradle **9.8.2**, Android Gradle
Plugin **9.3.0** and Kotlin **2.3.20** are pinned by the project.

Install the tools, set `JAVA_HOME` and `ANDROID_HOME`, and create your own
ignored `android/local.properties` with the SDK and Flutter paths.
Then, from the repository root:

```powershell
flutter pub get
python tools/generate_translations.py --check --require-all
flutter analyze --no-pub
flutter test --no-pub
flutter build apk --debug --no-pub --split-per-abi --target-platform android-arm64,android-arm,android-x64 --android-project-arg=fuzevpn.usePatchedWireGuardAar=true
```

Release and profile builds require the approved local WireGuard AAR through
`fuzevpn.usePatchedWireGuardAar=true`. Keep the AAR, static libraries,
source archives, patches and manifests: they are checked build inputs.
Signing credentials are neither included nor required to inspect the sources.

The native input checks establish integrity against reviewed manifests.
They do not, by themselves, establish byte-for-byte APK reproducibility.
The pinned SDKs and Maven/Pub dependencies must be installed separately.

## Documentation

Most detailed guides are maintained in French.

| Guide | Scope |
| --- | --- |
| [APK guide](docs/APK.md) | Which APK for which phone, installation, checks |
| [Release notes](docs/RELEASE_NOTES.md) | Changes by version and validation limits |
| [Latest release SPDX (28/10)](docs/SBOM.release.corrections-20261028.spdx.json) | Dependency resolution and the exact unsigned worktree AAB, produced before native components were listed ([release SBOM guide](docs/SBOM.release.md)) |
| [Development](docs/DEVELOPMENT.md) | Toolchain, build, tests and device qualification |
| [Architecture](docs/ARCHITECTURE.md) | Client behavior, storage, VPN lifecycle and expected API |
| [Native dependencies](docs/NATIVE_DEPENDENCIES.md) | Source revisions, patches, integrity and reconstruction |
| [Source distribution](docs/SOURCE_DISTRIBUTION.md) | Complete source export and binary correspondence limits |
| [Google Play](docs/PLAY_BILLING.md) | Purchases, restoration, ownership and server requirements |
| [Guest accounts](docs/GUEST_ACCOUNTS.md) | Guest sessions, account creation and separate sign-in |
| [Google authentication](docs/GOOGLE_AUTH.md) | Credential Manager and OAuth server contract |
| [Licensing](LICENSING.md) | MPL scope, existing exceptions and trademarks |
| [Third-party notices](THIRD_PARTY_NOTICES.md) | Component licenses and provenance |
| [Historical SPDX inventory (14/10)](docs/SBOM.spdx.json) | Source-level inventory of 14/10 with the former WireGuard engine; current versions in the [release SBOM guide](docs/SBOM.release.md) and [third-party notices](THIRD_PARTY_NOTICES.md) |

## Quality and audits

The [qualification registry](docs/VALIDATION.md) records what was tested, on
which version and environment, and its limits. Evidence keeps its original
version, signer and environment.

- Qualification audit of 14 October 2026: [Q001](docs/VALIDATION.md#q001), [Q002](docs/VALIDATION.md#q002), [Q003](docs/VALIDATION.md#q003), [Q004](docs/VALIDATION.md#q004), [Q006](docs/VALIDATION.md#q006), [Q009](docs/VALIDATION.md#q009), [Q018](docs/VALIDATION.md#q018), [Q019](docs/VALIDATION.md#q019), [Q020](docs/VALIDATION.md#q020), [Q021](docs/VALIDATION.md#q021), [Q023](docs/VALIDATION.md#q023), [Q030](docs/VALIDATION.md#q030), [Q031](docs/VALIDATION.md#q031), [Q032](docs/VALIDATION.md#q032), [Q033](docs/VALIDATION.md#q033).
  It records results by version: 74016 tunnels and recovery on Android 14–17
  VMs, historical 74008/API035 test purchases and RTDN, and documented blocks
  for native Google login, live freetest and native ARM.
- See the [maintained release tools](docs/RELEASE_EVIDENCE.md).

## License and contributions

Original application code is published under **MPL-2.0**, except where an
existing file notice specifies otherwise. Third-party code, fonts, artwork,
SDKs and tools retain their own terms. The Google SDK dependencies mean this
repository does not claim that the complete APK is entirely free software.

FuzeVPN and Google names/logos have separate trademark rules; the software
license does not grant a right to present a fork as an official FuzeVPN app.
See [LICENSE](LICENSE), [LICENSING.md](LICENSING.md),
[CONTRIBUTING.md](CONTRIBUTING.md) and [SECURITY.md](SECURITY.md).
