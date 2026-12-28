# SPDX-License-Identifier: MPL-2.0
"""Exercise the local IPA export without Xcode, Flutter or network access."""

import json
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
        self.settings = {}
        self.checkout_version = "1.4.0+80400"
        self.payload = ["Runner.app"]
        self.sdk = str(self.root / "Flutter SDK/bin/flutter")
        template = ROOT / "ios/Configs/ExportOptions.plist.example"
        self.options = plistlib.loads(template.read_bytes())

    def run_tool(self, args, **kwargs):
        self.assertTrue(kwargs["check"])
        if args[:3] == [sys.executable, "-I", "tools/xcode/validate_project.py"]:
            self.checkout = kwargs["cwd"]
            self.assertNotEqual(self.root, self.checkout)
            self.assertIn(self.checkout_version, (self.checkout / "pubspec.yaml").read_text())
        elif args[:2] == ["/bin/bash", "-c"]:
            self.assertIn("fuze_verify_flutter", args[2])
            self.assertEqual(self.sdk, args[-1])
            self.assertEqual(self.checkout, kwargs["cwd"])
            self.assertEqual(self.checkout / "tools/lib/ios.sh", Path(args[-2]))
        elif args == [self.sdk, "config", "--machine"]:
            self.assertEqual(self.checkout, kwargs["cwd"])
            return subprocess.CompletedProcess(args, 0, json.dumps(self.settings))
        elif args[:2] == [self.sdk, "pub"]:
            self.assertIn("--enforce-lockfile", args)
            self.assertNotEqual(self.root, kwargs["cwd"])
        elif args[:2] == ["/bin/bash", "tools/build-native.sh"]:
            self.assertEqual("iphoneos", args[2])
        elif args[:3] == [self.sdk, "build", "ipa"]:
            checkout = Path(kwargs["cwd"])
            self.assertNotEqual(self.root, checkout)
            self.assertIn("--no-pub", args)
            self.assertIn("--dart-define=FUZE_APP_STORE_ID=123", args)
            self.flutter = args
            [plist] = [arg.split("=", 1)[1] for arg in args if arg.startswith("--export-options-plist=")]
            self.exported = plistlib.loads(Path(plist).read_bytes())
            products = checkout.resolve() / self.settings.get("build-dir", "build") / "ios"
            output = products / "ipa"
            output.mkdir(parents=True)
            (products / "archive/Runner.xcarchive").mkdir(parents=True)
            self.fresh = output / "FuzeVPN.ipa"
            for name in self.created:
                (output / name).write_text(" ".join(self.payload) or "empty", encoding="utf-8")
        else:
            self.assertEqual(["/usr/bin/ditto", "-x", "-k"], args[:3])
            self.assertEqual(self.fresh, Path(args[3]))
            for name in self.payload:
                self.app = Path(args[4]) / "Payload" / name
                self.app.mkdir(parents=True)
        return subprocess.CompletedProcess(args, 0)

    def prepare(self, checkout, tagged):
        self.tagged = tagged
        checkout.mkdir()
        (checkout / "pubspec.yaml").write_text(f"version: {self.checkout_version}\n")

    def export(self, *args, manual=False, validation_error=None, internal=False):
        command = ["--app-store-id", "123", *args]
        if manual:
            path = self.root / "ios/Configs/ExportOptions.plist"
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(plistlib.dumps(self.options))
            command.extend(["--export-options-plist", str(path)])
        with mock.patch.object(export_ipa, "ROOT", self.root), \
                mock.patch.object(export_ipa.shutil, "which", return_value=self.sdk), \
                mock.patch.object(export_ipa, "prepare_checkout", side_effect=self.prepare), \
                mock.patch.object(export_ipa.subprocess, "run", side_effect=self.run_tool) as self.run_mock, \
                mock.patch.object(os, "environ", dict(os.environ, FUZE_REQUIRE_EXPORT_COMPLIANCE="0",
                                                     FUZE_SKIP_SOURCE_URL_CHECK=str(int(internal)))), \
                mock.patch.object(export_ipa.validate_project, "check_bundle",
                                  side_effect=validation_error) as self.bundle:
            export_ipa.main(command)

    def assert_checked(self, build, published=True):
        self.assertEqual(7, self.run_mock.call_count)
        self.bundle.assert_called_once()
        self.assertEqual(self.app, self.bundle.call_args.args[0])
        self.assertIs(True, self.bundle.call_args.kwargs["require_signed"])
        self.assertEqual(("1.4.0", build), self.bundle.call_args.kwargs["expected_version"])
        self.assertEqual(int(published), len(list(self.output.glob(f"1.4.0-{build}-*/FuzeVPN.ipa"))))
        self.assertEqual(int(published), len(list(self.output.glob(f"1.4.0-{build}-*/archive/Runner.xcarchive"))))

    def test_custom_build_dir_keeps_both_products_from_the_private_checkout(self):
        self.settings = {"build-dir": "custom output/flutter"}
        self.export()
        self.assert_checked("80400")

    def test_invalid_build_dir_fails_before_pub_or_build(self):
        for folder in ("", ".", "../other", "out/../external", str(self.root), None, True):
            with self.subTest(folder=folder):
                self.settings = {"build-dir": folder}
                with self.assertRaisesRegex(SystemExit, "relative Flutter build-dir"):
                    self.export()
                self.assertEqual(3, self.run_mock.call_count)
                self.bundle.assert_not_called()

    def test_internal_version_comes_from_checkout_even_when_worktree_version_is_invalid(self):
        (self.root / "pubspec.yaml").write_text("version: 1.4.0+80500\n")
        self.export(internal=True)
        self.assertIsNone(self.tagged)
        self.assertIn("--build-number=80400", self.flutter)
        self.assert_checked("80400")
        (self.root / "pubspec.yaml").write_text("not a manifest")
        self.export("--build-number", "80401", internal=True)
        self.assertIn("--build-number=80401", self.flutter)
        self.assert_checked("80401")

    def test_public_checkout_must_match_the_initial_tag_check(self):
        self.checkout_version = "1.4.0+80401"
        with self.assertRaisesRegex(SystemExit, "version changed"):
            self.export()
        self.assertEqual(("1.4.0", "80400"), self.tagged)
        self.run_mock.assert_not_called()

    def test_automatic_export_uses_pubspec_and_checks_the_new_ipa(self):
        (self.output / "FuzeVPN.ipa").write_bytes(b"old")
        self.export()
        self.assertEqual("app-store-connect", self.exported["method"])
        self.assertEqual("export", self.exported["destination"])
        self.assertEqual("automatic", self.exported["signingStyle"])
        self.assertIs(False, self.exported["manageAppVersionAndBuildNumber"])
        self.assert_checked("80400")
        self.assertEqual(b"old", (self.output / "FuzeVPN.ipa").read_bytes())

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
            export_ipa.validate_project.check_source()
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
                self.assertEqual(6, self.run_mock.call_count)
                self.bundle.assert_not_called()

    def test_failed_export_preserves_only_the_unverified_archive(self):
        self.created = []
        with self.assertRaisesRegex(SystemExit, "expected one"):
            self.export()
        saved = self.root / "build/ios/failed-exports"
        self.assertEqual(len(list(saved.glob("*/archive/Runner.xcarchive"))), 1)
        self.assertFalse(list(self.output.iterdir()))
        self.assertFalse(list(saved.rglob("*.ipa")))

    def test_invalid_payload_fails_before_validation(self):
        for self.payload in ([], ["Runner.app", "Other.app"]):
            with self.subTest(payload=self.payload):
                with self.assertRaises(SystemExit):
                    self.export()
                self.assertEqual(7, self.run_mock.call_count)
                self.bundle.assert_not_called()

    def test_failed_signature_check_aborts_export(self):
        with self.assertRaisesRegex(SystemExit, "invalid signature"):
            self.export(validation_error=SystemExit("invalid signature"))
        self.assert_checked("80400", published=False)

    @unittest.skipIf(os.name == "nt", "uses the macOS shell helper")
    def test_flutter_pins_checked_before_export(self):
        executable = Path(self.sdk)
        executable.parent.mkdir(parents=True)
        executable.write_text('#!/bin/sh\n[ "$*" = "--version --machine" ] || exit 3\necho "$SDK_INFO"\n')
        executable.chmod(0o755)
        pins = json.loads((ROOT / "tools/flutter-pins.json").read_text())
        pins["frameworkVersion"] = (ROOT / ".flutter-version").read_text().strip()
        with mock.patch.object(export_ipa.shutil, "which", return_value=self.sdk), \
                mock.patch.dict(os.environ, {"SDK_INFO": json.dumps(pins)}):
            self.assertEqual(self.sdk, export_ipa.verified_flutter(ROOT))
            for key in pins:
                os.environ["SDK_INFO"] = json.dumps({**pins, key: "unexpected"})
                with self.subTest(key=key), self.assertRaises(subprocess.CalledProcessError):
                    export_ipa.verified_flutter(ROOT)

    def test_overlapping_exports_cannot_validate_each_others_ipa(self):
        normal_build = export_ipa.build_ipa
        for build in ("80400", "80401"):
            roots = []

            def overlap(checkout, command):
                roots.append(checkout)
                if len(roots) == 1:
                    export_ipa.main(["--app-store-id", "123", "--build-number", build])
                    return  # The first Flutter invocation produced no IPA.
                normal_build(checkout, command)

            with self.subTest(build=build), mock.patch.object(export_ipa, "build_ipa", side_effect=overlap):
                with self.assertRaisesRegex(SystemExit, "found 0"):
                    self.export()
                self.assertEqual(2, len(set(roots)))
                self.bundle.assert_called_once()
                self.assertEqual(("1.4.0", build), self.bundle.call_args.kwargs["expected_version"])
                self.assertEqual(1, len(list(self.output.glob(f"1.4.0-{build}-*/FuzeVPN.ipa"))))

    @unittest.skipUnless(shutil.which("git"), "requires git")
    def test_internal_checkout_ignores_local_manifest_and_sdk_changes(self):
        def git(*args):
            subprocess.run(["git", "-c", "user.name=Test", "-c", "user.email=t@example.invalid",
                            "-c", "commit.gpgsign=false", *args], cwd=self.root, check=True)

        git("init", "-q")
        (self.root / ".flutter-version").write_text("3.47.8\n")
        git("add", "pubspec.yaml", ".flutter-version")
        git("commit", "-qm", "snapshot")
        (self.root / "pubspec.yaml").write_text("version: 1.4.0+80500\n")
        (self.root / ".flutter-version").write_text("other\n")
        run = subprocess.run

        def dispatch(args, **options):
            if args[0] == "git":
                return run(args, **options)
            if args[:2] == ["/bin/bash", "-c"]:
                self.assertEqual("3.47.8\n", (options["cwd"] / ".flutter-version").read_text())
            return self.run_tool(args, **options)

        with mock.patch.object(export_ipa, "ROOT", self.root), \
                mock.patch.object(export_ipa.shutil, "which", return_value=self.sdk), \
                mock.patch.object(subprocess, "run", side_effect=dispatch), \
                mock.patch.object(export_ipa.validate_project, "check_bundle") as bundle, \
                mock.patch.object(os, "environ", dict(os.environ, FUZE_SKIP_SOURCE_URL_CHECK="0")):
            with self.assertRaisesRegex(SystemExit, "uncommitted changes"):
                export_ipa.main(["--app-store-id", "123"])
            bundle.assert_not_called()
            os.environ["FUZE_SKIP_SOURCE_URL_CHECK"] = "1"
            self.assertEqual(0, export_ipa.main(["--app-store-id", "123"]))
            self.assertIn("--build-number=80400", self.flutter)
            self.assertEqual(("1.4.0", "80400"), bundle.call_args.kwargs["expected_version"])
        self.assertIn("+80500", (self.root / "pubspec.yaml").read_text())

    @unittest.skipUnless(shutil.which("git"), "requires git")
    def test_isolated_checkout_keeps_only_tagged_assets_and_local_signing(self):
        def git(*args):
            subprocess.run(["git", "-c", "user.name=Test", "-c", "user.email=t@example.invalid",
                            "-c", "commit.gpgsign=false", "-c", "tag.gpgsign=false", *args],
                           cwd=self.root, check=True)

        git("init", "-q")
        assets = self.root / "assets/flags"
        assets.mkdir(parents=True)
        (assets / "fr.png").write_bytes(b"tag")
        configs = self.root / "ios/Configs"
        configs.mkdir(parents=True)
        (configs / "Common.xcconfig").touch()
        git("add", "assets", "ios", "pubspec.yaml")
        git("commit", "-qm", "snapshot")
        git("tag", "ios-v1.4.0-80400")
        (configs / "Signing.local.xcconfig").write_text("local")
        (self.root / "other.local").touch()
        variant = assets / "2.0x/fr.png"
        variant.parent.mkdir()
        variant.write_bytes(b"other")
        checkout = self.root / "copy"
        with mock.patch.object(export_ipa, "ROOT", self.root), \
                mock.patch.object(os, "environ", dict(os.environ, FUZE_SKIP_SOURCE_URL_CHECK="0")):
            with self.assertRaisesRegex(SystemExit, "2.0x/fr.png"):
                export_ipa.prepare_checkout(checkout, ("1.4.0", "80400"))
            variant.unlink()
            export_ipa.prepare_checkout(checkout, ("1.4.0", "80400"))
        variant.write_bytes(b"late")
        self.assertEqual(b"tag", (checkout / "assets/flags/fr.png").read_bytes())
        self.assertFalse((checkout / "assets/flags/2.0x/fr.png").exists())
        self.assertFalse((checkout / "other.local").exists())
        self.assertEqual("local", (checkout / "ios/Configs/Signing.local.xcconfig").read_text())


if __name__ == "__main__":
    unittest.main()
