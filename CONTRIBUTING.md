# Contributing

Start with [README.md](README.md) and the [iOS guide](docs/IOS.md) (in French).
Use issues for reproducible bugs and scoped feature proposals. Report security
issues privately as described in [SECURITY.md](SECURITY.md).

Before opening a pull request:

1. Describe the observable problem, the resulting behavior and the iOS version
   and device or simulator concerned.
2. Keep changes focused. Do not include caches, build outputs, credentials,
   signing certificates, provisioning profiles, `Signing.local.xcconfig`, live
   VPN profiles or user diagnostics.
3. Run the checks listed in the
   [iOS guide](docs/IOS.md#contrôles-de-livraison). State exactly what ran and
   what still needs a signed device or a test account.
4. After adding, moving or deleting a native source file, run
   `python3 tools/xcode/generate_project.py`, then
   `python3 tools/xcode/validate_project.py`.
5. For translated text, edit the seventy packs in `lib/l10n/translations/` and
   run `python3 tools/generate_translations.py`. The script also writes Android
   resources in an `android/` directory: do not commit it here. Inspect
   intentional golden-image changes before accepting them.
6. Preserve upstream licenses and file notices. Explain and test any change to
   the pinned dependencies (`tools/*-pins.json`, `ios/engine/go.mod`,
   `pubspec.lock`, workflow action SHAs).

The Dart code comes from the
[Android client](https://github.com/FuzeVPN/android-app): keep its behavior
unchanged unless the change is specific to iOS.

New original source files are under MPL-2.0 unless a different scope is agreed
and documented. Contributions to an already licensed file use that file's
license. Submit only material you have the right to contribute, and identify
copied third-party material and its origin.

Do not call production APIs or make paid purchases as part of an ordinary local
test. Passing local tests does not show that real purchases, Google sign-in or
VPN connections work. No response-time guarantee is made.
