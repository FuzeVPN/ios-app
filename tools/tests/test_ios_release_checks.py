# SPDX-License-Identifier: MPL-2.0
"""Release toolchain checks of the iOS build (third audit, points 09 to 11).

- Release, signed and archive builds refuse an Xcode older than 26 or an
  iPhoneOS SDK older than 26.0, and the CI selects Xcode 26 explicitly.
- go.mod's toolchain line, the notices and the docs follow the pinned Go
  release; govulncheck runs on a schedule, not on every push.
- The OpenVPN 3 Core inventory names the pinned master commit, not 3.11.8,
  and gives the real reason for keeping it.

Fourth audit, point 13: the export compliance procedure is documented, and
the Runner's non-exempt encryption without ITSEncryptionExportComplianceCode
gives a warning, or an error for a delivery that requires the code.
"""

import contextlib
import io
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest import mock


ROOT = Path(__file__).resolve().parents[2]
IOS_SH = ROOT / "tools/lib/ios.sh"
BASH = shutil.which("bash")
sys.path.insert(0, str(ROOT / "tools/xcode"))
import validate_project  # noqa: E402
import flutter_build  # noqa: E402
import staging  # noqa: E402


def read(relative):
    return (ROOT / relative).read_text(encoding="utf-8")


def bash(script, *args):
    """Runs script after sourcing tools/lib/ios.sh; returns (status, stderr)."""
    result = subprocess.run(
        [BASH, "-c", 'source "$0"\n' + script, IOS_SH.as_posix(), *args],
        capture_output=True, text=True, timeout=60,
    )
    return result.returncode, result.stderr


@unittest.skipUnless(BASH, "bash is required")
class XcodeVersionTests(unittest.TestCase):
    def at_least(self, version, minimum):
        status, _ = bash('fuze_version_at_least "$1" "$2"', version, minimum)
        return status == 0

    def test_dotted_versions_compare_numerically(self):
        self.assertTrue(self.at_least("26", "26"))
        self.assertTrue(self.at_least("26.0", "26"))
        self.assertTrue(self.at_least("26.0.1", "26.0"))
        self.assertTrue(self.at_least("26.10", "26.9"))
        self.assertTrue(self.at_least("27.0", "26.0"))
        self.assertFalse(self.at_least("16.4", "26"))
        self.assertFalse(self.at_least("25.9.9", "26.0"))
        self.assertFalse(self.at_least("9", "26"))
        self.assertFalse(self.at_least("", "26"))
        self.assertFalse(self.at_least("26.x", "26"))

    def app_store_check(self, xcode_output, sdk):
        # Shell functions shadow the real tools, so the check runs anywhere.
        script = (
            'XCODE_OUTPUT="$1" SDK_VERSION="$2"\n'
            'xcodebuild() { printf "%s\\n" "$XCODE_OUTPUT"; }\n'
            'xcrun() { [[ -n "$SDK_VERSION" ]] || return 1; printf "%s\\n" "$SDK_VERSION"; }\n'
            'fuze_check_app_store_xcode'
        )
        return bash(script, xcode_output, sdk)

    def test_app_store_check_accepts_xcode_26_with_ios_26_sdk(self):
        for xcode, sdk in (("Xcode 26.6\nBuild version 17F113", "26.5"),
                           ("Xcode 26.0.1\nBuild version 17A400", "26.0"),
                           ("Xcode 27.0\nBuild version 18A1", "27.0")):
            with self.subTest(xcode=xcode, sdk=sdk):
                status, error = self.app_store_check(xcode, sdk)
                self.assertEqual(0, status, error)

    def test_app_store_check_refuses_older_xcode_or_sdk(self):
        cases = (
            ("Xcode 16.4\nBuild version 16F6", "18.5", "Xcode 16.4 is too old"),
            ("Xcode 26.6\nBuild version 17F113", "18.5", "SDK 18.5 is too old"),
            ("Xcode 26.6\nBuild version 17F113", "", "no iPhoneOS SDK"),
            ("xcodebuild: error: tool requires Xcode", "26.5", "could not read the Xcode version"),
        )
        for xcode, sdk, message in cases:
            with self.subTest(xcode=xcode, sdk=sdk):
                status, error = self.app_store_check(xcode, sdk)
                self.assertNotEqual(0, status)
                self.assertIn(message, error)

    def test_release_mode_runs_the_app_store_check(self):
        text = read("tools/lib/ios.sh")
        self.assertIn("FUZE_MIN_XCODE=26\n", text)
        self.assertIn("FUZE_MIN_IPHONEOS_SDK=26.0\n", text)
        body = text.split("fuze_check_xcode() {", 1)[1].split("\n}\n", 1)[0]
        self.assertIn('release) fuze_check_app_store_xcode "$version" ;;', body)


class BuildScriptTests(unittest.TestCase):
    def test_device_archive_requires_the_same_flutter_project_and_local_entry(self):
        with tempfile.TemporaryDirectory() as work:
            root = Path(work).resolve() / "native"
            other = root.with_name("copy")
            for path in (root, other):
                (path / "lib").mkdir(parents=True)
                (path / "lib/main.dart").touch()
            check = validate_project.check_flutter_archive
            check(root, {"FLUTTER_APPLICATION_PATH": str(root)})
            check(root, {"SOURCE_ROOT": str(root / "ios"), "FLUTTER_TARGET": "lib/main.dart"})
            check(root, {"FLUTTER_APPLICATION_PATH": str(root), "FLUTTER_TARGET": str(root / "lib/main.dart")})
            for project in ("", ".", str(other), str(root / "missing")):
                with self.subTest(project=project), self.assertRaisesRegex(SystemExit, "FLUTTER_APPLICATION_PATH"):
                    check(root, {"FLUTTER_APPLICATION_PATH": project})
            for target in ("", "lib/missing.dart", "../copy/lib/main.dart", str(other / "lib/main.dart")):
                with self.subTest(target=target), self.assertRaisesRegex(SystemExit, "FLUTTER_TARGET"):
                    check(root, {"FLUTTER_APPLICATION_PATH": str(root), "FLUTTER_TARGET": target})
            if os.name != "nt":
                alias = root.with_name("alias")
                alias.symlink_to(root, target_is_directory=True)
                check(root, {"FLUTTER_APPLICATION_PATH": str(alias)})
                (root / "lib/local.dart").symlink_to(other / "lib/main.dart")
                with self.assertRaisesRegex(SystemExit, "FLUTTER_TARGET"):
                    check(root, {"FLUTTER_APPLICATION_PATH": str(alias), "FLUTTER_TARGET": "lib/local.dart"})
        with mock.patch.object(os, "environ", dict(os.environ, FLUTTER_APPLICATION_PATH=str(ROOT / "ios"))):
            for flags in ([], ["--export-compliance"]):
                with self.assertRaisesRegex(SystemExit, "FLUTTER_APPLICATION_PATH"):
                    validate_project.main(["--flutter-archive", *flags])
        project = read("ios/Runner.xcodeproj/project.pbxproj")
        self.assertLess(project.index("validate_project.py"), project.index('xcode_backend.sh\\" build'))

    def test_device_release_and_signed_builds_require_xcode_26(self):
        text = read("tools/build-ios.sh")
        cases = text.split('case "$*" in', 1)[1].split("esac", 1)[0]
        self.assertIn('"") args+=(--release --no-codesign) ;;', cases)
        self.assertIn("--signed) args+=(--release --codesign) ;;", cases)
        self.assertIn("--simulator) sdk=iphonesimulator;", cases)
        after = text.split("esac", 1)[1]
        self.assertRegex(after, r'if \[\[ "\$sdk" == iphoneos \]\]; then\n\s+fuze_check_xcode release\n')
        # The check happens before any Flutter or native work.
        self.assertLess(after.index("fuze_check_xcode release"), after.index("fuze_verify_flutter"))
        self.assertLess(after.index("fuze_check_xcode release"), after.index("build-native.sh"))

    def test_xcode_release_and_archive_build_phase_requires_xcode_26(self):
        # tools/tests/test_check_source_url.py runs this phase with stubs.
        text = read("tools/build-native.sh")
        self.assertIn('if [[ "$*" == --from-xcode && "${ACTION:-}" == install '
                      '&& "${PLATFORM_NAME:-}" == iphoneos ]]; then\n  xcode_archive=1\n', text)
        self.assertIn('if [[ "$xcode_archive" == 1 || ( "$*" == --from-xcode && "${CONFIGURATION:-}" == Release '
                      '&& "${PLATFORM_NAME:-}" == iphoneos ) ]]; then\n  fuze_check_xcode release\n', text)


class WorkflowTests(unittest.TestCase):
    def setUp(self):
        self.workflow = read(".github/workflows/ios.yml")

    def test_macos_jobs_select_xcode_26(self):
        self.assertNotIn("macos-15", self.workflow)
        selected = re.search(r"(?m)^  FUZE_XCODE: (\S+)$", self.workflow)
        self.assertIsNotNone(selected)
        self.assertRegex(selected.group(1), r"^/Applications/Xcode_26(\.[0-9]+)*\.app$")
        for name in ("swift", "build"):
            with self.subTest(job=name):
                job = self.workflow.split("\n  %s:\n" % name, 1)[1]
                job = re.split(r"\n  [a-z]+:\n", job, maxsplit=1)[0]
                self.assertIn("runs-on: macos-26\n", job)
                select = job.index("sudo xcode-select --switch \"$FUZE_XCODE/Contents/Developer\"")
                self.assertLess(job.index("Check out source"), select)
                self.assertIn("fuze_check_app_store_xcode", job[select:])
                first_build = min(job.index(marker) for marker in ("tools/tests/*.sh", "bootstrap-ios.sh")
                                  if marker in job)
                self.assertLess(job.index("fuze_check_app_store_xcode"), first_build)

    def test_govulncheck_runs_weekly_and_on_demand_only(self):
        self.assertIn("  schedule:\n    - cron: '17 5 * * 1'\n", self.workflow)
        self.assertIn("group: ios-${{ github.workflow }}-${{ github.event_name }}-${{ github.ref }}",
                      self.workflow)
        job = self.workflow.split("\n  govulncheck:\n", 1)[1]
        self.assertIn("    if: github.event_name == 'schedule' || github.event_name == 'workflow_dispatch'\n", job)
        self.assertIn("runs-on: macos-26\n", job)
        self.assertIn("run: bash tools/govulncheck-engine.sh\n", job)
        self.assertLess(job.index("xcode-select --switch"), job.index("govulncheck-engine.sh"))
        # The scheduled run does not rebuild everything.
        for name in ("goldens", "swift", "build"):
            with self.subTest(job=name):
                other = self.workflow.split("\n  %s:\n" % name, 1)[1]
                other = re.split(r"\n  [a-z]+:\n", other, maxsplit=1)[0]
                self.assertIn("    if: github.event_name != 'schedule'\n", other)

    def test_dependency_resolution_must_keep_the_tree_clean(self):
        # check_source_url.py --require-head refuses an archive otherwise.
        job = self.workflow.split("\n  build:\n", 1)[1]
        job = re.split(r"\n  [a-z]+:\n", job, maxsplit=1)[0]
        check = job.index("git status --porcelain --untracked-files=no")
        self.assertLess(job.index("tools/bootstrap-ios.sh"), check)
        self.assertLess(check, job.index("tools/build-ios.sh"))
        self.assertIn("lib/l10n/generated/** text eol=lf\n", read(".gitattributes"))
        # Flutter adds the platform folders it finds to this list.
        self.assertIn("    - ios/**\n", read("analysis_options.yaml"))
        generated = sorted((ROOT / "lib/l10n/generated").glob("*.dart"))
        self.assertGreater(len(generated), 1)
        for path in generated:
            with self.subTest(file=path.name):
                self.assertNotIn(b"\r", path.read_bytes())

    def test_source_url_check_is_not_run_on_every_push(self):
        self.assertNotIn("tools/check_source_url.py", self.workflow)
        self.assertIn("tools/tests/test_check_source_url.py", self.workflow)
        self.assertIn("tools/tests/test_ios_release_checks.py", self.workflow)


class GoToolchainTests(unittest.TestCase):
    def setUp(self):
        self.pins = json.loads(read("tools/dependency-pins.json"))["go"]
        self.version = self.pins["version"]

    def test_pins_describe_one_go_release(self):
        self.assertRegex(self.version, r"^[0-9]+\.[0-9]+\.[0-9]+$")
        self.assertEqual(".toolchain/go" + self.version, self.pins["goroot"])
        for arch, pin in self.pins["darwin"].items():
            with self.subTest(arch=arch):
                name = "go%s.darwin-%s.tar.gz" % (self.version, arch)
                self.assertEqual(name, pin["name"])
                self.assertEqual("https://go.dev/dl/" + name, pin["url"])
                self.assertEqual("SHA256", pin["algorithm"])
                self.assertRegex(pin["sha256"], r"^[0-9a-f]{64}$")
                self.assertEqual(pin["sha256"], pin["hash"])

    def test_go_mod_toolchain_follows_the_pin(self):
        text = read("ios/engine/go.mod")
        self.assertRegex(text, r"(?m)^toolchain go%s$" % re.escape(self.version))
        language = re.search(r"(?m)^go ([0-9.]+)$", text).group(1)
        as_tuple = lambda value: tuple(int(part) for part in value.split("."))
        self.assertLessEqual(as_tuple(language), as_tuple(self.version))

    def test_build_engine_checks_go_mod_against_the_pin(self):
        text = read("tools/build-engine.sh")
        self.assertIn('module.get("Toolchain") != "go" + go_version', text)

    def test_govulncheck_uses_the_pins(self):
        pin = json.loads(read("tools/dependency-pins.json"))["govulncheck"]
        self.assertEqual("golang.org/x/vuln/cmd/govulncheck", pin["package"])
        self.assertRegex(pin["version"], r"^v[0-9]+\.[0-9]+\.[0-9]+$")
        script = read("tools/govulncheck-engine.sh")
        self.assertIn('package="$(fuze_pin govulncheck.package)"', script)
        self.assertIn('version="$(fuze_pin govulncheck.version)"', script)
        self.assertIn('"$go" install "$package@$version"', script)
        self.assertIn("export GOSUMDB=sum.golang.org GONOPROXY=none GONOSUMDB=none", script)
        # go list must resolve to the pinned compiler, for the iOS device target.
        self.assertIn('export PATH="$(dirname "$go"):$PATH"', script)
        self.assertIn("GOOS=ios GOARCH=arm64 CGO_ENABLED=1", script)
        self.assertTrue(script.rstrip().endswith('"$tools/govulncheck" ./...'))
        self.assertIn("tools/govulncheck-engine.sh", read("docs/IOS.md"))

    def test_engine_notice_names_the_pinned_go(self):
        # Shown on the Licences screen for libfuzeengine.a.
        notice = read("licenses/fuzeengine-NOTICES.txt")
        self.assertEqual({self.version}, set(re.findall(r"\bGo ([0-9]+\.[0-9]+\.[0-9]+)\b", notice)))

    def test_module_patches_and_notices_match_the_build_inputs(self):
        pins = json.loads(read("tools/dependency-pins.json"))
        notices = read("THIRD_PARTY_NOTICES.md")
        for name in ("xray", "amneziawg"):
            with self.subTest(module=name):
                paths = pins[name]["patched_files_sha256"]
                self.assertTrue(paths)
                patch = read(pins[name]["patch"])
                self.assertCountEqual(paths.keys(), re.findall(r"(?m)^\+\+\+ b/(.+)$", patch))
                for path in paths:
                    self.assertIn(f"`{path}`", notices)
        self.assertIn("xray.patched_files_sha256", read("LICENSING.md"))

    def test_ios_documents_name_the_pinned_go(self):
        go = re.compile(r"\bGo ([0-9]+\.[0-9]+\.[0-9]+)\b")
        self.assertEqual({self.version}, set(go.findall(read("docs/IOS.md"))))
        self.assertLessEqual(set(go.findall(read("THIRD_PARTY_NOTICES.md"))), {self.version})
        rows = [line for line in read("THIRD_PARTY_NOTICES.md").splitlines()
                if line.startswith("| Go, bibliothèque standard et runtime |")]
        self.assertEqual(1, len(rows))
        self.assertTrue(rows[0].startswith("| Go, bibliothèque standard et runtime | %s |" % self.version))


@unittest.skipUnless(BASH, "bash is required")
class EngineCacheTests(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory(prefix="engine cache ")
        self.addCleanup(work.cleanup)
        self.work = Path(work.name)
        self.builder = read("tools/build-engine.sh")

    def shell(self, script):
        result = subprocess.run([BASH, "-c", "set -euo pipefail\n" + script],
                                cwd=self.work, capture_output=True, text=True, timeout=30)
        self.assertEqual(0, result.returncode, result.stderr)
        return result.stdout.strip()

    def test_hash_and_compilation_use_the_same_copy_during_an_edit(self):
        copy = self.builder.index('mkdir -p "$stage/inputs/tools/lib"')
        recipe = self.builder[copy:self.builder.index('source "$stage/inputs/tools/build-engine.sh"', copy)]
        begin = self.builder.index('cp "$FUZE_ROOT/tools/dependency-pins.json"')
        end = self.builder.index('go_version=', begin)
        stamp = self.builder[self.builder.index('cd "$stage"\n# The stamp'):self.builder.index("pending=()")]
        setup = """
FUZE_ROOT="$PWD"
checkout="$FUZE_ROOT"
stage="$PWD/build"
FUZE_PINS="$stage/inputs/tools/dependency-pins.json"
# Git Bash supplies sha256sum instead of shasum.
if ! command -v shasum >/dev/null; then
  shasum() { shift 2; sha256sum "$@"; }
fi
fuze_pin() {
  case "$1" in
    go_modules.directory) echo ios/engine ;;
    *.patch) echo "ios/engine/$1" ;;
    *) exit 1 ;;
  esac
}
mkdir -p tools/lib ios/engine/{include,testdata}
touch tools/{dependency-pins.json,build-engine.sh} tools/lib/{patch_engine_modules.py,common.sh}
touch ios/engine/{go.mod,go.sum,include/fuzeengine.h,xray.patch,amneziawg.patch}
echo A > ios/engine/engine.go
"""
        script = setup + recipe + self.builder[begin:end] + stamp + """
original="$source_hash"
echo B > "$FUZE_ROOT/ios/engine/engine.go"
echo C > "$FUZE_ROOT/tools/build-engine.sh"
echo D > "$FUZE_ROOT/tools/lib/common.sh"
""" + stamp + """
[[ "$source_hash" == "$original" ]]
echo C > inputs/tools/build-engine.sh
""" + stamp + """
[[ "$source_hash" != "$original" ]]
cat engine.go
cat "$FUZE_ROOT/ios/engine/engine.go"
"""
        self.assertEqual(["A", "B"], self.shell(script).splitlines())

    def test_project_path_with_apostrophe_is_one_cgo_argument(self):
        import shlex
        for name in ("api_darwin.go", "logsink_darwin.go"):
            self.assertIn("#cgo CFLAGS: -Iinclude\n", read("ios/engine/" + name))
        flags = re.search(r'(?m)^    flags=(.*)$', self.builder)[1]
        cflags = re.search(r'CGO_CFLAGS=(.+) CGO_LDFLAGS=', self.builder)[1]
        stage = "/tmp/R&D (Alice's copy)/build"
        sdk = "/Applications/Xcode 26 (Alice's copy).app/sdk"
        actual = self.shell(f"""stage="{stage}"
sdk="{sdk}"
triple=arm64-apple-ios16.0
flags={flags}
CGO_CFLAGS={cflags}
printf '%s' "$CGO_CFLAGS"
""")
        self.assertEqual(["-O2", "-isysroot", sdk, "-target", "arm64-apple-ios16.0",
                          f"-ffile-prefix-map={stage}=fuzeengine"], shlex.split(actual))

    def test_go_compiler_path_remains_a_single_argument(self):
        values = re.findall(r'\bCC=(\S+) SDKROOT=', self.builder)
        self.assertEqual(2, len(values))
        for value in values:
            for path in ("/Applications/Xcode.app/clang", "/Applications/Xcode 26.app/clang"):
                with self.subTest(value=value, path=path):
                    actual = self.shell(f'cc="{path}"\nhost_cc="$cc"\nCC={value}\nprintf "%s" "$CC"')
                    self.assertEqual(f'"{path}"', actual)

    @unittest.skipIf(sys.platform == "win32", "the Darwin builder uses POSIX file locks")
    def test_cache_lock_stays_held_until_the_build_shell_exits(self):
        import fcntl
        begin = self.builder.index('exec 9>"$FUZE_NATIVE_DIR/.fuzeengine.lock"')
        end = self.builder.index("\n\n", begin)
        self.assertLess(begin, self.builder.index("source_hash="))
        # A separate open must conflict even after the helper process exits.
        self.shell("FUZE_NATIVE_DIR=.\n" + self.builder[begin:end] + """
/usr/bin/python3 -I - <<'PY'
import fcntl
with open(".fuzeengine.lock") as stream:
    try:
        fcntl.flock(stream, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        pass
    else:
        raise SystemExit("a concurrent producer can enter the cache")
PY
""")
        with (self.work / ".fuzeengine.lock").open() as stream:
            fcntl.flock(stream, fcntl.LOCK_EX | fcntl.LOCK_NB)

    def go_install(self, path_version):
        """The SDK in the archive, and a script that installs it while PATH has another go."""
        import tarfile
        begin = self.builder.index('exec 8>"$FUZE_TOOLCHAIN/.go-install.lock"')
        install = self.builder[begin:self.builder.index('exec 8>&-', begin)] + 'exec 8>&-\n'
        source = self.work / "source"
        source.write_text("#!/bin/sh\necho 'go version go1.2.3 darwin/arm64'\n")
        source.chmod(0o755)
        store = self.work / "downloads"
        store.mkdir()
        with tarfile.open(store / "sdk.tar.gz", "w:gz") as archive:
            archive.add(source, arcname="go/bin/go")
        script = """
FUZE_TOOLCHAIN="$PWD"
go_host=arm64
go_version=1.2.3
expected="go version go1.2.3 darwin/arm64"
go() { echo 'go version %s darwin/arm64'; }
fuze_pin() { echo sdk.tar.gz; }
fuze_fetch() { test -s "$3"; }
fuze_die() { echo "$*" >&2; exit 1; }
fuze_log() { :; }
""" % path_version + install
        return source, script

    @unittest.skipIf(sys.platform == "win32", "SDK installation requires POSIX locks and executable bits")
    def test_a_go_of_the_pinned_version_in_path_is_not_the_verified_sdk(self):
        source, script = self.go_install("go1.2.3")
        self.assertEqual("go1.2.3/bin/go", self.shell(script + 'echo "${go#"$PWD"/}"\n'))
        self.assertEqual(source.read_bytes(), (self.work / "go1.2.3/bin/go").read_bytes())

    def test_govulncheck_scans_with_the_verified_sdk_only(self):
        script = read("tools/govulncheck-engine.sh")
        begin = script.index('go="$FUZE_TOOLCHAIN/go$go_version/bin/go"')
        choose = script[begin:script.index('\ntools="$FUZE_TOOLCHAIN', begin)]
        (self.work / "tools").mkdir()
        (self.work / "tools/build-engine.sh").write_bytes(b"""[[ "$*" == --initialize ]] || exit 1
mkdir -p go1.2.3/bin
printf '%s\\n' '#!/bin/sh' "echo 'go version go1.2.3 darwin/arm64'" > go1.2.3/bin/go
chmod +x go1.2.3/bin/go
echo installed >> installs
""")
        setup = """
FUZE_ROOT=.
FUZE_TOOLCHAIN=.
go_version=1.2.3
expected="go version go1.2.3 darwin/arm64"
go() { echo "$expected"; }
fuze_die() { echo "$*" >&2; exit 1; }
"""
        # The second scan finds the SDK the first one installed.
        for _ in range(2):
            self.assertEqual("./go1.2.3/bin/go", self.shell(setup + choose + '\necho "$go"\n'))
        self.assertEqual("installed\n", (self.work / "installs").read_text())

    @unittest.skipIf(sys.platform == "win32", "SDK installation requires POSIX locks and executable bits")
    def test_partial_go_sdk_is_preserved_and_replaced_once(self):
        source, script = self.go_install("go1.0")
        sdk = self.work / "go1.2.3"
        go = sdk / "bin/go"
        self.shell(script)
        self.assertEqual(source.read_bytes(), go.read_bytes())
        for index, state in enumerate(("empty", "missing", "not executable"), start=1):
            with self.subTest(state=state):
                if state == "not executable":
                    go.chmod(0o644)
                else:
                    go.unlink()
                    if state == "empty":
                        go.parent.rmdir()
                # Two builds with different output directories can share this SDK.
                self.shell("(\n" + script + ") & first=$!\n" + script + 'wait "$first"\n')
                self.assertEqual(source.read_bytes(), go.read_bytes())
                self.assertTrue(go.stat().st_mode & 0o111)
                self.assertFalse((sdk / "go").exists())
                self.assertEqual(index, len(list(self.work.glob(".go-incomplete.*/go1.2.3"))))

    def test_interrupted_publication_never_reuses_a_different_engine(self):
        # Run the real cache check and publication with tiny stand-ins for
        # two builds whose Go implementation differs but whose header matches.
        start = self.builder.index('  if [[ "$force"')
        check = self.builder[start:self.builder.index("\ndone", start)]
        start = self.builder.index('  library="$FUZE_NATIVE_DIR/')
        publish = self.builder[start:self.builder.index('  fuze_log "$library', start)]
        setup = """
platform=iphoneos
force=0
FUZE_NATIVE_DIR=out
directory=out/iphoneos/lib
header=out/fuzeengine.h
stage=stage
pending=()
slices=(stage/input.a)
fuze_log() { :; }
if ! command -v shasum >/dev/null; then
  shasum() { shift 2; sha256sum "$@"; }
fi
fuze_sha256() { shasum -a 256 "$1" | awk '{print $1}'; }
"""
        lib = self.work / "out/iphoneos/lib"
        stage = self.work / "stage"
        stage.mkdir()
        (self.work / "include").mkdir()
        (self.work / "include/fuzeengine.h").write_bytes(b"common header")

        def prepare(version):
            (stage / "input.a").write_bytes(version)
            (stage / "iphoneos.stamp").write_bytes(b"stamp " + version)

        def pending():
            return self.shell(setup + check + '\necho "${pending[0]:-}"')

        prepare(b"v1.0")
        self.shell(setup + publish)
        self.assertEqual("", pending())
        for data in (b"", b"v", b"v1.1"):
            with self.subTest(data=data):
                (lib / "libfuzeengine.a").write_bytes(data)
                self.assertEqual("iphoneos", pending())
                self.shell(setup + publish)
                self.assertEqual("", pending())

        for last_step in ('rm -f "$stamp"', 'mv "$library.partial" "$library"',
                          'mv "$header.partial" "$header"', 'mv "$stamp.partial" "$stamp"'):
            with self.subTest(interrupt_after=last_step):
                prepare(b"A")
                self.shell(setup + publish)
                self.assertEqual("", pending())
                prepare(b"B")
                self.shell(setup + publish[:publish.index(last_step) + len(last_step)])
                prepare(b"A")
                self.assertEqual("iphoneos", pending())
                self.shell(setup + publish)
                self.assertEqual(b"A", (lib / "libfuzeengine.a").read_bytes())
                self.assertEqual("", pending())


class OpenVpnInventoryTests(unittest.TestCase):
    def setUp(self):
        self.pin = json.loads(read("tools/openvpn-pins.json"))["openvpn3"]

    def test_pin_names_the_master_commit(self):
        self.assertEqual("3.12_git", self.pin["version"])
        self.assertEqual("master", self.pin["branch"])
        self.assertRegex(self.pin["commit"], r"^[0-9a-f]{40}$")
        self.assertTrue(self.pin["url"].endswith("/" + self.pin["commit"]))
        self.assertIn("release/3.11.8", self.pin["description"])
        self.assertIn("3.11.x", self.pin["description"])
        self.assertIn("CVE-2026-106017", self.pin["description"])

    def test_no_document_claims_an_apple_nat64_asio_fix(self):
        # tools/lib/openvpn.py extracts only client/, openvpn/ and the license
        # files of the Core archive: the Asio patches under deps/ (Apple NAT64
        # included) are never applied, and nothing defines ASIO_APPLE_NAT64.
        extract = read("tools/lib/openvpn.py")
        self.assertIn('"client", "openvpn", "LICENSE.md", "LICENSES"', extract)
        claim = re.compile(r"(?i)NAT64 Asio|Asio NAT64|carries the Apple NAT64|embarque le correctif")
        for name in ("tools/openvpn-pins.json", "THIRD_PARTY_NOTICES.md", "docs/IOS.md",
                     "licenses/OpenVPN3-NOTICES.txt", "LICENSING.md"):
            with self.subTest(document=name):
                text = " ".join(read(name).split())
                self.assertIsNone(claim.search(text))
        self.assertIn("(Apple NAT64 included) are not applied and ASIO_APPLE_NAT64 is not defined",
                      self.pin["description"])
        for name in ("THIRD_PARTY_NOTICES.md", "docs/IOS.md"):
            with self.subTest(document=name):
                text = " ".join(read(name).split())
                self.assertIn("dont celui pour NAT64 sur Apple, ne sont pas appliqués", text)
                self.assertIn("CVE-2026-106017", text)
        # The Core's preprocessor definitions: no ASIO_APPLE_NAT64 among them.
        for name in ("ios/Configs/PacketTunnel.xcconfig", "ios/Runner.xcodeproj/project.pbxproj",
                     "tools/xcode/generate_project.py", "tools/lib/openvpn.py", "tools/build-openvpn.sh"):
            with self.subTest(source=name):
                self.assertNotIn("ASIO_APPLE_NAT64", read(name))
        self.assertIn("USE_ASIO=1 ASIO_STANDALONE=1", read("ios/Configs/PacketTunnel.xcconfig"))

    def test_inventories_do_not_present_the_core_as_3_11_8(self):
        commit, short = self.pin["commit"], self.pin["commit"][:8]
        notice = read("licenses/OpenVPN3-NOTICES.txt")
        self.assertIn("OpenVPN 3 Core 3.12_git (master branch, commit %s," % short, notice)
        self.assertIn("/tree/" + commit, notice)
        self.assertNotRegex(notice, r"openvpn3-3\.11|Core 3\.11")
        rows = [line for line in read("THIRD_PARTY_NOTICES.md").splitlines()
                if line.startswith("| OpenVPN 3 Core |")]
        self.assertEqual(1, len(rows))
        self.assertIn("3.12_git (`master`, commit %s" % short, rows[0])
        self.assertIn("/tree/" + commit, rows[0])
        for name in ("THIRD_PARTY_NOTICES.md", "docs/IOS.md"):
            with self.subTest(document=name):
                text = " ".join(read(name).split())
                self.assertFalse("Core 3.11.8" in text, "Core presented as 3.11.8")
                self.assertIn("master", text)
                self.assertRegex(text, r"`master` \*\*et\*\* ceux de la ligne 3\.11\.x|`master` et de la ligne 3\.11\.x")


class ExportComplianceTests(unittest.TestCase):
    NAME = "ios/Runner/Info.plist"

    def run_check(self, plist, require=False):
        error = io.StringIO()
        with contextlib.redirect_stderr(error):
            result = validate_project.check_export_compliance(plist, self.NAME, require)
        return result, error.getvalue()

    def test_missing_code_warns_without_failing(self):
        result, error = self.run_check({"ITSAppUsesNonExemptEncryption": True})
        self.assertIn("has no valid ITSEncryptionExportComplianceCode", result)
        self.assertEqual("warning: " + result + "\n", error)
        for code in ("", " ", "$(FUZE_EXPORT_CODE)", 12, None):
            with self.subTest(code=code):
                result, _ = self.run_check({"ITSAppUsesNonExemptEncryption": True,
                                            "ITSEncryptionExportComplianceCode": code})
                self.assertIsNotNone(result)

    def test_missing_code_fails_when_the_delivery_requires_it(self):
        with self.assertRaisesRegex(SystemExit, "^error: ios/Runner/Info.plist has no valid "
                                                "ITSEncryptionExportComplianceCode"):
            self.run_check({"ITSAppUsesNonExemptEncryption": True}, require=True)

    def test_assigned_code_passes(self):
        plist = {"ITSAppUsesNonExemptEncryption": True,
                 "ITSEncryptionExportComplianceCode": "0a1b2c3d-4e5f-6789-abcd-ef0123456789"}
        for require in (False, True):
            with self.subTest(require=require):
                self.assertEqual((None, ""), self.run_check(plist, require))

    def test_the_encryption_declaration_cannot_be_dropped(self):
        # OpenSSL, OpenVPN 3 and the Go engine are not iOS encryption: declaring
        # none would skip the questions, it never passes.
        for plist in ({}, {"ITSAppUsesNonExemptEncryption": False},
                      {"ITSAppUsesNonExemptEncryption": "YES"},
                      {"ITSAppUsesNonExemptEncryption": False, "ITSEncryptionExportComplianceCode": "x"}):
            with self.subTest(plist=plist):
                with self.assertRaisesRegex(SystemExit, "must declare ITSAppUsesNonExemptEncryption true"):
                    self.run_check(plist)

    def test_apple_bundle_identity(self):
        config = read("ios/Configs/Common.xcconfig").splitlines()
        self.assertIn("FUZE_BUNDLE_ID = com.fuzevpn.app", config)
        self.assertIn("FUZE_TUNNEL_BUNDLE_ID = $(FUZE_BUNDLE_ID).tunnel", config)
        self.assertIn("FUZE_APP_GROUP = group.$(FUZE_BUNDLE_ID)", config)
        runner = validate_project.read_plist(ROOT / "ios/Runner/Info.plist")
        tunnel = validate_project.read_plist(ROOT / "ios/PacketTunnel/Info.plist")
        self.assertEqual("macos-app", runner["CFBundleName"])
        self.assertEqual("FuzeVPN", runner["CFBundleDisplayName"])
        self.assertEqual("FuzeVPN Tunnel", tunnel["CFBundleDisplayName"])

    def test_runner_info_plist(self):
        with (ROOT / self.NAME).open("rb") as stream:
            plist = plistlib.load(stream)
        self.assertIs(True, plist["ITSAppUsesNonExemptEncryption"])
        error = io.StringIO()
        with contextlib.redirect_stderr(error):
            self.assertEqual(0, validate_project.main(["--export-compliance"]))
        if "ITSEncryptionExportComplianceCode" in plist:
            self.assertEqual("", error.getvalue())
            self.assertEqual(0, validate_project.main(["--export-compliance",
                                                       "--require-export-compliance"]))
        else:
            # The code is assigned by App Store Connect: until then, CI only warns.
            self.assertIn("warning: ios/Runner/Info.plist has no valid", error.getvalue())
            with self.assertRaises(SystemExit):
                validate_project.main(["--export-compliance", "--require-export-compliance"])
        with contextlib.redirect_stderr(io.StringIO()):
            with self.assertRaisesRegex(SystemExit, "does not take --bundle"):
                validate_project.main(["--export-compliance", "--bundle", "Runner.app"])

    def make_bundle(self, folder, code=None):
        """An unsigned Runner.app with binary Info.plists, as Xcode writes them."""
        app = Path(folder) / "Runner.app"
        extension = app / "PlugIns/PacketTunnel.appex"
        common = {"FuzeAppGroup": "group." + validate_project.APP_ID,
                  "FuzeTunnelBundleIdentifier": validate_project.TUNNEL_ID,
                  "MinimumOSVersion": "16.0", "CFBundleShortVersionString": "1.4.0",
                  "CFBundleVersion": "80400", "DTPlatformName": "iphoneos"}
        runner = dict(common, CFBundleIdentifier=validate_project.APP_ID, CFBundleExecutable="Runner",
                      FuzeKeychainAccessGroup="ABCDE12345." + validate_project.APP_ID,
                      ITSAppUsesNonExemptEncryption=True)
        if code is not None:
            runner["ITSEncryptionExportComplianceCode"] = code
        tunnel = dict(common, CFBundleIdentifier=validate_project.TUNNEL_ID,
                      CFBundleExecutable="PacketTunnel",
                      NSExtension={"NSExtensionPointIdentifier": validate_project.EXTENSION_POINT,
                                   "NSExtensionPrincipalClass": "FuzeTunnel.PacketTunnelProvider"})
        for bundle, info in ((app, runner), (extension, tunnel)):
            bundle.mkdir(parents=True, exist_ok=True)
            (bundle / "Info.plist").write_bytes(plistlib.dumps(info, fmt=plistlib.FMT_BINARY))
            (bundle / "PrivacyInfo.xcprivacy").write_bytes(plistlib.dumps({}, fmt=plistlib.FMT_BINARY))
            (bundle / info["CFBundleExecutable"]).write_bytes(b"")
        for name in ("App", "Flutter"):
            framework = app / f"Frameworks/{name}.framework"
            framework.mkdir(parents=True)
            (framework / name).write_bytes(b"")
        return app

    def check_bundle(self, app, require=False):
        error = io.StringIO()
        # lipo is the only tool an unsigned bundle needs.
        with mock.patch.object(validate_project.subprocess, "check_output",
                               return_value="arm64\n") as lipo, \
                contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(error):
            validate_project.check_bundle(app, require)
        self.assertEqual(2, lipo.call_count)
        return error.getvalue()

    def test_compiled_bundle_is_checked(self):
        with tempfile.TemporaryDirectory() as folder:
            app = self.make_bundle(folder)
            self.assertTrue((app / "Info.plist").read_bytes().startswith(b"bplist00"))
            error = self.check_bundle(app)
            self.assertIn(f"warning: {app}/Info.plist has no valid ITSEncryptionExportComplianceCode",
                          error)
            with self.assertRaisesRegex(SystemExit, "has no valid ITSEncryptionExportComplianceCode"):
                self.check_bundle(app, require=True)
        with tempfile.TemporaryDirectory() as folder:
            app = self.make_bundle(folder, code="0a1b2c3d-4e5f-6789-abcd-ef0123456789")
            for require in (False, True):
                with self.subTest(require=require):
                    self.assertEqual("", self.check_bundle(app, require))
        with tempfile.TemporaryDirectory() as folder:
            app = self.make_bundle(folder)
            info = plistlib.loads((app / "Info.plist").read_bytes())
            del info["ITSAppUsesNonExemptEncryption"]
            (app / "Info.plist").write_bytes(plistlib.dumps(info, fmt=plistlib.FMT_BINARY))
            with self.assertRaisesRegex(SystemExit, "must declare ITSAppUsesNonExemptEncryption true"):
                self.check_bundle(app)

    def signed_bundle(self, app, runner=None, tunnel=None, **options):
        extension = app / "PlugIns/PacketTunnel.appex"

        def signed_output(args, **kwargs):
            if args[:3] == ["xcrun", "lipo", "-archs"]:
                return "arm64\n"
            self.assertEqual(["codesign", "-d", "--entitlements", "-"], args[:-1])
            self.assertIn(args[-1], (app, extension))
            own_app = args[-1] == app
            bundle = validate_project.APP_ID if own_app else validate_project.TUNNEL_ID
            app_id = "ABCDE12345." + bundle
            rights = {"application-identifier": app_id, "keychain-access-groups": [app_id],
                      "com.apple.security.application-groups": ["group.com.fuzevpn.app"],
                      "com.apple.developer.networking.networkextension": ["packet-tunnel-provider"]}
            if own_app:
                rights["com.apple.developer.applesignin"] = ["Default"]
            for key, value in ((runner if own_app else tunnel) or {}).items():
                if value is None:
                    del rights[key]
                else:
                    rights[key] = value
            return plistlib.dumps(rights)

        with mock.patch.object(subprocess, "check_output", side_effect=signed_output) as output, \
                mock.patch.object(subprocess, "run") as verify, contextlib.redirect_stdout(io.StringIO()):
            validate_project.check_bundle(app, **options)
        self.assertEqual({app, extension}, {c.args[0][-1] for c in output.call_args_list
                                           if c.args[0][0] == "codesign"})
        for target in (app, extension):
            verify.assert_any_call(["codesign", "--verify", "--strict", target], check=True)

    def test_app_and_extension_need_signed_network_extension_and_app_group(self):
        with tempfile.TemporaryDirectory() as folder:
            app = self.make_bundle(folder, code="example")
            (app / "embedded.mobileprovision").touch()
            self.signed_bundle(app)
            for target in ("runner", "tunnel"):
                for key in ("com.apple.security.application-groups",
                            "com.apple.developer.networking.networkextension"):
                    for bad in (None, [], ["other"], "group.com.fuzevpn.app"):
                        with self.subTest(target=target, key=key, bad=bad), \
                                self.assertRaisesRegex(SystemExit, "signature lacks"):
                            self.signed_bundle(app, **{target: {key: bad}})

    def test_sign_in_with_apple_is_signed_only_on_runner(self):
        with tempfile.TemporaryDirectory() as folder:
            app = self.make_bundle(folder, code="example")
            key = "com.apple.developer.applesignin"
            self.signed_bundle(app, require_signed=True)
            for target, value in (("runner", None), ("runner", []), ("runner", ["Other"]),
                                  ("tunnel", ["Default"])):
                with self.subTest(target=target, value=value), self.assertRaisesRegex(SystemExit, "Sign in with Apple"):
                    self.signed_bundle(app, require_signed=True, **{target: {key: value}})

    def test_signed_keychain_matches_each_target_even_without_embedded_profiles(self):
        with tempfile.TemporaryDirectory() as folder:
            app = self.make_bundle(folder, code="example")
            groups = "keychain-access-groups"
            self.signed_bundle(app, tunnel={groups: None}, require_signed=True)
            (app / "_CodeSignature").mkdir()
            self.signed_bundle(app)
            for target, change in (
                ("runner", {groups: None}),
                ("runner", {groups: ["OTHER12345.com.fuzevpn.app"]}),
                ("tunnel", {groups: ["ABCDE12345.com.fuzevpn.app"]}),
                ("tunnel", {"application-identifier": "ABCDE12345.com.fuzevpn.app"}),
            ):
                with self.subTest(target=target, change=change), self.assertRaises(SystemExit):
                    self.signed_bundle(app, require_signed=True, **{target: change})

    def test_exported_version_must_match_the_build_request_on_both_targets(self):
        with tempfile.TemporaryDirectory() as folder:
            app = self.make_bundle(folder, code="example")
            expected = ("1.4.0", "80400")
            self.signed_bundle(app, require_signed=True, expected_version=expected)
            with self.assertRaisesRegex(SystemExit, "expected .*80401"):
                self.signed_bundle(app, require_signed=True, expected_version=("1.4.0", "80401"))
            info = app / "PlugIns/PacketTunnel.appex/Info.plist"
            signed = plistlib.loads(info.read_bytes())
            signed["CFBundleVersion"] = "80401"
            info.write_bytes(plistlib.dumps(signed))
            with self.assertRaisesRegex(SystemExit, "bundle versions differ"):
                self.signed_bundle(app, require_signed=True, expected_version=expected)

    def test_source_and_bundle_checks_include_it(self):
        text = read("tools/xcode/validate_project.py")
        self.assertIn('check_export_compliance(plist, "ios/Runner/Info.plist", require_export_compliance)',
                      text)
        self.assertIn('check_export_compliance(data, f"{folder}/Info.plist", require_export_compliance)',
                      text)

    def test_device_archive_runs_it_before_building(self):
        # tools/tests/test_check_source_url.py runs this phase with stubs.
        text = read("tools/build-native.sh")
        archive = text.split('if [[ "$xcode_archive" == 1 ]]; then\n', 1)[1]
        check = archive.index('/usr/bin/python3 -I "$FUZE_ROOT/tools/xcode/validate_project.py" '
                              '"${compliance[@]}"')
        self.assertLess(check, archive.index("FUZE_SKIP_SOURCE_URL_CHECK"))
        self.assertLess(check, archive.index("bash tools/build-engine.sh"))
        self.assertIn('if [[ "${FUZE_REQUIRE_EXPORT_COMPLIANCE:-}" == 1 ]]; then\n'
                      '    compliance+=(--require-export-compliance)\n', archive)
        # The CI does not require the code yet.
        self.assertNotIn("FUZE_REQUIRE_EXPORT_COMPLIANCE", read(".github/workflows/ios.yml"))

    def test_procedure_is_documented(self):
        text = read("docs/IOS.md")
        section = text.split("### Conformité d’export du chiffrement\n", 1)[1].split("\n#", 1)[0]
        flat = " ".join(section.split())
        for needle in ("ITSAppUsesNonExemptEncryption", "ITSEncryptionExportComplianceCode",
                       "Missing Compliance", "ANSSI", "déclaration de fourniture d’un moyen de "
                       "cryptologie", "récépissé", "OpenSSL", "OpenVPN 3", "TLS et REALITY",
                       "FUZE_REQUIRE_EXPORT_COMPLIANCE", "validate_project.py --export-compliance"):
            with self.subTest(needle=needle):
                self.assertIn(needle, flat)
        # No promised ANSSI delay.
        self.assertIsNone(re.search(r"\b[0-9]+ ?(jours?|semaines?|mois)\b", flat))
        # The checklist before submission points to it.
        self.assertIn("Suivre la procédure de « Conformité d’export du chiffrement »",
                      " ".join(text.split()))


@unittest.skipIf(os.name == "nt", "uses a POSIX build lock")
class DevelopmentBuildTests(unittest.TestCase):
    def test_only_the_new_product_in_the_flutter_output_directory_can_pass(self):
        with tempfile.TemporaryDirectory() as work:
            root = Path(work).resolve()
            (root / "pubspec.yaml").write_text("version: 1.4.0+80400\n")
            default = root / "build/ios/iphoneos"
            custom = root / "sorties/ios/iphoneos"
            app = custom / "Runner.app"
            make = ExportComplianceTests().make_bundle
            old = make(default, code="example")
            (old / "old").touch()
            for plist in (old / "Info.plist", old / "PlugIns/PacketTunnel.appex/Info.plist"):
                values = plistlib.loads(plist.read_bytes())
                plist.write_bytes(plistlib.dumps(dict(values, CFBundleVersion="80399")))
            make(custom, code="example")
            (app / "old").touch()

            def run(command, **options):
                self.assertEqual(root, options["cwd"])
                if command == ["flutter", "config", "--machine"]:
                    return subprocess.CompletedProcess(command, 0, '{"build-dir":"sorties"}')
                self.assertEqual(["flutter", "build", "ios", "--no-pub", "--no-codesign",
                                  "--build-name=1.4.0", "--build-number=80400"], command)
                self.assertFalse(app.exists())
                if outcome == "missing":
                    return subprocess.CompletedProcess(command, 0)
                make(custom, code="example")
                if outcome == "stale":
                    for plist in (app / "Info.plist", app / "PlugIns/PacketTunnel.appex/Info.plist"):
                        values = plistlib.loads(plist.read_bytes())
                        plist.write_bytes(plistlib.dumps(dict(values, CFBundleVersion="80399")))
                if outcome == "incomplete":
                    (app / "PlugIns/PacketTunnel.appex/Info.plist").unlink()
                if outcome == "simulator":
                    plist = app / "PlugIns/PacketTunnel.appex/Info.plist"
                    values = plistlib.loads(plist.read_bytes())
                    plist.write_bytes(plistlib.dumps(dict(values, DTPlatformName="iphonesimulator")))
                if outcome == "error":
                    raise subprocess.CalledProcessError(1, command)
                return subprocess.CompletedProcess(command, 0)

            def build():
                flutter_build.build_app(root, "iphoneos", "flutter", ["build", "ios", "--no-pub", "--no-codesign"])

            with mock.patch.object(subprocess, "run", side_effect=run), \
                    mock.patch.object(subprocess, "check_output", return_value="arm64\n"), \
                    mock.patch.object(flutter_build, "check_source"), contextlib.redirect_stdout(io.StringIO()):
                for outcome, exception in (("missing", SystemExit), ("stale", SystemExit),
                                           ("simulator", SystemExit),
                                           ("incomplete", FileNotFoundError), ("error", subprocess.CalledProcessError)):
                    with self.subTest(outcome=outcome), self.assertRaises(exception):
                        build()
                    self.assertTrue((app / "old").exists())
                outcome = "ok"
                build()
                self.assertTrue((app / "Info.plist").exists())
                self.assertFalse((app / "old").exists())
                self.assertTrue((old / "old").exists())

    def test_signed_debug_checks_the_staging_host_in_the_new_bundle(self):
        with tempfile.TemporaryDirectory() as work:
            root = Path(work).resolve()
            (root / "pubspec.yaml").write_text("version: 1.4.0+80400\n")
            output = root / "build/ios/iphoneos"

            def run(command, **options):
                if command == ["flutter", "config", "--machine"]:
                    return subprocess.CompletedProcess(command, 0, "{}")
                app = ExportComplianceTests().make_bundle(output, code="example")
                plist = app / "Info.plist"
                values = plistlib.loads(plist.read_bytes())
                plist.write_bytes(plistlib.dumps(dict(values, FuzeDebugAPIHost="stage.example.org")))
                return subprocess.CompletedProcess(command, 0)

            def build():
                flutter_build.build_app(root, "iphoneos", "flutter", ["build", "ios", "--debug", "--codesign"])

            with mock.patch.object(subprocess, "run", side_effect=run), \
                    mock.patch.object(flutter_build, "check_source"), \
                    mock.patch.object(flutter_build, "check_bundle") as validate, \
                    mock.patch.dict(os.environ, {"FUZE_STAGING_API_HOST": "other.example.org"}):
                with self.assertRaisesRegex(SystemExit, "staging host"):
                    build()
                self.assertFalse((output / "Runner.app").exists())
                os.environ["FUZE_STAGING_API_HOST"] = "stage.example.org"
                build()
                self.assertTrue((output / "Runner.app").exists())
                self.assertEqual(validate.call_count, 2)
                self.assertTrue(validate.call_args.kwargs["require_signed"])


class StagingBuildTests(unittest.TestCase):
    def test_only_a_distinct_canonical_dns_name_can_be_the_staging_host(self):
        staging.check_staging_host("staging-1.example.test")
        for value in (None, 42, "", "api.fuzevpn.com", "Example.test", "foo..test",
                      "https://example.test", "host.test/", "host.test\n", "example.test:443",
                      "a@b.test", "-x.test", "x-.test", "192.0.2.1", "a" * 64 + ".test",
                      "abc." * 64 + "test"):
            with self.subTest(value=value), self.assertRaises(SystemExit):
                staging.check_staging_host(value)

    def test_missing_or_unexpanded_plist_host_stops_the_build(self):
        with tempfile.TemporaryDirectory() as work:
            for value in (None, "", "$(FUZE_DEBUG_API_HOST)", "api.fuzevpn.com"):
                info = {} if value is None else {"FuzeDebugAPIHost": value}
                (Path(work) / "Info.plist").write_bytes(plistlib.dumps(info))
                with self.subTest(value=value), self.assertRaises(SystemExit):
                    staging.check_staging_bundle(work, "stage.example.test")

    @unittest.skipUnless(BASH and os.name == "posix", "a POSIX host with bash is required")
    def test_staging_signs_debug_only_and_signed_release_gets_no_api_override(self):
        with tempfile.TemporaryDirectory() as work:
            tools = Path(work) / "tools"
            (tools / "lib").mkdir(parents=True)
            (tools / "xcode").mkdir()
            shutil.copy(ROOT / "tools/build-ios.sh", tools)
            shutil.copy(ROOT / "tools/xcode/staging.py", tools / "xcode")
            (tools / "build-native.sh").touch()
            (tools / "xcode/validate_project.py").touch()
            (tools / "lib/ios.sh").write_text(
                'set -euo pipefail\nFUZE_ROOT="$PWD"\nFUZE_TOOLCHAIN="$PWD/.toolchain"\n'
                'fuze_check_xcode() { :; }\nfuze_require() { :; }\n'
                'fuze_verify_flutter() { :; }\nflutter() { :; }\n', encoding="utf-8")
            (tools / "xcode/flutter_build.py").write_text(
                'import json, sys\nprint(json.dumps(sys.argv[1:]))\n', encoding="utf-8")

            def invoke(option, host="stage.example.test"):
                return subprocess.run(
                    [BASH, "tools/build-ios.sh", option], cwd=work, timeout=30,
                    env=dict(os.environ, FUZE_STAGING_API_HOST=host, FUZE_APP_STORE_ID=""),
                    capture_output=True, text=True)

            base = ["iphoneos", "flutter", "build", "ios", "--no-pub"]
            for option, args in (
                ("--staging", ["--debug", "--codesign",
                               "--dart-define=FUZEVPN_API_BASE_URL=https://stage.example.test/"]),
                ("--signed", ["--release", "--codesign"]),
            ):
                result = invoke(option)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(json.loads(result.stdout), base + args)
            for host in ("", "api.fuzevpn.com"):
                result = invoke("--staging", host)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("FUZE_STAGING_API_HOST", result.stderr)


class AppStoreProductTests(unittest.TestCase):
    def test_both_checklists_refuse_multiseat_purchases(self):
        # Apple allows them by default, and the app ignores an assigned seat.
        contract = " ".join(read("docs/APP_STORE.md").split())
        self.assertIn("**No, don’t allow multiseat purchases**", contract)
        for name, checklist in (("docs/APP_STORE.md", contract.split("Avant soumission, vérifier", 1)[1]),
                                ("docs/IOS.md", read("docs/IOS.md").split("Avant soumission, exécuter", 1)[1])):
            with self.subTest(document=name):
                self.assertIn("achats multipostes", " ".join(checklist.split()))


if __name__ == "__main__":
    unittest.main()
