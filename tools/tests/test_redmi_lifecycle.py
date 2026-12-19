# SPDX-License-Identifier: Apache-2.0
"""Run the host script against a private PowerShell double. No ADB or APK is used."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


RUNNER = Path(__file__).resolve().parents[1] / "test_redmi_vpn_lifecycle.ps1"
SHELL = shutil.which("pwsh") or shutil.which("powershell.exe")
FAKE = r"""
$request = ($args -join ' ') -replace '^-s fixture ', ''
Add-Content -LiteralPath "$PSScriptRoot/calls" -Value $request
switch -Wildcard ($request) {
    'devices' { 'fixture device' }
    'shell getprop ro.product.model' { $env:FIXTURE_MODEL }
    'shell getprop ro.product.device' { $env:FIXTURE_DEVICE }
    'shell dumpsys trust' { 'deviceLocked=0' }
    'shell settings get global stay_on_while_plugged_in' {
        Get-Content -LiteralPath "$PSScriptRoot/setting"
    }
    'shell settings put global stay_on_while_plugged_in *' {
        if ($env:FIXTURE_CASE -eq 'restore-error' -and $args[-1] -eq '1') { exit 1 }
        Set-Content -LiteralPath "$PSScriptRoot/setting" -Value $args[-1]
    }
    'shell settings delete global stay_on_while_plugged_in' {
        Set-Content -LiteralPath "$PSScriptRoot/setting" -Value 'null'
    }
    'shell dumpsys package com.fuzevpn' { 'versionCode=1'; 'versionName=1' }
    'install -r -t *' { 'Success' }
    'shell am instrument *-e redmi_lifecycle true *' {
        '[FUZEVPN] PASS lifecycle matrix completed and VPN fully stopped'
        if ($env:FIXTURE_CASE -ne 'partial') {
            '[FUZEVPN] PASS OpenVPN to WireGuard location switch without migration banner'
        }
        if ($env:FIXTURE_CASE -eq 'zero') { 'OK (0 tests)' } else { 'OK (2 tests)' }
    }
    'shell dumpsys activity services com.fuzevpn' {
        if ($env:FIXTURE_CASE -eq 'post-state-error') { exit 1 }
        'no services'
    }
    'shell dumpsys connectivity' { 'no VPN' }
    'shell cat /proc/net/dev' { 'tunl0:' }
    default { throw "Unrecognised fake device command $request" }
}
exit 0
"""


class RedmiLifecycleRunnerTests(unittest.TestCase):
    def run_case(self, case, *, model="2312DRA50G", device="garnet", previous="1", allow_other=False):
        self.assertIsNotNone(SHELL, "The project validation needs PowerShell")
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            script = root / "tools" / RUNNER.name
            script.parent.mkdir()
            shutil.copyfile(RUNNER, script)
            fixture = root / "double.ps1"
            fixture.write_text(FAKE, encoding="ascii")
            setting = root / "setting"
            setting.write_text(previous, encoding="ascii")
            apk = root / "build/app/outputs/apk/androidTest/debug/app-debug-androidTest.apk"
            apk.parent.mkdir(parents=True)
            apk.touch()
            command = [SHELL, "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass",
                       "-File", str(script), "-AdbPath", str(fixture), "-SkipBuild"]
            if allow_other:
                command.append("-AllowAnyModel")
            env = dict(os.environ, FIXTURE_CASE=case, FIXTURE_MODEL=model, FIXTURE_DEVICE=device)
            if Path(SHELL).name.lower() == "powershell.exe":
                env.pop("PSMODULEPATH", None)
            result = subprocess.run(command, cwd=root, env=env, capture_output=True, timeout=90,
                                    text=True, encoding="utf-8", errors="replace")
            report, = (root / "build/reports/device").glob("*.txt")
            receipt = report.read_text(encoding="utf-8-sig")
            success = case == "ok"
            self.assertEqual(success, result.returncode == 0, result.stdout + result.stderr + receipt)
            self.assertEqual(success, "RESULTAT: SUCCES" in receipt)
            if case != "restore-error":
                self.assertEqual(previous, setting.read_text(encoding="utf-8-sig").strip())
            return (root / "calls").read_text(encoding="utf-8-sig")

    def test_device_requires_both_model_and_codename_or_explicit_override(self):
        for model, device in [("Redmi 14", "garnet"), ("2312DRA50G", "other")]:
            with self.subTest(model=model, device=device):
                calls = self.run_case("wrong-device", model=model, device=device)
                self.assertNotIn("shell settings", calls)
                self.assertNotIn("install", calls)
        calls = self.run_case("ok", model="other", device="other", allow_other=True, previous="null")
        self.assertIn("shell settings delete global stay_on_while_plugged_in", calls)

    def test_only_both_completed_scenarios_are_accepted(self):
        for case in ("ok", "zero", "partial"):
            with self.subTest(case=case):
                calls = self.run_case(case)
                self.assertIn("shell am instrument", calls)
                self.assertIn("shell settings put global stay_on_while_plugged_in 1", calls)

    def test_unreadable_final_state_does_not_skip_restoration(self):
        calls = self.run_case("post-state-error")
        self.assertEqual(2, calls.count("shell dumpsys activity services com.fuzevpn"))
        self.assertIn("shell settings put global stay_on_while_plugged_in 1", calls)

    def test_unreadable_setting_is_left_untouched_and_restore_failure_is_reported(self):
        self.assertNotIn("shell settings put", self.run_case("invalid", previous="invalid"))
        self.assertIn("shell settings put global stay_on_while_plugged_in 1", self.run_case("restore-error"))
