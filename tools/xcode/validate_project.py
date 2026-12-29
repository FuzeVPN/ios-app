#!/usr/bin/env python3
"""Check the iOS source layout and optionally an unsigned or signed app bundle."""

import argparse
import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import xml.etree.ElementTree as ET

# python3 -I (build-native.sh) leaves the script's directory out of sys.path.
sys.path.insert(0, str(Path(__file__).resolve().parent))
from generate_project import IOS, OUTPUT, ROOT, SOURCE_SUFFIXES, T, build_project, discover  # noqa: E402


APP_ID = "com.fuzevpn.app"
TUNNEL_ID = APP_ID + ".tunnel"
EXTENSION_POINT = "com.apple.networkextension.packet-tunnel"
APP_KEYCHAIN_GROUP = "$(AppIdentifierPrefix)$(FUZE_BUNDLE_ID)"
KEYCHAIN_APIS = ("SecItem", "kSecAttrAccessGroup", "FuzeKeychainAccessGroup")

NON_EXEMPT_ENCRYPTION = "ITSAppUsesNonExemptEncryption"
EXPORT_COMPLIANCE_CODE = "ITSEncryptionExportComplianceCode"


def check(ok, message):
    if not ok:
        raise SystemExit("error: " + message)


def check_flutter_archive(root, environment):
    """Match the paths xcode_backend.dart will use to this native checkout."""
    project = environment.get("FLUTTER_APPLICATION_PATH")
    if project is None:
        # Same default as the backend when Generated.xcconfig omits the setting.
        source = environment.get("SOURCE_ROOT")
        project = str(Path(source).parent) if source else ""
    hint = "regenerate ios/Flutter/Generated.xcconfig from this checkout before archiving"
    check(Path(project).is_absolute() and Path(project).is_dir() and root.samefile(project),
          f"FLUTTER_APPLICATION_PATH differs from the native project, {hint}")
    target = (Path(project) / environment.get("FLUTTER_TARGET", "lib/main.dart")).resolve()
    check(target.is_file() and target.suffix == ".dart" and root.resolve() / "lib" in target.parents,
          f"FLUTTER_TARGET is not a Dart entry point in this project's lib directory, {hint}")


def check_export_compliance(plist, name, require=False):
    """The app declares its non-exempt encryption (OpenSSL, OpenVPN 3, TLS and
    REALITY of the Go engine) and the export compliance code App Store Connect
    assigns once the documentation is approved. Until that code is added, each
    upload waits for the export compliance answers: a warning, or an error
    when require is set. Returns the warning, or None."""
    check(plist.get(NON_EXEMPT_ENCRYPTION) is True,
          f"{name} must declare {NON_EXEMPT_ENCRYPTION} true: the app ships "
          "encryption that iOS does not provide (docs/IOS.md)")
    code = plist.get(EXPORT_COMPLIANCE_CODE)
    # A value, not an empty string or an unresolved build setting.
    if isinstance(code, str) and re.fullmatch(r"[^\s$()]+", code):
        return None
    message = (f"{name} has no valid {EXPORT_COMPLIANCE_CODE}: App Store Connect will "
               "ask the export compliance questions for each build until the code it "
               "assigns is added (docs/IOS.md)")
    check(not require, message)
    print("warning: " + message, file=sys.stderr)
    return message


def read_plist(path):
    with path.open("rb") as stream:
        return plistlib.load(stream)


def check_source(require_export_compliance=False):
    project = build_project()
    check(OUTPUT.is_file() and project.render(T["project"]).encode("utf-8") == OUTPUT.read_bytes(),
          "stale project; run python3 tools/xcode/generate_project.py")
    objects = project.objects
    targets = {objects[r.oid]["name"]: objects[r.oid] for r in objects[T["project"]]["targets"]}
    check(set(targets) == {"Runner", "PacketTunnel"}, "unexpected product targets")
    check(targets["PacketTunnel"]["productType"] == "com.apple.product-type.app-extension",
          "wrong tunnel product type")
    app_phases = [project.comments[r.oid] for r in targets["Runner"]["buildPhases"]]
    check(app_phases.index("Embed Foundation Extensions") < app_phases.index("Thin Binary"),
          "unexpected phase order")
    dependencies = [objects[r.oid]["target"].oid for r in targets["Runner"]["dependencies"]]
    check(len(dependencies) == 1 and objects[dependencies[0]] == targets["PacketTunnel"],
          "Runner must depend on PacketTunnel")
    check(targets["Runner"]["packageProductDependencies"][0].oid == T["spm_product"],
          "Flutter package product missing")
    check("packageProductDependencies" not in targets["PacketTunnel"],
          "unexpected dependency on Flutter in PacketTunnel")
    scheme = ET.parse(IOS / "Runner.xcodeproj/xcshareddata/xcschemes/Runner.xcscheme")
    check({n.get("BlueprintIdentifier") for n in scheme.iter("BuildableReference")} == {T["runner"]},
          "scheme points to an invalid target")
    check(any("xcode_backend.sh" in n.get("scriptText", "") for n in scheme.iter("ActionContent")),
          "Flutter SwiftPM prepare pre-action missing")

    # Reconstruct the path of every file from its group parents. A source
    # discovered under Shared must occur once per target and nowhere else.
    paths = {}

    def walk(oid, base):
        item = objects[oid]
        path = base / item.get("path", "")
        if item["isa"] in ("PBXGroup", "PBXVariantGroup"):
            for ref in item["children"]:
                walk(ref.oid, path)
        elif item.get("sourceTree") == "<group>":
            paths[oid] = path

    walk(T["main_group"], IOS)
    for name, target in targets.items():
        phases = {objects[r.oid]["isa"]: objects[r.oid] for r in target["buildPhases"]}
        compiled = [paths[objects[r.oid]["fileRef"].oid] for r in phases["PBXSourcesBuildPhase"]["files"]]
        expected = {p for folder in (IOS / name, IOS / "Shared")
                    for p in discover(folder) if p.suffix in SOURCE_SUFFIXES}
        if name == "Runner":
            expected.add(IOS / "Runner/GeneratedPluginRegistrant.m")
        check(set(compiled) == expected and len(compiled) == len(expected), f"source mismatch for {name}")
        resources = [paths[objects[r.oid]["fileRef"].oid] for r in phases["PBXResourcesBuildPhase"]["files"]
                     if objects[r.oid]["fileRef"].oid in paths]
        check(IOS / name / "PrivacyInfo.xcprivacy" in resources, f"privacy manifest missing for {name}")
        print(f"{name}: {len(compiled)} compilation units")
        plist = read_plist(IOS / name / "Info.plist")
        read_plist(IOS / name / "PrivacyInfo.xcprivacy")
        entitlements = read_plist(IOS / name / f"{name}.entitlements")
        check_apple_signin(entitlements, name == "Runner")
        check(entitlements["com.apple.developer.networking.networkextension"] == ["packet-tunnel-provider"],
              f"missing packet tunnel entitlement in {name}")
        check(entitlements["com.apple.security.application-groups"] == [plist["FuzeAppGroup"]]
              == ["$(FUZE_APP_GROUP)"], f"invalid app group for {name}")
        if name == "Runner":
            check(entitlements["keychain-access-groups"] == [plist["FuzeKeychainAccessGroup"]]
                  == [APP_KEYCHAIN_GROUP], "invalid Keychain group for Runner")
            check_export_compliance(plist, "ios/Runner/Info.plist", require_export_compliance)
        else:
            # The extension parses untrusted traffic: it never reaches the
            # app's Keychain group, which holds the key of the store.
            check("keychain-access-groups" not in entitlements and "FuzeKeychainAccessGroup" not in plist,
                  f"{name} must not share the app's Keychain group")
            for path in compiled:
                text = path.read_text(encoding="utf-8", errors="replace")
                check(not any(api in text for api in KEYCHAIN_APIS),
                      f"{path.relative_to(IOS)}: {name} has no Keychain access")
        check(plist["CFBundleShortVersionString"] == "$(FLUTTER_BUILD_NAME)" and
              plist["CFBundleVersion"] == "$(FLUTTER_BUILD_NUMBER)", f"invalid version source in {name}")
    locales = {p.stem[4:].replace("_", "-") for p in (ROOT / "lib/l10n").glob("app_*.arb")}
    check(set(read_plist(IOS / "Runner/Info.plist")["CFBundleLocalizations"]) == locales,
          "update CFBundleLocalizations to match lib/l10n")
    for storyboard in ("LaunchScreen", "Main"):
        ET.parse(IOS / f"Runner/Base.lproj/{storyboard}.storyboard")
    for workspace in ("Runner.xcworkspace", "Runner.xcodeproj/project.xcworkspace"):
        ET.parse(IOS / workspace / "contents.xcworkspacedata")
    print("Source project verified")


def check_apple_signin(rights, runner):
    name = "com.apple.developer.applesignin"
    check(rights.get(name) == ["Default"] if runner else name not in rights,
          "Sign in with Apple must be enabled only on Runner")


def check_signed_target(folder, identifier, keychain_group):
    """Read the actual signature. Source entitlements alone do not describe an exported app."""
    subprocess.run(["codesign", "--verify", "--strict", folder], check=True)
    raw = subprocess.check_output(
        ["codesign", "-d", "--entitlements", "-", folder], stderr=subprocess.DEVNULL)
    try:
        signed = plistlib.loads(raw)
    except plistlib.InvalidFileException:
        raise SystemExit(f"error: missing or unreadable signed entitlements for {folder}")
    check(isinstance(signed, dict), f"invalid signed entitlements for {folder}")
    for key, value in (("com.apple.developer.networking.networkextension", "packet-tunnel-provider"),
                       ("com.apple.security.application-groups", "group." + APP_ID)):
        values = signed.get(key)
        check(isinstance(values, list) and value in values, f"{folder} signature lacks {key} {value}")

    check_apple_signin(signed, identifier == APP_ID)
    app_id = signed.get("application-identifier")
    check(isinstance(app_id, str) and re.fullmatch(r"[A-Za-z0-9]+\." + re.escape(identifier), app_id),
          f"wrong signed application-identifier for {folder}")
    groups = signed.get("keychain-access-groups", [])
    check(isinstance(groups, list), f"invalid signed Keychain groups for {folder}")
    if identifier == APP_ID:
        check(keychain_group == app_id and app_id in groups, "Runner signature lacks its Keychain group")
    else:
        # Xcode can add the extension's own implicit group, but never Runner's.
        check(all(group == app_id for group in groups), "unexpected signed extension Keychain group")


def check_bundle(app: Path, require_export_compliance=False, *, require_signed=False,
                 expected_version=None, expected_sdk=None):
    extension = app / "PlugIns/PacketTunnel.appex"
    versions, architectures = set(), set()
    keychain_group = None
    verify_signatures = require_signed
    for folder, identifier in ((app, APP_ID), (extension, TUNNEL_ID)):
        data = read_plist(folder / "Info.plist")
        check(data["CFBundleIdentifier"] == identifier, f"invalid bundle ID for {folder}")
        check(data["FuzeAppGroup"] == "group." + APP_ID, f"invalid App Group in {folder}")
        check(data["FuzeTunnelBundleIdentifier"] == TUNNEL_ID, f"invalid provider ID in {folder}")
        if folder == app:
            keychain_group = data["FuzeKeychainAccessGroup"]
            check_export_compliance(data, f"{folder}/Info.plist", require_export_compliance)
        else:
            check("FuzeKeychainAccessGroup" not in data, "the extension must not name a Keychain group")
        check(data["MinimumOSVersion"] == "16.0", f"unexpected deployment target in {folder}")
        check(data["CFBundleShortVersionString"] and data["CFBundleVersion"], "missing version")
        versions.add((data["CFBundleShortVersionString"], data["CFBundleVersion"]))
        if expected_sdk is not None:
            check(data["DTPlatformName"] == expected_sdk, f"expected {expected_sdk} product for {folder}")
        if require_signed:
            check(data["DTPlatformName"] == "iphoneos", f"expected a device product for {folder}")
        read_plist(folder / "PrivacyInfo.xcprivacy")
        binary = folder / data["CFBundleExecutable"]
        archs = subprocess.check_output(["xcrun", "lipo", "-archs", binary], text=True)
        architectures.add(frozenset(archs.split()))
        if data["DTPlatformName"] == "iphoneos":
            check(archs.strip() == "arm64", f"invalid device architecture in {binary}")
            # A device export can retain its signature without an embedded profile.
            if (folder / "embedded.mobileprovision").is_file() or (folder / "_CodeSignature").is_dir():
                verify_signatures = True
        if folder == extension:
            info = data["NSExtension"]
            check(info["NSExtensionPointIdentifier"] == EXTENSION_POINT, "invalid extension point")
            check(info["NSExtensionPrincipalClass"] == "FuzeTunnel.PacketTunnelProvider", "invalid provider")
    check(len(versions) == 1, "bundle versions differ")
    if expected_version is not None:
        check(versions == {expected_version}, f"expected {expected_version}, found {versions}")
    check(len(architectures) == 1, "app and tunnel slices differ")
    if verify_signatures:
        check_signed_target(extension, TUNNEL_ID, keychain_group)
        check_signed_target(app, APP_ID, keychain_group)
    for name in ("App", "Flutter"):
        check((app / f"Frameworks/{name}.framework/{name}").is_file(), f"missing {name}.framework")
    print(f"Verified {app} including {extension.name}")


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bundle", type=Path)
    parser.add_argument("--flutter-archive", action="store_true",
                        help="check the active Xcode Flutter project and entry point")
    parser.add_argument("--require-signed", action="store_true",
                        help="verify both signatures even when no provisioning profile is embedded")
    parser.add_argument("--export-compliance", action="store_true",
                        help="only check the export compliance keys of ios/Runner/Info.plist")
    parser.add_argument("--require-export-compliance", action="store_true",
                        help="fail instead of warning without ITSEncryptionExportComplianceCode")
    args = parser.parse_args(argv)
    check(not args.require_signed or args.bundle is not None, "--require-signed requires --bundle")
    if args.flutter_archive:
        check(args.bundle is None, "--flutter-archive does not take --bundle")
        check_flutter_archive(ROOT, os.environ)
        if not args.export_compliance:
            return 0
    if args.export_compliance:
        check(args.bundle is None, "--export-compliance does not take --bundle")
        check_export_compliance(read_plist(IOS / "Runner/Info.plist"), "ios/Runner/Info.plist",
                                args.require_export_compliance)
        return 0
    check_source(args.require_export_compliance)
    if args.bundle:
        check_bundle(args.bundle, args.require_export_compliance, require_signed=args.require_signed)
    return 0


if __name__ == "__main__":
    sys.exit(main())
