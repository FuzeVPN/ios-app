# SPDX-License-Identifier: Apache-2.0
import importlib.util
from datetime import datetime, timedelta, timezone
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import time
import unittest
from unittest import mock

SPEC = importlib.util.spec_from_file_location("validation_support", Path(__file__).parents[1] / "validation_support.py")
support = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(support)


class ExecutedEvidenceTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)

    def flutter(self, *events):
        path = self.root / "flutter.log"
        path.write_text("\n".join(json.dumps(event) for event in events), encoding="utf-8")
        return path

    def test_loader_events_are_excluded_from_executed_count(self):
        path = self.flutter({"type": "testDone", "hidden": True, "result": "success"},
                            {"type": "testDone", "hidden": False, "result": "success", "skipped": False},
                            {"type": "done", "success": True})
        self.assertEqual(1, support.flutter_counts(path)["passed"])

    def test_flutter_skip_cannot_be_reported_as_pass(self):
        path = self.flutter({"type": "testDone", "hidden": False, "result": "success", "skipped": True},
                            {"type": "done", "success": True})
        with self.assertRaises(support.ValidationError):
            support.flutter_counts(path)

    def test_flutter_missing_completion_is_rejected(self):
        with self.assertRaises(support.ValidationError):
            support.flutter_counts(self.flutter({"type": "testDone", "hidden": False, "result": "success"}))

    def test_empty_successful_flutter_run_is_rejected(self):
        with self.assertRaises(support.ValidationError):
            support.flutter_counts(self.flutter({"type": "done", "success": True}))

    def test_font_run_requires_each_of_the_seven_cases(self):
        path = self.flutter({"type": "testDone", "hidden": False, "result": "success"},
                            {"type": "done", "success": True})
        with self.assertRaises(support.ValidationError):
            support.flutter_counts(path, font_subset=True)

    def junit(self, extra="", *, tests=1, skipped=0):
        path = self.root / "TEST-fixture.xml"
        path.write_text(f'<testsuite name="fixture" tests="{tests}" skipped="{skipped}" failures="0" errors="0">'
                        f'<testcase name="case" classname="fixture">{extra}</testcase></testsuite>', encoding="utf-8")
        return path

    def test_stale_junit_xml_is_rejected(self):
        path = self.junit()
        os.utime(path, (10, 10))
        with self.assertRaises(support.ValidationError):
            support.junit_counts(self.root, time.time())

    def test_junit_skip_and_inflated_declared_count_are_rejected(self):
        self.junit("<skipped/>", skipped=1)
        with self.assertRaises(support.ValidationError):
            support.junit_counts(self.root, 0)
        self.junit(tests=2)
        with self.assertRaises(support.ValidationError):
            support.junit_counts(self.root, 0)

    def test_isolated_suite_cannot_pass_without_its_six_required_cases(self):
        self.junit()
        with self.assertRaises(support.ValidationError):
            support.junit_counts(self.root, 0, isolated=True)

    def test_fresh_junit_counts_actual_cases(self):
        self.junit()
        self.assertEqual(1, support.junit_counts(self.root, time.time())["passed"])

    def test_duplicate_junit_receipts_cannot_inflate_the_count(self):
        path = self.junit()
        (self.root / "copied.xml").write_bytes(path.read_bytes())
        with self.assertRaises(support.ValidationError):
            support.junit_counts(self.root, 0)

    def test_all_six_fresh_isolated_cases_are_accepted(self):
        classes = {
            "WireGuardDeferredLoadingInstrumentedTest": [
                "idleAndIdentityOperationsDoNotConstructTheNativeBackend",
                "nativeBackendIsCreatedOnceOnTheWorkerWhenStartingWireGuard",
                "cancellationDuringLoadingDoesNotStartATunnel",
                "realBridgeAndOpenVpnCoreInitializeWithoutLoadingWireGuard"],
            "WireGuardLibrarySmokeInstrumentedTest": ["approvedLibraryLoadsAndReportsVersionWithoutStartingATunnel"],
            "WireGuardNetworkObservationInstrumentedTest": ["physicalOutageIsObservedWithoutFlutterOrAnActiveCommand"],
        }
        timestamp = datetime.now(timezone.utc).isoformat()
        for name, methods in classes.items():
            cases = ''.join(f'<testcase classname="com.fuzevpn.android.{name}" name="{method}"/>' for method in methods)
            (self.root / f"{name}.xml").write_text(
                f'<testsuite name="{name}" timestamp="{timestamp}" tests="{len(methods)}" failures="0" errors="0" skipped="0">{cases}</testsuite>', encoding="utf-8")
        self.assertEqual(6, support.junit_counts(self.root, time.time(), isolated=True)["passed"])

    def test_fatal_lint_is_not_a_successful_validation(self):
        path = self.root / "lint.xml"
        path.write_text('<issues><issue id="problem" severity="Fatal"/></issues>', encoding="utf-8")
        with self.assertRaises(support.ValidationError):
            support.lint_counts(path, 0)

    def test_python_skipped_cases_are_rejected(self):
        path = self.root / "python.log"
        path.write_text('Ran 2 tests in 0.01s\n\nOK (skipped=1)\n', encoding="utf-8")
        with self.assertRaises(support.ValidationError):
            support.python_counts(path)

    def test_partial_run_cannot_be_summarized_as_complete(self):
        (self.root / "steps.json").write_text('[{"name":"flutter-test","exitCode":0}]', encoding="utf-8")
        with self.assertRaises(support.ValidationError):
            support.summarize(self.root)

    # A18-tooling-evidence-07: without the symbolic-link privilege the link test
    # reports one explicit, motivated skip; that must not fail the whole run.
    LINK_TEST = ("test_filesystem_link_outside_root_is_refused (test_package_android_sources.SourcePackageTests"
                 "{suffix}) ... skipped 'Creating filesystem links and junctions is unavailable: [WinError 1314]'")

    def python_log(self, *lines, ran=3, outcome="OK (skipped=1)"):
        path = self.root / "python.log"
        path.write_text("\n".join([*lines, "", "-" * 70, f"Ran {ran} tests in 0.01s", "", outcome, ""]), encoding="utf-8")
        return path

    def test_python_motivated_link_skip_is_accepted_and_reported(self):
        for suffix in [".test_filesystem_link_outside_root_is_refused", ""]:  # Python 3.11+ and 3.10 forms
            with self.subTest(suffix=suffix):
                counts = support.python_counts(self.python_log("test_a (m.C.test_a) ... ok",
                                                               self.LINK_TEST.format(suffix=suffix)))
                self.assertEqual((3, 2, 1), (counts["total"], counts["passed"], counts["skipped"]))
                self.assertEqual(["test_package_android_sources.SourcePackageTests.test_filesystem_link_outside_root_is_refused"],
                                 [skip["test"] for skip in counts["acceptedSkips"]])
                self.assertIn("WinError 1314", counts["acceptedSkips"][0]["reason"])

    def test_python_unmotivated_or_unlisted_skips_are_still_rejected(self):
        link = self.LINK_TEST.format(suffix="")
        for lines, kwargs in [
            ((), {}),  # count only, no identified test
            (("test_other (test_x.Other.test_other) ... skipped 'Creating filesystem links and junctions is unavailable'",), {}),
            ((link.replace("Creating filesystem links and junctions is unavailable", "network unavailable"),), {}),
            ((link,), {"outcome": "OK (skipped=2)"}),
            ((link, link.replace("test_filesystem_link_outside_root_is_refused (", "test_other (")), {"outcome": "OK (skipped=2)"}),
            ((link,), {"ran": 1}),
            ((link,), {"outcome": "OK (skipped=1, expected failures=1)"}),
            ((link,), {"outcome": "FAILED (failures=1, skipped=1)"}),
        ]:
            with self.subTest(lines=lines, kwargs=kwargs), self.assertRaises(support.ValidationError):
                support.python_counts(self.python_log(*lines, **kwargs))

    def test_python_run_without_skip_is_unchanged(self):
        path = self.root / "python.log"
        path.write_text("Ran 2 tests in 0.01s\n\nOK\n", encoding="utf-8")
        self.assertEqual({"total": 2, "passed": 2, "skipped": 0, "acceptedSkips": []}, support.python_counts(path))


class InstrumentationRunWindowTests(unittest.TestCase):
    # Kept independent of the implementation's required set: these are the six
    # actual non-parameterized methods in the current Android test sources.
    METHODS = {
        "WireGuardDeferredLoadingInstrumentedTest": [
            "idleAndIdentityOperationsDoNotConstructTheNativeBackend",
            "nativeBackendIsCreatedOnceOnTheWorkerWhenStartingWireGuard",
            "cancellationDuringLoadingDoesNotStartATunnel",
            "realBridgeAndOpenVpnCoreInitializeWithoutLoadingWireGuard"],
        "WireGuardLibrarySmokeInstrumentedTest": ["approvedLibraryLoadsAndReportsVersionWithoutStartingATunnel"],
        "WireGuardNetworkObservationInstrumentedTest": ["physicalOutageIsObservedWithoutFlutterOrAnActiveCommand"],
    }

    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.checked = int(time.time())
        self.started = self.checked - 10

    def iso(self, instant, offset=timezone.utc):
        return datetime.fromtimestamp(instant, offset).isoformat()

    def write_suites(self, timestamp, *, missing=None, renamed=False, skipped=False):
        for cls, methods in self.METHODS.items():
            if cls == missing:
                continue
            cases = []
            for index, name in enumerate(methods):
                name = f"unrelated-{index}" if renamed else name
                body = '<skipped/>' if skipped and index == 0 and cls.endswith("SmokeInstrumentedTest") else ''
                cases.append(f'<testcase classname="com.fuzevpn.android.{cls}" name="{name}">{body}</testcase>')
            skip_count = 1 if skipped and cls.endswith("SmokeInstrumentedTest") else 0
            stamp = '' if timestamp is None else f' timestamp="{timestamp}"'
            (self.root / f"TEST-{cls}.xml").write_text(
                f'<testsuite name="{cls}"{stamp} tests="{len(methods)}" failures="0" errors="0" skipped="{skip_count}">'
                + ''.join(cases) + '</testsuite>', encoding="utf-8")

    def counts(self, started=None, *, suite_offset=None):
        return support.junit_counts(self.root, self.started if started is None else started,
                                    isolated=True, checked_at=self.checked, suite_offset=suite_offset)

    def cli(self, started, *, suite_offset=None):
        return subprocess.run([sys.executable, '-B', *(['-O'] if sys.flags.optimize else []),
            str(Path(__file__).parents[1] / 'validation_support.py'), 'check-instrumentation',
            '--xml-directory', str(self.root), '--started-at', started,
            *(['--suite-utc-offset='+suite_offset] if suite_offset is not None else [])],
            capture_output=True, text=True)

    def test_old_original_and_same_bytes_with_fresh_copy_mtime_are_rejected(self):
        self.write_suites('2010-01-01T00:00:00Z')
        original = self.root / 'original'
        original.mkdir()
        for path in list(self.root.glob('*.xml')):
            destination = original / path.name
            path.replace(destination)
            os.utime(destination, (1262304000, 1262304000))
            shutil.copyfile(destination, path)
            self.assertEqual(destination.read_bytes(), path.read_bytes())
            self.assertGreaterEqual(path.stat().st_mtime, self.started)
        with self.assertRaisesRegex(support.ValidationError, 'outside the supplied instrumentation run window'):
            self.counts()
        with self.assertRaisesRegex(support.ValidationError, 'stale'):
            support.junit_counts(original, self.started, isolated=True, checked_at=self.checked)
        result = self.cli(self.iso(self.started))
        self.assertEqual(1, result.returncode, result.stdout + result.stderr)
        self.assertNotIn('"status": "passed"', result.stdout)

    def test_fresh_utc_z_and_numeric_offset_represent_the_same_run(self):
        for timestamp in [self.iso(self.checked - 5).replace('+00:00', 'Z'),
                          self.iso(self.checked - 5),
                          self.iso(self.checked - 5, timezone(timedelta(hours=2))),
                          self.iso(self.checked - 5, timezone(timedelta(hours=-7)))]:
            with self.subTest(timestamp=timestamp):
                self.write_suites(timestamp)
                self.assertEqual(6, self.counts()['passed'])

    def test_clock_allowance_is_fixed_at_two_seconds_on_both_edges(self):
        for instant in [self.started - 2, self.checked + 2]:
            with self.subTest(instant=instant):
                self.write_suites(self.iso(instant))
                self.assertEqual(6, self.counts()['passed'])
        for instant in [self.started - 2.001, self.checked + 2.001]:
            with self.subTest(instant=instant):
                self.write_suites(self.iso(instant))
                with self.assertRaisesRegex(support.ValidationError, 'outside the supplied instrumentation run window'):
                    self.counts()

    def test_future_declared_run_start_and_nonfinite_bounds_are_rejected(self):
        self.write_suites(self.iso(self.checked))
        with self.assertRaisesRegex(support.ValidationError, 'start is in the future'):
            self.counts(self.checked + 2.001)
        for started, checked in [(float('nan'), self.checked), (float('inf'), self.checked),
                                 (self.started, float('nan')), (self.started, float('inf'))]:
            with self.subTest(started=started, checked=checked), self.assertRaises(support.ValidationError):
                support.junit_counts(self.root, started, isolated=True, checked_at=checked)

    def test_missing_naive_unknown_offset_and_invalid_timestamps_are_rejected(self):
        for timestamp in [None, '', 'not-a-timestamp', '2026-02-30T12:00:00Z',
                          self.iso(self.checked - 5).replace('+00:00', ''),
                          self.iso(self.checked - 5).replace('+00:00', '-00:00'),
                          self.iso(self.checked - 5).replace('+00:00', '+99:00'),
                          self.iso(self.checked - 5).replace('+00:00', '+01:60'),
                          self.iso(self.checked - 5).replace('+00:00', '+00:99'),
                          self.iso(self.checked - 5).replace('+00:00', '+14:01')]:
            with self.subTest(timestamp=timestamp):
                self.write_suites(timestamp)
                with self.assertRaises(support.ValidationError):
                    self.counts()

    def test_naive_producer_timestamp_needs_explicit_offset_without_rewriting_xml(self):
        for offset, zone in [('UTC', timezone.utc), ('+02:00', timezone(timedelta(hours=2))),
                             ('-07:00', timezone(timedelta(hours=-7)))]:
            with self.subTest(offset=offset):
                timestamp = datetime.fromtimestamp(self.checked-5, zone).replace(tzinfo=None).isoformat()
                self.write_suites(timestamp)
                before = {p.name: p.read_bytes() for p in self.root.glob('*.xml')}
                with self.assertRaises(support.ValidationError):
                    self.counts()
                self.assertEqual(6, self.counts(suite_offset=offset)['passed'])
                result = self.cli(self.iso(self.started), suite_offset=offset)
                self.assertEqual(0, result.returncode, result.stdout+result.stderr)
                self.assertEqual(offset, json.loads(result.stdout)['freshness']['declaredNaiveSuiteUtcOffset'])
                self.assertEqual(before, {p.name: p.read_bytes() for p in self.root.glob('*.xml')})

    def test_naive_old_copy_cannot_be_admitted_by_declared_producer_offset(self):
        self.write_suites('2010-01-01T00:00:00')
        for offset in ['UTC', '+14:00', '-14:00']:
            with self.subTest(offset=offset), self.assertRaisesRegex(support.ValidationError, 'outside the supplied instrumentation run window'):
                self.counts(suite_offset=offset)

    def test_invalid_producer_offset_is_rejected_and_embedded_zone_is_authoritative(self):
        self.write_suites(self.iso(self.checked-5))
        for offset in ['local', 'Europe/Paris', '-00:00', '+15:00', '+14:01', '+02', '+02:99']:
            with self.subTest(offset=offset), self.assertRaises(support.ValidationError):
                self.counts(suite_offset=offset)
        self.assertEqual(6, self.counts(suite_offset='+02:00')['passed'])

    def test_every_suite_needs_its_own_run_timestamp(self):
        self.write_suites(self.iso(self.checked - 5))
        path = next(self.root.glob('*Smoke*.xml'))
        path.write_text(path.read_text().replace(self.iso(self.checked - 5), '2010-01-01T00:00:00Z'))
        with self.assertRaisesRegex(support.ValidationError, 'outside the supplied instrumentation run window'):
            self.counts()

    def test_six_exact_method_identities_missing_duplicates_and_skips_remain_guarded(self):
        self.write_suites(self.iso(self.checked - 5), renamed=True)
        with self.assertRaisesRegex(support.ValidationError, 'six isolated'):
            self.counts()
        self.write_suites(self.iso(self.checked - 5), skipped=True)
        with self.assertRaisesRegex(support.ValidationError, 'skips'):
            self.counts()
        self.write_suites(self.iso(self.checked - 5))
        path = next(self.root.glob('*Smoke*.xml'))
        duplicate = self.root/'duplicate.xml'
        shutil.copyfile(path, duplicate)
        with self.assertRaisesRegex(support.ValidationError, 'Duplicate JUnit case'):
            self.counts()
        duplicate.unlink()
        path.unlink()
        with self.assertRaisesRegex(support.ValidationError, 'six isolated'):
            self.counts()

    def test_canonical_host_junit_does_not_require_device_timestamps(self):
        path = self.root/'TEST-host.xml'
        for timestamp in ['', ' timestamp="local producer format"']:
            path.write_text(f'<testsuite tests="1" failures="0" errors="0" skipped="0"{timestamp}>'
                            '<testcase classname="host" name="method"/></testsuite>')
            self.assertEqual(1, support.junit_counts(self.root, self.started)['passed'])

    def test_cli_reports_normalized_utc_run_window_and_supplied_xml_limit(self):
        self.write_suites(self.iso(self.checked - 5))
        result = self.cli(self.iso(self.started, timezone(timedelta(hours=2))))
        self.assertEqual(0, result.returncode, result.stdout + result.stderr)
        data = json.loads(result.stdout)
        self.assertEqual(6, data['counts']['passed'])
        self.assertEqual(2, data['freshness']['clockSkewSeconds'])
        self.assertEqual(self.iso(self.started), data['freshness']['startedAt'])
        self.assertEqual('supplied isolated instrumentation XML', data['scope'])
        self.assertIn('does not execute instrumentation', data['note'])
        for started in ['2026-10-28T00:00:00', 'invalid', self.iso(time.time()+60),
                        self.iso(self.started).replace('+00:00', '+01:60'),
                        self.iso(self.started).replace('+00:00', '+00:99')]:
            with self.subTest(started=started):
                self.assertEqual(1, self.cli(started).returncode)

    # H-R35-01-01: ddmlib formats each suite timestamp with
    # SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss", Locale.getDefault()) in UTC.
    # Values below were produced by Temurin 17.0.20.1 with -Duser.language/
    # -Duser.country/-Duser.variant for 2026-10-29T12:34:56Z, 2010-01-01T00:00:00Z,
    # 2019-05-01T00:00:00Z and 2019-04-30T23:59:59Z.
    FIXED = 1793277296  # 2026-10-29T12:34:56Z

    @staticmethod
    def native(zero, text):
        return ''.join(chr(zero + int(c)) if c.isdigit() else c for c in text)

    def jvm_fresh(self):
        native = self.native
        return {
            'en-US': '2026-10-29T12:34:56', 'th-TH': '2569-10-29T12:34:56',
            'ar-SA': '٢٠٢٦-١٠-٢٩T١٢:٣٤:٥٦',
            'ar-EG': native(0x0660, '2026-10-29T12:34:56'), 'fa-IR': native(0x06F0, '2026-10-29T12:34:56'),
            'bn-BD': native(0x09E6, '2026-10-29T12:34:56'), 'mr-IN': native(0x0966, '2026-10-29T12:34:56'),
            'ne-NP': native(0x0966, '2026-10-29T12:34:56'), 'my-MM': native(0x1040, '2026-10-29T12:34:56'),
            'dz-BT': native(0x0F20, '2026-10-29T12:34:56'), 'ja-JP-JP': '8-10-29T12:34:56',
            'th-TH-TH': '๒๕๖๙-๑๐-๒๙T๑๒:๓๔:๕๖',
        }

    def fixed_counts(self, timestamp, *, instant=None, offset='UTC'):
        instant = self.FIXED if instant is None else instant
        self.write_suites(timestamp)
        for path in self.root.glob('*.xml'):
            os.utime(path, (instant, instant))
        return support.junit_counts(self.root, instant - 10, isolated=True, checked_at=instant + 5, suite_offset=offset)

    def test_fresh_ddmlib_campaign_is_read_for_every_producer_jvm_locale(self):
        self.assertEqual(self.native(0x0660, '2026-10-29T12:34:56'), self.jvm_fresh()['ar-SA'])
        self.assertEqual(self.native(0x0E50, '2569-10-29T12:34:56'), self.jvm_fresh()['th-TH-TH'])
        expected = {'en-US': 'gregorian/latin', 'th-TH': 'buddhist/latin', 'ar-SA': 'gregorian/U+0660',
                    'fa-IR': 'gregorian/U+06F0', 'ja-JP-JP': 'japanese-Reiwa/latin', 'th-TH-TH': 'buddhist/U+0E50'}
        for locale, timestamp in self.jvm_fresh().items():
            with self.subTest(locale=locale):
                counts = self.fixed_counts(timestamp)
                self.assertEqual(6, counts['passed'])
                if locale in expected:
                    self.assertEqual([expected[locale]], counts['suiteTimestampReadings'])
                # The producer's bytes are read, never rewritten.
                self.assertIn(f'timestamp="{timestamp}"', next(self.root.glob('*Smoke*.xml')).read_text(encoding='utf-8'))

    def test_producer_locale_never_admits_an_old_or_shifted_campaign(self):
        native = self.native
        old = {'en-US': '2010-01-01T00:00:00', 'th-TH': '2553-01-01T00:00:00', 'ja-JP-JP': '22-01-01T00:00:00',
               'ar-SA': native(0x0660, '2010-01-01T00:00:00'), 'th-TH-TH': native(0x0E50, '2553-01-01T00:00:00'),
               'my-MM': native(0x1040, '2010-01-01T00:00:00'),
               'previous-day': self.jvm_fresh()['th-TH'].replace('-29T', '-28T'),
               'one-hour-earlier': self.jvm_fresh()['ar-SA'].replace('١٢:', '١١:'),
               'neither-gregorian-nor-buddhist-year': '3112-10-29T12:34:56',
               'heisei-8-read-in-2010': '8-10-29T12:34:56'}
        for label, timestamp in old.items():
            instant = 1262304000 + 86400 * 400 if label == 'heisei-8-read-in-2010' else self.FIXED
            with self.subTest(label=label), self.assertRaisesRegex(support.ValidationError,
                                                                   'outside the supplied instrumentation run window'):
                self.fixed_counts(timestamp, instant=instant)

    def test_japanese_era_first_year_and_boundaries(self):
        reiwa, heisei_end = 1556668800, 1556668799  # 2019-05-01T00:00:00Z / 2019-04-30T23:59:59Z
        self.assertEqual(['japanese-Reiwa/latin'], self.fixed_counts('元-05-01T00:00:00', instant=reiwa)['suiteTimestampReadings'])
        self.assertEqual(['japanese-Heisei/latin'], self.fixed_counts('31-04-30T23:59:59', instant=heisei_end)['suiteTimestampReadings'])
        for timestamp, instant in [('31-05-01T00:00:00', reiwa), ('元-04-30T23:59:59', heisei_end)]:
            with self.subTest(timestamp=timestamp), self.assertRaises(support.ValidationError):
                self.fixed_counts(timestamp, instant=instant)

    def test_mixed_digits_foreign_characters_and_malformed_producer_years_are_refused(self):
        fresh = self.jvm_fresh()['ar-SA']
        for timestamp in [fresh[:5] + '10' + fresh[7:], ' ' + fresh, fresh + ' ', fresh.replace('T', ' '),
                          '0-10-29T12:34:56', '026-10-29T12:34:56', '02026-10-29T12:34:56',
                          '8-元-29T12:34:56', '2026،10-29T12:34:56', fresh.replace(':', '٫'),
                          '๒๕๖๙-10-29T12:34:56', '2026-10-29T12:34:56‏']:
            with self.subTest(timestamp=timestamp), self.assertRaises(support.ValidationError):
                self.fixed_counts(timestamp)
        with self.assertRaisesRegex(support.ValidationError, 'explicit Z or UTC offset'):
            self.fixed_counts(fresh, offset=None)

    def test_cli_accepts_fresh_native_digit_and_buddhist_campaign_with_powershell_start(self):
        stamp = datetime.fromtimestamp(self.checked - 5, timezone.utc)
        buddhist = stamp.replace(year=stamp.year + 543).strftime('%Y-%m-%dT%H:%M:%S')
        self.write_suites(self.native(0x0E50, buddhist))
        started = datetime.fromtimestamp(self.started, timezone.utc).strftime('%Y-%m-%dT%H:%M:%S') + '.1234567Z'
        result = self.cli(started, suite_offset='UTC')
        self.assertEqual(0, result.returncode, result.stdout + result.stderr)
        data = json.loads(result.stdout)
        self.assertEqual(['buddhist/U+0E50'], data['counts']['suiteTimestampReadings'])
        self.assertEqual(6, data['counts']['passed'])


class MandatoryHostBoundaryTests(unittest.TestCase):
    def setUp(self):
        # The consumer fixture is a physical complete receipt tree. Only its
        # synthetic command results are used; no JVM, Node or release is run.
        spec = importlib.util.spec_from_file_location('host_boundary_fixture', Path(__file__).with_name('test_release_evidence.py'))
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        self.fixture = module.MaintainedReleaseTest()
        self.fixture.setUp()
        self.addCleanup(self.fixture.doCleanups)
        self.directory, _ = self.fixture.canonical_fixture()
        self.steps_path = self.directory/'steps.json'
        self.steps = json.loads(self.steps_path.read_text())

    def test_complete_new_steps_have_counts_from_executed_logs(self):
        data = support.summarize(self.directory)
        self.assertEqual(44, data['checks']['turnstile-bridge']['junit']['passed'])
        self.assertEqual(20, data['checks']['turnstile-bridge']['javascript']['passed'])
        self.assertEqual(31, data['checks']['command-epochs']['junit']['passed'])
        self.assertEqual(support.HOST_JUNIT_MINIMUMS['bridge-host'], data['checks']['bridge-host']['junit']['passed'])

    def test_runs_below_the_cases_executed_on_30_october_are_refused(self):
        # Integration of corrections-20261029: Turnstile 44 JUnit + 20 JavaScript
        # scenarios and command-epoch 27 cases (measured runs; the counts are those of
        # lot N's re-audit pass, 30/10 12:10 UTC), then 28 with a restore retried after a
        # transient failure (26/11), then 31 with Android's own start waiting for a network before
        # its reservation (audit 9/12, A3: a duplicate start, an older tile click and a cancellation
        # during that wait); bridge-host 54 cases after lot K of
        # corrections-20261031 (31/10), then 61 with the OpenVPN network-change cases, then 79
        # with the permanent VPN restored after a process death (campaign 74018, 01/11), then 83
        # with the Android 11 ConnectivityManager left on package android (campaign vm31i, 02/11), then 85
        # with its physical networks listed instead of the refused callback (campaign vm31j, 02/11), then 87
        # with only its default physical network followed (campaign vm31k, 02/11), then 91 with that
        # default matched by its legacy type and APN (IMS beside it, Wi-Fi gap, dual SIM, 02/11), then 94
        # with that default suspended, blocked (APN cleared) or replaced by one of the same APN (02/11), then
        # 102 with the OpenVPN certificate renewed by a recovery, a tile click or a system restore (11/11), then
        # 109 with the VPN consent and notification requests lost with their activity, the resume error after a
        # failed write and the restart disarmed by a session purge (explicit state machines, 12/11), then
        # 110 with the failure of a session the user stopped, which starts no recovery (OpenVPN freeze, 14/11), then
        # 126 with renewable sessions: the channel methods, the purge of the renewal slots and the tile, restore and
        # recovery on an access expired for hours, the certificate renewal renewing the session first, the forced
        # refresh and the logout that never waits for a rotation (14/11), then 134 with the stop made in Android's VPN
        # settings, from the app or the tile, ending idle instead of revoked (Android 8 and 9 campaign, 15/11), then
        # 137 with the OpenVPN requests held until the Retry-After of the API's 429, and the renewal the API found
        # expired (409 openvpn_renewal_expired) renewed once more with a new key (16/11), then 139 with the Google Play
        # review state kept in its own preference and the review flow launched only from the activity on screen (19/11),
        # then 142 with a VPN taken by another app handled as one loss, and the other app's VPN reported to Flutter
        # and named in the state after a refused permission (20/11), then 147 with split tunneling: the excluded apps
        # kept in their own preference, the launcher's apps and their icons, and the list each new WireGuard or
        # OpenVPN tunnel excludes, from the app, the tile or the permanent VPN, kept by OpenVPN's recoveries (24/11),
        # then 192 with the logout written before the session end, never behind the tunnel mutex, and sent until
        # answered (also by the next process), the forced renewal a rotation already answered, one renewal owner per
        # process and deadlines that count deep sleep; an unreadable VPN disclosure record asked again, the
        # notification refusal that never republishes a transition or a replaced state, the settings stop bounded to
        # the visit (app back on screen, a few minutes, settings that cannot open), the startup restoration answering
        # while a connection holds the tunnel, the verification flag kept out of key names, never moved back after a
        # purge and removed with the session or at a signed-out start, and the code of an unclassified connection
        # failure; OpenVPN's outages and failed restarts kept on the retained TUN, a restore retried after a
        # transient failure without an error, superseded at once by an explicit command, a renewal proven by a later
        # restart, and a preparation that leaves the live tunnel's recovery and resume armed; a certificate renewal
        # refused after a rotation (resumed, or tried again with the TUN held), gateway refusals and Retry-After waits
        # kept on the TUN, a backoff that starts again after a network change, and a failed connect that leaves the
        # previous tunnel up never called unprotected (26/11), then 199 with the permanent VPN restored after a
        # process death without a network: the restart waits with no deadline, its host in the foreground and the
        # record READY, armed for another death, never takes over another app's VPN at the network's return, ends at
        # once at a stop or a session end, and a dead process's host record is released with its notification
        # (VM campaign 26/11, N4, defects D1 and D2), then 204 with that wait's host stopped after an internal
        # disconnect that ended first, Android's own start that takes the wait over without an IDLE (and ends what
        # it showed when cancelled first), a host late in the foreground armed again once it runs, and a lockdown
        # read on Android 11 that keeps the wait from saying unprotected (review of D1 and D2, 27/11), then 213
        # with the lockdown read alone on Android 14 (the wait says unprotected only without it), a published
        # state that carries the notification's lockdown and never Android's false for a host with no established
        # VPN, a user stop that ends the wait in the app while the permanent VPN is unknown, Android's own start
        # never lost during the cleanup of a skipped wait, the stop of its host or an orphan release, a network
        # lost right after the restart's look waited for with its host, and the record state published again after
        # a wait ended without a restore (second review of D1 and D2, 27/11), then 220 with the IDLE ending a
        # skipped wait published once its host is gone (Android 11 and 14) and a user stop's IDLE published again
        # after that stop, never Android's false for a host with no established VPN, Android's own start never
        # shown an IDLE during the cleanup's record read, never refused after an unwritten reservation nor during
        # the last lines of a skipped restart, and the wait a replayed start inherits ended when that start is
        # cancelled before showing anything (third review of D1 and D2, 27/11), then 241 with what a system
        # start shows without a tunnel followed up to the state that replaces it: a user stop or a tile click
        # once the waiting host is gone, during its stop or during the wait, Flutter's stop sequence, and a stop
        # sent before Flutter read the IDLE ending the wait, all ended in the app without the settings (an IDLE
        # that ended no restore still follows Android), the reads during the host's stop and after the ERROR of
        # a restore that keeps its host (after the wait, at boot, without a record; Android 11 and 14) never
        # Android's false (an explicit connection's error as before), and the behaviour of an internal disconnect
        # published again once the host is gone (Android 11 and 14) and of a restart that gives way after a
        # refused reservation or a record given back (fourth review of D1 and D2, 27/11), then 252 with a running
        # host's false never published without a tunnel of this app (a plain disconnect, a cancelled connection or
        # an explicit connection failing after the ERROR of a restore that kept its host, an explicit connection
        # whose engine started the host; Android 11 and 14), and the branches of the fourth review pinned by
        # behaviour: a command's state replacing that ERROR, the IDLE ending a wait kept for the IDLE published
        # again, an engine a failed stop kept, a tile stop that finds nothing left to stop (fifth review, 27/11),
        # then 265 with Android's false counted only for an established VPN (an OpenVPN restore's attempt and an
        # explicit OpenVPN connection before Core's CONNECTED, Android 11 and 14; a WireGuard connection and a
        # WireGuard restore before their handshake), the ERROR that kept its host pinned once that host is gone
        # (Android 11 and 14), the flags of the wait once its host is stopped (Android 11 and 14), Android 9 (the
        # ERROR of a finished restore sends its stop to Android's settings, a stop during the wait leaves the
        # permanent VPN's host) and a user stop of an ordinary IDLE without a host (sixth review, 27/11),
        # then 287 with the established VPN pinned over its whole life: set by CONNECTED (a connected tunnel
        # without a permanent VPN reads Android's false, WireGuard and OpenVPN), ended by a stop that begins
        # (an unconfirmed stop of the permanent VPN, Android 11 and 14; a recovery ending on one; a tunnel
        # that ended on its own), by a step failing after CONNECTED (WireGuard, OpenVPN, a tile's OpenVPN),
        # by a revoked identity's cleanup, by a recovery that ends for good or is replaced during its
        # restart, kept or ended by an OpenVPN recovery with or without its interface, ended by a host loss
        # from its capture (Android 11 and 14), never set again by a republication (a refused notification
        # permission read as a stop begins); the user stop of an ERROR that kept its engine tried again in
        # the app (WireGuard and OpenVPN); and the exception of Android 8 and 9: its boundary (Android 10),
        # the IDLE that ended the wait and a stop during a restore's attempt (Android 9) (seventh review,
        # 27/11), then 309 with the end a recovery's unconfirmed stop of the interrupted engine marks, read while an
        # operation queued behind that stop holds the tunnel before the recovery's end (Android 11 and 14); a read
        # held on Android's answer across a stop that never reads the permanent VPN off (WireGuard and OpenVPN,
        # confirmed or not, Android 14; OpenVPN on Android 11) and one held without a stop that keeps Android's
        # answers; the user stop of an OpenVPN recovery without its interface, from the app and the tile, sent to
        # Android's settings for FuzeVPN's permanent VPN (Android 14 with and without lockdown, Android 11, the
        # settings changed during the recovery on Android 11 and 14, Android 9) and stopped in the app or left by
        # the tile without it (Android 11 and 14), while an explicit connection's handshake is still stopped in the app
        # (Android 14); and a sample of the permanent VPN straddling such a recovery that keeps Android's last answer
        # (second review of the seventh, 28/11), then 317 with the reads and « Annuler » while an OpenVPN recovery
        # stops a Core holding the only descriptor of its interface (Android 11 and 14); the reads while an operation
        # queued behind a recovery's restart holds the tunnel once that failed restart released its copy (Android 11
        # and 14), the reads and « Annuler » during the pause that follows such a transient failure, and the reads
        # during the pause of a failed restart that kept its copy, still Android's answers (Android 14);
        # a read asked during an OpenVPN handshake and answered once connected (Android 14); and « Annuler » of a
        # recovery without its interface with the settings unreadable (Android 11) (third review of the seventh, 28/11),
        # then 343 with the VM campaign of 28/11 (D1 and D2 fixes): the notification and the tile of a restart after a
        # death waiting for a network (Android 14, 11 and 17, with and without lockdown), of Android's own start
        # waiting for one (Android 14 and 9) and of a restore's pause with a network, then a wait once it is gone (E1);
        # the host Android's start without a READY record keeps without a tunnel, said and stopped (Android 14, 17,
        # 11, 9 and 8), an explicit connection's ERROR that keeps the host its engine started, two errors that keep no
        # host without a tunnel, that ERROR published again once its host is gone, and a read of what is left (E2);
        # the tile of an OpenVPN recovery, clickable, with FuzeVPN's permanent VPN (Android 14, 11 and 17) and without
        # (Android 14 and 11), of a system start's wait, and an explicit connection's handshake still unavailable (E3);
        # then 352 with the review of E1-E3 (28/11): below Android 10 the label of the tile of a system start's wait
        # (Android 9, Android 14 its control), of a restore's pause and of an OpenVPN recovery; a stop click on the
        # tile of an OpenVPN recovery or of a connected tunnel that ends for good meanwhile, connecting nothing; an
        # explicit connection's error that keeps the host its engine started, saying no host on Android 9 and 8; and
        # the host kept after a reboot without an account, stopped in the app;
        # then 374 with the stealth mode (6/12): stealth and automatic connections, the cached profile, the tile and
        # the recovery by their transport, the stealth outbound's restart from the node, and stored entries;
        # then 376 with the review of the stealth mode (6/12): its recovery reads the stored entries again, tries
        # those renewed since the connection and never an entry past its validity;
        # then 377 with its second review (6/12): a recovery without any usable entry ended the stealth tunnel
        # (stealth_entries_unavailable; it keeps it since the audit's A1, below) and brings an automatic one back
        # to its node;
        # then 379 with its third review (6/12): that end comes at a window without proof, never at the restart
        # entering the recovery, so a tunnel proven again meanwhile stays up; and an automatic tunnel whose return
        # to its node expired for the bridge, yet completed, is published again without « Stealth »;
        # then 398 with the audit of 9/12, A3: Android's own start without a network waits with its record
        # READY and the restart armed, reserves once the network is back and everything is checked again, and a
        # death once it has reserved is still never retried;
        # then 401 with the audit of 9/12, A1: a stealth recovery without any usable entry no longer ends
        # its tunnel: it keeps it and says so (stealth_recovery_stalled), resumes with entries usable again, says
        # so again after a wait for a network until it is proven, and a new tunnel never inherits it;
        # then 405 with its B5 and B6 (10/12): a connection refused before it stops the tunnel in place (OpenVPN,
        # WireGuard) leaves it its resume record, and still withdraws its OpenVPN recovery (known limit); nothing
        # calls VpnService.prepare before the VPN disclosure is accepted;
        # then 408 with the VM campaign of 11/12: a user stop whose Android VPN settings cannot open (WireGuard,
        # OpenVPN on Android 9, an IDLE shown on Android 14) is made in the app instead of failing.
        # The 12/12 cases cover tile permission, diagnostics, guest renewal, system resume and stealth recovery.
        # AmneziaWG identity, restart, removal and scoped WireGuard renewal add 18 cases for 1.3.0.
        # The former floors (35, 15, 14, 26, 27, then 26, 33 and 43), their « +1 » runs or one lost case no longer qualify.
        for name, filename, count in [('turnstile-bridge','junit.log',35), ('turnstile-bridge','junit.log',43),
                                      ('command-epochs','result.log',14), ('command-epochs','result.log',26),
                                      ('command-epochs','result.log',27), ('command-epochs','result.log',28),
                                      ('command-epochs','result.log',30),
                                      ('bridge-host','result.log',support.HOST_JUNIT_MINIMUMS['bridge-host'] - 1),
                                      ('bridge-host','result.log',459), ('bridge-host','result.log',439),
                                      ('bridge-host','result.log',433), ('bridge-host','result.log',421),
                                      ('bridge-host','result.log',408),
                                      ('bridge-host','result.log',407), ('bridge-host','result.log',406), ('bridge-host','result.log',405),
                                      ('bridge-host','result.log',404), ('bridge-host','result.log',403), ('bridge-host','result.log',402),
                                      ('bridge-host','result.log',401),
                                      ('bridge-host','result.log',400), ('bridge-host','result.log',399), ('bridge-host','result.log',398),
                                      ('bridge-host','result.log',397), ('bridge-host','result.log',379),
                                      ('bridge-host','result.log',378), ('bridge-host','result.log',377),
                                      ('bridge-host','result.log',376), ('bridge-host','result.log',375), ('bridge-host','result.log',374),
                                      ('bridge-host','result.log',373), ('bridge-host','result.log',352), ('bridge-host','result.log',351), ('bridge-host','result.log',344),
                                      ('bridge-host','result.log',343),
                                      ('bridge-host','result.log',342), ('bridge-host','result.log',318),
                                      ('bridge-host','result.log',317),
                                      ('bridge-host','result.log',316), ('bridge-host','result.log',310),
                                      ('bridge-host','result.log',309),
                                      ('bridge-host','result.log',308), ('bridge-host','result.log',288),
                                      ('bridge-host','result.log',287),
                                      ('bridge-host','result.log',286), ('bridge-host','result.log',266),
                                      ('bridge-host','result.log',265),
                                      ('bridge-host','result.log',264), ('bridge-host','result.log',253),
                                      ('bridge-host','result.log',252),
                                      ('bridge-host','result.log',251), ('bridge-host','result.log',241),
                                      ('bridge-host','result.log',240), ('bridge-host','result.log',220),
                                      ('bridge-host','result.log',219), ('bridge-host','result.log',218), ('bridge-host','result.log',213),
                                      ('bridge-host','result.log',212), ('bridge-host','result.log',204),
                                      ('bridge-host','result.log',203), ('bridge-host','result.log',199),
                                      ('bridge-host','result.log',198), ('bridge-host','result.log',192),
                                      ('bridge-host','result.log',191), ('bridge-host','result.log',147),
                                      ('bridge-host','result.log',146), ('bridge-host','result.log',145),
                                      ('bridge-host','result.log',144), ('bridge-host','result.log',143),
                                      ('bridge-host','result.log',142),
                                      ('bridge-host','result.log',141), ('bridge-host','result.log',140),
                                      ('bridge-host','result.log',139),
                                      ('bridge-host','result.log',137), ('bridge-host','result.log',134), ('bridge-host','result.log',126), ('bridge-host','result.log',110), ('bridge-host','result.log',109), ('bridge-host','result.log',108), ('bridge-host','result.log',102),
                                      ('bridge-host','result.log',101), ('bridge-host','result.log',94),
                                      ('bridge-host','result.log',93), ('bridge-host','result.log',92), ('bridge-host','result.log',91),
                                      ('bridge-host','result.log',90), ('bridge-host','result.log',89),
                                      ('bridge-host','result.log',88), ('bridge-host','result.log',87),
                                      ('bridge-host','result.log',86), ('bridge-host','result.log',85),
                                      ('bridge-host','result.log',84), ('bridge-host','result.log',83),
                                      ('bridge-host','result.log',82), ('bridge-host','result.log',79),
                                      ('bridge-host','result.log',78), ('bridge-host','result.log',76), ('bridge-host','result.log',61),
                                      ('bridge-host','result.log',60), ('bridge-host','result.log',54),
                                      ('bridge-host','result.log',53), ('bridge-host','result.log',43),
                                      ('bridge-host','result.log',33),
                                      ('bridge-host','result.log',26), ('bridge-host','result.log',1)]:
            path = self.directory/name/filename
            original = path.read_text()
            path.write_text('JUnit version 4.13.2\n'+'.'*count+'\nTime: 0.01\n\nOK ('+str(count)+' tests)\n')
            with self.subTest(name=name, count=count), self.assertRaisesRegex(support.ValidationError, 'missing cases'):
                support.summarize(self.directory)
            path.write_text(original)
        path = self.directory/'turnstile-bridge/javascript.log'
        original = path.read_text()
        for count in (15, 19):
            path.write_text(f'Generated HTML/JavaScript: PASS ({count} scenarios, no network)\n')
            with self.subTest(javascript=count), self.assertRaisesRegex(support.ValidationError, 'scenarios'):
                support.summarize(self.directory)
        path.write_text(original)
        self.assertEqual({'turnstile-bridge': 44, 'command-epochs': 31, 'bridge-host': 464}, support.HOST_JUNIT_MINIMUMS)
        self.assertEqual(20, support.TURNSTILE_JAVASCRIPT_MINIMUM)

    def test_each_floor_is_the_number_of_cases_versioned_in_its_suite(self):
        # A floor below the suite would let added cases disappear unnoticed:
        # every @Test of the JUnit classes each runner executes (comments and
        # strings excluded) must be required. Adding a case raises the floor here.
        root = Path(__file__).resolve().parents[2]
        suites = {'bridge-host': sorted((root/'android/app/src/test/bridge-host').glob('*Test.kt')),
                  'command-epochs': [root/'android/app/src/test/command-epoch/SystemVpnCommandEpoch.template.kt'],
                  'turnstile-bridge': [root/'android/app/src/test/kotlin/com/fuzevpn/android/TurnstilePolicyTest.kt',
                                       root/'android/app/src/testHost/turnstile/NativeTurnstileBridgeHostTest.kt']}
        self.assertEqual(set(support.HOST_JUNIT_MINIMUMS), set(suites))
        for name, paths in suites.items():
            cases = 0
            for path in paths:
                code = re.sub(r'(?s)/\*.*?\*/|//[^\n]*|"(?:\\.|[^"\\\n])*"', '', path.read_text(encoding='utf-8'))
                cases += len(re.findall(r'(?m)^\s*@Test\b', code))
            with self.subTest(suite=name):
                self.assertTrue(paths)
                self.assertEqual(cases, support.HOST_JUNIT_MINIMUMS[name])

    def test_flutter_jvm_or_python_run_below_its_floor_is_refused(self):
        floors = support.SUITE_MINIMUMS
        self.assertEqual({'flutter': 4003, 'jvm': 538, 'python': 238}, floors)
        done = {'type': 'testDone', 'hidden': False, 'result': 'success', 'skipped': False}

        def flutter(count):
            return '\n'.join(map(json.dumps, [done]*count + [{'type': 'done', 'success': True}]))

        def jvm(count):
            cases = ''.join(f'<testcase classname="fixture" name="case{index}"/>' for index in range(count))
            return f'<testsuite name="fixture" tests="{count}" failures="0" errors="0" skipped="0">{cases}</testsuite>'

        def python(count):
            return f'Ran {count} tests in 0.01s\n\nOK\n'

        for name, path, write in [('flutter', 'flutter-test.log', flutter), ('jvm', 'junit/TEST-fixture.xml', jvm),
                                  ('python', 'python-tests.log', python)]:
            path = self.directory/path
            original = path.read_text(encoding='utf-8')
            for count in (1, floors[name] - 1):
                path.write_text(write(count), encoding='utf-8')
                with self.subTest(suite=name, count=count), self.assertRaisesRegex(support.ValidationError, f'The {name} suite executed'):
                    support.summarize(self.directory)
            path.write_text(write(floors[name] + 1), encoding='utf-8')
            self.assertEqual(floors[name] + 1, support.summarize(self.directory)['checks'][name]['passed'])
            path.write_text(original, encoding='utf-8')

    def test_jvm_and_python_floors_do_not_exceed_their_versioned_cases(self):
        root = Path(__file__).resolve().parents[2]
        jvm = 0
        for path in (root/'android/app/src/test/kotlin').rglob('*.kt'):
            code = re.sub(r'(?s)/\*.*?\*/|//[^\n]*|"(?:\\.|[^"\\\n])*"', '', path.read_text(encoding='utf-8'))
            jvm += len(re.findall(r'(?m)^\s*@Test\b', code))
        python = sum(len(re.findall(r'(?m)^    def test_', path.read_text(encoding='utf-8')))
                     for path in (root/'tools/tests').glob('test_*.py'))
        self.assertLessEqual(support.SUITE_MINIMUMS['jvm'], jvm)
        self.assertLessEqual(support.SUITE_MINIMUMS['python'], python - len(support.ACCEPTED_PYTHON_SKIPS))

    def test_development_guide_states_the_current_floors(self):
        guide = ' '.join((Path(__file__).resolve().parents[2]/'docs/DEVELOPMENT.md').read_text(encoding='utf-8').split())
        floors = support.SUITE_MINIMUMS
        flutter = f"{floors['flutter']:,}".replace(',', ' ')
        self.assertIn(f"au moins {flutter} tests Flutter, {floors['jvm']} JVM et {floors['python']} Python", guide)
        floors = support.HOST_JUNIT_MINIMUMS
        self.assertIn(f"{floors['turnstile-bridge']} tests JUnit et {support.TURNSTILE_JAVASCRIPT_MINIMUM} scénarios JavaScript "
                      "pour `turnstile-bridge`", guide)
        self.assertIn(f"{floors['command-epochs']} tests pour `command-epochs` et {floors['bridge-host']} pour `bridge-host`", guide)
        self.assertIn(f"{len(support.WIREGUARD_GATE_CASES)} cas nommés", guide)
        self.assertIn('`native-libraries-approved`', guide)

    def test_runner_runs_the_bridge_host_suite_after_command_epochs(self):
        runner = (Path(__file__).resolve().parents[1]/'validate_project.ps1').read_text(encoding='utf-8')
        plan = re.search(r"\$stepNames = @\(([^)]*)\)", runner)
        self.assertIsNotNone(plan)
        names = re.findall(r"'([^']+)'", plan[1])
        self.assertEqual(names.index('command-epochs') + 1, names.index('bridge-host'))
        invoked = [match[1] for match in re.finditer(r"Invoke-(?:ValidationStep|ProjectScript) '([^']+)'", runner)]
        self.assertEqual(invoked.index('command-epochs') + 1, invoked.index('bridge-host'))
        start = runner.index("Invoke-ValidationStep 'bridge-host'")
        step = ' '.join(runner[start:runner.index('\n    Invoke-', start + 1)].split())
        for argument in ["$shell @('-NoProfile', '-File', (Join-Path $projectRoot 'android/app/src/test/bridge-host/run.ps1'),",
                         "'-JavaHome', $JavaHome, '-ModuleCache', $moduleCache,",
                         "'-OutputDirectory', (Join-Path $OutputDirectory 'bridge-host'))"]:
            self.assertIn(argument, step)
        # Every planned step is required by the aggregator.
        self.steps_path.write_text(json.dumps([s for s in self.steps if s['name'] in names]))
        support.summarize(self.directory)
        for name in names:
            with self.subTest(removed=name):
                self.steps_path.write_text(json.dumps([s for s in self.steps if s['name'] != name]))
                with self.assertRaisesRegex(support.ValidationError, 'incomplete'):
                    support.summarize(self.directory)

    def test_old_receipts_missing_either_new_step_cannot_pass(self):
        for removed in [('turnstile-bridge',), ('command-epochs',), ('bridge-host',), ('turnstile-bridge','command-epochs'),
                        ('turnstile-bridge','command-epochs','bridge-host')]:
            with self.subTest(removed=removed):
                self.steps_path.write_text(json.dumps([s for s in self.steps if s['name'] not in removed]))
                with self.assertRaisesRegex(support.ValidationError, 'incomplete'):
                    support.summarize(self.directory)

    def test_new_boundary_files_must_all_exist_and_be_fresh(self):
        for name, files in support.HOST_BOUNDARY_FILES.items():
            for filename in files:
                path = self.directory/name/filename
                content, modified = path.read_bytes(), path.stat().st_mtime
                with self.subTest(name=name, filename=filename, mode='missing'):
                    path.unlink()
                    with self.assertRaisesRegex(support.ValidationError, 'Missing or stale'):
                        support.summarize(self.directory)
                path.write_bytes(content)
                os.utime(path, (1,1))
                with self.subTest(name=name, filename=filename, mode='old'):
                    with self.assertRaisesRegex(support.ValidationError, 'Missing or stale'):
                        support.summarize(self.directory)
                os.utime(path, (modified, modified))

    def test_copied_old_or_unzoned_boundary_receipt_is_not_this_step(self):
        for name, filename, fields in [('turnstile-bridge','result.json',('startedAt','finishedAt')),
                                       ('command-epochs','execution.json',('started_utc','ended_utc')),
                                       ('bridge-host','execution.json',('started_utc','ended_utc'))]:
            path = self.directory/name/filename
            record = json.loads(path.read_text())
            for timestamp in ['2010-01-01T00:00:00Z', '2010-01-01T00:00:00']:
                changed = {**record, **dict.fromkeys(fields, timestamp)}
                path.write_text(json.dumps(changed))
                with self.subTest(name=name,timestamp=timestamp), self.assertRaises(support.ValidationError):
                    support.summarize(self.directory)
            path.write_text(json.dumps(record))

    def test_failed_exit_or_negative_control_cannot_qualify_new_steps(self):
        for name, filename, fields in [('turnstile-bridge','result.json',('compileExitCode','junitExitCode','javascriptExitCode')),
                                       ('command-epochs','execution.json',('junit_exit_code',)),
                                       ('bridge-host','execution.json',('junit_exit_code',))]:
            path = self.directory/name/filename
            record = json.loads(path.read_text())
            for field in fields:
                for value in [1, False, None]:
                    path.write_text(json.dumps({**record,field:value}))
                    with self.subTest(name=name,field=field,value=value), self.assertRaises(support.ValidationError):
                        support.summarize(self.directory)
            path.write_text(json.dumps(record))
        for name in ('command-epochs', 'bridge-host'):
            path = self.directory/name/'execution.json'
            record = json.loads(path.read_text())
            for value in (True, None):
                path.write_text(json.dumps({**record,'expect_failure':value}))
                with self.subTest(name=name, expect_failure=value), \
                        self.assertRaisesRegex(support.ValidationError, 'negative control cannot qualify ' + name):
                    support.summarize(self.directory)
            path.write_text(json.dumps(record))

    def test_host_junit_rejects_skips_missing_cases_and_duplicate_success(self):
        for name, count in support.HOST_JUNIT_MINIMUMS.items():
            filename = 'junit.log' if name == 'turnstile-bridge' else 'result.log'
            path = self.directory/name/filename
            original = path.read_text()
            variations = [original.replace('.'*count, '.'*(count-1)+'I'),
                          original.replace('.'*count, '.'*(count-1)),
                          original.replace(str(count)+' tests',str(count-1)+' tests').replace('.'*count,'.'*(count-1)),
                          original+'\nOK ('+str(count)+' tests)\n']
            for changed in variations:
                path.write_text(changed)
                with self.subTest(name=name,changed=changed[-80:]), self.assertRaises(support.ValidationError):
                    support.summarize(self.directory)
            path.write_text(original)

    def test_javascript_requires_all_scenarios_without_skip_or_duplicate_summary(self):
        path = self.directory/'turnstile-bridge/javascript.log'
        original = path.read_text()
        for changed in [original.replace('20 scenarios','19 scenarios'),original+'Skipped: 1\n',original+original]:
            path.write_text(changed)
            with self.subTest(changed=changed), self.assertRaises(support.ValidationError):
                support.summarize(self.directory)

    def test_future_added_cases_are_counted_without_raising_a_fixed_ceiling(self):
        for name, floor in support.HOST_JUNIT_MINIMUMS.items():
            filename = 'junit.log' if name == 'turnstile-bridge' else 'result.log'
            count = floor + 1
            (self.directory/name/filename).write_text('JUnit version 4.13.2\n'+'.'*count+'\nTime: 0.01\n\nOK ('+str(count)+' tests)\n')
        (self.directory/'turnstile-bridge/javascript.log').write_text('Generated HTML/JavaScript: PASS (21 scenarios, no network)\n')
        data = support.summarize(self.directory)
        self.assertEqual(45,data['checks']['turnstile-bridge']['junit']['passed'])
        self.assertEqual(21,data['checks']['turnstile-bridge']['javascript']['passed'])
        self.assertEqual(32,data['checks']['command-epochs']['junit']['passed'])
        self.assertEqual(support.HOST_JUNIT_MINIMUMS['bridge-host'] + 1, data['checks']['bridge-host']['junit']['passed'])

    def test_duplicate_step_names_cannot_hide_ambiguous_execution_receipts(self):
        self.steps_path.write_text(json.dumps(self.steps+[next(s for s in self.steps if s['name']=='command-epochs')]))
        with self.assertRaisesRegex(support.ValidationError, 'incomplete'):
            support.summarize(self.directory)

    def test_wireguard_gate_cases_are_those_the_gate_script_runs(self):
        root = Path(__file__).resolve().parents[2]
        script = (root/'tools/test_wireguard_release_gate.ps1').read_text(encoding='utf-8')
        cases = re.findall(r"(?m)^\s*Invoke-(?:GateCase|NativeLibraryCase) '([^']+)'", script)
        self.assertEqual(tuple(cases), support.WIREGUARD_GATE_CASES)
        self.assertEqual(len(cases), len(set(cases)))
        self.assertIn('native-libraries-approved', cases)
        runner = (root/'tools/validate_project.ps1').read_text(encoding='utf-8')
        call = [line for line in runner.splitlines() if "Invoke-ProjectScript 'wireguard-gate'" in line]
        self.assertEqual(1, len(call))
        self.assertNotIn('-Only', call[0])  # the runner never narrows the gate to some cases

    def test_wireguard_gate_requires_every_named_case_and_the_native_library_inventory(self):
        # Review of R4 (round 2): 16 results sufficed although the gate has 17
        # cases; the case proving that libwg.so/libwg-quick.so are not packaged
        # (A17-supply-chain-05) could be lost, or padded by a duplicate.
        path = self.directory/'wireguard-gate/results.json'
        original = json.loads(path.read_text())
        self.assertEqual(17, support.summarize(self.directory)['checks']['wireguard-gate']['passed'])
        native = [result['name'] for result in original].index('native-libraries-approved')

        def with_native(**changes):
            changed = [dict(result) for result in original]
            changed[native].update(changes)
            return changed

        others = [result for result in original if result['name'] != 'native-libraries-approved']
        variants = {
            'the 16 former cases only': others,
            'native case replaced by a duplicate': others + [original[0]],
            'native case packages libwg.so': with_native(nativeLibraries=['libwg-go.so', 'libwg.so']),
            'native case packages libwg-quick.so': with_native(nativeLibraries=['libwg-quick.so', 'libwg-go.so']),
            'native case lost libwg-go.so': with_native(nativeLibraries=['libflutter.so']),
            'native case without inventory': [{key: value for key, value in result.items() if key != 'nativeLibraries'}
                                              for result in original],
            'native case failed': with_native(passed=False),
            'unnamed case': [dict(result, name=None) if index == 0 else result for index, result in enumerate(original)],
            'not a list': original[native],
        }
        for name in [result['name'] for result in original]:
            variants['missing ' + name] = [result for result in original if result['name'] != name]
        for label, changed in variants.items():
            path.write_text(json.dumps(changed))
            with self.subTest(label), self.assertRaisesRegex(support.ValidationError, 'integration gate: wireguard-gate'):
                support.summarize(self.directory)
        # A case added to the gate is counted without being required.
        path.write_text(json.dumps(original + [{'name': 'future-case', 'passed': True}]))
        self.assertEqual(18, support.summarize(self.directory)['checks']['wireguard-gate']['passed'])


REPOSITORY = Path(__file__).resolve().parents[2]
SUPPORT_SCRIPT = Path(__file__).resolve().parents[1] / 'validation_support.py'


def run_support(*arguments, environment=None):
    return subprocess.run([sys.executable, '-B', str(SUPPORT_SCRIPT), *map(str, arguments)],
                          capture_output=True, text=True, encoding='utf-8', errors='replace',
                          env=environment, timeout=120)


class GoToolchainReceiptTests(unittest.TestCase):
    """Reaudit C6: python-tests needs Go (tools/tests/test_wireguard_ipv6_length.py).

    The toolchain step must find the same toolchain as that test, refuse one
    below the "go" directive of the pinned libwg-go module and keep go-version.txt.
    """

    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)

    def test_minimum_is_the_go_directive_of_the_pinned_libwg_go_module(self):
        go_mod = (REPOSITORY/'android/third_party/wireguard-android/tunnel/tools/libwg-go/go.mod').read_text(encoding='utf-8')
        directive = re.search(r'(?m)^go ([0-9]+)\.([0-9]+)(?:\.([0-9]+))?\s*$', go_mod)
        self.assertIsNotNone(directive)
        self.assertEqual(tuple(int(part or 0) for part in directive.groups()), support.GO_MINIMUM)
        self.assertEqual((1, 27, 0), support.GO_MINIMUM)

    def test_go_versions_below_the_minimum_or_unreadable_are_refused(self):
        for output, expected in [('go version go1.27.0 windows/amd64\n', '1.27.0'),
                                 ('go version go1.27.4 windows/amd64\r\n', '1.27.4'),
                                 ('go version go1.100.0 linux/arm64', '1.100.0'),
                                 ('go version go1.28rc1 darwin/arm64', '1.28rc1'),
                                 ('go version go1.27.4 X:nodwarf5 windows/amd64', '1.27.4')]:
            with self.subTest(output=output):
                self.assertEqual(expected, support.go_version(output))
        for output in ['go version go1.26.9 windows/amd64', 'go version go1.23.1 windows/amd64',
                       'go version go1.9 windows/amd64', 'go version go1.27rc2 windows/amd64',
                       'go version go1.26 windows/amd64', 'go version devel go1.27-abcdef Mon Oct 26 windows/amd64',
                       'go version go2 windows/amd64', 'go1.26.3', '']:
            with self.subTest(output=output), self.assertRaises(support.ValidationError):
                support.go_version(output)

    def test_lookup_is_that_of_the_wireguard_go_test(self):
        spec = importlib.util.spec_from_file_location('wireguard_go_lookup', Path(__file__).with_name('test_wireguard_ipv6_length.py'))
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        explicit = self.root/'explicit go.exe'
        explicit.write_bytes(b'')
        on_path, empty = self.root/'bin', self.root/'empty'
        on_path.mkdir()
        empty.mkdir()
        found = on_path/('go.exe' if os.name == 'nt' else 'go')
        found.write_bytes(b'')
        found.chmod(0o755)
        for environment, expected in [({'FUZEVPN_GO': str(explicit), 'PATH': str(on_path)}, str(explicit)),
                                      ({'FUZEVPN_GO': '', 'PATH': str(on_path)}, found),
                                      ({'PATH': str(on_path)}, found),
                                      ({'PATH': str(empty)}, None)]:
            with self.subTest(environment=environment), mock.patch.dict(os.environ, environment):
                if 'FUZEVPN_GO' not in environment:
                    os.environ.pop('FUZEVPN_GO', None)
                self.assertEqual(module.go(), support.go_executable())
                actual = support.go_executable()
                if isinstance(expected, Path):
                    self.assertEqual(os.path.normcase(expected), os.path.normcase(actual))
                else:
                    self.assertEqual(expected, actual)

    def fake_go(self, version_line, exit_code=0):
        folder = self.root/f'fake go {len(list(self.root.iterdir()))}'
        folder.mkdir()
        if os.name == 'nt':
            go = folder/'go.cmd'
            go.write_text('@echo off\r\n>"%~dp0environment.txt" echo toolchain=%GOTOOLCHAIN% flags=%GOFLAGS% arguments=%*\r\n'
                          f'echo {version_line}\r\nexit /b {exit_code}\r\n', encoding='ascii')
        else:
            go = folder/'go'
            go.write_text('#!/bin/sh\necho "toolchain=$GOTOOLCHAIN flags=$GOFLAGS arguments=$*" > "$(dirname "$0")/environment.txt"\n'
                          f'echo "{version_line}"\nexit {exit_code}\n', encoding='ascii')
            go.chmod(0o755)
        return go

    def go_toolchain(self, go, output):
        # GO* overrides of the caller must not reach go: GOTOOLCHAIN could download another toolchain.
        return run_support('go-toolchain', '--output', output,
                           environment=dict(os.environ, FUZEVPN_GO=str(go), GOTOOLCHAIN='go1.99.0', GOFLAGS='-mod=mod'))

    def test_accepted_go_is_recorded_without_the_callers_go_overrides(self):
        go = self.fake_go('go version go1.27.4 windows/amd64')
        output = self.root/'go-version.txt'
        result = self.go_toolchain(go, output)
        self.assertEqual(0, result.returncode, result.stdout + result.stderr)
        receipt = json.loads(result.stdout)
        self.assertEqual((str(go), '1.27.4', '1.27.0'), (receipt['executable'], receipt['version'], receipt['minimum']))
        self.assertEqual(['go version go1.27.4 windows/amd64', f'executable: {go}'],
                         output.read_text(encoding='utf-8').splitlines())
        self.assertEqual('toolchain=local flags= arguments=version', (go.parent/'environment.txt').read_text().strip())

    def test_old_failing_or_missing_go_fails_without_a_receipt(self):
        for label, go, message in [('old', self.fake_go('go version go1.26.9 windows/amd64'), '1.27.0'),
                                   ('failing', self.fake_go('go version go1.27.4 windows/amd64', exit_code=3), 'exit'),
                                   ('unreadable', self.fake_go('go version devel windows/amd64'), 'Go version'),
                                   ('missing', self.root/'absent'/'go.exe', 'FUZEVPN_GO')]:
            output = self.root/f'{label}-go-version.txt'
            with self.subTest(label):
                result = self.go_toolchain(go, output)
                self.assertEqual(1, result.returncode, result.stdout + result.stderr)
                self.assertIn('FAIL', result.stderr)
                self.assertIn(message, result.stderr)
                self.assertFalse(output.exists())

    def test_runner_checks_go_in_the_toolchain_step_and_pins_it_for_python_tests(self):
        runner = (REPOSITORY/'tools/validate_project.ps1').read_text(encoding='utf-8')
        self.assertIn('[string]$GoExecutable = $env:FUZEVPN_GO,', runner)
        check = runner.index("go-toolchain --output (Join-Path $OutputDirectory 'go-version.txt')")
        pinned = runner.index('$env:FUZEVPN_GO = ($goToolchain | ConvertFrom-Json).executable')
        self.assertLess(runner.index("Invoke-ValidationStep 'toolchain'"), check)
        self.assertLess(check, pinned)
        self.assertLess(pinned, runner.index("Invoke-ValidationStep 'pub-offline'"))
        self.assertLess(pinned, runner.index("Invoke-ValidationStep 'python-tests'"))

    def test_self_hosted_workflow_declares_fuzevpn_go_like_the_other_toolchains(self):
        workflow = (REPOSITORY/'.github/workflows/validate.yml').read_text(encoding='utf-8')
        job = re.search(r'(?ms)^    env:\n(.*?)^    steps:', workflow)
        self.assertIsNotNone(job)
        self.assertIn('FLUTTER_ROOT: ${{ vars.FUZEVPN_FLUTTER_ROOT }}', job[1])
        self.assertIn('FUZEVPN_GO: ${{ vars.FUZEVPN_GO }}', job[1])

    def test_development_guide_states_the_go_check_and_its_ci_variable(self):
        guide = ' '.join((REPOSITORY/'docs/DEVELOPMENT.md').read_text(encoding='utf-8').split())
        section = guide[guide.index('## Validation locale unique et CI'):guide.index('## Préparation reproductible')]
        self.assertIn(f"Go ({'.'.join(map(str, support.GO_MINIMUM))} minimum", section)
        self.assertIn('`go-version.txt`', section)
        self.assertIn('`FUZEVPN_GO`', section[section.index('Configurer les variables de dépôt'):])


class GeneratedLocalizationFreshnessTests(unittest.TestCase):
    """Reaudit C8: pub get (generate: true) rewrites the versioned lib/l10n/generated.

    The runner fingerprints it before any pub get and fails if pub-offline
    produced anything else, so a stale versioned copy can no longer be hidden.
    """

    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.generated = self.root/'lib/l10n/generated'
        self.generated.mkdir(parents=True)
        (self.generated/'app_localizations.dart').write_bytes(b'abstract class AppLocalizations {}\r\n')
        (self.generated/'app_localizations_fr.dart').write_bytes(b'class AppLocalizationsFr {}\r\n')

    def test_identical_regeneration_passes_and_any_drift_is_named(self):
        before = support.tree_fingerprint(self.generated)
        self.assertEqual(['app_localizations.dart', 'app_localizations_fr.dart'], sorted(before))
        for path in self.generated.iterdir():
            path.write_bytes(path.read_bytes())  # same bytes, new mtime
        self.assertEqual([], support.fingerprint_changes(before, support.tree_fingerprint(self.generated)))
        french = self.generated/'app_localizations_fr.dart'
        original = french.read_bytes()
        for label, change, expected in [
                ('content', lambda: french.write_bytes(b'class AppLocalizationsFr { String get key; }\r\n'),
                 ['changed app_localizations_fr.dart']),
                ('line endings only', lambda: french.write_bytes(original.replace(b'\r\n', b'\n')),
                 ['changed app_localizations_fr.dart']),
                ('added', lambda: (self.generated/'nested').mkdir() or (self.generated/'nested/app_localizations_ur.dart').write_bytes(b''),
                 ['added nested/app_localizations_ur.dart']),
                ('removed', lambda: french.unlink(), ['removed app_localizations_fr.dart'])]:
            with self.subTest(label):
                change()
                self.assertEqual(expected, support.fingerprint_changes(before, support.tree_fingerprint(self.generated)))
                shutil.rmtree(self.generated/'nested', ignore_errors=True)
                french.write_bytes(original)

    def test_missing_or_empty_directory_is_refused(self):
        for directory in [self.root/'absent', self.root/'empty']:
            if directory.name == 'empty':
                directory.mkdir()
            with self.subTest(directory=directory.name), self.assertRaises(support.ValidationError):
                support.tree_fingerprint(directory)

    def test_cli_fingerprint_then_compare(self):
        fingerprint = self.root/'l10n-generated-before.json'
        recorded = run_support('fingerprint', '--directory', self.generated, '--output', fingerprint)
        self.assertEqual(0, recorded.returncode, recorded.stdout + recorded.stderr)
        self.assertEqual(2, len(json.loads(fingerprint.read_text(encoding='utf-8'))['files']))
        unchanged = run_support('compare-fingerprint', '--directory', self.generated, '--fingerprint', fingerprint)
        self.assertEqual(0, unchanged.returncode, unchanged.stdout + unchanged.stderr)
        original_fr = (self.generated/'app_localizations_fr.dart').read_bytes()
        (self.generated/'app_localizations_fr.dart').write_bytes(b'class Regenerated {}\r\n')
        stale = run_support('compare-fingerprint', '--directory', self.generated, '--fingerprint', fingerprint)
        self.assertEqual(1, stale.returncode, stale.stdout + stale.stderr)
        self.assertIn('changed app_localizations_fr.dart', stale.stderr)
        other = run_support('compare-fingerprint', '--directory', self.root, '--fingerprint', fingerprint)
        self.assertEqual(1, other.returncode, other.stdout + other.stderr)
        # A byte-for-byte copy elsewhere is still another directory: only the path guard refuses it.
        (self.generated/'app_localizations_fr.dart').write_bytes(original_fr)
        copy = self.root/'copy of generated'
        shutil.copytree(self.generated, copy)
        elsewhere = run_support('compare-fingerprint', '--directory', copy, '--fingerprint', fingerprint)
        self.assertEqual(1, elsewhere.returncode, elsewhere.stdout + elsewhere.stderr)
        self.assertIn('does not fingerprint', elsewhere.stdout + elsewhere.stderr)

    def test_runner_fingerprints_the_l10n_output_before_any_pub_get_and_compares_after_pub_offline(self):
        output = re.search(r'(?m)^output-dir:\s*(\S+)\s*$', (REPOSITORY/'l10n.yaml').read_text(encoding='utf-8'))
        self.assertIsNotNone(output)
        runner = (REPOSITORY/'tools/validate_project.ps1').read_text(encoding='utf-8')
        self.assertIn(f"$generatedDirectory = Join-Path $projectRoot '{output[1]}'", runner)
        snapshot = runner.index('fingerprint --directory $generatedDirectory --output $generatedLocalizations')
        compare = runner.index('compare-fingerprint --directory $generatedDirectory --fingerprint $generatedLocalizations')
        self.assertLess(runner.index("Invoke-ValidationStep 'toolchain'"), snapshot)
        self.assertLess(snapshot, runner.index("Invoke-ValidationStep 'prepare-pub-online'"))
        self.assertLess(runner.index("Invoke-ValidationStep 'pub-offline'"), compare)
        self.assertLess(compare, runner.index("Invoke-ValidationStep 'translations'"))
        # The comparison must stop the run: the next line throws on a non-zero exit.
        self.assertRegex(runner, r"compare-fingerprint --directory \$generatedDirectory --fingerprint \$generatedLocalizations"
                                 r"[^\n]*\n\s*if \(\$LASTEXITCODE -ne 0\) \{ throw ")


if __name__ == "__main__":
    unittest.main()
