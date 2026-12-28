#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""Resolve the Flutter output directory and verify this invocation's iOS app."""

import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))
sys.path.insert(0, str(ROOT / "tools/xcode"))
from check_source_url import build_identity  # noqa: E402
from validate_project import check, check_bundle, check_source  # noqa: E402


def ios_output(root, flutter):
    """Flutter stores build-dir in the user's configuration, outside the project."""
    data = subprocess.run([flutter, "config", "--machine"], cwd=root, check=True,
                          stdout=subprocess.PIPE, text=True).stdout
    try:
        settings = json.loads(data)
    except ValueError:
        raise SystemExit("error: could not read Flutter config --machine")
    check(isinstance(settings, dict), "expected Flutter settings")
    folder = settings.get("build-dir", "build")
    check(isinstance(folder, str) and Path(folder).parts and not Path(folder).is_absolute()
          and ".." not in Path(folder).parts, "use a relative Flutter build-dir inside the project")
    output = root.resolve() / folder / "ios"
    check(output.resolve() == output, "Flutter build-dir cannot use a symlink")
    return output


def build_app(root, sdk, flutter, args):
    import fcntl  # The development build runs on macOS.

    check(sdk in ("iphoneos", "iphonesimulator"), "unknown iOS SDK")
    version = build_identity((root / "pubspec.yaml").read_text(encoding="utf-8"))
    output = ios_output(root, flutter) / sdk
    check(not output.is_symlink(), "invalid iOS output directory")
    output.mkdir(parents=True, exist_ok=True)
    bundle = output / "Runner.app"
    # Flutter can exit successfully without copying a new bundle. Set the
    # previous app aside, even for an incremental build of the same version.
    # Device and simulator commands rewrite the same Generated.xcconfig.
    with (output.parent / ".fuze-build.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        with tempfile.TemporaryDirectory(dir=output, prefix=".fuze-build-") as work:
            previous = Path(work) / "previous.app"
            check(not bundle.is_symlink(), "invalid Runner.app symlink")
            if bundle.exists():
                check(bundle.is_dir(), "expected an app bundle at " + str(bundle))
                bundle.rename(previous)
            try:
                subprocess.run([flutter, *args, "--build-name=" + version[0],
                                "--build-number=" + version[1]], cwd=root, check=True)
                check(bundle.is_dir() and not bundle.is_symlink(), "Flutter did not produce " + str(bundle))
                check_source()
                check_bundle(bundle, require_signed="--codesign" in args, expected_version=version,
                             expected_sdk=sdk)
                if "--debug" in args and "--codesign" in args:
                    from staging import check_staging_bundle
                    check_staging_bundle(bundle, os.environ.get("FUZE_STAGING_API_HOST", ""))
            except BaseException:
                if bundle.exists() or bundle.is_symlink():
                    bundle.rename(Path(work) / "failed.app")
                if previous.exists():
                    previous.rename(bundle)
                raise


if __name__ == "__main__":
    try:
        build_app(ROOT, sys.argv[1], sys.argv[2], sys.argv[3:])
    except (OSError, subprocess.CalledProcessError) as error:
        sys.exit(f"error: {error}")
