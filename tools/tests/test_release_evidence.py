# SPDX-License-Identifier: Apache-2.0
"""Synthetic fixtures only. No build, signing, VM, production, or private kit."""
import ast
import contextlib
from datetime import datetime, timedelta, timezone
import hashlib
import importlib.util
import io
import json
import os
from pathlib import Path
import shutil
import stat
import subprocess
import tempfile
from types import SimpleNamespace
import unittest
from unittest import mock
import zipfile

TOOLS = Path(__file__).resolve().parents[1]
WIREGUARD_GATE_CASES = (
    'release-config-no-flag', 'release-config-false', 'profile-config-no-flag', 'profile-config-false',
    'release-apk-no-flag', 'release-bundle-false', 'profile-apk-false', 'profile-bundle-no-flag',
    'debug-config-maven', 'release-config-approved', 'profile-config-approved', 'debug-config-approved',
    'warm-release-false', 'combined-debug-release-no-flag', 'dependencies-no-flag', 'dependencies-approved',
    'native-libraries-approved')

def load(name):
    spec = importlib.util.spec_from_file_location('test_' + name, TOOLS/(name+'.py'))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module

class MaintainedReleaseTest(unittest.TestCase):
    def setUp(self):
        self.module = load('release_aab_safe')
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.module.REPO = self.root
        self.module.KIT = self.root
        self.module.REPORT = self.root/'report'
        self.module.DELIVERY = self.root/'delivery'
        self.module.REPORT.mkdir()
        self.module.DELIVERY.mkdir()
        self.module.PIN = 'a'*40
        self.module.VERSION_NAME = '1.2.3'
        self.module.VERSION_CODE = 123
        self.module.EXPECTED_FLUTTER = 2
        self.module.CONFIG = {'source_commit': 'a'*40, 'source_repository': 'https://example.invalid/repository.git'}
        self.module.ENV = {}
        (self.root/'pubspec.yaml').write_text('version: 1.2.3+123\n', encoding='utf-8')
        # The licences page link: source_repository without .git must be this repository.
        (self.root/'lib/widgets').mkdir(parents=True)
        (self.root/'lib/widgets/third_party_notices.dart').write_text(
            "const String sourceCodeRepository = 'https://example.invalid/repository';\n", encoding='utf-8')
        # The WireGuard AAR assembled from the official AAR by the reviewed recipe.
        self.write_wireguard_metadata({'upstreamAarSha256': '2b'*32})

    def write_wireguard_metadata(self, metadata):
        path = self.root/self.module.WIREGUARD_AAR_METADATA
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(json.dumps(metadata), encoding='utf-8')

    def canonical_fixture(self):
        (self.root/'tools').mkdir(exist_ok=True)
        shutil.copyfile(TOOLS/'validation_support.py', self.root/'tools/validation_support.py')
        directory = self.module.REPORT/'local-validation'
        directory.mkdir()
        now = datetime.now(timezone.utc)
        names = ['toolchain', 'pub-offline', 'translations', 'google-sdk-notices', 'flutter-analyze', 'flutter-test', 'flutter-fonts',
            'python-tests', 'buildsrc', 'android-test-lint', 'wireguard-gate', 'dependency-integrity',
            'build-provenance', 'wireguard-protected-start', 'openvpn-state', 'openvpn-network', 'openvpn-boundaries',
            'source-export', 'evidence-registry', 'isolated-configuration', 'turnstile-bridge', 'command-epochs', 'bridge-host']
        steps = []
        for name in names:
            log = directory/(name+'.log')
            log.write_text('synthetic boundary', encoding='utf-8')
            steps.append({'name': name, 'exitCode': 0, 'log': str(log),
                'startedAt': (now-timedelta(seconds=4)).isoformat(), 'finishedAt': (now-timedelta(seconds=1)).isoformat()})
        (directory/'steps.json').write_text(json.dumps(steps), encoding='utf-8')
        # Each suite at its floor (validation_support.SUITE_MINIMUMS).
        helper = load('validation_support')
        floors = helper.SUITE_MINIMUMS
        events = [{'type': 'testDone', 'hidden': False, 'result': 'success', 'skipped': False}, {'type': 'done', 'success': True}]
        (directory/'flutter-test.log').write_text('\n'.join(map(json.dumps, events[:1]*floors['flutter'] + events[1:])), encoding='utf-8')
        font_names = ['APP10 recovery controls remain reachable'] + [f'disconnected status keeps its word {i}' for i in range(6)]
        fonts = []
        for name in font_names:
            fonts += [{'type': 'testStart', 'test': {'name': name}}, events[0]]
        fonts.append(events[1])
        (directory/'flutter-fonts.log').write_text('\n'.join(map(json.dumps, fonts)), encoding='utf-8')
        (directory/'python-tests.log').write_text(f"Ran {floors['python']} tests in 0.01s\n\nOK\n", encoding='utf-8')
        (directory/'buildsrc.log').write_text('AndroidManifestPolicy: 1 checks passed\nNativeBundlePolicy: 1 checks passed\nWireGuard AAR policy: 1 tests passed\n', encoding='utf-8')
        (directory/'java-version.txt').write_text('synthetic JDK metadata', encoding='utf-8')
        (directory/'lint-results-debug.xml').write_text('<issues/>', encoding='utf-8')
        (directory/'lint-vital-release.txt').write_text('No issues found.\n', encoding='utf-8')
        (directory/'junit').mkdir()
        junit = directory/'junit/TEST-fixture.xml'
        cases = ''.join(f'<testcase classname="fixture" name="case{index}"/>' for index in range(floors['jvm']))
        junit.write_text(f'<testsuite name="fixture" tests="{floors["jvm"]}" failures="0" errors="0" skipped="0">{cases}</testsuite>', encoding='utf-8')
        # The 17 named cases of tools/test_wireguard_release_gate.ps1, as it writes them.
        gate = []
        for name in WIREGUARD_GATE_CASES:
            rejected = not name.startswith(('debug-', 'dependencies-', 'native-')) and not name.endswith('-approved')
            gate.append({'name': name, 'passed': True, 'expectedRejection': rejected, 'exitCode': 1 if rejected else 0})
        gate[-1]['nativeLibraries'] = ['libc++_shared.so', 'libflutter.so', 'libfuzevpn_openvpn.so', 'libwg-go.so']
        (directory/'wireguard-gate').mkdir()
        (directory/'wireguard-gate/results.json').write_text(json.dumps(gate), encoding='utf-8')
        (directory/'dependency-integrity').mkdir()
        (directory/'dependency-integrity/results.json').write_text(json.dumps([{'passed': True}]*4), encoding='utf-8')
        # A complete synthetic report at the current mandatory host floors.
        for name, count in helper.HOST_JUNIT_MINIMUMS.items():
            folder = directory/name
            folder.mkdir()
            (folder/'compile.log').write_text('synthetic compilation success', encoding='utf-8')
            log = 'junit.log' if name == 'turnstile-bridge' else 'result.log'
            (folder/log).write_text('JUnit version 4.13.2\n'+'.'*count+'\nTime: 0.01\n\nOK ('+str(count)+' tests)\n', encoding='utf-8')
            if name == 'turnstile-bridge':
                record = {'startedAt': (now-timedelta(seconds=3)).isoformat(),
                          'finishedAt': (now-timedelta(seconds=1)).isoformat(),
                          'compileExitCode': 0, 'junitExitCode': 0, 'javascriptExitCode': 0}
                (folder/'javascript.log').write_text('Generated HTML/JavaScript: PASS (20 scenarios, no network)\n', encoding='utf-8')
                receipt = 'result.json'
            else:
                record = {'started_utc': (now-timedelta(seconds=3)).isoformat(),
                          'ended_utc': (now-timedelta(seconds=1)).isoformat(),
                          'junit_exit_code': 0, 'expect_failure': False}
                receipt = 'execution.json'
            (folder/receipt).write_text(json.dumps(record), encoding='utf-8')
        data = helper.summarize(directory)
        (directory/'summary.json').write_text(json.dumps(data), encoding='utf-8')
        log = self.module.REPORT/'project-validation.txt'
        log.write_text('synthetic canonical validation', encoding='utf-8')
        (self.module.REPORT/'project-validation.result.json').write_text(json.dumps({
            'name': 'project-validation', 'exit_code': 0, 'log': log.name, 'log_sha256': self.module.sha(log),
            'started_utc': (now-timedelta(seconds=5)).isoformat(), 'finished_utc': (now+timedelta(seconds=5)).isoformat()}), encoding='utf-8')
        return directory, junit

    def build_receipts(self, mode, abis=()):
        inputs = {'commit': 'a'*40, 'tree': 'c'*40, 'version': '1.2.3', 'version_code': 123,
                  'repository': self.module.CONFIG['source_repository'], 'source': str(self.root),
                  'checks_skipped': False, 'fuzevpn.usePatchedWireGuardAar': True, 'mode': mode}
        commands = ['flutter-version', 'java-version', 'pub-get', 'translations', 'validation-docs', 'source-integrity']
        if mode == 'apk':
            inputs['abis'] = list(abis)
            commands += [step + abi for abi in abis for step in ('build-apk-', 'aapt2-badging-unsigned-')]
        else:
            commands.append('build-aab')
        self.replace_document('build-inputs.json', inputs)
        for name in commands:
            log = self.module.REPORT/(name+'.txt')
            log.write_text('synthetic ' + name, encoding='utf-8')
            self.replace_document(name+'.result.json', {'name': name, 'exit_code': 0, 'log': log.name,
                                                        'log_sha256': self.module.sha(log)})

    def built_bundle(self):
        self.build_receipts('aab')
        unsigned = self.module.DELIVERY/'FuzeVPN-Android-v123-release-unsigned.aab'
        mapping = self.module.DELIVERY/'FuzeVPN-Android-v123-aab-mapping.txt'
        unsigned.write_bytes(b'synthetic build')
        mapping.write_bytes(b'synthetic mapping')
        self.replace_document('build-output.json', {'unsigned_aab_sha256': self.module.sha(unsigned),
                              'mapping_sha256': self.module.sha(mapping), 'source_clean': True})
        return unsigned

    def validate_campaign(self):
        # Stand in for the external command only. Real validate(), local_validation() and
        # build receipt checks write the coverage consumed by the signing stages.
        self.module.CONFIG.update(flutter_root='synthetic-flutter', java_home='synthetic-java', android_sdk='synthetic-sdk')
        self.module.PWSH = Path('synthetic-pwsh')
        with (mock.patch.object(self.module, 'source_guard'), mock.patch.object(self.module, 'git', return_value='c'*40),
              mock.patch.object(self.module, 'run', side_effect=lambda *_: self.canonical_fixture()) as run):
            self.module.validate()
        run.assert_called_once()
        return run.call_args.args[1]

    def release_fixture(self):
        prefix = 'FuzeVPN-Android-v123-'
        for name in self.module.delivery_names():
            content = b'synthetic mapping' if name.endswith('mapping.txt') else ('synthetic '+name).encode()
            (self.module.DELIVERY/name).write_bytes(content)
        signed = prefix+'release-upload-signed.aab'
        self.module.TESTED_APK = self.root/'tested.apk'
        with zipfile.ZipFile(self.module.DELIVERY/signed, 'w') as bundle, zipfile.ZipFile(self.module.TESTED_APK, 'w') as tested:
            bundle.writestr('base/lib/arm64-v8a/fixture.so', b'synthetic')
            tested.writestr('lib/arm64-v8a/fixture.so', b'synthetic')
        hashes = {name: self.module.sha(self.module.DELIVERY/name) for name in self.module.delivery_names()}
        manifest = self.module.DELIVERY/'SHA256SUMS'
        manifest.write_text(''.join(f'{hashes[name]}  {name}\n' for name in sorted(hashes)), encoding='ascii')
        unsigned, signed, apk = (prefix+'release-unsigned.aab', prefix+'release-upload-signed.aab', prefix+'universal.apk')
        documents = {
            'build-inputs.json': {'commit': 'a'*40, 'tree': 'c'*40, 'version': '1.2.3', 'version_code': 123,
                'repository': self.module.CONFIG['source_repository'], 'source': str(self.root),
                'checks_skipped': False, 'fuzevpn.usePatchedWireGuardAar': True},
            'build-output.json': {'unsigned_aab_sha256': hashes[unsigned], 'mapping_sha256': hashes[prefix+'aab-mapping.txt'], 'source_clean': True},
            signed+'.signature.json': {'kind': 'aab', 'status': 'PASS', 'signature_verified': True, 'payload_unchanged': True,
                'input': str(self.module.DELIVERY/unsigned), 'output': str(self.module.DELIVERY/signed),
                'unsigned_sha256': hashes[unsigned], 'signed_sha256': hashes[signed],
                'bytes': (self.module.DELIVERY/signed).stat().st_size, 'certificate_sha256': 'f'*64},
            'qualification-aab.json': {'commit': 'a'*40, 'source': str(self.root), 'delivery': str(self.module.DELIVERY),
                'status': 'PASS', 'certificate_sha256': 'f'*64, 'limitations': ['synthetic fixtures only'],
                'checks': [{'name': 'aab_and_generated_apk_native_identity', 'status': 'PASS',
                    'detail': {'all_identical': True, 'libraries': [{'same_bytes': True}]}}],
                'artifacts': [{'path': str(self.module.DELIVERY/name), 'kind': kind, 'sha256': hashes[name],
                    'bytes': (self.module.DELIVERY/name).stat().st_size, 'status': 'PASS'} for name, kind in [(signed, 'aab'), (apk, 'universal-apk')]]},
            'payload-comparison-vs-tested-apk.json': {'aab_sha256': hashes[signed], 'tested_apk_sha256': self.module.sha(self.module.TESTED_APK),
                'compared_entries': 1, 'identical_entries': 1, 'native_identical': 1,
                'entries': [{'aab_entry': 'base/lib/arm64-v8a/fixture.so', 'tested_apk_entry': 'lib/arm64-v8a/fixture.so',
                             'new_sha256': hashlib.sha256(b'synthetic').hexdigest(), 'same_bytes': True}]},
            'bundle-source-association.json': {'commit': 'a'*40, 'tree': 'c'*40, 'signed_aab': signed,
                'signed_aab_sha256': hashes[signed], 'source_archive': prefix+'sources.tar.gz',
                'source_archive_sha256': hashes[prefix+'sources.tar.gz'], 'derived_universal_apk_sha256': hashes[apk]},
            'source-export.complete.json': {'commit': 'a'*40, 'tree': 'c'*40,
                'delivery_hashes': hashes, 'inventory_sha256': self.module.sha(manifest)},
        }
        for name, data in documents.items():
            (self.module.REPORT/name).write_text(json.dumps(data), encoding='utf-8')
        return documents, hashes

    def check_release(self):
        with mock.patch.object(self.module, 'git', return_value='c'*40):
            return self.module.release_evidence()

    def replace_document(self, name, document):
        (self.module.REPORT/name).write_text(json.dumps(document), encoding='utf-8')

    def git_reply(self, *args):
        return {'rev-parse': 'a'*40, 'status': '', 'ls-files': 'H lib/main.dart\0', 'remote': 'https://example.invalid/repository.git'}[args[0]]

    def test_import_has_no_configuration_or_external_action(self):
        with (mock.patch.object(Path, 'read_text', side_effect=AssertionError('unexpected file read')),
              mock.patch.object(subprocess, 'run', side_effect=AssertionError('unexpected process'))):
            self.assertIsNone(load('release_aab_safe').CONFIG)

    def test_source_guard_rejects_each_different_source_even_with_optimization(self):
        with mock.patch.object(self.module, 'git', side_effect=self.git_reply):
            self.module.source_guard()
        variants = [('rev-parse', 'b'*40), ('status', ' M changed'), ('remote', 'https://wrong.invalid/r.git')]
        for command, wrong in variants:
            def changed(*args):
                return wrong if args[0] == command else self.git_reply(*args)
            with self.subTest(command=command), mock.patch.object(self.module, 'git', side_effect=changed):
                with self.assertRaises(RuntimeError):
                    self.module.source_guard()

    def test_configuration_and_version_guards_survive_optimization(self):
        with mock.patch.object(self.module, 'git', side_effect=self.git_reply):
            self.module.CONFIG['source_commit'] = 'b'*40
            with self.assertRaises(RuntimeError):
                self.module.source_guard()
            self.module.CONFIG['source_commit'] = 'a'*40
            (self.root/'pubspec.yaml').write_text('version: 1.2.3+124\n', encoding='utf-8')
            with self.assertRaises(RuntimeError):
                self.module.source_guard()

    def test_no_assert_statement_remains_in_maintained_tool(self):
        tree = ast.parse((TOOLS/'release_aab_safe.py').read_text(encoding='utf-8'))
        self.assertFalse(any(isinstance(node, ast.Assert) for node in ast.walk(tree)))
        with self.assertRaises(RuntimeError):
            self.module.require(False, 'failed explicitly')

    def test_finalize_never_writes_pass_for_failed_receipt(self):
        log = self.module.REPORT/'flutter-version.txt'
        log.write_text('synthetic failure', encoding='utf-8')
        (self.module.REPORT/'flutter-version.result.json').write_text(json.dumps({
            'name': 'flutter-version', 'exit_code': 1, 'log': log.name, 'log_sha256': self.module.sha(log)}), encoding='utf-8')
        # The published tag is faked so that only the failed receipt can refuse.
        with (mock.patch.object(self.module, 'source_guard'), mock.patch.object(self.module, 'release_evidence', return_value={}),
              mock.patch.object(self.module, 'git', return_value='a'*40+'\trefs/tags/v1.2.3'),
              mock.patch.object(self.module, 'git_network', return_value='a'*40+'\trefs/tags/v1.2.3'),
              mock.patch.object(subprocess, 'run', side_effect=AssertionError('external action'))):
            with self.assertRaisesRegex(RuntimeError, 'Required command failed: flutter-version'):
                self.module.finalize()
        self.assertFalse((self.module.REPORT/'release-validation.json').exists())

    def finalize_with_tag_listing(self, listing):
        """finalize() on accepted synthetic receipts; only the anonymous tag listing varies."""
        self.ls_remote = []
        def fake_git(*args, **options):
            if 'ls-remote' not in args:
                return self.git_reply(*args)
            self.ls_remote.append((args, options))
            if isinstance(listing, Exception):
                raise listing
            return listing
        validation = {'scope': 'synthetic', 'checks': {'fixture': True}}
        evidence = {'tree': 'c'*40, 'signed_aab_sha256': 'e'*64, 'comparison': {'identical_entries': 1},
                    'qualification': {'checks': [{'status': 'PASS'}], 'certificate_sha256': 'f'*64, 'limitations': []}}
        for path in self.module.REPORT.iterdir():
            path.unlink()
        coverage = self.module.REPORT/'project-validation.coverage.json'
        coverage.write_text(json.dumps({'status': 'PASS', 'commit': 'a'*40, 'checks': validation['checks'], 'proof': []}), encoding='utf-8')
        with (mock.patch.object(self.module, 'git', side_effect=fake_git),
              mock.patch.object(self.module, 'git_network', side_effect=fake_git),
              mock.patch.object(self.module, 'release_evidence', return_value=evidence),
              mock.patch.object(self.module, 'success_receipt', side_effect=lambda name: {'name': name, 'exit_code': 0}),
              mock.patch.object(self.module, 'local_validation', return_value=(validation, [])),
              mock.patch.object(subprocess, 'run', side_effect=AssertionError('external action')),
              contextlib.redirect_stdout(io.StringIO())):
            self.module.finalize()

    def assert_refused_before_any_receipt(self):
        self.assertEqual(['project-validation.coverage.json'], [path.name for path in self.module.REPORT.iterdir()])

    def test_finalize_refuses_unpublished_source_tag(self):
        # D4 PUBLIC-SOURCE-TAG-404: the Android licences page links tree/v<versionName>.
        with self.assertRaisesRegex(RuntimeError, 'v1.2.3 is not published'):
            self.finalize_with_tag_listing('')
        self.assert_refused_before_any_receipt()

    def test_finalize_refuses_source_tag_on_another_commit(self):
        listings = {'lightweight': 'b'*40+'\trefs/tags/v1.2.3',
                    'annotated': 'd'*40+'\trefs/tags/v1.2.3\n'+'b'*40+'\trefs/tags/v1.2.3^{}'}
        for kind, listing in listings.items():
            with self.subTest(kind=kind):
                with self.assertRaisesRegex(RuntimeError, 'another commit'):
                    self.finalize_with_tag_listing(listing)
                self.assert_refused_before_any_receipt()

    def test_finalize_refuses_when_anonymous_read_fails(self):
        # Not public (git exits 128), or a stalled HTTPS read stopped after PUBLIC_TAG_TIMEOUT.
        for error in (subprocess.CalledProcessError(128, ['git', 'ls-remote']), subprocess.TimeoutExpired(['git', 'ls-remote'], 60)):
            with self.subTest(error=type(error).__name__):
                with self.assertRaisesRegex(RuntimeError, 'Anonymous read'):
                    self.finalize_with_tag_listing(error)
                self.assert_refused_before_any_receipt()

    def test_finalize_refuses_unexpected_public_tag_listing(self):
        # Only '<40 hex>\t<requested ref>' lines, once each; nothing is skipped or guessed.
        published = 'a'*40+'\trefs/tags/v1.2.3'
        listings = {'decoy tag': published+'\n'+'a'*40+'\trefs/tags/v1.2.30',
                    'short SHA': published+'\n'+'a'*39+'\trefs/tags/v1.2.3^{}',
                    'non-hex SHA': 'g'*40+'\trefs/tags/v1.2.3',
                    'duplicate line': published+'\n'+published,
                    'space separated': 'a'*40+' refs/tags/v1.2.3'}
        for kind, listing in listings.items():
            with self.subTest(kind=kind):
                with self.assertRaisesRegex(RuntimeError, 'Unexpected public tag listing'):
                    self.finalize_with_tag_listing(listing)
                self.assert_refused_before_any_receipt()

    def test_finalize_refuses_repository_the_application_does_not_link(self):
        # A mirror or fork can carry the tag while the Android licences page link (tree/v<version>) stays 404.
        notices = self.root/'lib/widgets/third_party_notices.dart'
        mirror = 'https://example.invalid/mirror.git'
        cases = {'mirror': (mirror, notices.read_text(encoding='utf-8')),
                 'no declaration': ('https://example.invalid/repository.git', "// sourceCodeRepository = 'https://example.invalid/repository';\n")}
        for kind, (repository, dart) in cases.items():
            with self.subTest(kind=kind):
                self.module.CONFIG['source_repository'] = repository
                self.git_reply = lambda *args: {'rev-parse': 'a'*40, 'status': '', 'ls-files': '', 'remote': repository}[args[0]]
                notices.write_text(dart, encoding='utf-8')
                with self.assertRaisesRegex(RuntimeError, 'the one the application links'):
                    self.finalize_with_tag_listing('a'*40+'\trefs/tags/v1.2.3')
                self.assertEqual([], self.ls_remote)
                self.assert_refused_before_any_receipt()

    def test_linked_repository_is_read_from_the_application_source(self):
        # lib/widgets/third_party_notices.dart as shipped: only its repository, with or without .git, is accepted.
        self.module.REPO = TOOLS.parent
        listing = 'a'*40+'\trefs/tags/v1.2.3'
        with (mock.patch.object(self.module, 'git', return_value=listing), mock.patch.object(self.module, 'git_network', return_value=listing),
              mock.patch.object(subprocess, 'check_output', side_effect=AssertionError('external action'))):
            for repository in ('https://github.com/FuzeVPN/android-app.git', 'https://github.com/FuzeVPN/android-app'):
                self.module.CONFIG['source_repository'] = repository
                self.module.public_tag_guard()
            for repository in ('https://github.com/other/android-app.git', 'https://github.com/FuzeVPN/android-app.git.git',
                               'https://github.com/FuzeVPN/android-app/'):
                self.module.CONFIG['source_repository'] = repository
                with self.subTest(repository=repository), self.assertRaisesRegex(RuntimeError, 'the one the application links'):
                    self.module.public_tag_guard()

    def test_anonymous_read_ignores_operator_git_settings(self):
        # Origin's URL from an empty directory: no system, global or repository configuration, operator GIT_*
        # variable (GIT_DIR, GIT_CONFIG_*), askpass or .netrc (HOME/USERPROFILE) can authenticate the read.
        self.module.ENV = {'PATH': 'synthetic', 'HOME': 'operator-home', 'USERPROFILE': 'operator-profile',
                           'GIT_DIR': 'operator-repository', 'GIT_ASKPASS': 'synthetic', 'SSH_ASKPASS': 'synthetic',
                           'GIT_CONFIG_PARAMETERS': "'http.extraheader'='synthetic'", 'GIT_CONFIG_COUNT': '1',
                           'GIT_CONFIG_KEY_0': 'http.extraHeader', 'GIT_CONFIG_VALUE_0': 'synthetic'}
        started = []
        class Git:
            """subprocess.Popen stand-in: records how git is started and answers with a published tag."""
            returncode = 0
            def __init__(self, command, **options):
                home = Path(options['env']['HOME'])
                started.append((command, options, sorted(home.iterdir()), Path(options['env']['GIT_CONFIG_GLOBAL']).read_bytes()))
            def __enter__(self):
                return self
            def __exit__(self, *error):
                return False
            def communicate(self, timeout=None):
                started.append(timeout)
                return 'a'*40+'\trefs/tags/v1.2.3\n', None
        with (mock.patch.object(subprocess, 'Popen', Git),
              mock.patch.object(subprocess, 'check_output', side_effect=AssertionError('untimed git'))):
            self.module.public_tag_guard()
        (command, options, home_entries, global_config), timeout = started
        home = Path(options['env']['HOME'])
        self.assertEqual(['git', '-c', 'credential.helper=', '-c', 'credential.https://github.com.helper=', '-c', 'core.askPass=',
                          '-c', 'http.extraHeader=', 'ls-remote', '--tags', 'https://example.invalid/repository.git',
                          'refs/tags/v1.2.3', 'refs/tags/v1.2.3^{}'], command)
        self.assertEqual({'PATH': 'synthetic', 'GIT_TERMINAL_PROMPT': '0', 'GCM_INTERACTIVE': 'Never', 'GIT_CONFIG_NOSYSTEM': '1',
                          'GIT_CONFIG_GLOBAL': str(home.parent/'gitconfig'), 'GIT_CEILING_DIRECTORIES': str(home.parent),
                          'HOME': str(home), 'USERPROFILE': str(home)}, options['env'])
        self.assertEqual(([], b''), (home_entries, global_config))
        self.assertEqual((home, subprocess.DEVNULL, subprocess.PIPE), (options['cwd'], options['stdin'], options['stdout']))
        self.assertEqual(60, timeout)
        self.assertFalse(home.parent.exists())

    def test_anonymous_read_timeout_stops_the_git_process_tree(self):
        # Git for Windows' cmd\git.exe runs the real git.exe; killing only the wrapper leaves the pipe open.
        events = []
        class Git:
            """subprocess.Popen stand-in for a stalled HTTPS read."""
            pid, returncode = 4242, None
            def __init__(self, command, **options):
                events.append('start')
            def __enter__(self):
                return self
            def __exit__(self, *error):
                return False
            def communicate(self, timeout=None):
                if timeout is not None:
                    raise subprocess.TimeoutExpired('git', timeout)
                events.append('drained')
                return '', None
            def kill(self):
                events.append('kill')
        with (mock.patch.object(subprocess, 'Popen', Git),
              mock.patch.object(subprocess, 'check_output', side_effect=AssertionError('untimed git')),
              mock.patch.object(subprocess, 'run', side_effect=lambda command, **options: events.append(command))):
            with self.assertRaisesRegex(RuntimeError, 'Anonymous read') as refused:
                self.module.public_tag_guard()
        self.assertIsInstance(refused.exception.__cause__, subprocess.TimeoutExpired)
        tree = [['taskkill', '/T', '/F', '/PID', '4242']] if os.name == 'nt' else []
        self.assertEqual(['start', *tree, 'kill', 'drained'], events)

    def test_finalize_refuses_origin_without_anonymous_https_read(self):
        ssh = 'git@example.invalid:repository.git'
        self.module.CONFIG['source_repository'] = ssh
        self.git_reply = lambda *args: {'rev-parse': 'a'*40, 'status': '', 'ls-files': '', 'remote': ssh}[args[0]]
        with self.assertRaisesRegex(RuntimeError, 'HTTPS'):
            self.finalize_with_tag_listing('a'*40+'\trefs/tags/v1.2.3')
        self.assertEqual([], self.ls_remote)
        self.assert_refused_before_any_receipt()

    def test_finalize_accepts_annotated_tag_peeled_to_pinned_commit(self):
        self.module.ENV = {'PATH': 'synthetic', 'GIT_ASKPASS': 'synthetic-askpass', 'SSH_ASKPASS': 'synthetic-askpass'}
        self.finalize_with_tag_listing('d'*40+'\trefs/tags/v1.2.3\n'+'a'*40+'\trefs/tags/v1.2.3^{}\n')
        self.assertEqual('PASS', json.loads((self.module.REPORT/'release-validation.json').read_text(encoding='utf-8'))['status'])
        self.assertEqual(1, len(self.ls_remote))
        args, options = self.ls_remote[0]
        # One read-only query of origin's URL; no credential helper, askpass, extra header or prompt may authenticate it.
        self.assertEqual(('-c', 'credential.helper=', '-c', 'credential.https://github.com.helper=', '-c', 'core.askPass=',
                          '-c', 'http.extraHeader=', 'ls-remote', '--tags', 'https://example.invalid/repository.git',
                          'refs/tags/v1.2.3', 'refs/tags/v1.2.3^{}'), args)
        temporary = {'GIT_CONFIG_GLOBAL', 'GIT_CEILING_DIRECTORIES', 'HOME', 'USERPROFILE'}
        self.assertEqual({'PATH': 'synthetic', 'GIT_TERMINAL_PROMPT': '0', 'GCM_INTERACTIVE': 'Never', 'GIT_CONFIG_NOSYSTEM': '1'},
                         {k: v for k, v in options['env'].items() if k not in temporary})

    def test_finalize_accepts_lightweight_tag_on_pinned_commit(self):
        self.finalize_with_tag_listing('a'*40+'\trefs/tags/v1.2.3')
        self.assertEqual('PASS', json.loads((self.module.REPORT/'release-validation.json').read_text(encoding='utf-8'))['status'])
        self.assertEqual(1, len(self.ls_remote))

    def test_run_uses_configured_repository_and_refuses_existing_log(self):
        with mock.patch.object(subprocess, 'run', return_value=SimpleNamespace(returncode=0)) as command:
            self.module.run('fixture', ['synthetic-only'])
            self.assertEqual(self.root, command.call_args.kwargs['cwd'])
            with self.assertRaises(FileExistsError):
                self.module.run('fixture', ['synthetic-only'])
            self.assertEqual(1, command.call_count)

    def test_release_environment_drops_operator_jvm_and_gradle_options(self):
        # Gradle and every JVM it starts would read these outside the recorded inputs: system properties
        # (org.gradle.caching, org.gradle.dependency.verification), agents or Gradle project properties.
        kit = self.root/'kit'
        kit.mkdir()
        (kit/'config-build.json').write_text(json.dumps({'source_commit': 'a'*40, 'java_home': 'synthetic-java',
            'android_sdk': 'synthetic-sdk', 'flutter_root': 'synthetic-flutter'}), encoding='utf-8')
        dropped = {'GRADLE_OPTS': '-Dorg.gradle.dependency.verification=off', 'JAVA_TOOL_OPTIONS': '-javaagent:synthetic.jar',
                   'JAVA_OPTS': '-Dorg.gradle.caching=false', 'JDK_JAVA_OPTIONS': '-Dsynthetic=1', '_JAVA_OPTIONS': '-Dsynthetic=1',
                   'ORG_GRADLE_PROJECT_fuzevpn.usePatchedWireGuardAar': 'false', 'org_gradle_project_synthetic': 'lowercase'}
        arguments = SimpleNamespace(run_name='synthetic-run', expected_commit='a'*40, kit=str(kit), source=str(TOOLS.parent),
                                    tested_apk=None, powershell=str(TOOLS/'release_aab_safe.py'))
        with mock.patch.dict(os.environ, {**dropped, 'FUZEVPN_SYNTHETIC_SETTING': 'kept'}), \
                mock.patch.object(self.module, 'reject_links'):  # Links are refused by their own tests.
            self.module.configure(arguments)
            # qualify runs the kit's qualifier in this process: the JVMs it starts (bundletool) inherit os.environ.
            self.assertEqual(set(), {key.upper() for key in os.environ} & {key.upper() for key in dropped})
            self.assertIn('FUZEVPN_SYNTHETIC_SETTING', os.environ)
        inherited = {key.upper() for key in self.module.ENV}
        self.assertEqual(set(), inherited & {key.upper() for key in dropped})
        self.assertEqual([], [key for key in inherited if key.startswith('ORG_GRADLE_PROJECT_')])
        self.assertIn('FUZEVPN_SYNTHETIC_SETTING', inherited)
        self.assertEqual(str(TOOLS.parent/'.gradle'), self.module.ENV['GRADLE_USER_HOME'])

    def test_release_builds_refuse_a_provisional_wireguard_aar_before_any_action(self):
        # D3: an AAR rebuilt over the previously approved one (official Maven AAR absent offline) is not
        # reproducible by tools/build_wireguard_patched_aar.ps1 and must not reach a release.
        shutil.rmtree(self.module.REPORT)
        shutil.rmtree(self.module.DELIVERY)
        refusals = {
            'provisional': ({'upstreamAarSha256': '2b'*32, 'provisionalBaseAarSha256': 'bf'*32, 'provisionalBase': 'previous AAR'},
                            'The WireGuard AAR is provisional (provisionalBase, provisionalBaseAarSha256)'),
            'provisional base only': ({'provisionalBaseAarSha256': 'bf'*32}, 'The WireGuard AAR is provisional (provisionalBaseAarSha256)'),
            'not an object': ([], 'WireGuard AAR metadata is not a JSON object'),
            'missing': (None, 'WireGuard AAR metadata is missing or unreadable'),
        }
        for case, (metadata, message) in refusals.items():
            if metadata is None:
                (self.root/self.module.WIREGUARD_AAR_METADATA).unlink()
            else:
                self.write_wireguard_metadata(metadata)
            for stage in ('build', 'apk_build'):
                with self.subTest(case=case, stage=stage), mock.patch.object(self.module, 'source_guard'), \
                        mock.patch.object(subprocess, 'run', side_effect=AssertionError('external action')):
                    with self.assertRaises(RuntimeError) as refused:
                        getattr(self.module, stage)()
                    self.assertIn(message, str(refused.exception))
                    self.assertFalse(self.module.REPORT.exists())
                    self.assertFalse(self.module.DELIVERY.exists())
        # The repository's own AAR is refused while its metadata say it is provisional, and accepted once it
        # is assembled from the official AAR (6/12/2026): the guard alone decides, before any other step.
        repository = json.loads((TOOLS.parent/self.module.WIREGUARD_AAR_METADATA).read_text(encoding='utf-8'))
        self.write_wireguard_metadata(repository)
        provisional = any(key.startswith('provisional') for key in repository)
        if provisional:
            with mock.patch.object(self.module, 'source_guard'), mock.patch.object(self.module, 'git', return_value='c'*40), \
                    mock.patch.object(self.module, 'run'):
                with self.assertRaisesRegex(RuntimeError, 'The WireGuard AAR is provisional'):
                    self.module.prepare_build('synthetic', mode='aab')
            self.assertFalse(self.module.REPORT.exists())
        else:
            self.module.wireguard_aar_guard()
            self.assertEqual('2b9c16db026496123e4db695d26d03d1958a201096c7c4c89b21077dc70f3119',
                             repository['upstreamAarSha256'])

    def test_build_refuses_existing_report_before_any_external_action(self):
        with mock.patch.object(self.module, 'source_guard'), mock.patch.object(subprocess, 'run', side_effect=AssertionError('external action')):
            with self.assertRaises(RuntimeError):
                self.module.build()

    def test_payload_mismatch_cannot_create_success_receipt(self):
        self.module.TESTED_APK = self.root/'tested.apk'
        with zipfile.ZipFile(self.module.TESTED_APK, 'w') as archive:
            archive.writestr('classes.dex', b'tested')
        bundle = self.module.DELIVERY/'FuzeVPN-Android-v123-release-upload-signed.aab'
        with zipfile.ZipFile(bundle, 'w') as archive:
            archive.writestr('base/dex/classes.dex', b'different')
        with mock.patch.object(self.module, 'source_guard'):
            with self.assertRaises(RuntimeError):
                self.module.compare()
        self.assertFalse((self.module.REPORT/'payload-comparison-vs-tested-apk.json').exists())

    def test_compare_is_symmetric_for_dex_flutter_and_every_abi(self):
        signed = self.module.DELIVERY/'FuzeVPN-Android-v123-release-upload-signed.aab'
        self.module.TESTED_APK = self.root/'tested.apk'
        receipt = self.module.REPORT/'payload-comparison-vs-tested-apk.json'
        entries = {'classes.dex': b'dex', 'assets/flutter_assets/a': b'asset', 'lib/arm64-v8a/libapp.so': b'native'}
        with zipfile.ZipFile(signed, 'w') as bundle:
            for name, value in entries.items():
                bundle.writestr(('base/dex/' if name.endswith('.dex') else 'base/') + name, value)
        with mock.patch.object(self.module, 'source_guard'):
            for extra in ('classes2.dex', 'assets/flutter_assets/extra', 'lib/arm64-v8a/extra.so', 'lib/x86/libapp.so'):
                with self.subTest(extra=extra):
                    with zipfile.ZipFile(self.module.TESTED_APK, 'w') as tested:
                        for name, value in entries.items():
                            tested.writestr(name, value)
                        tested.writestr(extra, b'extra')
                    with self.assertRaisesRegex(RuntimeError, 'entries differ'):
                        self.module.compare()
                    self.assertFalse(receipt.exists())
            with zipfile.ZipFile(self.module.TESTED_APK, 'w') as tested:
                tested.writestr('classes.dex', b'dex')
            with self.assertRaisesRegex(RuntimeError, 'entries differ'):
                self.module.compare()
            with zipfile.ZipFile(self.module.TESTED_APK, 'a') as tested:
                tested.writestr('AndroidManifest.xml', b'APK format')
                tested.writestr('assets/flutter_assets/a', b'asset')
                tested.writestr('lib/arm64-v8a/libapp.so', b'native')
            self.module.compare()
        data = json.loads(receipt.read_text(encoding='utf-8'))
        self.assertEqual((3, 1), (data['identical_entries'], data['native_identical']))
        self.assertEqual(set(entries), {row['tested_apk_entry'] for row in data['entries']})

    def test_compare_rejects_payload_outside_the_base_module_but_allows_bundle_metadata(self):
        signed = self.module.DELIVERY/'FuzeVPN-Android-v123-release-upload-signed.aab'
        self.module.TESTED_APK = self.root/'tested.apk'
        receipt = self.module.REPORT/'payload-comparison-vs-tested-apk.json'
        with zipfile.ZipFile(self.module.TESTED_APK, 'w') as tested:
            tested.writestr('classes.dex', b'dex')
        with mock.patch.object(self.module, 'source_guard'):
            for extra in ('feature/dex/classes.dex', 'feature/lib/arm64-v8a/libextra.so',
                          'feature/assets/flutter_assets/extra', 'assets/flutter_assets/extra', None):
                with self.subTest(extra=extra):
                    with zipfile.ZipFile(signed, 'w') as bundle:
                        bundle.writestr('base/dex/classes.dex', b'dex')
                        bundle.writestr('BUNDLE-METADATA/com.android.tools.build.debugsymbols/arm64-v8a/libapp.so', b'symbols')
                        bundle.writestr('META-INF/MANIFEST.MF', b'manifest')
                        if extra:
                            bundle.writestr(extra, b'additional code or asset')
                    if extra:
                        with self.assertRaisesRegex(RuntimeError, 'outside the base module'):
                            self.module.compare()
                        self.assertFalse(receipt.exists())
                    else:
                        self.module.compare()
                        self.assertEqual(1, json.loads(receipt.read_text(encoding='utf-8'))['identical_entries'])

    def test_finalization_rechecks_legacy_comparisons_against_both_archives(self):
        documents, _ = self.release_fixture()
        with zipfile.ZipFile(self.module.TESTED_APK, 'a') as tested:
            tested.writestr('assets/flutter_assets/extra', b'extra')
        name = 'payload-comparison-vs-tested-apk.json'
        self.replace_document(name, {**documents[name], 'tested_apk_sha256': self.module.sha(self.module.TESTED_APK)})
        with self.assertRaisesRegex(RuntimeError, 'entries differ'):
            self.check_release()

    def test_bundle_signing_requires_verified_validation_and_the_exact_build(self):
        unsigned = self.built_bundle()
        expected = self.module.sha(unsigned)
        report = self.module.REPORT
        with (mock.patch.object(self.module, 'source_guard'), mock.patch.object(self.module, 'git', return_value='c'*40),
              mock.patch.object(self.module, 'run', side_effect=InterruptedError('synthetic signer')) as signer):
            with self.assertRaisesRegex(RuntimeError, 'coverage is missing'):
                self.module.qualify()
            self.validate_campaign()
            for path, replacement, message in (
                    (unsigned, b'wrong build', 'changed after its build'),
                    (self.module.DELIVERY/'FuzeVPN-Android-v123-aab-mapping.txt', b'wrong mapping', 'changed after its build'),
                    (report/'build-aab.txt', b'wrong log', 'Command log changed'),
                    (report/'local-validation/toolchain.log', b'changed proof', 'coverage changed')):
                with self.subTest(path=path):
                    original = path.read_bytes()
                    path.write_bytes(replacement)
                    with self.assertRaisesRegex(RuntimeError, message):
                        self.module.qualify()
                    path.write_bytes(original)
            for name, field, value, message in (
                    ('build-inputs.json', 'commit', 'b'*40, 'Build inputs'),
                    ('build-inputs.json', 'tree', 'd'*40, 'Build inputs'),
                    ('build-inputs.json', 'mode', 'apk', 'Build inputs'),
                    ('build-output.json', 'unsigned_aab_sha256', 'd'*64, 'another build'),
                    ('project-validation.coverage.json', 'proof', [], 'coverage changed'),
                    ('project-validation.coverage.json', 'commit', 'b'*40, 'coverage changed'),
                    ('project-validation.coverage.json', 'status', 'FAIL', 'coverage changed'),
                    ('project-validation.coverage.json', 'build', None, 'another build')):
                with self.subTest(name=name, field=field):
                    original = (report/name).read_bytes()
                    self.replace_document(name, {**json.loads(original), field: value})
                    with self.assertRaisesRegex(RuntimeError, message):
                        self.module.qualify()
                    (report/name).write_bytes(original)
            signer.assert_not_called()
            with self.assertRaisesRegex(InterruptedError, 'synthetic signer'):
                self.module.qualify()
            signer.assert_called_once()
            name, args = signer.call_args.args
            self.assertEqual('sign-aab', name)
            self.assertEqual(expected, args[args.index('--expected-sha256')+1])

    def test_canonical_receipt_recomputes_all_suites_and_fonts(self):
        self.canonical_fixture()
        data, proof = self.module.local_validation()
        self.assertEqual(7, data['checks']['fonts']['passed'])
        self.assertEqual(538, data['checks']['jvm']['passed'])
        self.assertEqual(4003, data['checks']['flutter']['passed'])
        self.assertEqual(238, data['checks']['python']['passed'])
        self.assertIn('python-tests.log', {item['path'] for item in proof})
        self.assertIn('flutter-fonts.log', {item['path'] for item in proof})
        self.assertEqual(44, data['checks']['turnstile-bridge']['junit']['passed'])
        self.assertEqual(20, data['checks']['turnstile-bridge']['javascript']['passed'])
        self.assertEqual(31, data['checks']['command-epochs']['junit']['passed'])
        self.assertEqual(load('validation_support').HOST_JUNIT_MINIMUMS['bridge-host'], data['checks']['bridge-host']['junit']['passed'])
        self.assertEqual(17, data['checks']['wireguard-gate']['passed'])
        self.assertTrue({'turnstile-bridge/result.json',
                         'turnstile-bridge/junit.log', 'turnstile-bridge/javascript.log',
                         'command-epochs/execution.json', 'command-epochs/result.log',
                         'bridge-host/execution.json', 'bridge-host/result.log'} <= {item['path'] for item in proof})

    def test_stale_junit_rejected_even_with_recorded_success(self):
        _, junit = self.canonical_fixture()
        os.utime(junit, (1, 1))
        with self.assertRaises(ValueError):
            self.module.local_validation()
        self.assertFalse((self.module.REPORT/'release-validation.json').exists())

    def test_missing_font_result_cannot_reuse_summary_pass(self):
        directory, _ = self.canonical_fixture()
        (directory/'flutter-fonts.log').unlink()
        with self.assertRaises((ValueError, OSError)):
            self.module.local_validation()

    def test_validation_calls_single_canonical_runner(self):
        self.built_bundle()
        arguments = list(map(str, self.validate_campaign()))
        self.assertIn(str(self.root/'tools/validate_project.ps1'), arguments)
        self.assertNotIn('-PlanOnly', arguments)

    def test_reparse_parent_is_rejected_before_output_write(self):
        original = Path.lstat
        def fake(path, *args, **kwargs):
            if path == self.root:
                return SimpleNamespace(st_mode=stat.S_IFDIR, st_file_attributes=0x400)
            return original(path, *args, **kwargs)
        with mock.patch.object(Path, 'lstat', fake):
            with self.assertRaises(RuntimeError):
                self.module.output_guard()

    def test_complete_synthetic_release_receipts_bind_to_current_binary(self):
        _, hashes = self.release_fixture()
        result = self.check_release()
        self.assertEqual(hashes['FuzeVPN-Android-v123-release-upload-signed.aab'], result['signed_aab_sha256'])

    def test_other_commit_tree_or_version_build_input_is_rejected(self):
        documents, _ = self.release_fixture()
        original = documents['build-inputs.json']
        for key, value in [('commit', 'b'*40), ('tree', 'b'*40), ('version', 'wrong'), ('version_code', 999)]:
            self.replace_document('build-inputs.json', {**original, key: value})
            with self.subTest(key=key), self.assertRaisesRegex(RuntimeError, 'Build inputs'):
                self.check_release()

    def test_wrong_unsigned_or_mapping_build_output_is_rejected(self):
        documents, _ = self.release_fixture()
        for field in ('unsigned_aab_sha256', 'mapping_sha256'):
            self.replace_document('build-output.json', {**documents['build-output.json'], field: '0'*64})
            with self.subTest(field=field), self.assertRaisesRegex(RuntimeError, 'Build output'):
                self.check_release()

    def test_qualification_from_another_commit_or_binary_is_rejected(self):
        documents, _ = self.release_fixture()
        original = documents['qualification-aab.json']
        self.replace_document('qualification-aab.json', {**original, 'commit': 'b'*40})
        with self.assertRaisesRegex(RuntimeError, 'Qualification belongs'):
            self.check_release()
        changed = json.loads(json.dumps(original))
        changed['artifacts'][0]['sha256'] = '0'*64
        self.replace_document('qualification-aab.json', changed)
        with self.assertRaisesRegex(RuntimeError, 'Qualified artifact'):
            self.check_release()
        changed = json.loads(json.dumps(original))
        changed['artifacts'][1]['kind'] = 'apk'
        self.replace_document('qualification-aab.json', changed)
        with self.assertRaisesRegex(RuntimeError, 'Qualified artifact'):
            self.check_release()

    def test_comparison_for_another_aab_is_rejected(self):
        documents, _ = self.release_fixture()
        self.replace_document('payload-comparison-vs-tested-apk.json', {**documents['payload-comparison-vs-tested-apk.json'], 'aab_sha256': '0'*64})
        with self.assertRaisesRegex(RuntimeError, 'another binary'):
            self.check_release()

    def test_source_association_from_another_commit_or_archive_is_rejected(self):
        documents, _ = self.release_fixture()
        for field, value in [('commit', 'b'*40), ('source_archive_sha256', '0'*64), ('derived_universal_apk_sha256', '0'*64)]:
            self.replace_document('bundle-source-association.json', {**documents['bundle-source-association.json'], field: value})
            with self.subTest(field=field), self.assertRaisesRegex(RuntimeError, 'Source association'):
                self.check_release()

    def test_empty_partial_or_duplicate_inventory_is_rejected(self):
        self.release_fixture()
        manifest = self.module.DELIVERY/'SHA256SUMS'
        original = manifest.read_text(encoding='ascii').splitlines(keepends=True)
        for value in ('', ''.join(original[:-1]), ''.join(original+[original[0]])):
            manifest.write_text(value, encoding='ascii')
            with self.subTest(inventory=value[:20]), self.assertRaisesRegex(RuntimeError, '[Ii]nventory'):
                self.check_release()

    def test_changed_binary_cannot_be_admitted_by_regenerated_inventory(self):
        self.release_fixture()
        (self.module.DELIVERY/'FuzeVPN-Android-v123-release-upload-signed.aab').write_bytes(b'other synthetic binary')
        manifest = self.module.DELIVERY/'SHA256SUMS'
        manifest.write_text(''.join(self.module.sha(self.module.DELIVERY/name)+'  '+name+'\n' for name in sorted(self.module.delivery_names())), encoding='ascii')
        with self.assertRaisesRegex(RuntimeError, 'Signing receipt'):
            self.check_release()

    def test_interrupted_export_without_completion_marker_is_rejected(self):
        self.release_fixture()
        (self.module.REPORT/'source-export.complete.json').unlink()
        with self.assertRaises(FileNotFoundError):
            self.check_release()

    def test_unexpected_private_delivery_file_is_rejected_before_hashing(self):
        self.release_fixture()
        (self.module.DELIVERY/'unexpected.p12').write_bytes(b'synthetic prohibited extension')
        with mock.patch.object(self.module, 'sha', side_effect=AssertionError('must not hash unknown files')):
            with self.assertRaisesRegex(RuntimeError, 'missing or unexpected'):
                self.check_release()

    def test_streaming_sha_does_not_require_python311_file_digest(self):
        source = self.root/'synthetic.bin'
        source.write_bytes(b'synthetic')
        with mock.patch.object(hashlib, 'file_digest', side_effect=AssertionError('not available on Python 3.10'), create=True):
            self.assertEqual(hashlib.sha256(b'synthetic').hexdigest(), self.module.sha(source))

def git_environment():
    return {key: value for key, value in os.environ.items() if not key.upper().startswith('GIT_')}


class SourceGuardRepositoryTest(unittest.TestCase):
    """A real repository: what `git status --porcelain` alone does not show must refuse the source."""
    def setUp(self):
        self.module = load('release_aab_safe')
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name).resolve()
        files = {'.gitignore': 'build/\n.dart_tool/\n__pycache__/\n*.pem\nandroid/local.properties\n',
                 'pubspec.yaml': 'version: 1.2.3+123\n', 'lib/main.dart': 'void main() {}\n',
                 'assets/list.txt': 'reviewed\n', 'tools/check.py': 'print(1)\n', 'android/build.gradle.kts': '\n'}
        for name, text in files.items():
            (self.root/name).parent.mkdir(parents=True, exist_ok=True)
            (self.root/name).write_text(text, encoding='utf-8', newline='\n')
        for args in (('init', '--quiet'), ('add', '.'), ('commit', '--quiet', '-m', 'fixture'),
                     ('remote', 'add', 'origin', 'https://example.invalid/repository.git')):
            self.git(*args)
        self.module.REPO, self.module.ENV = self.root, git_environment()
        self.module.PIN = self.git('rev-parse', 'HEAD')
        self.module.VERSION_NAME, self.module.VERSION_CODE = '1.2.3', 123
        self.module.CONFIG = {'source_commit': self.module.PIN, 'source_repository': 'https://example.invalid/repository.git'}

    def git(self, *args):
        return subprocess.check_output(['git', '-c', 'user.name=Fixture', '-c', 'user.email=fixture@example.invalid',
                                        '-c', 'commit.gpgsign=false', '-c', 'core.autocrlf=false', '-c', 'core.fsmonitor=false', *args],
                                       cwd=self.root, env=git_environment(), encoding='utf-8').strip()

    def write(self, name, text):
        (self.root/name).parent.mkdir(parents=True, exist_ok=True)
        (self.root/name).write_text(text, encoding='utf-8')

    def test_build_outputs_are_accepted_and_operator_git_variables_ignored(self):
        for name in ('build/app/outputs/app.apk', '.dart_tool/package_config.json', 'tools/__pycache__/check.pyc', 'android/local.properties'):
            self.write(name, 'output')
        self.module.ENV['GIT_DIR'] = str(self.root/'missing-repository')
        self.module.ENV['GIT_INDEX_FILE'] = str(self.root/'missing-index')
        self.module.source_guard()

    def test_flagged_tracked_change_is_refused_although_git_status_is_empty(self):
        for flag in ('--skip-worktree', '--assume-unchanged'):
            with self.subTest(flag=flag):
                self.git('update-index', flag, 'lib/main.dart')
                self.write('lib/main.dart', 'void main() { unreviewed(); }\n')
                self.assertEqual('', self.git('status', '--porcelain'))
                with self.assertRaisesRegex(RuntimeError, 'skip-worktree, assume-unchanged'):
                    self.module.source_guard()
                self.git('update-index', flag.replace('--', '--no-', 1), 'lib/main.dart')
                self.git('checkout', '--', 'lib/main.dart')
        self.module.source_guard()

    def test_ignored_file_inside_a_source_input_is_refused(self):
        for name in ('assets/extra.pem', 'lib/build/generated.dart', 'assets/__pycache__/x.pyc'):
            with self.subTest(name=name):
                self.write(name, 'unreviewed')
                self.assertEqual('', self.git('status', '--porcelain'))
                with self.assertRaisesRegex(RuntimeError, 'Ignored files outside the build outputs'):
                    self.module.source_guard()
                (self.root/name).unlink()

    def test_untracked_file_is_refused_whatever_the_status_configuration(self):
        self.git('config', 'status.showUntrackedFiles', 'no')
        self.write('lib/extra.dart', 'void extra() {}\n')
        self.assertEqual('', self.git('status', '--porcelain'))
        with self.assertRaisesRegex(RuntimeError, 'Source is not clean'):
            self.module.source_guard()

    def test_gradle_user_home_accepts_its_caches_and_reviewed_init_scripts_only(self):
        # git status shows .gradle/ (GRADLE_USER_HOME) as one ignored folder whatever it holds.
        self.write('.gitignore', (self.root/'.gitignore').read_text(encoding='utf-8') + '.gradle/\n')
        self.write('tools/gradle/keep-offline-caches.gradle', 'beforeSettings { }\n')
        self.git('add', '.')
        self.git('commit', '--quiet', '-m', 'reviewed init script')
        self.module.PIN = self.module.CONFIG['source_commit'] = self.git('rev-parse', 'HEAD')
        reviewed = (self.root/'tools/gradle/keep-offline-caches.gradle').read_bytes()
        for name in ('caches/build-cache-1/0a1b2c', 'wrapper/dists/fuzevpn-gradle-9.8.2/gradle-9.8.2/init.d/readme.txt'):
            self.write('.gradle/'+name, 'reused trusted input')
        (self.root/'.gradle/init.d').mkdir()
        (self.root/'.gradle/init.d/keep-offline-caches.gradle').write_bytes(reviewed)
        self.module.source_guard()
        self.module.gradle_user_home_guard()  # Caches, distribution and a copy of the reviewed script.
        refused = {'gradle.properties': b'org.gradle.dependency.verification=off\n', 'init.gradle': reviewed,
                   'init.gradle.kts': reviewed, 'init.d/changed.gradle': reviewed + b'\n',
                   'init.d/unreviewed.init.gradle.kts': b'beforeSettings { println("unreviewed") }\n',
                   'init.d/not-a-script.gradle': (self.root/'lib/main.dart').read_bytes(), 'init.d/nested/': None}
        for name, data in refused.items():
            with self.subTest(name=name):
                path = self.root/'.gradle'/name
                if data is None:
                    path.mkdir()
                else:
                    path.write_bytes(data)
                self.module.source_guard()  # Unseen by git status.
                with self.assertRaises(RuntimeError) as refused_by:
                    self.module.gradle_user_home_guard()
                self.assertTrue(str(refused_by.exception).endswith(': .gradle/' + name.rstrip('/')), str(refused_by.exception))
                if data is None:
                    path.rmdir()
                else:
                    path.unlink()
        self.module.gradle_user_home_guard()


class GitHubApkReleaseTest(unittest.TestCase):
    """Synthetic per-ABI APK campaign: no build, signing tool, device or network."""
    CERTIFICATE = 'ab'*32
    ABIS = ('arm64-v8a', 'armeabi-v7a', 'x86_64')

    def setUp(self):
        self.fixture = MaintainedReleaseTest()
        self.fixture.setUp()
        self.addCleanup(self.fixture.doCleanups)
        self.module, self.root = self.fixture.module, self.fixture.root
        self.module.CONFIG.update(android_sdk='sdk', flutter_root='flutter', java_home='java')
        self.module.FLUTTER = Path('flutter/bin/flutter.bat')
        colons = ':'.join(self.CERTIFICATE[i:i+2] for i in range(0, 64, 2)).upper()
        self.write_guides(colons, self.CERTIFICATE)
        self.commands, self.variant = [], {}

    def write_guides(self, colons, digest, french=None):
        (self.root/'docs').mkdir(exist_ok=True)
        for name, value in (('APK.md', digest), ('APK.fr.md', french or digest)):
            (self.root/'docs'/name).write_text(f'```\n{colons}\n```\n`Signer #1 certificate SHA-256 digest: {value}`.\n', encoding='utf-8')

    @staticmethod
    def apk(path, entries):
        with zipfile.ZipFile(path, 'w') as archive:
            for name, data in entries.items():
                archive.writestr(name, data)

    @staticmethod
    def payload(abi):
        """A release APK's entries: dex and the reviewed native libraries of one ABI."""
        names = ('libapp.so', 'libc++_shared.so', 'libflutter.so', 'libfuzevpn_openvpn.so', 'libwg-go.so')
        return {'classes.dex': b'dex', **{f'lib/{abi}/{name}': (abi + name).encode() for name in names}}

    def badging(self, abi):
        return (f"package: name='com.fuzevpn' versionCode='123' versionName='1.2.3' platformBuildVersionName='16'\n"
                f"sdkVersion:'26'\nnative-code: '{abi}'\n")

    def apksigner(self):
        return ('Verifies\nVerified using v1 scheme (JAR signing): false\nVerified using v2 scheme (APK Signature Scheme v2): true\n'
                'Verified using v3 scheme (APK Signature Scheme v3): true\nNumber of signers: 1\n'
                f'Signer #1 certificate DN: CN=Fixture\nSigner #1 certificate SHA-256 digest: {self.CERTIFICATE}\n')

    def fake_run(self, name, args, cwd=None, extra_env=None):
        """Stands in for each external command and writes the log it would leave."""
        args = list(map(str, args))
        self.commands.append((name, args))
        abi = next((abi for abi in self.ABIS if name.endswith(abi)), None)
        text = 'synthetic'
        if name.startswith('build-apk-'):
            if self.variant.get('no-output') != abi:
                outputs = self.root/'build/app/outputs'
                (outputs/'flutter-apk').mkdir(parents=True, exist_ok=True)
                (outputs/'mapping/release').mkdir(parents=True, exist_ok=True)
                self.apk(outputs/'flutter-apk/app-release.apk', {**self.payload(abi), **self.variant.get('built-entries', {})})
                (outputs/'mapping/release/mapping.txt').write_text('mapping ' + abi, encoding='utf-8')
        elif name.startswith('aapt2-badging-'):
            text = self.variant.get('badging', self.badging)(abi)
        elif name.startswith('apksigner-verify-'):
            text = self.variant.get('apksigner', lambda value: value)(self.apksigner())
        elif name.startswith('sign-apk-'):
            unsigned, signed = Path(args[args.index('--input')+1]), Path(args[args.index('--output')+1])
            with zipfile.ZipFile(unsigned) as archive:
                entries = {item: archive.read(item) for item in archive.namelist()}
            entries.update(self.variant.get('signed-entries', {}))
            self.apk(signed, entries)
            if abi in self.variant.get('side-file', {}):
                # apksigner with default v4 signing leaves <output>.idsig beside the APK.
                (signed.parent/self.variant['side-file'][abi]).write_bytes(b'v4 signature')
            receipt = {'kind': 'apk', 'status': 'PASS', 'signature_verified': True, 'payload_unchanged': True,
                       'input': str(unsigned), 'output': str(signed), 'unsigned_sha256': self.module.sha(unsigned),
                       'signed_sha256': self.module.sha(signed), 'bytes': signed.stat().st_size, 'certificate_sha256': self.CERTIFICATE}
            receipt.update(self.variant.get('receipt', {}))
            (self.module.REPORT/(signed.name+'.signature.json')).write_text(json.dumps(receipt), encoding='utf-8')
        elif name == 'source-export':
            Path(args[args.index('--output')+1]).write_bytes(b'synthetic sources')
        (self.module.REPORT/(name+'.txt')).write_text(text, encoding='utf-8')

    def built(self):
        """REPORT after apk-build: one unsigned APK per ABI and its receipt."""
        self.fixture.build_receipts('apk', self.ABIS)
        apks = {}
        for abi in self.ABIS:
            unsigned = self.module.REPORT/f'FuzeVPN-1.2.3-{abi}-unsigned.apk'
            mapping = self.module.REPORT/f'FuzeVPN-1.2.3-{abi}-mapping.txt'
            self.apk(unsigned, {**self.payload(abi), **self.variant.get('built-entries', {})})
            mapping.write_text('mapping ' + abi, encoding='utf-8')
            apks[abi] = {'unsigned': unsigned.name, 'unsigned_sha256': self.module.sha(unsigned),
                         'mapping': mapping.name, 'mapping_sha256': self.module.sha(mapping)}
        (self.module.REPORT/'apk-build-output.json').write_text(json.dumps({'apks': apks, 'source_clean': True}), encoding='utf-8')
        return apks

    def validated_build(self):
        apks = self.built()
        self.fixture.validate_campaign()
        return apks

    def sign(self):
        with (mock.patch.object(self.module, 'source_guard'), mock.patch.object(self.module, 'git', return_value='c'*40),
              mock.patch.object(self.module, 'run', side_effect=self.fake_run),
              contextlib.redirect_stdout(io.StringIO())):
            self.module.apk_sign()

    def test_apk_build_runs_one_release_build_per_abi_from_the_pinned_source(self):
        shutil.rmtree(self.module.REPORT)
        shutil.rmtree(self.module.DELIVERY)
        (self.root/'android').mkdir(exist_ok=True)
        with (mock.patch.object(self.module, 'source_guard') as guard, mock.patch.object(self.module, 'git', return_value='c'*40),
              mock.patch.object(self.module, 'run', side_effect=self.fake_run)):
            self.module.apk_build()
        builds = [args for name, args in self.commands if name.startswith('build-apk-')]
        self.assertEqual([[str(self.module.FLUTTER), 'build', 'apk', '--release', '--no-pub',
                           '--target-platform', target, '--android-project-arg=fuzevpn.usePatchedWireGuardAar=true']
                          for target in ('android-arm64', 'android-arm', 'android-x64')], builds)
        integrity = next(args for name, args in self.commands if name == 'source-integrity')
        self.assertEqual(['--check', '--commit', 'a'*40], integrity[-3:])
        # Offline, and refused rather than re-resolved when pubspec.lock no longer matches pubspec.yaml.
        pub = next(args for name, args in self.commands if name == 'pub-get')
        self.assertEqual([str(self.module.FLUTTER), 'pub', 'get', '--offline', '--enforce-lockfile'], pub)
        self.assertGreaterEqual(guard.call_count, 4)  # before the campaign and after each build
        output = json.loads((self.module.REPORT/'apk-build-output.json').read_text(encoding='utf-8'))
        self.assertEqual(set(self.ABIS), set(output['apks']))
        self.assertEqual(3, len({record['unsigned_sha256'] for record in output['apks'].values()}))
        inputs = json.loads((self.module.REPORT/'build-inputs.json').read_text(encoding='utf-8'))
        self.assertEqual(('apk', list(self.ABIS)), (inputs['mode'], inputs['abis']))

    def test_apk_build_never_reuses_the_previous_abi_output(self):
        shutil.rmtree(self.module.REPORT)
        shutil.rmtree(self.module.DELIVERY)
        (self.root/'android').mkdir(exist_ok=True)
        self.variant['no-output'] = 'armeabi-v7a'
        with (mock.patch.object(self.module, 'source_guard'), mock.patch.object(self.module, 'git', return_value='c'*40),
              mock.patch.object(self.module, 'run', side_effect=self.fake_run)):
            with self.assertRaises(FileNotFoundError):
                self.module.apk_build()
        self.assertFalse((self.module.REPORT/'FuzeVPN-1.2.3-armeabi-v7a-unsigned.apk').exists())
        self.assertFalse((self.module.REPORT/'apk-build-output.json').exists())

    def test_apk_sign_verifies_each_apk_independently_of_the_signer(self):
        self.validated_build()
        self.sign()
        qualification = json.loads((self.module.REPORT/'qualification-apk.json').read_text(encoding='utf-8'))
        self.assertEqual(('PASS', self.CERTIFICATE), (qualification['status'], qualification['certificate_sha256']))
        self.assertEqual(list(self.ABIS), [row['abi'] for row in qualification['artifacts']])
        commands = dict(self.commands)
        for abi in self.ABIS:
            signed = str(self.module.DELIVERY/f'FuzeVPN-1.2.3-{abi}.apk')
            self.assertIn('--kind', commands['sign-apk-'+abi])
            self.assertEqual('apk', commands['sign-apk-'+abi][commands['sign-apk-'+abi].index('--kind')+1])
            self.assertEqual(['verify', '--verbose', '--print-certs', signed], commands['apksigner-verify-'+abi][1:])
            self.assertEqual(['-c', '-P', '16', '4', signed], commands['zipalign-'+abi][1:])

    def test_apk_no_signature_without_validation_or_with_an_inconsistent_campaign(self):
        apks = self.built()
        with self.assertRaisesRegex(RuntimeError, 'coverage is missing'):
            self.sign()
        self.fixture.validate_campaign()
        report = self.module.REPORT
        for name, changes, message in (
                ('build-inputs.json', {'abis': ['arm64-v8a']}, 'Build inputs'),
                ('project-validation.coverage.json', {'proof': []}, 'coverage changed'),
                ('project-validation.coverage.json', {'checks': {}}, 'coverage changed'),
                ('project-validation.result.json', {'exit_code': 1}, 'Required command failed'),
                ('build-apk-x86_64.result.json', {'exit_code': 1}, 'Required command failed')):
            with self.subTest(name=name):
                original = (report/name).read_bytes()
                self.fixture.replace_document(name, {**json.loads(original), **changes})
                with self.assertRaisesRegex(RuntimeError, message):
                    self.sign()
                (report/name).write_bytes(original)
        (report/apks['x86_64']['mapping']).write_text('stale mapping', encoding='utf-8')
        with self.assertRaisesRegex(RuntimeError, 'R8 mapping changed'):
            self.sign()
        self.assertEqual([], self.commands)
        self.assertFalse((report/'qualification-apk.json').exists())

    def test_apk_sign_refuses_any_signature_version_abi_or_payload_difference(self):
        other = 'cd'*32
        variants = {
            'second signer': {'apksigner': lambda text: text.replace('signers: 1', 'signers: 2') + f'Signer #2 certificate SHA-256 digest: {other}\n'},
            'other certificate': {'apksigner': lambda text: text.replace(self.CERTIFICATE, other)},
            'no v3 signature': {'apksigner': lambda text: text.replace('v3): true', 'v3): false')},
            'not verified': {'apksigner': lambda text: text.replace('Verifies\n', 'DOES NOT VERIFY\n')},
            'receipt of another certificate': {'receipt': {'certificate_sha256': other}},
            'receipt of a bundle': {'receipt': {'kind': 'aab'}},
            'receipt of another input': {'receipt': {'unsigned_sha256': '0'*64}},
            'other version code': {'badging': lambda abi: self.badging(abi).replace("versionCode='123'", "versionCode='124'")},
            'two ABIs': {'badging': lambda abi: self.badging(abi).replace(f"'{abi}'", f"'{abi}' 'x86'")},
            'alternative ABI': {'badging': lambda abi: self.badging(abi) + "alt-native-code: 'x86'\n"},
            'debuggable': {'badging': lambda abi: self.badging(abi) + 'application-debuggable\n'},
            'test only': {'badging': lambda abi: self.badging(abi) + "testOnly='-1'\n"},
            'changed payload': {'signed-entries': {'classes.dex': b'other dex'}},
            'added entry': {'signed-entries': {'assets/extra.bin': b'unreviewed'}},
        }
        for label, variant in variants.items():
            with self.subTest(label):
                for directory in (self.module.REPORT, self.module.DELIVERY):
                    shutil.rmtree(directory)
                    directory.mkdir()
                self.validated_build()
                self.variant = variant
                with self.assertRaises(RuntimeError):
                    self.sign()
                self.assertFalse((self.module.REPORT/'qualification-apk.json').exists())
        for directory in (self.module.REPORT, self.module.DELIVERY):
            shutil.rmtree(directory)
            directory.mkdir()
        self.variant = {}
        self.commands.clear()
        apks = self.validated_build()
        unsigned = self.module.REPORT/apks['x86_64']['unsigned']
        unsigned.write_bytes(unsigned.read_bytes() + b'changed')
        with self.assertRaisesRegex(RuntimeError, 'changed after its build'):
            self.sign()
        self.assertEqual([], self.commands, 'a stale final ABI must prevent all signatures')

    def test_apk_sign_refuses_a_signer_side_file_right_after_signing(self):
        for abi in self.ABIS:
            with self.subTest(abi):
                for directory in (self.module.REPORT, self.module.DELIVERY):
                    shutil.rmtree(directory)
                    directory.mkdir()
                self.validated_build()
                self.commands.clear()
                idsig = f'FuzeVPN-1.2.3-{abi}.apk.idsig'
                self.variant = {'side-file': {abi: idsig}}
                with self.assertRaises(RuntimeError) as refused:
                    self.sign()
                self.assertIn('other than the signed APKs', str(refused.exception))
                self.assertTrue(str(refused.exception).endswith(': ' + idsig))
                # Nothing runs after this signing call; no qualification or inventory exists.
                self.assertEqual('sign-apk-' + abi, self.commands[-1][0])
                self.assertFalse((self.module.REPORT/'qualification-apk.json').exists())
                self.assertFalse((self.module.DELIVERY/'SHA256SUMS.txt').exists())

    def test_apk_export_refuses_a_stray_delivery_file_before_any_receipt(self):
        self.validated_build()
        self.sign()
        stray = self.module.DELIVERY/'notes.txt'
        stray.write_text('operator note', encoding='utf-8')
        self.commands.clear()
        with (mock.patch.object(self.module, 'source_guard'), mock.patch.object(self.module, 'git', return_value='c'*40),
              mock.patch.object(self.module, 'run', side_effect=self.fake_run)):
            with self.assertRaisesRegex(RuntimeError, 'other than the signed APKs.*notes.txt'):
                self.module.apk_export()
            self.assertEqual([], self.commands)
            self.assertFalse((self.module.REPORT/'apk-source-association.json').exists())
            self.assertFalse((self.module.DELIVERY/'SHA256SUMS.txt').exists())
            # Nothing exclusive was written: removing the file lets the stage run again.
            stray.unlink()
            self.module.apk_export()
        inventory = (self.module.DELIVERY/'SHA256SUMS.txt').read_text(encoding='ascii')
        self.assertEqual(self.module.apk_delivery_names(), {line.split('  ')[1] for line in inventory.splitlines()})

    def test_apk_native_libraries_are_exactly_the_reviewed_set_of_its_abi(self):
        path = self.root/'native.apk'
        self.apk(path, self.payload('arm64-v8a'))
        self.assertEqual(['libapp.so', 'libc++_shared.so', 'libflutter.so', 'libfuzevpn_openvpn.so', 'libwg-go.so'],
                         self.module.apk_native_libraries(path, 'arm64-v8a'))
        without = {k: v for k, v in self.payload('arm64-v8a').items() if not k.endswith('libwg-go.so')}
        for label, entries in {'WireGuard runtime missing': without,
                               'wireguard-tools executable': {**self.payload('arm64-v8a'), 'lib/arm64-v8a/libwg.so': b'gpl'},
                               'wg-quick executable': {**self.payload('arm64-v8a'), 'lib/arm64-v8a/libwg-quick.so': b'gpl'},
                               'unreviewed library': {**self.payload('arm64-v8a'), 'lib/arm64-v8a/libextra.so': b'x'},
                               'another ABI': {**self.payload('arm64-v8a'), 'lib/x86_64/libapp.so': b'x'},
                               'library outside lib/': {**self.payload('arm64-v8a'), 'assets/loader.so': b'x'}}.items():
            with self.subTest(label):
                self.apk(path, entries)
                with self.assertRaisesRegex(RuntimeError, 'native libraries differ'):
                    self.module.apk_native_libraries(path, 'arm64-v8a')
        self.apk(path, self.payload('armeabi-v7a'))
        with self.assertRaisesRegex(RuntimeError, 'native libraries differ'):
            self.module.apk_native_libraries(path, 'arm64-v8a')

    def test_apk_build_and_sign_refuse_unreviewed_native_libraries(self):
        shutil.rmtree(self.module.REPORT)
        shutil.rmtree(self.module.DELIVERY)
        (self.root/'android').mkdir(exist_ok=True)
        self.variant = {'built-entries': {'lib/x86_64/libwg.so': b'wireguard-tools'}}
        with (mock.patch.object(self.module, 'source_guard'), mock.patch.object(self.module, 'git', return_value='c'*40),
              mock.patch.object(self.module, 'run', side_effect=self.fake_run)):
            with self.assertRaisesRegex(RuntimeError, 'native libraries differ'):
                self.module.apk_build()
        self.assertFalse((self.module.REPORT/'apk-build-output.json').exists())
        self.validated_build()
        with self.assertRaisesRegex(RuntimeError, 'native libraries differ'):
            self.sign()
        self.assertFalse((self.module.REPORT/'qualification-apk.json').exists())

    def test_release_builds_refuse_earlier_build_outputs_before_any_action(self):
        shutil.rmtree(self.module.REPORT)
        shutil.rmtree(self.module.DELIVERY)
        for output in ('build', 'android/app/.cxx', '.dart_tool/flutter_build'):
            path = self.root/output/'earlier/stale.o'
            path.parent.mkdir(parents=True)
            path.write_bytes(b'earlier build')
            for stage in ('build', 'apk_build'):
                with self.subTest(output=output, stage=stage), mock.patch.object(self.module, 'source_guard'), \
                        mock.patch.object(subprocess, 'run', side_effect=AssertionError('external action')):
                    with self.assertRaises(RuntimeError) as refused:
                        getattr(self.module, stage)()
                    self.assertEqual('Remove earlier build outputs before a release build: ' + output, str(refused.exception))
                    self.assertFalse(self.module.REPORT.exists())
            shutil.rmtree(self.root/output)
        # Pub's package configuration and isolated cache under .dart_tool stay usable.
        (self.root/'.dart_tool/package_config.json').write_text('{}', encoding='utf-8')
        with mock.patch.object(self.module, 'source_guard'), mock.patch.object(self.module, 'git', return_value='c'*40), \
                mock.patch.object(self.module, 'run'):
            self.module.prepare_build('synthetic', mode='apk')
        self.assertTrue((self.module.REPORT/'build-inputs.json').is_file())

    def test_release_stages_refuse_gradle_user_home_configuration_before_any_action(self):
        # .gradle/ is the campaign's GRADLE_USER_HOME, one ignored folder for git status. Its gradle.properties
        # and init scripts would configure every Gradle build of the campaign (dependency verification, caches).
        shutil.rmtree(self.module.REPORT)
        shutil.rmtree(self.module.DELIVERY)
        for reused in ('caches/build-cache-1/0a1b2c', 'wrapper/dists/fuzevpn-gradle-9.8.2/gradle-9.8.2/init.d/readme.txt'):
            (self.root/'.gradle'/reused).parent.mkdir(parents=True, exist_ok=True)
            (self.root/'.gradle'/reused).write_bytes(b'reused trusted input')
        (self.root/'.gradle/init.d').mkdir()  # Empty: nothing to compare with the commit.
        for name in self.module.GRADLE_USER_HOME_CONFIGURATION:
            (self.root/'.gradle'/name).write_text('org.gradle.dependency.verification=off\n', encoding='utf-8')
            for stage in ('build', 'apk_build', 'validate'):
                with self.subTest(name=name, stage=stage), mock.patch.object(self.module, 'source_guard'), \
                        mock.patch.object(self.module, 'git', side_effect=AssertionError('git')), \
                        mock.patch.object(self.module, 'run', side_effect=AssertionError('external action')), \
                        mock.patch.object(subprocess, 'run', side_effect=AssertionError('external action')):
                    with self.assertRaises(RuntimeError) as refused:
                        getattr(self.module, stage)()
                    self.assertEqual('Gradle user home configuration would apply to the release build; remove it: .gradle/' + name,
                                     str(refused.exception))
                    self.assertFalse(self.module.REPORT.exists())
            (self.root/'.gradle'/name).unlink()
        # Its caches and Gradle distribution are reused as trusted build inputs.
        with mock.patch.object(self.module, 'source_guard'), mock.patch.object(self.module, 'git', return_value='c'*40), \
                mock.patch.object(self.module, 'run'):
            self.module.prepare_build('synthetic', mode='apk')
        self.assertTrue((self.module.REPORT/'build-inputs.json').is_file())

    def campaign(self):
        """A complete synthetic APK campaign up to the export marker."""
        apks = self.validated_build()
        self.sign()
        with (mock.patch.object(self.module, 'source_guard'), mock.patch.object(self.module, 'git', return_value='c'*40),
              mock.patch.object(self.module, 'run', side_effect=self.fake_run)):
            self.module.apk_export()
        return apks

    def evidence(self):
        with mock.patch.object(self.module, 'git', return_value='c'*40):
            return self.module.apk_release_evidence()

    def test_apk_export_binds_sources_to_the_commit_and_lists_every_file(self):
        self.campaign()
        export = dict(self.commands)['source-export']
        self.assertEqual(['--commit', 'a'*40], export[export.index('--commit'):export.index('--commit')+2])
        self.assertEqual([str(self.module.DELIVERY/f'FuzeVPN-1.2.3-{abi}.apk') for abi in self.ABIS],
                         [export[index+1] for index, value in enumerate(export) if value == '--apk'])
        inventory = (self.module.DELIVERY/'SHA256SUMS.txt').read_bytes()
        self.assertNotIn(b'\r', inventory)
        self.assertEqual(sorted(self.module.apk_delivery_names()), [line.split('  ')[1] for line in inventory.decode().splitlines()])
        self.assertEqual(self.module.apk_delivery_names(), set(self.evidence()['hashes']))

    def test_apk_evidence_refuses_another_binary_campaign_or_certificate(self):
        self.campaign()
        self.evidence()
        report = self.module.REPORT
        for name, change, message in [
            ('build-inputs.json', {'mode': 'aab'}, 'Build inputs'),
            ('build-inputs.json', {'abis': ['arm64-v8a']}, 'Build inputs'),
            ('qualification-apk.json', {'certificate_sha256': 'cd'*32}, 'Qualification belongs'),
            ('apk-source-association.json', {'apks': {}}, 'Source association'),
            ('apk-source-export.complete.json', {'tree': 'b'*40}, 'Source export')]:
            original = (report/name).read_text(encoding='utf-8')
            (report/name).write_text(json.dumps({**json.loads(original), **change}), encoding='utf-8')
            with self.subTest(name=name, change=change), self.assertRaisesRegex(RuntimeError, message):
                self.evidence()
            (report/name).write_text(original, encoding='utf-8')
        mapping = report/'FuzeVPN-1.2.3-armeabi-v7a-mapping.txt'
        mapping.write_text('replaced mapping', encoding='utf-8')
        with self.assertRaisesRegex(RuntimeError, 'R8 mapping changed: armeabi-v7a'):
            self.evidence()
        mapping.write_text('mapping armeabi-v7a', encoding='utf-8')
        qualification = (report/'qualification-apk.json').read_text(encoding='utf-8')
        rows = json.loads(qualification)
        rows['artifacts'][0]['native_libraries'] = ['libapp.so']
        (report/'qualification-apk.json').write_text(json.dumps(rows), encoding='utf-8')
        with self.assertRaisesRegex(RuntimeError, 'Qualified APK differs'):
            self.evidence()
        (report/'qualification-apk.json').write_text(qualification, encoding='utf-8')
        self.evidence()
        signed = self.module.DELIVERY/'FuzeVPN-1.2.3-x86_64.apk'
        original = signed.read_bytes()
        signed.write_bytes(original + b'replaced')
        inventory = self.module.DELIVERY/'SHA256SUMS.txt'
        sums = inventory.read_text(encoding='ascii')
        inventory.write_text(''.join(self.module.sha(self.module.DELIVERY/name)+'  '+name+'\n' for name in sorted(self.module.apk_delivery_names())), encoding='ascii')
        with self.assertRaisesRegex(RuntimeError, 'Signing receipt differs'):
            self.evidence()
        signed.write_bytes(original)
        inventory.write_text(sums, encoding='ascii')
        (self.module.DELIVERY/'unexpected.apk').write_bytes(b'synthetic')
        with self.assertRaisesRegex(RuntimeError, 'missing or unexpected'):
            self.evidence()
        (self.module.DELIVERY/'unexpected.apk').unlink()
        (report/'apk-source-export.complete.json').unlink()
        with self.assertRaises(FileNotFoundError):
            self.evidence()

    def test_bundle_evidence_refuses_apk_campaign_inputs(self):
        documents, _ = self.fixture.release_fixture()
        self.fixture.replace_document('build-inputs.json', {**documents['build-inputs.json'], 'mode': 'apk'})
        with self.assertRaisesRegex(RuntimeError, 'Build inputs'):
            self.fixture.check_release()

    def test_apk_finalize_requires_every_receipt_and_writes_a_local_pass(self):
        checked = []
        validation = {'scope': 'synthetic', 'checks': {'fixture': True}}
        evidence = {'tree': 'c'*40, 'hashes': {'FuzeVPN-1.2.3-arm64-v8a.apk': 'e'*64}, 'certificate_sha256': self.CERTIFICATE,
                    'qualification': {'checks': [{'status': 'PASS'}], 'limitations': ['synthetic']}}
        (self.module.REPORT/'project-validation.coverage.json').write_text(json.dumps({'status': 'PASS', 'commit': 'a'*40, 'checks': validation['checks'], 'proof': []}), encoding='utf-8')

        def receipt(name):
            checked.append(name)
            if name == self.variant.get('failed'):
                raise RuntimeError('Required command failed: ' + name)
            return {'name': name, 'exit_code': 0}
        for failed in ('zipalign-x86_64', None):
            self.variant = {'failed': failed}
            checked.clear()
            with (mock.patch.object(self.module, 'source_guard'), mock.patch.object(self.module, 'public_tag_guard'),
                  mock.patch.object(self.module, 'apk_release_evidence', return_value=evidence),
                  mock.patch.object(self.module, 'success_receipt', side_effect=receipt),
                  mock.patch.object(self.module, 'local_validation', return_value=(validation, [])),
                  mock.patch.object(subprocess, 'run', side_effect=AssertionError('external action')),
                  contextlib.redirect_stdout(io.StringIO())):
                if failed:
                    with self.assertRaisesRegex(RuntimeError, failed):
                        self.module.apk_finalize()
                    self.assertFalse((self.module.REPORT/'release-validation.json').exists())
                else:
                    self.module.apk_finalize()
        for abi in self.ABIS:
            for step in ('build-apk-', 'aapt2-badging-unsigned-', 'sign-apk-', 'apksigner-verify-', 'zipalign-', 'aapt2-badging-signed-'):
                self.assertIn(step + abi, checked)
        record = json.loads((self.module.REPORT/'release-validation.json').read_text(encoding='utf-8'))
        self.assertEqual(('PASS', 'github-apk', False), (record['status'], record['kind'], record['github_upload']))

    def test_apk_certificate_is_the_one_both_published_guides_state(self):
        colons = ':'.join(self.CERTIFICATE[i:i+2] for i in range(0, 64, 2)).upper()
        self.assertEqual(self.CERTIFICATE, self.module.apk_certificate())
        for label, arguments in {'guides disagree': (colons, self.CERTIFICATE, 'cd'*32),
                                 'colon form differs': (colons.replace('AB', 'CD', 1), self.CERTIFICATE)}.items():
            with self.subTest(label):
                self.write_guides(*arguments)
                with self.assertRaises(RuntimeError):
                    self.module.apk_certificate()
        self.module.REPO = TOOLS.parent
        self.assertEqual('f6f856a1a5cd9e1041eb84a8757ed6e6c3b746391848dae99cfa930fc2c993e3', self.module.apk_certificate())

    def test_development_guide_states_the_reviewed_libraries_and_earlier_outputs(self):
        guide = ' '.join((TOOLS.parent/'docs/DEVELOPMENT.md').read_text(encoding='utf-8').split())
        section = guide[guide.index('## Construire les APK'):guide.index("### Construire l'App Bundle")]
        for library in self.module.APK_NATIVE_LIBRARIES:
            self.assertIn(f'`{library}`', section)
        for output in self.module.STALE_BUILD_OUTPUTS:
            self.assertIn(f'`{output}/`', section)
        for name in self.module.GRADLE_USER_HOME_CONFIGURATION + ('init.d/',):
            self.assertIn(f'`{name}`', section)

    def test_apk_stages_are_selected_from_the_command_line(self):
        for stage in ('apk-build', 'apk-sign', 'apk-export', 'apk-finalize'):
            function = stage.replace('-', '_')
            with self.subTest(stage=stage), mock.patch.object(self.module, 'configure'), \
                    mock.patch.object(self.module, 'source_guard'), mock.patch.object(self.module, function) as selected:
                self.module.main([stage, '--kit', 'kit', '--run-name', 'run', '--expected-commit', 'a'*40])
                selected.assert_called_once_with()


class EvidenceSnapshotTest(unittest.TestCase):
    def setUp(self):
        self.module = load('archive_evidence')
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.source = self.root/'approved-report.json'
        self.source.write_bytes(b'{"synthetic": true}\n')
        self.output = self.root/'snapshots'
        self.output.mkdir()
        self.digest = hashlib.sha256(self.source.read_bytes()).hexdigest()

    def test_exact_snapshot_is_new_and_receipt_contains_no_host_path(self):
        first, receipt = self.module.snapshot(self.source, self.output, self.digest, 'fixture')
        second, _ = self.module.snapshot(self.source, self.output, self.digest, 'fixture')
        self.assertNotEqual(first, second)
        self.assertEqual(self.source.read_bytes(), (first/self.source.name).read_bytes())
        self.assertEqual(self.digest, receipt['sha256'])
        self.assertNotIn(str(self.root), (first/'RECEIPT.json').read_text(encoding='utf-8'))

    def test_changed_historical_bytes_are_refused_without_touching_prior_snapshots(self):
        sentinel = self.output/'previous-evidence.txt'
        sentinel.write_text('preserve', encoding='utf-8')
        with self.assertRaises(ValueError):
            self.module.snapshot(self.source, self.output, '0'*64, 'fixture')
        self.assertEqual([sentinel], list(self.output.iterdir()))
        self.assertTrue(self.source.is_file())

    def test_secret_or_unsupported_paths_are_rejected_before_read(self):
        with mock.patch.object(Path, 'open', side_effect=AssertionError('must not read')):
            with self.assertRaises(ValueError):
                self.module.snapshot(self.root/'mot-de-passe-keystore.txt', self.output, self.digest, 'fixture')
            with self.assertRaises(ValueError):
                self.module.snapshot(self.root/'upload.p12', self.output, self.digest, 'fixture')

    def test_path_traversal_label_is_rejected(self):
        with self.assertRaises(ValueError):
            self.module.snapshot(self.source, self.output, self.digest, '../other')
        self.assertEqual([], list(self.output.iterdir()))

    def test_windows_reparse_output_parent_is_rejected_without_copy(self):
        original = Path.lstat
        def fake(path, *args, **kwargs):
            if path == self.output:
                return SimpleNamespace(st_mode=stat.S_IFDIR, st_file_attributes=0x400)
            return original(path, *args, **kwargs)
        with mock.patch.object(Path, 'lstat', fake):
            with self.assertRaises(ValueError):
                self.module.snapshot(self.source, self.output, self.digest, 'fixture')
        self.assertEqual([], list(self.output.iterdir()))

if __name__ == '__main__':
    unittest.main()
