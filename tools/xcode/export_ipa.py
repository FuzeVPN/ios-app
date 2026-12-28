#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""Export an App Store IPA locally and verify both signed products before delivery."""

import argparse
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))
sys.path.insert(0, str(ROOT / "tools/xcode"))
import check_source_url  # noqa: E402
from flutter_build import ios_output  # noqa: E402
import validate_project  # noqa: E402
from validate_project import APP_ID, TUNNEL_ID, check  # noqa: E402


def export_options(path):
    if path is None:
        return {"method": "app-store-connect", "destination": "export", "signingStyle": "automatic",
                "manageAppVersionAndBuildNumber": False}
    options = validate_project.read_plist(path)
    check(isinstance(options, dict) and options.get("method") == "app-store-connect"
          and options.get("destination") == "export" and options.get("signingStyle") == "manual"
          and options.get("manageAppVersionAndBuildNumber") is False,
          "use ios/Configs/ExportOptions.plist.example for a local manual App Store export")
    team = options.get("teamID")
    check(isinstance(team, str) and team.strip(), "missing teamID for manual export")
    profiles = options.get("provisioningProfiles")
    for identifier in (APP_ID, TUNNEL_ID):
        check(isinstance(profiles, dict) and isinstance(profiles.get(identifier), str)
              and profiles[identifier].strip(), f"missing export profile for {identifier}")
    check(profiles[APP_ID].strip() != profiles[TUNNEL_ID].strip(), "use distinct export profiles")
    return options


def verified_flutter(checkout):
    # Resolve once so verification and the build use the very same executable.
    flutter = shutil.which("flutter")
    check(flutter, "Flutter unavailable, source .toolchain/env.sh")
    flutter = str(Path(flutter).resolve())
    subprocess.run(["/bin/bash", "-c", 'source "$1" && fuze_verify_flutter "$2"',
                    "verify-flutter", str(checkout / "tools/lib/ios.sh"), flutter],
                   cwd=checkout, check=True)
    return flutter


def prepare_checkout(destination, version):
    # Separate checkout and output for every invocation, even for the same
    # build number. Flutter sometimes exits zero after a failed export.
    if os.environ.get("FUZE_SKIP_SOURCE_URL_CHECK") == "1":
        head = check_source_url.commit_of(
            check_source_url.git(["rev-parse", "--verify", "HEAD^{commit}"], subprocess.run, ROOT),
            "HEAD")
    else:
        head = check_source_url.clean_head(check_source_url.tag_name(*version), subprocess.run, ROOT)
    check_source_url.git(["clone", "--local", "--no-hardlinks", "--no-checkout",
                          str(ROOT), str(destination)], subprocess.run, ROOT)
    check_source_url.git(["checkout", "--detach", head], subprocess.run, destination)
    signing = Path("ios/Configs/Signing.local.xcconfig")
    if (ROOT / signing).is_file():
        shutil.copyfile(ROOT / signing, destination / signing)


def build_ipa(checkout, command):
    env = os.environ.copy()
    toolchain = Path(env.get("FUZE_TOOLCHAIN") or ROOT / ".toolchain").resolve()
    env["FUZE_TOOLCHAIN"] = str(toolchain)
    if (toolchain / "pub-cache").is_dir():
        env.setdefault("PUB_CACHE", str(toolchain / "pub-cache"))
    subprocess.run([command[0], "pub", "get", "--enforce-lockfile"], cwd=checkout, env=env, check=True)
    subprocess.run(["/bin/bash", "tools/build-native.sh", "iphoneos"], cwd=checkout, env=env, check=True)
    subprocess.run(command, cwd=checkout, env=env, check=True)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app-store-id", help="numeric identifier compiled into the update link")
    parser.add_argument("--build-name")
    parser.add_argument("--build-number")
    parser.add_argument("--export-options-plist", type=Path,
                        help="local manual signing options for Runner and PacketTunnel (default automatic)")
    args = parser.parse_args(argv)
    options = export_options(args.export_options_plist)
    strict = os.environ.get("FUZE_REQUIRE_EXPORT_COMPLIANCE") == "1"
    if args.app_store_id is not None:
        check(re.fullmatch(r"[1-9][0-9]*", args.app_store_id), "expected a numeric App Store ID")

    def requested_version(root):
        return check_source_url.build_identity(
            (root / "pubspec.yaml").read_text(encoding="utf-8"), args.build_name, args.build_number,
            allow_override=os.environ.get("FUZE_ALLOW_BUILD_NAME_OVERRIDE") == "1")

    # The public tag check needs an identity before cloning. Internal builds
    # must ignore even uncommitted changes to the version and toolchain pins.
    public = os.environ.get("FUZE_SKIP_SOURCE_URL_CHECK") != "1"
    tagged = requested_version(ROOT) if public else None
    with tempfile.TemporaryDirectory(prefix="fuze-ipa-") as work:
        checkout = Path(work) / "source"
        prepare_checkout(checkout, tagged)
        version = requested_version(checkout)
        check(not public or tagged == version, "version changed between tag check and checkout")
        verify = [sys.executable, "-I", "tools/xcode/validate_project.py"]
        if strict:
            verify.append("--require-export-compliance")
        subprocess.run(verify, cwd=checkout, check=True)
        flutter = verified_flutter(checkout)
        command = [flutter, "build", "ipa", "--no-pub"]
        if args.app_store_id is not None:
            command.append("--dart-define=FUZE_APP_STORE_ID=" + args.app_store_id)
        command.extend(["--build-name=" + version[0], "--build-number=" + version[1]])
        plist = Path(work) / "ExportOptions.plist"
        plist.write_bytes(plistlib.dumps(options))
        products = ios_output(checkout, flutter)
        output = products / "ipa"
        check(not output.exists(), "unexpected IPA directory in clean checkout")
        archive = products / "archive"
        try:
            build_ipa(checkout, command + [f"--export-options-plist={plist}"])
            fresh = [path for path in output.glob("*.ipa") if path.is_file() and not path.is_symlink()]
            check(len(fresh) == 1, f"expected one new or replaced IPA in {output}, found {len(fresh)}")
            ipa = fresh[0]
            # Preserve bundle permissions and symlinks for codesign on macOS.
            unpacked = Path(work) / "unpacked"
            subprocess.run(["/usr/bin/ditto", "-x", "-k", ipa, unpacked], check=True)
            apps = list((unpacked / "Payload").glob("*.app"))
            check(len(apps) == 1, "expected one application in the exported IPA")
            validate_project.check_bundle(apps[0], require_export_compliance=strict,
                                          require_signed=True, expected_version=version)
        except (SystemExit, OSError, subprocess.CalledProcessError):
            # A completed archive and its dSYMs can be recovered in Xcode.
            # Keep them separate from deliveries, never retain a rejected IPA.
            if any(archive.glob("*.xcarchive")):
                failed = ROOT / "build/ios/failed-exports"
                failed.mkdir(parents=True, exist_ok=True)
                recovery = Path(tempfile.mkdtemp(prefix=f"{version[0]}-{version[1]}-", dir=failed))
                shutil.move(str(archive), str(recovery / "archive"))
                print(f"Unverified Xcode archive retained in {recovery / 'archive'}", file=sys.stderr)
            raise
        releases = ROOT / "build/ios/ipa"
        releases.mkdir(parents=True, exist_ok=True)
        delivery = Path(tempfile.mkdtemp(prefix=f"{version[0]}-{version[1]}-", dir=releases))
        if archive.is_dir():
            shutil.move(str(archive), str(delivery / "archive"))
        shutil.move(str(ipa), str(delivery / ipa.name))
        ipa = delivery / ipa.name
    print(f"Verified IPA {ipa} ({version[0]}+{version[1]})")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, plistlib.InvalidFileException, subprocess.CalledProcessError) as error:
        sys.exit(f"error: {error}")
