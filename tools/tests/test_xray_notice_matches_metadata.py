# SPDX-License-Identifier: Apache-2.0
"""REL-2: the Xray-core MPL-2.0 notices name the engine the AAR actually carries.

The licence screen (lib/app.dart, "github.com/xtls/xray-core" entry) and
THIRD_PARTY_NOTICES.md state the Xray-core release, its commit and the files
FuzeVPN modified. Those values are read here from the approved AAR's
metadata and from the reviewed patch manifest it names, never copied into this
test, so rebuilding the AAR with another Xray-core or another patch fails here
until both notices follow it.
"""
import copy
import json
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[2]
WIREGUARD = ROOT / "android/third_party/wireguard-android"
METADATA = WIREGUARD / "dist/tunnel-1.0.20260102-fuzevpn-fgs.metadata.json"
LIBWG_GO = WIREGUARD / "tunnel/tools/libwg-go"
APP = ROOT / "lib/app.dart"
NOTICES = ROOT / "THIRD_PARTY_NOTICES.md"
APP_ENTRY = "<String>['github.com/xtls/xray-core'],"
NOTICES_SECTION = "## Moteur furtif"
SHORT_COMMIT = 12


def pinned_engine(metadata: dict) -> dict:
    """Release, commit, module version and modified files of the AAR's Xray-core."""
    xray = metadata["xrayCore"]
    manifest = json.loads((LIBWG_GO / xray["patch"]["manifest"]).read_text(encoding="utf-8"))
    return {"engineVersion": xray["engineVersion"], "commit": xray["commit"], "version": xray["version"],
            "files": [entry["path"] for entry in manifest["files"]], "manifest": manifest}


def app_entry(text: str) -> str:
    """The Xray-core licence entry of lib/app.dart, adjacent Dart literals joined."""
    start = text.index(APP_ENTRY)
    end = text.index("\n    );", start)
    return re.sub(r"'\s*\n\s*'", "", text[start:end])


def notices_section(text: str) -> str:
    """THIRD_PARTY_NOTICES.md's "Moteur furtif" section, up to the next level-2 heading."""
    start = text.index(NOTICES_SECTION)
    following = text.find("\n## ", start + len(NOTICES_SECTION))
    return text[start:] if following < 0 else text[start:following]


def notice_problems(engine: dict, app_text: str, notices_text: str) -> list:
    """Every pinned value that a notice does not state where a reader looks for it."""
    short = engine["commit"][:SHORT_COMMIT]
    entry = app_entry(app_text)
    rows = [line for line in notices_text.splitlines() if line.startswith("| Xray-core |")]
    section = notices_section(notices_text)
    problems = []
    if f"Xray-core {engine['engineVersion']} (commit {short})" not in entry:
        problems.append(f"lib/app.dart: release {engine['engineVersion']} and commit {short}")
    if len(rows) != 1:
        problems.append("THIRD_PARTY_NOTICES.md: one Xray-core component row")
    else:
        for value in (engine["engineVersion"], short, engine["version"]):
            if value not in rows[0]:
                problems.append(f"THIRD_PARTY_NOTICES.md component row: {value}")
    if engine["version"] not in section:
        problems.append(f"THIRD_PARTY_NOTICES.md stealth section: {engine['version']}")
    for path in engine["files"]:
        if path not in entry:
            problems.append(f"lib/app.dart: modified file {path}")
        if f"`{path}`" not in section:
            problems.append(f"THIRD_PARTY_NOTICES.md stealth section: modified file {path}")
    modified = len(engine["files"])
    if (f"modified one file," if modified == 1 else f"modified {modified} files") not in entry:
        problems.append(f"lib/app.dart: count of modified files ({modified})")
    return problems


class XrayNoticeMatchesMetadataTests(unittest.TestCase):
    def setUp(self):
        self.metadata = json.loads(METADATA.read_text(encoding="utf-8"))
        self.engine = pinned_engine(self.metadata)
        self.app = APP.read_text(encoding="utf-8")
        self.notices = NOTICES.read_text(encoding="utf-8")

    def test_metadata_and_patch_manifest_describe_the_same_engine(self):
        xray, manifest = self.metadata["xrayCore"], self.engine["manifest"]
        self.assertEqual(xray, self.metadata["nativeBuild"]["xrayCore"])
        for key in ("module", "version", "commit", "license"):
            with self.subTest(field=key):
                self.assertEqual(xray[key], manifest[key])
        self.assertEqual(xray["patch"]["patchSha256"], manifest["patch_sha256"])
        self.assertEqual([{"file": entry["path"], "originalSha256": entry["original_sha256"],
                           "patchedSha256": entry["patched_sha256"],
                           "substitutions": sum(s["count"] for s in entry["substitutions"])}
                          for entry in manifest["files"]], xray["patch"]["files"])
        self.assertRegex(xray["commit"], r"\A[0-9a-f]{40}\Z")
        self.assertTrue(xray["version"].endswith("-" + xray["commit"][:SHORT_COMMIT]))
        self.assertRegex(xray["engineVersion"], r"\A[0-9]+\.[0-9]+\.[0-9]+\Z")

    def test_licence_screen_and_notices_name_the_aar_engine(self):
        self.assertEqual([], notice_problems(self.engine, self.app, self.notices))

    def test_another_engine_or_patch_is_reported(self):
        """Negative control: the check bites when the AAR moves and the notices stay."""
        newer = copy.deepcopy(self.engine)
        newer["engineVersion"] = "26.12.1"
        newer["commit"] = "0123456789abcdef0123456789abcdef01234567"
        newer["version"] = "v1.260327.1-0.20261201000000-0123456789ab"
        problems = notice_problems(newer, self.app, self.notices)
        self.assertIn("lib/app.dart: release 26.12.1 and commit 0123456789ab", problems)
        self.assertIn("THIRD_PARTY_NOTICES.md component row: 26.12.1", problems)
        self.assertIn("THIRD_PARTY_NOTICES.md component row: 0123456789ab", problems)
        repatched = copy.deepcopy(self.engine)
        repatched["files"] = ["app/proxyman/outbound/handler.go"]
        problems = notice_problems(repatched, self.app, self.notices)
        self.assertIn("lib/app.dart: modified file app/proxyman/outbound/handler.go", problems)
        self.assertIn("THIRD_PARTY_NOTICES.md stealth section: modified file app/proxyman/outbound/handler.go", problems)
        for path in self.engine["files"]:
            stale = self.app.replace(path, "old.go")
            self.assertIn(f"lib/app.dart: modified file {path}", notice_problems(self.engine, stale, self.notices))


if __name__ == "__main__":
    unittest.main()
