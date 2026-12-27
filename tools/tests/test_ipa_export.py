# SPDX-License-Identifier: MPL-2.0
"""Exercise the local IPA export without Xcode, Flutter or network access."""

import os
import plistlib
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest import mock


ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools/xcode"))
import export_ipa  # noqa: E402
import generate_project  # noqa: E402


class IpaExportTests(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.root = Path(work.name).resolve()
        (self.root / "pubspec.yaml").write_text("version: 1.4.0+80400\n", encoding="utf-8")
        self.output = self.root / "build/ios/ipa"
        self.output.mkdir(parents=True)
        self.created = ["FuzeVPN.ipa"]
        self.payload = ["Runner.app"]
        template = ROOT / "ios/Configs/ExportOptions.plist.example"
        self.options = plistlib.loads(template.read_bytes())

    def run_tool(self, args, **kwargs):
        self.assertTrue(kwargs["check"])
        if args[:3] == ["flutter", "build", "ipa"]:
            self.assertEqual(self.root, Path(kwargs["cwd"]))
            self.assertIn("--dart-define=FUZE_APP_STORE_ID=123", args)
            self.flutter = args
            [plist] = [arg.split("=", 1)[1] for arg in args if arg.startswith("--export-options-plist=")]
            self.exported = plistlib.loads(Path(plist).read_bytes())
            for name in self.created:
                (self.output / name).write_text(" ".join(self.payload) or "empty", encoding="utf-8")
        else:
            self.assertEqual(["/usr/bin/ditto", "-x", "-k"], args[:3])
            self.assertEqual(self.output / "FuzeVPN.ipa", Path(args[3]))
            for name in self.payload:
                self.app = Path(args[4]) / "Payload" / name
                self.app.mkdir(parents=True)
        return subprocess.CompletedProcess(args, 0)

    def export(self, *args, manual=False, validation_error=None):
        command = ["--app-store-id", "123", *args]
        if manual:
            path = self.root / "ios/Configs/ExportOptions.plist"
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(plistlib.dumps(self.options))
            command.extend(["--export-options-plist", str(path)])
        with mock.patch.object(export_ipa, "ROOT", self.root), \
                mock.patch.object(export_ipa.subprocess, "run", side_effect=self.run_tool) as self.run_mock, \
                mock.patch.dict(os.environ, {"FUZE_REQUIRE_EXPORT_COMPLIANCE": "0"}), \
                mock.patch.object(export_ipa.validate_project, "check_bundle",
                                  side_effect=validation_error) as self.bundle:
            export_ipa.main(command)

    def assert_checked(self, build):
        self.assertEqual(2, self.run_mock.call_count)
        self.bundle.assert_called_once()
        self.assertEqual(self.app, self.bundle.call_args.args[0])
        self.assertIs(True, self.bundle.call_args.kwargs["require_signed"])
        self.assertEqual(("1.4.0", build), self.bundle.call_args.kwargs["expected_version"])

    def test_automatic_export_uses_pubspec_and_checks_the_new_ipa(self):
        (self.output / "FuzeVPN.ipa").write_bytes(b"old")
        self.export()
        self.assertEqual("app-store-connect", self.exported["method"])
        self.assertEqual("export", self.exported["destination"])
        self.assertEqual("automatic", self.exported["signingStyle"])
        self.assertIs(False, self.exported["manageAppVersionAndBuildNumber"])
        self.assert_checked("80400")

    def test_manual_export_passes_both_profiles_and_overridden_build(self):
        # Reproduce the documented checkout layout, including the two local files.
        # The real generator and validator must still agree with the committed project.
        ios = self.root / "ios"
        for folder in ("Configs", "Runner", "PacketTunnel", "Shared", "Runner.xcodeproj", "Runner.xcworkspace"):
            shutil.copytree(ROOT / "ios" / folder, ios / folder,
                            ignore=shutil.ignore_patterns("*.local.xcconfig", "ExportOptions.plist",
                                                          "xcuserdata", "*.xcassets"))
        configs = ios / "Configs"
        shutil.copyfile(configs / "Signing.local.xcconfig.example", configs / "Signing.local.xcconfig")
        with mock.patch.object(generate_project, "IOS", ios), \
                mock.patch.object(export_ipa.validate_project, "IOS", ios):
            self.export("--build-number", "80401", manual=True)
            self.assert_checked("80401")
            # Only the local export file is excluded. Other inputs must still be detected.
            (configs / "Other.plist").touch()
            with self.assertRaisesRegex(SystemExit, "stale project"):
                export_ipa.validate_project.check_source()
        self.assertEqual({"com.fuzevpn.ios", "com.fuzevpn.ios.tunnel"},
                         set(self.exported["provisioningProfiles"]))
        self.assertEqual(self.options, self.exported)
        self.assertIn("--build-number=80401", self.flutter)

    def test_invalid_profiles_or_upload_fail_before_flutter(self):
        for change in ({"provisioningProfiles": {"com.fuzevpn.ios": "FuzeVPN Distribution"}},
                       {"provisioningProfiles": {"com.fuzevpn.ios": "Profile",
                                                 "com.fuzevpn.ios.tunnel": " Profile "}},
                       {"destination": "upload"}):
            with self.subTest(change=change), mock.patch.dict(self.options, change):
                with self.assertRaises(SystemExit):
                    self.export(manual=True)
                self.run_mock.assert_not_called()
                self.bundle.assert_not_called()

    def test_flutter_success_without_exactly_one_fresh_ipa_fails(self):
        for case in ("missing", "stale", "multiple"):
            with self.subTest(case=case):
                self.created = ["FuzeVPN.ipa", "other.ipa"] if case == "multiple" else []
                if case == "stale":
                    (self.output / "FuzeVPN.ipa").write_bytes(b"previous export")
                with self.assertRaises(SystemExit):
                    self.export()
                self.run_mock.assert_called_once()
                self.bundle.assert_not_called()

    def test_invalid_payload_fails_before_validation(self):
        for self.payload in ([], ["Runner.app", "Other.app"]):
            with self.subTest(payload=self.payload):
                with self.assertRaises(SystemExit):
                    self.export()
                self.assertEqual(2, self.run_mock.call_count)
                self.bundle.assert_not_called()

    def test_failed_signature_check_aborts_export(self):
        with self.assertRaisesRegex(SystemExit, "invalid signature"):
            self.export(validation_error=SystemExit("invalid signature"))
        self.assert_checked("80400")


if __name__ == "__main__":
    unittest.main()
