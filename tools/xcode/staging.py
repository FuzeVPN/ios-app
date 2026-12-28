# SPDX-License-Identifier: MPL-2.0
"""Verify the expected staging API host against the signed Debug product."""

import os
from pathlib import Path
import plistlib
import re


def check_staging_host(host):
    label = r"[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?"
    if (not isinstance(host, str) or host == "api.fuzevpn.com" or len(host) > 253
            or not re.fullmatch(r"(?:" + label + r"\.)+[a-z]{2,63}", host)):
        raise SystemExit("error: FUZE_STAGING_API_HOST must be a non-production, lowercase DNS name")


def check_staging_bundle(bundle, expected_host):
    check_staging_host(expected_host)
    with (Path(bundle) / "Info.plist").open("rb") as stream:
        info = plistlib.load(stream)
    if info.get("FuzeDebugAPIHost") != expected_host:
        raise SystemExit("error: expected staging host does not match Runner's Debug configuration")
    print(f"Verified staging API host https://{expected_host}/ in {bundle}")


if __name__ == "__main__":
    check_staging_host(os.environ.get("FUZE_STAGING_API_HOST", ""))
