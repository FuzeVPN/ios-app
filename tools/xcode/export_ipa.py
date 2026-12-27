#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""Export an App Store IPA locally and verify both signed products before delivery."""

import argparse
import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))
sys.path.insert(0, str(ROOT / "tools/xcode"))
import check_source_url  # noqa: E402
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


def ipa_files(output):
    # Keep prior deliveries intact. Flutter can return success when only the
    # xcarchive was built and -exportArchive failed.
    files = {}
    for path in output.glob("*.ipa"):
        if path.is_file() and not path.is_symlink():
            stat = path.stat()
            files[path] = (stat.st_ino, stat.st_mtime_ns, stat.st_size)
    return files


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
    validate_project.check_source(strict)
    version = check_source_url.build_identity(
        (ROOT / "pubspec.yaml").read_text(encoding="utf-8"), args.build_name, args.build_number,
        allow_override=os.environ.get("FUZE_ALLOW_BUILD_NAME_OVERRIDE") == "1")
    command = ["flutter", "build", "ipa"]
    if args.app_store_id is not None:
        check(re.fullmatch(r"[1-9][0-9]*", args.app_store_id), "expected a numeric App Store ID")
        command.append("--dart-define=FUZE_APP_STORE_ID=" + args.app_store_id)
    command.extend(["--build-name=" + version[0], "--build-number=" + version[1]])
    output = ROOT / "build/ios/ipa"
    with tempfile.TemporaryDirectory() as work:
        plist = Path(work) / "ExportOptions.plist"
        plist.write_bytes(plistlib.dumps(options))
        before = ipa_files(output)
        subprocess.run(command + [f"--export-options-plist={plist}"], cwd=ROOT, check=True)
        fresh = [path for path, state in ipa_files(output).items() if state != before.get(path)]
        check(len(fresh) == 1, f"expected one new or replaced IPA in {output}, found {len(fresh)}")
        ipa = fresh[0]
        # Preserve bundle permissions and symlinks for codesign on macOS.
        unpacked = Path(work) / "unpacked"
        subprocess.run(["/usr/bin/ditto", "-x", "-k", ipa, unpacked], check=True)
        apps = list((unpacked / "Payload").glob("*.app"))
        check(len(apps) == 1, "expected one application in the exported IPA")
        validate_project.check_bundle(apps[0], require_export_compliance=strict,
                                      require_signed=True, expected_version=version)
    print(f"Verified IPA {ipa} ({version[0]}+{version[1]})")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, plistlib.InvalidFileException, subprocess.CalledProcessError) as error:
        sys.exit(f"error: {error}")
