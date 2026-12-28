#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Maintained release runner: Play AAB and per-ABI GitHub APKs. Import is side-effect free. Guards survive -O.

Use only for a separately authorized future local release; historical reports stay immutable.
See docs/RELEASE_EVIDENCE.md. No automatic publication or server action.
"""
from pathlib import Path
from datetime import datetime, timedelta, timezone
import argparse
import hashlib
import importlib.util
import json
import os
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import types
import zipfile
import xml.etree.ElementTree as ET
REPORT = KIT = REPO = DELIVERY = CONFIG = ENV = FLUTTER = PWSH = None
PIN = VERSION_NAME = VERSION_CODE = TESTED_APK = None

def require(condition, message='Release precondition failed'):
    if not condition:
        raise RuntimeError(message)

def reject_links(path):
    for candidate in (path, *path.parents):
        try:
            info = candidate.lstat()
        except FileNotFoundError:
            continue
        require(not stat.S_ISLNK(info.st_mode) and not
                (getattr(info, 'st_file_attributes', 0) & getattr(stat, 'FILE_ATTRIBUTE_REPARSE_POINT', 0x400)),
                'Links and Windows reparse points are forbidden')

def output_guard():
    for path in (REPORT, DELIVERY):
        reject_links(path)
        require(path.resolve().is_relative_to(KIT), 'Output escaped the selected kit')

def child(directory, name):
    require(isinstance(name, str) and Path(name).name == name and name not in {'', '.', '..'}, 'Unsafe receipt filename')
    path = directory/name
    reject_links(path)
    return path

INSTANT = re.compile(r'([0-9]{4})-([0-9]{2})-([0-9]{2})T([0-9]{2}):([0-9]{2}):([0-9]{2})(?:\.([0-9]{1,9}))?(Z|[+-][0-9]{2}:[0-9]{2})')

def instant(value):
    # PowerShell receipts use seven fractional digits and Z; Python 3.10 fromisoformat reads neither.
    match = INSTANT.fullmatch(value) if isinstance(value, str) else None
    require(match is not None, 'Validation timestamps must be ISO-8601 instants with a timezone')
    zone = match[8]
    require(zone == 'Z' or (int(zone[1:3]) <= 23 and int(zone[4:6]) <= 59), 'Validation timestamp offset is invalid')
    offset = timezone.utc if zone == 'Z' else timezone((-1 if zone[0] == '-' else 1)*timedelta(hours=int(zone[1:3]), minutes=int(zone[4:6])))
    try:
        parsed = datetime(*map(int, match.groups()[:6]), tzinfo=offset)
    except ValueError as error:
        raise RuntimeError('Validation timestamp is not a calendar instant') from error
    return parsed.timestamp() + (int(match[7].ljust(9, '0'))/1e9 if match[7] else 0.0)

# Operator variables that would pass JVM options (an agent, org.gradle.caching,
# org.gradle.dependency.verification...) or Gradle project properties to every build
# without appearing among the recorded inputs.
INHERITED_BUILD_OPTIONS = frozenset({'GRADLE_OPTS', 'JAVA_TOOL_OPTIONS', 'JAVA_OPTS', 'JDK_JAVA_OPTIONS', '_JAVA_OPTIONS'})

def inherited_environment():
    return {key: value for key, value in os.environ.items()
            if key.upper() not in INHERITED_BUILD_OPTIONS and not key.upper().startswith('ORG_GRADLE_PROJECT_')}

def configure(args):
    global REPORT, KIT, REPO, DELIVERY, CONFIG, ENV, FLUTTER, PWSH
    global PIN, VERSION_NAME, VERSION_CODE, TESTED_APK
    require(re.fullmatch('[a-zA-Z0-9][a-zA-Z0-9._-]{0,79}', args.run_name) is not None, 'Invalid run name')
    require(re.fullmatch('[0-9a-f]{40}', args.expected_commit) is not None, 'A full expected commit is required')
    KIT, REPO = Path(args.kit).absolute(), Path(args.source).absolute()
    reject_links(KIT)
    reject_links(REPO)
    KIT, REPO = KIT.resolve(strict=True), REPO.resolve(strict=True)
    require(REPO == Path(__file__).resolve().parents[1], 'Source must be this maintained tool checkout')
    CONFIG = json.loads((KIT / 'config-build.json').read_text(encoding='utf-8-sig'))
    PIN = args.expected_commit
    require(CONFIG['source_commit'] == PIN, 'Kit configuration does not select the expected commit')
    REPORT = KIT / 'rapports' / args.run_name
    DELIVERY = KIT / 'livraisons' / args.run_name
    output_guard()
    match = re.search('^version:\\s*([^+\\s]+)\\+(\\d+)\\s*$', (REPO / 'pubspec.yaml').read_text(encoding='utf-8'), re.M)
    require(match is not None, 'Source application version is missing')
    VERSION_NAME, code = match.groups()
    VERSION_CODE = int(code)
    TESTED_APK = Path(args.tested_apk).resolve(strict=True) if args.tested_apk else None
    require(TESTED_APK is None or (TESTED_APK.is_file() and TESTED_APK.suffix.lower() == '.apk'), 'Reference must be an APK file')
    ENV = inherited_environment()
    for key in set(os.environ) - set(ENV):  # qualify runs the kit's qualifier in this process: what it starts inherits os.environ.
        del os.environ[key]
    ENV.update(JAVA_HOME=CONFIG['java_home'], ANDROID_HOME=CONFIG['android_sdk'], ANDROID_SDK_ROOT=CONFIG['android_sdk'], GRADLE_USER_HOME=str(REPO / '.gradle'), PUB_CACHE=str(REPO / '.dart_tool/isolated-pub-cache'), PYTHONUTF8='1', GIT_TERMINAL_PROMPT='0', GCM_INTERACTIVE='Never')
    ENV['PATH'] = str(Path(CONFIG['java_home']) / 'bin') + os.pathsep + str(Path(CONFIG['flutter_root']) / 'bin') + os.pathsep + ENV['PATH']
    ENV['PSModulePath'] = str(Path(os.environ.get('SystemRoot', 'C:/Windows')) / 'System32/WindowsPowerShell/v1.0/Modules') + ';' + os.environ.get('PSModulePath', '')
    FLUTTER = Path(CONFIG['flutter_root']) / 'bin/flutter.bat'
    PWSH = Path(args.powershell) if args.powershell else Path(shutil.which('pwsh') or '')
    require(PWSH.is_file(), 'PowerShell 7 is required; pass --powershell')

def sha(path):
    with Path(path).open('rb') as stream:
        digest = hashlib.sha256()
        for block in iter(lambda: stream.read(1024*1024), b''):
            digest.update(block)
        return digest.hexdigest()

def delivery_names():
    prefix = f'FuzeVPN-Android-v{VERSION_CODE}-'
    return {prefix + suffix for suffix in ('aab-mapping.txt', 'aab-embedded-mapping.txt',
        'release-unsigned.aab', 'release-upload-signed.aab', 'sources.tar.gz', 'universal.apk', 'universal.apks')}

def delivery_inventory(expected=None, inventory='SHA256SUMS'):
    output_guard()
    expected = delivery_names() if expected is None else expected
    require({p.name for p in DELIVERY.iterdir()} == expected | {inventory}, 'Delivery files are missing or unexpected')
    for name in expected | {inventory}:
        require(child(DELIVERY, name).is_file(), 'Delivery contains a non-file entry')
    records = {}
    for line in child(DELIVERY, inventory).read_text(encoding='ascii').splitlines():
        parts = line.split('  ', 1)
        require(len(parts) == 2 and re.fullmatch('[0-9a-f]{64}', parts[0]) is not None,
                'Malformed delivery inventory')
        digest, name = parts
        require(name in expected and name not in records, 'Unexpected or duplicate inventory entry')
        records[name] = digest
    require(set(records) == expected, 'Delivery inventory is empty or incomplete')
    actual = {name: sha(child(DELIVERY, name)) for name in sorted(expected)}
    require(records == actual, 'Delivery inventory fingerprint changed')
    return actual

def verify_build_inputs(mode, tree, *, legacy_aab=False):
    path = child(REPORT, 'build-inputs.json')
    require(path.is_file(), 'Build inputs are missing')
    raw = path.read_bytes()
    inputs = json.loads(raw)
    require(mode in ('aab', 'apk') and inputs['commit'] == PIN and inputs['tree'] == tree and
            inputs['version'] == VERSION_NAME and inputs['version_code'] == VERSION_CODE and
            inputs['repository'] == CONFIG['source_repository'] and Path(inputs['source']).resolve(strict=True) == REPO and
            inputs.get('checks_skipped') is False and inputs.get('fuzevpn.usePatchedWireGuardAar') is True and
            inputs.get('mode', 'aab' if legacy_aab else None) == mode and
            (mode != 'apk' or inputs.get('abis') == [abi for _, abi in APK_ABIS]),
            'Build inputs belong to another source or campaign')
    return hashlib.sha256(raw).hexdigest()

def release_evidence():
    """Bind all final receipts to this commit and these exact delivery bytes."""
    hashes = delivery_inventory()
    prefix = f'FuzeVPN-Android-v{VERSION_CODE}-'
    unsigned, signed = prefix+'release-unsigned.aab', prefix+'release-upload-signed.aab'
    mapping, embedded = prefix+'aab-mapping.txt', prefix+'aab-embedded-mapping.txt'
    archive, apk = prefix+'sources.tar.gz', prefix+'universal.apk'
    tree = git('rev-parse', 'HEAD^{tree}')
    verify_build_inputs('aab', tree, legacy_aab=True)
    output = json.loads(child(REPORT, 'build-output.json').read_text(encoding='utf-8'))
    require(output['unsigned_aab_sha256'] == hashes[unsigned] and output['mapping_sha256'] == hashes[mapping] and
            hashes[mapping] == hashes[embedded] and output.get('source_clean') is True, 'Build output fingerprints differ')
    signature = json.loads(child(REPORT, signed+'.signature.json').read_text(encoding='utf-8'))
    require(signature['kind'] == 'aab' and signature['status'] == 'PASS' and signature['signature_verified'] is True and
            signature['payload_unchanged'] is True and Path(signature['input']) == DELIVERY/unsigned and
            Path(signature['output']) == DELIVERY/signed and signature['unsigned_sha256'] == hashes[unsigned] and
            signature['signed_sha256'] == hashes[signed] and signature['bytes'] == (DELIVERY/signed).stat().st_size,
            'Signing receipt differs from this delivery')
    qualification = json.loads(child(REPORT, 'qualification-aab.json').read_text(encoding='utf-8'))
    require(qualification['commit'] == PIN and Path(qualification['source']) == REPO and
            Path(qualification['delivery']) == DELIVERY and qualification['status'] == 'PASS' and
            bool(qualification['checks']) and all(row['status'] == 'PASS' for row in qualification['checks']) and
            qualification['certificate_sha256'] == signature['certificate_sha256'], 'Qualification belongs to another campaign or failed')
    artifacts = qualification['artifacts']
    require(len(artifacts) == 2, 'Qualification artifact set is incomplete')
    seen = set()
    for artifact in artifacts:
        name = Path(artifact['path']).name
        require(name in {signed, apk} and name not in seen and Path(artifact['path']) == DELIVERY/name and
                artifact['kind'] == ('aab' if name == signed else 'universal-apk') and artifact['status'] == 'PASS' and
                artifact['sha256'] == hashes[name] and artifact['bytes'] == (DELIVERY/name).stat().st_size,
                'Qualified artifact differs from the current delivery')
        seen.add(name)
    comparison = json.loads(child(REPORT, 'payload-comparison-vs-tested-apk.json').read_text(encoding='utf-8'))
    require(TESTED_APK is not None, '--tested-apk is required for final provenance')
    reject_links(TESTED_APK)
    require(comparison['aab_sha256'] == hashes[signed] and comparison['tested_apk_sha256'] == sha(TESTED_APK),
            'Payload comparison identifies another binary')
    # Recheck both archives, including an older receipt produced by the one-way comparison.
    # A missing entry cannot be detected from the recorded counts alone.
    actual = compare_payload(DELIVERY/signed, TESTED_APK)
    require(all(comparison.get(key) == value for key, value in actual.items()),
            'Payload comparison is empty, duplicated or incomplete')
    entries = actual['entries']
    identity = next((row['detail'] for row in qualification['checks']
                     if row['name'] == 'aab_and_generated_apk_native_identity'), None)
    require(identity and identity.get('all_identical') and identity.get('libraries') and
            comparison['native_identical'] == len(identity['libraries']) ==
            sum(row['aab_entry'].startswith('base/lib/') for row in entries), 'Native identity evidence is incomplete')
    association = json.loads(child(REPORT, 'bundle-source-association.json').read_text(encoding='utf-8'))
    require(association['commit'] == PIN and association['tree'] == tree and association['signed_aab'] == signed and
            association['signed_aab_sha256'] == hashes[signed] and association['source_archive'] == archive and
            association['source_archive_sha256'] == hashes[archive] and association['derived_universal_apk_sha256'] == hashes[apk],
            'Source association belongs to another commit or delivery')
    complete = json.loads(child(REPORT, 'source-export.complete.json').read_text(encoding='utf-8'))
    require(complete['commit'] == PIN and complete['tree'] == tree and complete['delivery_hashes'] == hashes and
            complete['inventory_sha256'] == sha(child(DELIVERY, 'SHA256SUMS')), 'Source export was interrupted or changed')
    return {'hashes': hashes, 'tree': tree, 'qualification': qualification, 'comparison': comparison,
            'signed_aab_sha256': hashes[signed]}

def save(name, data):
    output_guard()
    with child(REPORT, name).open('x', encoding='utf-8') as stream:
        json.dump(data, stream, indent=2, ensure_ascii=False)
        stream.write('\n')

def git(*args):
    # Operator GIT_* variables (GIT_DIR, GIT_INDEX_FILE...), replace refs or a file system
    # monitor could describe another tree than the one being built.
    env = {k: v for k, v in ENV.items() if not k.upper().startswith('GIT_')} | {'GIT_TERMINAL_PROMPT': '0', 'GIT_NO_REPLACE_OBJECTS': '1'}
    return subprocess.check_output(['git', '-c', 'core.fsmonitor=false', '-c', 'core.untrackedCache=false', *args],
                                   cwd=REPO, env=env, encoding='utf-8').strip()

PUBLIC_TAG_TIMEOUT = 60  # seconds; the anonymous ls-remote is this tool's only network call

def git_network(*args, env, cwd):
    """git bounded by PUBLIC_TAG_TIMEOUT. Git for Windows' cmd\\git.exe starts the real git.exe, which keeps
    the output pipe open after the wrapper is killed: a timeout stops the whole process tree."""
    command = ['git', *args]
    with subprocess.Popen(command, cwd=cwd, env=env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, encoding='utf-8') as process:
        try:
            output = process.communicate(timeout=PUBLIC_TAG_TIMEOUT)[0]
        except subprocess.TimeoutExpired:
            if os.name == 'nt':
                subprocess.run(['taskkill', '/T', '/F', '/PID', str(process.pid)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            process.kill()
            process.communicate()
            raise
    if process.returncode:
        raise subprocess.CalledProcessError(process.returncode, command)
    return output.strip()

# Ignored paths that pub, Flutter, Gradle, the validation runner and this tool create, or
# local IDE and report folders no build reads. Two of them are trusted build inputs, not
# outputs: .gradle/ (GRADLE_USER_HOME: dependency and build caches, Gradle distribution)
# and .dart_tool/isolated-pub-cache (PUB_CACHE: the pub packages compiled). git status shows
# each as one ignored folder, so their content is never compared with the commit;
# gradle_user_home_guard() only refuses configuration in .gradle/. Any other ignored file is
# invisible to git status and could still reach the build (an asset, a resource, a buildSrc source).
BUILD_OUTPUTS = frozenset({
    '.dart_tool/', '.flutter-plugins', '.flutter-plugins-dependencies', '.gradle/', 'build/', '.idea/',
    'artifacts/', 'coverage/', 'reports/', 'android/.gradle/', 'android/.kotlin/', 'android/.idea/',
    'android/local.properties', 'android/build/', 'android/app/build/', 'android/app/.cxx/',
    'android/buildSrc/.gradle/', 'android/buildSrc/build/'})

def build_output(path):
    return (path in BUILD_OUTPUTS or re.fullmatch(r'tools/(?:[^/]+/)*__pycache__/', path) is not None or
            re.fullmatch(r'test/(?:[^/]+/)*failures/', path) is not None or
            re.fullmatch(r'(?:android/)?[^/]+\.iml', path) is not None)

def source_guard():
    require(git('rev-parse', 'HEAD') == PIN, 'Source commit changed')
    # Untracked and ignored paths are listed explicitly, whatever the operator's status settings.
    entries = [entry for entry in git('status', '--porcelain=v1', '-z', '--ignored=traditional', '--untracked-files=normal',
                                      '--ignore-submodules=none').split('\0') if entry]
    require(all(entry.startswith('!! ') for entry in entries), 'Source is not clean')
    ignored = [entry[3:] for entry in entries if not build_output(entry[3:])]
    require(not ignored, 'Ignored files outside the build outputs could reach the build: ' + ', '.join(ignored[:5]))
    # git status trusts these index flags: a flagged tracked file can differ from the commit unseen.
    flagged = [entry[2:] for entry in git('ls-files', '-v', '-z').split('\0') if entry and not entry.startswith('H ')]
    require(not flagged, 'Tracked files are skip-worktree, assume-unchanged or unmerged: ' + ', '.join(flagged[:5]))
    require(git('remote', 'get-url', 'origin') == CONFIG['source_repository'], 'Source repository changed')
    require(CONFIG['source_commit'] == PIN, 'Select the intended release in config-build.json first')
    require(re.search('^version:\\s*' + re.escape(VERSION_NAME) + '\\+' + str(VERSION_CODE) + '\\s*$', (REPO / 'pubspec.yaml').read_text(), re.M) is not None, 'Source version changed')

def public_tag_guard():
    """Read-only and anonymous: the repository the app links must already publish tag v<version> on PIN.

    Never creates or pushes a tag; the owner publishes it. Annotated tags are compared by their peeled commit.
    """
    repository = CONFIG['source_repository']
    require(repository.startswith('https://'), 'Public source tag check needs an HTTPS source repository')
    linked = re.findall("^const String sourceCodeRepository = '([^']*)';\\s*$", (REPO / 'lib/widgets/third_party_notices.dart').read_text(encoding='utf-8'), re.M)
    require(linked == [repository.removesuffix('.git')], 'Source repository is not the one the application links')
    tag = 'refs/tags/v' + VERSION_NAME
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as empty:
        # Origin's URL (pinned by source_guard) from an empty directory: no system, global or repository
        # configuration, operator GIT_* variable or .netrc can authenticate the read.
        root = Path(empty).resolve()
        home, config = root / 'home', root / 'gitconfig'
        home.mkdir()
        config.write_bytes(b'')
        isolated = {'GIT_TERMINAL_PROMPT': '0', 'GCM_INTERACTIVE': 'Never', 'GIT_CONFIG_NOSYSTEM': '1', 'GIT_CONFIG_GLOBAL': str(config),
                    'GIT_CEILING_DIRECTORIES': str(root), 'HOME': str(home), 'USERPROFILE': str(home)}
        dropped = {'SSH_ASKPASS', *isolated}
        anonymous = {k: v for k, v in ENV.items() if not k.upper().startswith('GIT_') and k.upper() not in dropped} | isolated
        try:
            listing = git_network('-c', 'credential.helper=', '-c', 'credential.https://github.com.helper=', '-c', 'core.askPass=', '-c', 'http.extraHeader=',
                                  'ls-remote', '--tags', repository, tag, tag + '^{}', env=anonymous, cwd=home)
        except (subprocess.CalledProcessError, subprocess.TimeoutExpired) as error:
            raise RuntimeError('Anonymous read of the source repository failed; it must be public') from error
    refs = {}
    for line in listing.splitlines():
        commit, _, name = line.partition('\t')
        require(re.fullmatch('[0-9a-f]{40}', commit) is not None and name in {tag, tag + '^{}'} and name not in refs,
                'Unexpected public tag listing')
        refs[name] = commit
    require(tag in refs, f'Public source tag v{VERSION_NAME} is not published; the owner must publish it on {PIN}')
    require(refs.get(tag + '^{}', refs[tag]) == PIN, f'Public source tag v{VERSION_NAME} points to another commit; a published version cannot be reused')

def run(name, args, cwd=None, extra_env=None):
    cwd = REPO if cwd is None else cwd
    output_guard()
    log = child(REPORT, name + '.txt')
    started = datetime.now(timezone.utc).isoformat()
    print('RUN: ' + name, flush=True)
    with log.open('xb') as out:
        result = subprocess.run(list(map(str, args)), cwd=cwd, env=ENV | (extra_env or {}), stdin=subprocess.DEVNULL, stdout=out, stderr=subprocess.STDOUT)
    save(name + '.result.json', {'name': name, 'exit_code': result.returncode, 'started_utc': started, 'finished_utc': datetime.now(timezone.utc).isoformat(), 'log': log.name, 'log_sha256': sha(log)})
    if result.returncode:
        raise RuntimeError('Failed: ' + name + '; inspect its private log')
    print('PASS: ' + name, flush=True)

# Intermediates an earlier build leaves for incremental reuse (CMake objects, Gradle and
# Flutter outputs): a campaign starts without them. It still reuses the trusted inputs of
# .gradle/ (dependency cache, build cache, Gradle distribution) and the isolated pub cache.
STALE_BUILD_OUTPUTS = ('build', 'android/build', 'android/app/build', 'android/app/.cxx', 'android/buildSrc/build',
                       '.dart_tool/flutter_build')

# .gradle/ is the campaign's GRADLE_USER_HOME (configure). Configuration there applies to every
# Gradle build ahead of the project's own: gradle.properties (org.gradle.dependency.verification,
# org.gradle.caching...) and init scripts. Gradle 9.8 turns its cache cleanup off only from
# init.d, so a byte-for-byte copy of a Gradle script of the pinned commit is accepted there.
GRADLE_USER_HOME_CONFIGURATION = ('gradle.properties', 'init.gradle', 'init.gradle.kts')

def gradle_user_home_guard():
    """No unreviewed Gradle configuration in .gradle/, which git status shows as one ignored folder."""
    home = REPO / '.gradle'
    found = ['.gradle/' + name for name in GRADLE_USER_HOME_CONFIGURATION if os.path.lexists(home / name)]
    require(not found, 'Gradle user home configuration would apply to the release build; remove it: ' + ', '.join(found))
    scripts = home / 'init.d'
    if not os.path.lexists(scripts):
        return
    reject_links(scripts)
    require(scripts.is_dir(), 'Gradle user home init.d is not a directory: .gradle/init.d')
    entries = sorted(scripts.iterdir())
    if not entries:
        return
    reviewed = set()
    for record in git('ls-tree', '-r', '-z', PIN).split('\0'):
        meta, _, path = record.partition('\t')
        fields = meta.split()
        if len(fields) == 3 and fields[1] == 'blob' and path.endswith(('.gradle', '.gradle.kts')):
            reviewed.add(fields[2])
    unreviewed = []
    for entry in entries:
        reject_links(entry)
        if not entry.is_file() or git('hash-object', '--no-filters', '--', str(entry)) not in reviewed:
            unreviewed.append('.gradle/init.d/' + entry.name)
    require(not unreviewed, 'Gradle init scripts that are not byte-for-byte a Gradle script of the pinned commit: ' +
            ', '.join(unreviewed[:5]))

WIREGUARD_AAR_METADATA = 'android/third_party/wireguard-android/dist/tunnel-1.0.20260102-fuzevpn-fgs.metadata.json'

def wireguard_aar_guard():
    """A provisional WireGuard AAR (not assembled from the official AAR by tools/build_wireguard_patched_aar.ps1,
    so not reproducible by the published recipe) never reaches a release build."""
    try:
        metadata = json.loads((REPO / WIREGUARD_AAR_METADATA).read_text(encoding='utf-8'))
    except (OSError, ValueError) as error:
        raise RuntimeError('WireGuard AAR metadata is missing or unreadable: ' + WIREGUARD_AAR_METADATA) from error
    require(isinstance(metadata, dict), 'WireGuard AAR metadata is not a JSON object')
    provisional = sorted(key for key in metadata if key.startswith('provisional'))
    require(not provisional, 'The WireGuard AAR is provisional (' + ', '.join(provisional) + '): rebuild it with '
            'tools/build_wireguard_patched_aar.ps1 from the official AAR before a release build')

def prepare_build(scope, **inputs):
    """New campaign directories, recorded inputs and the source checks every build stage runs first."""
    source_guard()
    output_guard()
    require(not REPORT.exists() and (not DELIVERY.exists()), 'Choose a new run name; historical outputs must never be reused')
    stale = [name for name in STALE_BUILD_OUTPUTS if os.path.lexists(REPO / name)]
    require(not stale, 'Remove earlier build outputs before a release build: ' + ', '.join(stale))
    gradle_user_home_guard()
    wireguard_aar_guard()
    REPORT.mkdir(parents=True, exist_ok=False)
    DELIVERY.mkdir(parents=True, exist_ok=False)
    save('build-inputs.json', {'repository': CONFIG['source_repository'], 'commit': PIN, 'tree': git('rev-parse', 'HEAD^{tree}'), 'version': VERSION_NAME, 'version_code': VERSION_CODE, 'source': str(REPO), 'signature_dir': str(KIT / 'signature'), 'checks_skipped': False, 'started': datetime.now(timezone.utc).isoformat(), 'scope': scope, 'fuzevpn.usePatchedWireGuardAar': True, **inputs})
    (REPO / 'android/local.properties').write_text('sdk.dir=' + CONFIG['android_sdk'].replace('\\', '/') + '\nflutter.sdk=' + CONFIG['flutter_root'].replace('\\', '/') + '\n', encoding='ascii')
    run('flutter-version', [FLUTTER, '--version'])
    run('java-version', [Path(CONFIG['java_home']) / 'bin/java.exe', '-version'])
    run('pub-get', [FLUTTER, 'pub', 'get', '--offline', '--enforce-lockfile'])
    run('translations', [sys.executable, 'tools/generate_translations.py', '--check', '--require-all', '--android'])
    run('validation-docs', [sys.executable, 'tools/check_validation.py'])
    run('source-integrity', [sys.executable, 'tools/package_android_sources.py', '--check', '--commit', PIN])

def build():
    prepare_build('AAB ARM32/ARM64/x86_64 and derived qualification APK', mode='aab')
    # x86_64 is shipped so x86 devices never run the ARM WireGuard runtime under translation
    # (Go 1.26.9 and 1.27.4 procyieldAsm read CNTFRQ_EL0, which ndk_translation 0.2.3 rejects).
    run('build-aab', [FLUTTER, 'build', 'appbundle', '--release', '--no-pub', '--target-platform', 'android-arm64,android-arm,android-x64', '--android-project-arg=fuzevpn.usePatchedWireGuardAar=true'])
    source_guard()
    shutil.copyfile(REPO / 'build/app/outputs/bundle/release/app-release.aab', DELIVERY / f'FuzeVPN-Android-v{VERSION_CODE}-release-unsigned.aab')
    shutil.copyfile(REPO / 'build/app/outputs/mapping/release/mapping.txt', DELIVERY / f'FuzeVPN-Android-v{VERSION_CODE}-aab-mapping.txt')
    save('build-output.json', {'unsigned_aab_sha256': sha(DELIVERY / f'FuzeVPN-Android-v{VERSION_CODE}-release-unsigned.aab'), 'mapping_sha256': sha(DELIVERY / f'FuzeVPN-Android-v{VERSION_CODE}-aab-mapping.txt'), 'source_clean': True})

def success_receipt(name):
    record = json.loads(child(REPORT, name + '.result.json').read_text(encoding='utf-8'))
    require(record['name'] == name and record['exit_code'] == 0, 'Required command failed: ' + name)
    require(record['log_sha256'] == sha(child(REPORT, record['log'])), 'Command log changed: ' + name)
    return record

def local_validation():
    """Recompute canonical counts and freshness; never trust a copied PASS alone."""
    output_guard()
    receipt = success_receipt('project-validation')
    start, finish = instant(receipt['started_utc']), instant(receipt['finished_utc'])
    require(start <= finish, 'Validation clock bounds are invalid')
    directory = REPORT/'local-validation'
    reject_links(directory)
    spec = importlib.util.spec_from_file_location('maintained_validation_support', REPO/'tools/validation_support.py')
    support = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(support)
    steps = json.loads(child(directory, 'steps.json').read_text(encoding='utf-8-sig'))
    proof_files = {directory/'steps.json', directory/'summary.json', directory/'java-version.txt',
                   directory/'lint-results-debug.xml', directory/'lint-vital-release.txt'}
    for step in steps:
        begin, end = instant(step['startedAt']), instant(step['finishedAt'])
        require(start <= begin <= end <= finish, 'Validation step belongs to another run')
        log = Path(step['log']).absolute()
        reject_links(log)
        require(log.parent == directory, 'Validation log escaped this report')
        proof_files.add(log)
    reject_links(directory/'junit')
    proof_files.update((directory/'junit').glob('*.xml'))
    proof_files.update(directory/name/'results.json' for name in ('wireguard-gate', 'dependency-integrity'))
    for name, filenames in support.HOST_BOUNDARY_FILES.items():
        proof_files.update(directory/name/filename for filename in filenames)
    proof = []
    for path in sorted(proof_files):
        reject_links(path)
        support.fresh_file(path, start)
        proof.append({'path': path.relative_to(directory).as_posix(), 'sha256': sha(path)})
    data = support.summarize(directory)
    recorded = json.loads(child(directory, 'summary.json').read_text(encoding='utf-8-sig'))
    require(recorded.get('status') == 'passed' and recorded.get('checks') == data['checks'], 'Canonical validation receipt differs from recomputed results')
    generated = instant(recorded['generatedAt'])
    require(start <= generated <= finish, 'Canonical summary is outside this validation run')
    return data, proof

COMMON_BUILD_STEPS = ('flutter-version', 'java-version', 'pub-get', 'translations', 'validation-docs', 'source-integrity')

def build_proof(mode):
    # Bind validation to the actual build of this campaign, including both the unsigned files'
    # expected hashes and the command receipts. All three APKs share the same validation.
    inputs = verify_build_inputs(mode, git('rev-parse', 'HEAD^{tree}'))
    steps = ('build-aab',) if mode == 'aab' else tuple(
        step + abi for _, abi in APK_ABIS for step in ('build-apk-', 'aapt2-badging-unsigned-'))
    commands = {name: success_receipt(name) for name in COMMON_BUILD_STEPS + steps}
    raw = child(REPORT, 'build-output.json' if mode == 'aab' else 'apk-build-output.json').read_bytes()
    output = json.loads(raw)
    require(output.get('source_clean') is True, 'Build output does not attest a clean source')
    return output, {'mode': mode, 'inputs_sha256': inputs, 'output_sha256': hashlib.sha256(raw).hexdigest(),
                    'commands': commands}

def validated_campaign(mode, *, signing=False):
    path = child(REPORT, 'project-validation.coverage.json')
    require(path.is_file(), 'Project validation coverage is missing')
    coverage = json.loads(path.read_text(encoding='utf-8'))
    validation, proof = local_validation()
    require(coverage.get('status') == 'PASS' and coverage.get('commit') == PIN and
            coverage.get('checks') == validation['checks'] and coverage.get('proof') == proof,
            'Canonical validation coverage changed after execution')
    output = None
    # Older, already signed campaigns have no build fingerprint in their coverage. Their
    # final receipts can still be checked. Never accept that format to start signing.
    if signing or 'build' in coverage:
        output, build = build_proof(mode)
        require(coverage.get('build') == build, 'Validation belongs to another build')
    return validation, proof, output

def validate():
    source_guard()
    output_guard()
    require(not (REPORT/'local-validation').exists(), 'Choose a new validation directory; no stale receipts may be reused')
    gradle_user_home_guard()  # The validation runner's Gradle builds use the same GRADLE_USER_HOME.
    inputs = child(REPORT, 'build-inputs.json')
    require(inputs.is_file(), 'Build inputs are missing')
    mode = json.loads(inputs.read_text(encoding='utf-8')).get('mode')
    _, build = build_proof(mode)
    run('project-validation', [PWSH, '-NoProfile', '-File', REPO/'tools/validate_project.ps1',
        '-FlutterRoot', CONFIG['flutter_root'], '-JavaHome', CONFIG['java_home'],
        '-AndroidSdk', CONFIG['android_sdk'], '-PythonExecutable', sys.executable,
        '-OutputDirectory', REPORT/'local-validation'])
    data, proof = local_validation()
    require(build == build_proof(mode)[1], 'Build changed during validation')
    save('project-validation.coverage.json', {'status': 'PASS', 'commit': PIN, 'checks': data['checks'],
                                              'proof': proof, 'build': build})
    source_guard()

def load_qualifier():
    spec = importlib.util.spec_from_file_location('preserved_release_qualifier', KIT / 'outils/qualifier-release.py')
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod

def qualify():
    source_guard()
    output_guard()
    _, _, built = validated_campaign('aab', signing=True)
    prefix = f'FuzeVPN-Android-v{VERSION_CODE}-'
    original = child(DELIVERY, prefix + 'release-unsigned.aab')
    signed = child(DELIVERY, prefix + 'release-upload-signed.aab')
    expected = built['unsigned_aab_sha256']
    require(sha(original) == expected and sha(child(DELIVERY, prefix + 'aab-mapping.txt')) == built['mapping_sha256'],
            'Unsigned bundle or R8 mapping changed after its build')
    run('sign-aab', [sys.executable, KIT / 'outils/signer-release.py', '--kind', 'aab', '--input', original,
                     '--output', signed, '--expected-sha256', expected, '--report', REPORT])
    mod = load_qualifier()
    q = mod.Qualification(types.SimpleNamespace(source=REPO, delivery=DELIVERY, report=REPORT / 'qualification-aab.json'))
    q.data['scope'] = 'AAB-only delivery: same preserved checks; independent split-APK receipts are not required for this scope'
    q.data['commit'] = PIN

    def required(name, fn):
        result = q.check(name, fn)
        if result is None:
            save('qualification-aab-failure.json', q.data)
            raise RuntimeError('Qualification failed: ' + name)
        print('PASS: ' + name, flush=True)
        return result
    required('prerequisites', q.prerequisites)
    require(sha(q.bundletool) == 'a099cfa1543f55593bc2ed16a70a7c67fe54b1747bb7301f37fdfd6d91028e29', 'Release guard failed at original line 167')
    required('source_git_and_documented_criteria', q.source_control)
    receipt = json.loads((REPORT / (signed.name + '.signature.json')).read_text())
    require(receipt['kind'] == 'aab' and receipt['status'] == 'PASS', 'Release guard failed at original line 170')
    require(receipt['signature_verified'] and receipt['payload_unchanged'], 'Release guard failed at original line 171')
    require(Path(receipt['input']) == original and Path(receipt['output']) == signed, 'Release guard failed at original line 172')
    require(receipt['certificate_sha256'] == q.expected_certificate, 'Release guard failed at original line 173')
    require(receipt['unsigned_sha256'] == expected == sha(original) and receipt['signed_sha256'] == sha(signed), 'Release guard failed at original line 174')
    require(receipt['bytes'] == signed.stat().st_size, 'Release guard failed at original line 175')
    required('signed_bundle_payload', lambda: mod.payload_comparison(original, signed, 'aab'))
    bundle = {'path': str(signed), 'kind': 'aab', 'sha256': sha(signed), 'bytes': signed.stat().st_size}
    bundle['signature'] = required('aab:signature', lambda: q.bundle_signature(signed))
    bundle['manifest'] = required('aab:manifest', lambda: q.bundle_manifest(signed))
    bundle['native'] = required('aab:native', lambda: mod.native_inventory(signed, mod.ARM_ABIS, apk=False, required_names=q.required_libraries))
    bundle['mapping'] = required('aab:mapping', lambda: q.bundle_mapping(signed))
    bundle['status'] = 'PASS'
    q.data['artifacts'].append(bundle)
    required('bundletool_universal_generation', lambda: q.universal(signed))
    with zipfile.ZipFile(signed) as aab, zipfile.ZipFile(DELIVERY / f'FuzeVPN-Android-v{VERSION_CODE}-universal.apk') as apk:
        pairs = [{'aab_entry': name, 'apk_entry': name.removeprefix('base/'), 'sha256': hashlib.sha256(aab.read(name)).hexdigest(), 'same_bytes': aab.read(name) == apk.read(name.removeprefix('base/'))} for name in aab.namelist() if name.startswith('base/lib/') and name.endswith('.so')]
        require(len(pairs) == len(mod.ARM_ABIS)*len(q.required_libraries) and all(item['same_bytes'] for item in pairs), 'Native payload differs between AAB and generated APK')
    required('aab_and_generated_apk_native_identity', lambda: {'libraries': pairs, 'all_identical': True})
    required('source_unchanged_after_qualification', q.source_control)
    q.data['inventory'] = required('delivery_sha256_inventory', q.inventory)
    q.data['status'] = 'PASS'
    q.data['finished_utc'] = datetime.now(timezone.utc).isoformat()
    save('qualification-aab.json', q.data)
    print('PASS: AAB signed and qualified', flush=True)

def export():
    source_guard()
    run('source-export', [sys.executable, 'tools/package_android_sources.py', '--commit', PIN, '--output', DELIVERY / f'FuzeVPN-Android-v{VERSION_CODE}-sources.tar.gz', '--apk', DELIVERY / f'FuzeVPN-Android-v{VERSION_CODE}-universal.apk'])
    save('bundle-source-association.json', {'commit': PIN, 'tree': git('rev-parse', 'HEAD^{tree}'), 'signed_aab': f'FuzeVPN-Android-v{VERSION_CODE}-release-upload-signed.aab', 'signed_aab_sha256': sha(DELIVERY / f'FuzeVPN-Android-v{VERSION_CODE}-release-upload-signed.aab'), 'source_archive': f'FuzeVPN-Android-v{VERSION_CODE}-sources.tar.gz', 'source_archive_sha256': sha(DELIVERY / f'FuzeVPN-Android-v{VERSION_CODE}-sources.tar.gz'), 'derived_universal_apk_sha256': sha(DELIVERY / f'FuzeVPN-Android-v{VERSION_CODE}-universal.apk'), 'method': 'Local recorded build of the clean pinned commit; source archive records the generated qualification APK.'})
    with (DELIVERY / 'SHA256SUMS').open('x', encoding='ascii') as out:
        for path in sorted(DELIVERY.iterdir()):
            if path.is_file() and path.name != 'SHA256SUMS':
                out.write(sha(path) + '  ' + path.name + '\n')
    source_guard()
    save('source-export.complete.json', {'commit': PIN, 'tree': git('rev-parse', 'HEAD^{tree}'),
        'delivery_hashes': delivery_inventory(), 'inventory_sha256': sha(child(DELIVERY, 'SHA256SUMS'))})

def finalize():
    source_guard()
    public_tag_guard()
    output_guard()
    evidence = release_evidence()
    expected = [*COMMON_BUILD_STEPS, 'build-aab', 'sign-aab', 'project-validation', 'source-export']
    checks = [success_receipt(name) for name in expected]
    validation, proof, _ = validated_campaign('aab')
    qualification, comparison = evidence['qualification'], evidence['comparison']
    save('config-build-selected.json', CONFIG)
    record = {'status': 'PASS', 'version': f'{VERSION_NAME}+{VERSION_CODE}', 'source_commit': PIN,
        'source_tree': evidence['tree'], 'code_checks_executed': True,
        'validation_scope': validation['scope'], 'validation_checks': validation['checks'],
        'validation_proof': proof, 'qualification_checks_passed': len(qualification['checks']),
        'compared_payload_entries_identical': comparison['identical_entries'],
        'certificate_sha256': qualification['certificate_sha256'], 'signed_aab_sha256': evidence['signed_aab_sha256'],
        'delivery': str(DELIVERY), 'checks': checks, 'finished_utc': datetime.now(timezone.utc).isoformat(),
        'play_upload': False, 'backend_changes': False, 'vms_started': 0, 'limitations': qualification['limitations']}
    save('release-validation.json', record)
    print(json.dumps({k: v for k, v in record.items() if k not in ['checks', 'limitations']}, ensure_ascii=False))

def payload_index(archive, *, bundle):
    # The reference APK is universal. Keep the ABI directory in each key so that an
    # extra ABI, or a missing library in just one ABI, cannot pass as a matching file.
    index = {}
    for entry in archive.infolist():
        name = entry.filename
        if entry.is_dir():
            continue
        if bundle:
            # FuzeVPN has one installable module. Debug symbols and signing metadata are
            # archive records, but a second module's payload must never go unexamined.
            if name.startswith(('BUNDLE-METADATA/', 'META-INF/')):
                continue
            module, _, relative = name.partition('/')
            if module != 'base':
                require(not (name.endswith(('.dex', '.so')) or relative.startswith('assets/flutter_assets/')
                             or name.startswith('assets/flutter_assets/')),
                        'Unexpected bundle payload outside the base module: ' + name)
                continue
            if name.startswith('base/dex/') and name.endswith('.dex'):
                target = name.removeprefix('base/dex/')
            elif name.startswith('base/assets/flutter_assets/') or (name.startswith('base/lib/') and name.endswith('.so')):
                target = name.removeprefix('base/')
            else:
                continue
        elif name.startswith('assets/flutter_assets/') or name.endswith(('.dex', '.so')):
            target = name
        else:
            continue
        require(target not in index, 'Duplicate payload entry: ' + target)
        index[target] = name
    return index

def compare_payload(signed, tested_apk):
    with zipfile.ZipFile(signed) as aab, zipfile.ZipFile(tested_apk) as apk:
        source = payload_index(aab, bundle=True)
        reference = payload_index(apk, bundle=False)
        require(bool(source), 'No comparable payload entries')
        mismatch = source.keys() ^ reference.keys()
        require(not mismatch, 'Bundle and reference APK payload entries differ: ' + ', '.join(sorted(mismatch)[:5]))
        entries = []
        for target, name in sorted(source.items(), key=lambda item: item[1]):
            data = aab.read(name)
            require(data == apk.read(target), 'Payload differs from the reference tested APK: ' + target)
            entries.append({'aab_entry': name, 'tested_apk_entry': target,
                            'new_sha256': hashlib.sha256(data).hexdigest(), 'same_bytes': True})
    return {'compared_entries': len(entries), 'identical_entries': len(entries),
            'native_identical': sum(row['aab_entry'].startswith('base/lib/') for row in entries), 'entries': entries}

def compare():
    source_guard()
    require(TESTED_APK is not None, '--tested-apk is required for payload comparison')
    signed = DELIVERY / f'FuzeVPN-Android-v{VERSION_CODE}-release-upload-signed.aab'
    payload = compare_payload(signed, TESTED_APK)
    save('payload-comparison-vs-tested-apk.json', {'tested_apk_sha256': sha(TESTED_APK),
                                                   'aab_sha256': sha(signed), **payload})

# GitHub release APKs: one release build per ABI keeps the versionCode of pubspec.yaml.
# Stages apk-build, validate, apk-sign, apk-export, then apk-finalize, beside the AAB stages.
APK_ABIS = (('android-arm64', 'arm64-v8a'), ('android-arm', 'armeabi-v7a'), ('android-x64', 'x86_64'))
APK_INVENTORY = 'SHA256SUMS.txt'
BUILD_TOOLS = 'build-tools/36.0.0'
# The only entries signing may add: v1 JAR signature files (v2/v3 live in the signing block).
APK_SIGNATURE_ENTRY = re.compile(r'META-INF/(?:MANIFEST\.MF|[^/]+\.(?:SF|RSA|EC|DSA))')
# Reviewed native libraries of each APK, for its ABI only: Dart AOT code, Flutter engine, C++
# runtime, OpenVPN and WireGuard. wireguard-tools' libwg.so and libwg-quick.so are never shipped.
APK_NATIVE_LIBRARIES = ('libapp.so', 'libc++_shared.so', 'libflutter.so', 'libfuzevpn_openvpn.so', 'libwg-go.so')

def apk_name(abi):
    return f'FuzeVPN-{VERSION_NAME}-{abi}.apk'

def apk_sources_name():
    return f'FuzeVPN-{VERSION_NAME}-sources.tar.gz'

def apk_delivery_names():
    return {apk_name(abi) for _, abi in APK_ABIS} | {apk_sources_name()}

def apk_certificate():
    """The signing certificate both APK guides of the pinned, clean source publish."""
    found = set()
    for guide in ('docs/APK.md', 'docs/APK.fr.md'):
        text = (REPO / guide).read_text(encoding='utf-8')
        digests = re.findall(r'Signer #1 certificate SHA-256 digest: ([0-9a-f]{64})', text)
        colons = re.findall(r'^((?:[0-9A-F]{2}:){31}[0-9A-F]{2})\s*$', text, re.M)
        require(len(digests) == 1 and colons == [':'.join(digests[0][i:i+2] for i in range(0, 64, 2)).upper()],
                'APK guide certificate is missing or ambiguous: ' + guide)
        found.add(digests[0])
    require(len(found) == 1, 'The APK guides publish different certificates')
    return found.pop()

def logged(name):
    return child(REPORT, name + '.txt').read_text(encoding='utf-8', errors='replace').replace('\r\n', '\n')

def apk_badging(apk, abi, label):
    """aapt2: this package, the version of pubspec.yaml and native code for exactly this ABI."""
    run('aapt2-badging-' + label, [Path(CONFIG['android_sdk']) / BUILD_TOOLS / 'aapt2.exe', 'dump', 'badging', apk])
    text = logged('aapt2-badging-' + label)
    package = re.findall(r"^package: name='([^']*)' versionCode='([^']*)' versionName='([^']*)'", text, re.M)
    require(package == [('com.fuzevpn', str(VERSION_CODE), VERSION_NAME)], apk.name + ': package or version differs from pubspec.yaml')
    require(re.findall(r'^native-code: (.*)$', text, re.M) == [f"'{abi}'"] and not re.search(r'^alt-native-code:', text, re.M),
            apk.name + ': native code is not exactly ' + abi)
    require(not re.search(r'^(?:application-debuggable|testOnly=)', text, re.M), apk.name + ': debuggable or test-only APK')
    return {'package': 'com.fuzevpn', 'version_code': VERSION_CODE, 'version_name': VERSION_NAME, 'native_code': abi, 'debuggable': False}

def apk_native_libraries(apk, abi):
    """Exactly the reviewed native libraries under lib/<abi>/, and no native code elsewhere."""
    with zipfile.ZipFile(apk) as archive:
        native = sorted(name for name in archive.namelist()
                        if not name.endswith('/') and (name.startswith('lib/') or name.lower().endswith('.so')))
    require(native == sorted(f'lib/{abi}/{library}' for library in APK_NATIVE_LIBRARIES),
            apk.name + ': native libraries differ from the reviewed set for ' + abi)
    return list(APK_NATIVE_LIBRARIES)

def apk_payload_unchanged(unsigned, signed):
    """Every entry of the built APK, byte for byte; signing adds signature files only."""
    with zipfile.ZipFile(unsigned) as before, zipfile.ZipFile(signed) as after:
        old, new = before.namelist(), after.namelist()
        require(len(old) == len(set(old)) and len(new) == len(set(new)), 'Duplicate APK entries: ' + signed.name)
        require(all(APK_SIGNATURE_ENTRY.fullmatch(name) for name in set(new) - set(old)), 'Signing added an unexpected entry: ' + signed.name)
        require(set(old) <= set(new) and all(before.read(name) == after.read(name) for name in old), 'Signing changed the payload: ' + signed.name)
    return len(old)

def apk_signed_delivery(names, remedy):
    """DELIVERY holds exactly these signed APKs. The kit signer writes only --output there: a side file such as
    apksigner's v4 .idsig would reach apk-export's exclusive inventory and end the campaign there. [remedy] is
    what the caller's stage tells the operator to do about an extra file."""
    output_guard()
    unexpected = sorted({path.name for path in DELIVERY.iterdir()} - names)
    require(not unexpected, 'Delivery holds files other than the signed APKs (' + remedy + '): ' + ', '.join(unexpected[:5]))
    require(all(child(DELIVERY, name).is_file() for name in names), 'A signed APK is missing from the delivery directory')

def apk_build():
    prepare_build('GitHub release APKs, one release build per ABI', mode='apk', abis=[abi for _, abi in APK_ABIS])
    apk, mapping = REPO / 'build/app/outputs/flutter-apk/app-release.apk', REPO / 'build/app/outputs/mapping/release/mapping.txt'
    outputs = {}
    for target, abi in APK_ABIS:
        # Never take the previous ABI's output for this one.
        apk.unlink(missing_ok=True)
        mapping.unlink(missing_ok=True)
        run('build-apk-' + abi, [FLUTTER, 'build', 'apk', '--release', '--no-pub', '--target-platform', target, '--android-project-arg=fuzevpn.usePatchedWireGuardAar=true'])
        source_guard()
        unsigned, kept = child(REPORT, apk_name(abi)[:-4] + '-unsigned.apk'), child(REPORT, apk_name(abi)[:-4] + '-mapping.txt')
        require(not unsigned.exists() and not kept.exists(), 'Build output already exists: ' + abi)
        shutil.copyfile(apk, unsigned)
        shutil.copyfile(mapping, kept)
        outputs[abi] = {'unsigned': unsigned.name, 'unsigned_sha256': sha(unsigned), 'mapping': kept.name,
                        'mapping_sha256': sha(kept), 'badging': apk_badging(unsigned, abi, 'unsigned-' + abi),
                        'native_libraries': apk_native_libraries(unsigned, abi)}
    save('apk-build-output.json', {'apks': outputs, 'source_clean': True})

def apk_sign():
    """Kit signer for each APK, then checks independent of it: apksigner, zipalign, aapt2 and payload."""
    source_guard()
    output_guard()
    certificate = apk_certificate()
    _, _, built = validated_campaign('apk', signing=True)
    # Preflight the complete set before asking for even the first signature. A bad last ABI
    # must leave all three unsigned. Each signer also receives its recorded build hash.
    require(set(built['apks']) == {abi for _, abi in APK_ABIS}, 'APK build output is incomplete')
    for _, abi in APK_ABIS:
        record = built['apks'][abi]
        stem = apk_name(abi)[:-4]
        require(record['unsigned'] == stem + '-unsigned.apk' and record['mapping'] == stem + '-mapping.txt',
                'Unexpected build output name: ' + abi)
        unsigned = child(REPORT, record['unsigned'])
        require(sha(unsigned) == record['unsigned_sha256'], 'Unsigned APK changed after its build: ' + abi)
        require(sha(child(REPORT, record['mapping'])) == record['mapping_sha256'], 'R8 mapping changed: ' + abi)
        apk_native_libraries(unsigned, abi)
    tools = Path(CONFIG['android_sdk']) / BUILD_TOOLS
    artifacts, checks, signed_names = [], [], set()
    for _, abi in APK_ABIS:
        record = built['apks'][abi]
        unsigned, signed = child(REPORT, record['unsigned']), child(DELIVERY, apk_name(abi))
        require(sha(unsigned) == record['unsigned_sha256'], 'Unsigned APK changed after its build: ' + abi)
        run('sign-apk-' + abi, [sys.executable, KIT / 'outils/signer-release.py', '--kind', 'apk', '--input', unsigned, '--output', signed, '--expected-sha256', record['unsigned_sha256'], '--report', REPORT])
        signed_names.add(signed.name)
        apk_signed_delivery(signed_names, 'the kit signer must write only --output, v4 signing disabled')
        receipt = json.loads(child(REPORT, signed.name + '.signature.json').read_text(encoding='utf-8'))
        require(receipt['kind'] == 'apk' and receipt['status'] == 'PASS' and receipt['signature_verified'] is True and
                receipt['payload_unchanged'] is True and Path(receipt['input']) == unsigned and Path(receipt['output']) == signed and
                receipt['unsigned_sha256'] == record['unsigned_sha256'] and receipt['signed_sha256'] == sha(signed) and
                receipt['bytes'] == signed.stat().st_size and receipt['certificate_sha256'] == certificate,
                'Signing receipt differs from this APK: ' + abi)
        run('apksigner-verify-' + abi, [tools / 'apksigner.bat', 'verify', '--verbose', '--print-certs', signed])
        verified = logged('apksigner-verify-' + abi)
        require(all(re.search(line, verified, re.M) for line in (r'^Verifies$', r'^Verified using v2 scheme \(APK Signature Scheme v2\): true$',
                                                                  r'^Verified using v3 scheme \(APK Signature Scheme v3\): true$', r'^Number of signers: 1$')) and
                re.findall(r'certificate SHA-256 digest: ([0-9a-f]{64})$', verified, re.M) == [certificate],
                'apksigner does not verify one v2/v3 signer with the published certificate: ' + abi)
        run('zipalign-' + abi, [tools / 'zipalign.exe', '-c', '-P', '16', '4', signed])
        badging = apk_badging(signed, abi, 'signed-' + abi)
        native = apk_native_libraries(signed, abi)
        entries = apk_payload_unchanged(unsigned, signed)
        artifacts.append({'path': str(signed), 'abi': abi, 'sha256': sha(signed), 'bytes': signed.stat().st_size,
                          'unsigned_sha256': record['unsigned_sha256'], 'badging': badging, 'native_libraries': native,
                          'payload_entries': entries, 'status': 'PASS'})
        checks += [{'name': f'{abi}:{name}', 'status': 'PASS'}
                   for name in ('signing-receipt', 'apksigner', 'zipalign-16k', 'badging', 'native-libraries', 'payload')]
    source_guard()
    save('qualification-apk.json', {'commit': PIN, 'source': str(REPO), 'delivery': str(DELIVERY), 'status': 'PASS',
                                    'certificate_sha256': certificate, 'build_tools': BUILD_TOOLS, 'artifacts': artifacts, 'checks': checks,
                                    'limitations': ['Static checks of the signed APKs; no device or network test is run by this tool.'],
                                    'finished_utc': datetime.now(timezone.utc).isoformat()})
    print('PASS: APKs signed and verified', flush=True)

def apk_export():
    source_guard()
    output_guard()
    archive, apks = DELIVERY / apk_sources_name(), [child(DELIVERY, apk_name(abi)) for _, abi in APK_ABIS]
    # Before any receipt: a stray file can still be removed and this stage run again.
    apk_signed_delivery({apk.name for apk in apks}, 'remove them, then run apk-export again')
    run('source-export', [sys.executable, 'tools/package_android_sources.py', '--commit', PIN, '--output', archive,
                          *[argument for apk in apks for argument in ('--apk', apk)]])
    tree = git('rev-parse', 'HEAD^{tree}')
    save('apk-source-association.json', {'commit': PIN, 'tree': tree, 'source_archive': archive.name, 'source_archive_sha256': sha(archive),
                                         'apks': {apk.name: sha(apk) for apk in apks}, 'method': 'Local recorded builds of the clean pinned commit; the source archive records each signed APK.'})
    with child(DELIVERY, APK_INVENTORY).open('x', encoding='ascii', newline='\n') as out:
        for path in sorted(DELIVERY.iterdir()):
            if path.is_file() and path.name != APK_INVENTORY:
                out.write(sha(path) + '  ' + path.name + '\n')
    source_guard()
    save('apk-source-export.complete.json', {'commit': PIN, 'tree': tree, 'delivery_hashes': delivery_inventory(apk_delivery_names(), APK_INVENTORY),
                                             'inventory_sha256': sha(child(DELIVERY, APK_INVENTORY))})

def apk_release_evidence():
    """Bind every APK receipt to this commit, the published certificate and these exact files."""
    hashes = delivery_inventory(apk_delivery_names(), APK_INVENTORY)
    tree, certificate = git('rev-parse', 'HEAD^{tree}'), apk_certificate()
    abis = [abi for _, abi in APK_ABIS]
    verify_build_inputs('apk', tree)
    built = json.loads(child(REPORT, 'apk-build-output.json').read_text(encoding='utf-8'))
    qualification = json.loads(child(REPORT, 'qualification-apk.json').read_text(encoding='utf-8'))
    require(built.get('source_clean') is True and sorted(built['apks']) == sorted(abis), 'APK build output is incomplete')
    require(qualification['commit'] == PIN and Path(qualification['source']) == REPO and Path(qualification['delivery']) == DELIVERY and
            qualification['status'] == 'PASS' and qualification['certificate_sha256'] == certificate and bool(qualification['checks']) and
            all(row['status'] == 'PASS' for row in qualification['checks']) and len(qualification['artifacts']) == len(abis),
            'Qualification belongs to another campaign or failed')
    for abi in abis:
        name, record = apk_name(abi), built['apks'][abi]
        signed, size = DELIVERY / name, (DELIVERY / name).stat().st_size
        require(sha(child(REPORT, record['unsigned'])) == record['unsigned_sha256'], 'Unsigned APK changed: ' + abi)
        require(sha(child(REPORT, record['mapping'])) == record['mapping_sha256'], 'R8 mapping changed: ' + abi)
        signature = json.loads(child(REPORT, name + '.signature.json').read_text(encoding='utf-8'))
        require(signature['kind'] == 'apk' and signature['status'] == 'PASS' and signature['signature_verified'] is True and
                signature['payload_unchanged'] is True and Path(signature['input']) == REPORT / record['unsigned'] and
                Path(signature['output']) == signed and signature['unsigned_sha256'] == record['unsigned_sha256'] and
                signature['signed_sha256'] == hashes[name] and signature['bytes'] == size and signature['certificate_sha256'] == certificate,
                'Signing receipt differs from this delivery: ' + abi)
        rows = [row for row in qualification['artifacts'] if row.get('abi') == abi]
        require(len(rows) == 1 and Path(rows[0]['path']) == signed and rows[0]['sha256'] == hashes[name] and rows[0]['bytes'] == size and
                rows[0]['unsigned_sha256'] == record['unsigned_sha256'] and rows[0]['status'] == 'PASS' and
                rows[0].get('native_libraries') == list(APK_NATIVE_LIBRARIES),
                'Qualified APK differs from the current delivery: ' + abi)
    association = json.loads(child(REPORT, 'apk-source-association.json').read_text(encoding='utf-8'))
    require(association['commit'] == PIN and association['tree'] == tree and association['source_archive'] == apk_sources_name() and
            association['source_archive_sha256'] == hashes[apk_sources_name()] and
            association['apks'] == {apk_name(abi): hashes[apk_name(abi)] for abi in abis},
            'Source association belongs to another commit or delivery')
    complete = json.loads(child(REPORT, 'apk-source-export.complete.json').read_text(encoding='utf-8'))
    require(complete['commit'] == PIN and complete['tree'] == tree and complete['delivery_hashes'] == hashes and
            complete['inventory_sha256'] == sha(child(DELIVERY, APK_INVENTORY)), 'Source export was interrupted or changed')
    return {'hashes': hashes, 'tree': tree, 'qualification': qualification, 'certificate_sha256': certificate}

def apk_finalize():
    source_guard()
    public_tag_guard()
    output_guard()
    evidence = apk_release_evidence()
    expected = [*COMMON_BUILD_STEPS,
                *[step + abi for _, abi in APK_ABIS for step in ('build-apk-', 'aapt2-badging-unsigned-', 'sign-apk-',
                                                                 'apksigner-verify-', 'zipalign-', 'aapt2-badging-signed-')],
                'project-validation', 'source-export']
    checks = [success_receipt(name) for name in expected]
    validation, proof, _ = validated_campaign('apk')
    qualification, hashes = evidence['qualification'], evidence['hashes']
    save('config-build-selected.json', CONFIG)
    record = {'status': 'PASS', 'kind': 'github-apk', 'version': f'{VERSION_NAME}+{VERSION_CODE}', 'source_commit': PIN,
        'source_tree': evidence['tree'], 'code_checks_executed': True,
        'validation_scope': validation['scope'], 'validation_checks': validation['checks'], 'validation_proof': proof,
        'qualification_checks_passed': len(qualification['checks']), 'certificate_sha256': evidence['certificate_sha256'],
        'delivery_sha256': hashes, 'inventory': APK_INVENTORY, 'delivery': str(DELIVERY), 'checks': checks,
        'finished_utc': datetime.now(timezone.utc).isoformat(), 'github_upload': False, 'backend_changes': False,
        'vms_started': 0, 'limitations': qualification['limitations']}
    save('release-validation.json', record)
    print(json.dumps({k: v for k, v in record.items() if k not in ['checks', 'limitations']}, ensure_ascii=False))

def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('stage', choices=['build', 'validate', 'qualify', 'compare', 'export', 'finalize',
                                          'apk-build', 'apk-sign', 'apk-export', 'apk-finalize'])
    parser.add_argument('--kit', required=True)
    parser.add_argument('--source', default=str(Path(__file__).resolve().parents[1]))
    parser.add_argument('--run-name', required=True)
    parser.add_argument('--expected-commit', required=True)
    parser.add_argument('--tested-apk')
    parser.add_argument('--powershell')
    args = parser.parse_args(argv)
    configure(args)
    source_guard()
    globals()[args.stage.replace('-', '_')]()
    return 0
if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (RuntimeError, OSError, ValueError, KeyError) as error:
        print('FAIL: ' + str(error), file=sys.stderr)
        raise SystemExit(2)
