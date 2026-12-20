#!/usr/bin/env python3
"""Check the iOS source layout and optionally an unsigned or signed app bundle."""

import argparse
from pathlib import Path
import plistlib
import subprocess
import xml.etree.ElementTree as ET

from generate_project import IOS, OUTPUT, ROOT, SOURCE_SUFFIXES, T, build_project


APP_ID = "com.fuzevpn.ios"
TUNNEL_ID = APP_ID + ".tunnel"
EXTENSION_POINT = "com.apple.networkextension.packet-tunnel"


def check(ok, message):
    if not ok:
        raise SystemExit("error: " + message)


def read_plist(path):
    with path.open("rb") as stream:
        return plistlib.load(stream)


def check_source():
    project = build_project()
    check(project.render(T["project"]).encode("utf-8") == OUTPUT.read_bytes(),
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
                    for p in folder.rglob("*") if p.is_file() and p.suffix in SOURCE_SUFFIXES}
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
        check(entitlements["com.apple.developer.networking.networkextension"] == ["packet-tunnel-provider"],
              f"missing packet tunnel entitlement in {name}")
        check(entitlements["com.apple.security.application-groups"] == [plist["FuzeAppGroup"]]
              == ["$(FUZE_APP_GROUP)"], f"invalid app group for {name}")
        check(entitlements["keychain-access-groups"] == [plist["FuzeKeychainAccessGroup"]]
              == ["$(AppIdentifierPrefix)$(FUZE_BUNDLE_ID)"], f"invalid Keychain group for {name}")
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


def check_bundle(app: Path):
    extension = app / "PlugIns/PacketTunnel.appex"
    versions, architectures, keychain_groups = set(), set(), set()
    for folder, identifier in ((app, APP_ID), (extension, TUNNEL_ID)):
        data = read_plist(folder / "Info.plist")
        check(data["CFBundleIdentifier"] == identifier, f"invalid bundle ID for {folder}")
        check(data["FuzeAppGroup"] == "group." + APP_ID, f"invalid App Group in {folder}")
        check(data["FuzeTunnelBundleIdentifier"] == TUNNEL_ID, f"invalid provider ID in {folder}")
        keychain_groups.add(data["FuzeKeychainAccessGroup"])
        check(data["MinimumOSVersion"] == "16.0", f"unexpected deployment target in {folder}")
        check(data["CFBundleShortVersionString"] and data["CFBundleVersion"], "missing version")
        versions.add((data["CFBundleShortVersionString"], data["CFBundleVersion"]))
        read_plist(folder / "PrivacyInfo.xcprivacy")
        binary = folder / data["CFBundleExecutable"]
        archs = subprocess.check_output(["xcrun", "lipo", "-archs", binary], text=True)
        architectures.add(frozenset(archs.split()))
        if data["DTPlatformName"] == "iphoneos":
            check(archs.strip() == "arm64", f"invalid device architecture in {binary}")
        if folder == extension:
            info = data["NSExtension"]
            check(info["NSExtensionPointIdentifier"] == EXTENSION_POINT, "invalid extension point")
            check(info["NSExtensionPrincipalClass"] == "FuzeTunnel.PacketTunnelProvider", "invalid provider")
    check(len(versions) == 1, "bundle versions differ")
    check(len(architectures) == 1, "app and tunnel slices differ")
    check(len(keychain_groups) == 1, "app and extension Keychain groups differ")
    if (app / "embedded.mobileprovision").is_file():
        group = keychain_groups.pop()
        check(group.endswith("." + APP_ID) and "$(" not in group,
              "signed build has no Keychain application identifier prefix")
        for folder in (extension, app):
            subprocess.run(["codesign", "--verify", "--strict", folder], check=True)
    for name in ("App", "Flutter"):
        check((app / f"Frameworks/{name}.framework/{name}").is_file(), f"missing {name}.framework")
    print(f"Verified {app} including {extension.name}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bundle", type=Path)
    args = parser.parse_args()
    check_source()
    if args.bundle:
        check_bundle(args.bundle)
