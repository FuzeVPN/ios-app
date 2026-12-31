# Contributing

Start with [README.md](README.md) and the [iOS guide](docs/IOS.md) (in French).
Use issues for reproducible bugs and scoped feature proposals. Report security
issues privately as described in [SECURITY.md](SECURITY.md).

## Run the checks

Use the Flutter version in [.flutter-version](.flutter-version) and the committed
[lockfile](pubspec.lock). Run commands from the repository root. For a first
macOS build, follow the [Xcode setup](docs/IOS.md#première-compilation-sur-mac).

### Flutter

```bash
flutter pub get --enforce-lockfile
flutter analyze --no-pub lib test
flutter test --no-pub --reporter expanded --exclude-tags golden
```

Run the reference image comparisons on Windows with the same SDK and lockfile.

```powershell
flutter test --no-pub --reporter expanded --tags golden
flutter test --no-pub --dart-define=FUZEVPN_REVIEW_FONTS=true --name 'APP10 recovery controls remain reachable|disconnected status keeps its word' test/widget/app_ui_test.dart
```

To reproduce a failure, run the affected file individually. For example,
`flutter test --no-pub test/app_controller_test.dart` runs the controller tests.
Keep a test for the original failure and a nearby case that must still work.

### Native code and project files

On macOS, after `bash tools/bootstrap-ios.sh`, run the following in Bash.

```bash
source .toolchain/env.sh
python3 tools/xcode/validate_project.py
python3 -B tools/generate_translations.py --check
python3 -B tools/tests/test_generate_translations.py
for script in tools/tests/*.sh; do bash "$script" || exit 1; done
bash tools/build-engine.sh --test-only
```

After adding, moving or deleting a native source, regenerate the project with
`python3 tools/xcode/generate_project.py` before checking it. The
[iOS workflow](.github/workflows/ios.yml) lists the build-script tests,
device build and simulator build. Use the [device checklist](docs/IOS.md#contrôles-de-livraison)
for behavior that requires a signed build.

## Prepare a pull request

- Describe the problem, steps to reproduce, expected result and actual result.
  Include the relevant OS, device or simulator, tests run and any untested paths.
- Keep caches, build outputs, credentials, signing files, local export options,
  live VPN profiles and user diagnostics out of the change.
- For translations, edit the packs in `lib/l10n/translations/` and run
  `python3 tools/generate_translations.py` followed by `flutter gen-l10n`.
  The Python script generates ARB files, country names and the simple key
  mappings in `lib/l10n/app_copy.g.dart`. Keep custom logic in `app_copy.dart`.
  Run `python3 tools/generate_translations.py --check` to verify these outputs.
  Use `--android` only in a checkout that also needs Android XML resources.
  Review changes to generated text and reference images.
- Preserve upstream notices. Explain and test changes to dependency pins,
  lockfiles, engine modules and workflow action revisions.

The Dart code comes from the
[Android client](https://github.com/FuzeVPN/android-app), but the two
repositories have diverged and this one does not build the Android app. A fix
that both apps need must be ported to the other repository by hand.

New original source files are under MPL-2.0 unless a different scope is agreed
and documented. Contributions to an already licensed file use that file's
license. Submit only material you have the right to contribute, and identify
copied third-party material and its origin.

Do not call production APIs or make paid purchases as part of an ordinary local
test. Passing local tests does not show that real purchases, Google sign-in or
VPN connections work. No response-time guarantee is made.
