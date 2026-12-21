# SPDX-License-Identifier: MPL-2.0
"""tools/check_source_url.py: the MPL-2.0 source link must be public (audit 3, point 12).

No test makes a network request: curl is replaced by a recorder, and the
git tests use local repositories only.
"""

import os
from pathlib import Path
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))
import check_source_url  # noqa: E402


class Recorder:
    def __init__(self, stdout="200", returncode=0, stderr="", error=None):
        self.result = subprocess.CompletedProcess([], returncode, stdout, stderr)
        self.error = error
        self.commands = []

    def __call__(self, command, **options):
        self.commands.append((command, options))
        if self.error:
            raise self.error
        return self.result


HEAD = "1" * 40
OTHER = "2" * 40
TAG_OBJECT = "3" * 40
GIT = shutil.which("git")
BASH = shutil.which("bash")


class FakeTools:
    """Answers curl and git like a published, tagged and clean checkout."""

    def __init__(self, status="200", head=HEAD, local_tag=HEAD, remote=None, changes=""):
        self.status, self.head, self.local_tag, self.changes = status, head, local_tag, changes
        self.remote = ("%s\trefs/tags/v1.4.0\n%s\trefs/tags/v1.4.0^{}\n%s\trefs/tags/v1.4.0x\n"
                       % (TAG_OBJECT, HEAD, OTHER)) if remote is None else remote
        self.commands = []

    def __call__(self, command, **options):
        self.commands.append((command, options))
        if command[0] == "curl":
            return subprocess.CompletedProcess(command, 0, self.status, "")
        self.environment = options.get("env")
        arguments = command[3:]
        if arguments[:2] == ["rev-parse", "--verify"] and arguments[-1] == "HEAD^{commit}":
            return subprocess.CompletedProcess(command, 0, self.head + "\n", "")
        if arguments[0] == "status":
            return subprocess.CompletedProcess(command, 0, self.changes, "")
        if arguments[0] == "rev-parse":
            if self.local_tag is None:
                return subprocess.CompletedProcess(command, 1, "", "")
            return subprocess.CompletedProcess(command, 0, self.local_tag + "\n", "")
        if arguments[0] == "ls-remote":
            return subprocess.CompletedProcess(command, 0, self.remote, "")
        raise AssertionError("unexpected command %r" % command)


def published_root(folder):
    root = Path(folder)
    (root / "lib/widgets").mkdir(parents=True)
    (root / "pubspec.yaml").write_text("name: app\nversion: 1.4.0+12\n", encoding="utf-8")
    (root / "lib/widgets/third_party_notices.dart").write_text(
        "String get sourceCodeRepository => PlatformFeatures.isIos\n"
        "    ? 'https://github.com/Example/ios'\n"
        "    : 'https://github.com/Example/android';\n", encoding="utf-8")
    return root


class RequireHeadTests(unittest.TestCase):
    def run_main(self, tools):
        with tempfile.TemporaryDirectory() as folder:
            return check_source_url.main(["--require-head"], run=tools, root=published_root(folder))

    def test_tag_on_the_clean_head_passes(self):
        tools = FakeTools()
        self.assertEqual(0, self.run_main(tools))
        names = [command[0] if command[0] == "curl" else command[3] for command, _ in tools.commands]
        # Local checks come before any network request.
        self.assertEqual(["rev-parse", "status", "rev-parse", "curl", "ls-remote"], names)
        ls_remote = tools.commands[-1][0]
        self.assertEqual(["git", "-c", "credential.helper=", "ls-remote", "--tags",
                          "https://github.com/Example/ios"], ls_remote)
        self.assertEqual("0", tools.environment["GIT_TERMINAL_PROMPT"])
        self.assertIn("refs/tags/v1.4.0^{commit}", tools.commands[2][0])

    def test_lightweight_public_tag_passes(self):
        self.assertEqual(0, self.run_main(FakeTools(remote="%s\trefs/tags/v1.4.0\n" % HEAD)))

    def test_mismatches_fail(self):
        cases = (
            (FakeTools(changes=" M lib/app.dart\n"), "uncommitted changes to tracked files \\(lib/app.dart\\)"),
            (FakeTools(local_tag=None), "no local tag v1.4.0"),
            (FakeTools(local_tag=OTHER), "tag v1.4.0 names %s, not HEAD" % OTHER),
            (FakeTools(remote=""), "has no tag v1.4.0"),
            (FakeTools(remote="%s\trefs/tags/v1.4.0x\n" % HEAD), "has no tag v1.4.0"),
            (FakeTools(remote="%s\trefs/tags/v1.4.0\n%s\trefs/tags/v1.4.0^{}\n" % (TAG_OBJECT, OTHER)),
             "names %s, not HEAD" % OTHER),
            (FakeTools(head="not-a-commit"), "could not resolve HEAD"),
        )
        for tools, message in cases:
            with self.subTest(message=message):
                with self.assertRaisesRegex(SystemExit, message):
                    self.run_main(tools)

    def test_private_repository_fails_before_listing_tags(self):
        tools = FakeTools(status="404")
        with self.assertRaisesRegex(SystemExit, "answered HTTP 404"):
            self.run_main(tools)
        self.assertNotIn("ls-remote", [command[3] for command, _ in tools.commands
                                       if command[0] == "git"])

    def test_without_the_option_git_is_not_used(self):
        tools = FakeTools()
        with tempfile.TemporaryDirectory() as folder:
            self.assertEqual(0, check_source_url.main([], run=tools, root=published_root(folder)))
        self.assertEqual(["curl"], [command[0] for command, _ in tools.commands])

    def test_print_url_excludes_require_head(self):
        with self.assertRaises(SystemExit):
            check_source_url.main(["--print-url", "--require-head"], run=FakeTools())


@unittest.skipUnless(GIT, "git is required")
class RealGitTests(unittest.TestCase):
    """clean_head and the ls-remote parsing against real local repositories."""

    def git(self, folder, *arguments):
        return subprocess.run(
            [GIT, "-c", "user.name=Test", "-c", "user.email=test@example.invalid",
             "-c", "commit.gpgsign=false", "-c", "tag.gpgsign=false", *arguments],
            cwd=str(folder), check=True, capture_output=True, text=True).stdout.strip()

    def setUp(self):
        self.folder = tempfile.TemporaryDirectory()
        self.addCleanup(self.folder.cleanup)
        self.work = Path(self.folder.name) / "work"
        self.work.mkdir()
        self.git(self.work, "init", "-q")
        (self.work / "file.txt").write_text("one\n", encoding="utf-8")
        self.git(self.work, "add", "file.txt")
        self.git(self.work, "commit", "-q", "-m", "one")
        self.head = self.git(self.work, "rev-parse", "HEAD")

    def test_annotated_tag_on_clean_head(self):
        self.git(self.work, "tag", "-a", "v1.4.0", "-m", "release")
        self.assertEqual(self.head, check_source_url.clean_head("v1.4.0", subprocess.run, self.work))
        public = Path(self.folder.name) / "public.git"
        self.git(self.folder.name, "clone", "-q", "--bare", str(self.work), str(public))
        check_source_url.require_public_tag(str(public), "v1.4.0", self.head, subprocess.run, self.work)
        with self.assertRaisesRegex(SystemExit, "has no tag v1.4.1"):
            check_source_url.require_public_tag(str(public), "v1.4.1", self.head, subprocess.run, self.work)

    def test_stale_tag_dirty_tree_and_missing_tag_fail(self):
        with self.assertRaisesRegex(SystemExit, "no local tag v1.4.0"):
            check_source_url.clean_head("v1.4.0", subprocess.run, self.work)
        self.git(self.work, "tag", "v1.4.0")
        (self.work / "file.txt").write_text("two\n", encoding="utf-8")
        with self.assertRaisesRegex(SystemExit, "uncommitted changes to tracked files \\(file.txt\\)"):
            check_source_url.clean_head("v1.4.0", subprocess.run, self.work)
        self.git(self.work, "commit", "-q", "-am", "two")
        with self.assertRaisesRegex(SystemExit, "tag v1.4.0 names %s, not HEAD" % self.head):
            check_source_url.clean_head("v1.4.0", subprocess.run, self.work)
        # Untracked files (build outputs) do not count as changes.
        self.git(self.work, "tag", "-f", "v1.4.0")
        (self.work / "untracked.txt").write_text("x\n", encoding="utf-8")
        check_source_url.clean_head("v1.4.0", subprocess.run, self.work)


class SourceUrlTests(unittest.TestCase):
    def test_url_matches_the_license_page_of_this_build(self):
        pubspec = (ROOT / "pubspec.yaml").read_text(encoding="utf-8")
        version = re.search(r"(?m)^version:\s*([0-9.]+)\+", pubspec).group(1)
        self.assertEqual("https://github.com/FuzeVPN/ios-app/tree/v" + version,
                         check_source_url.source_url())
        # The page builds '$sourceCodeRepository/tree/v<version>'.
        page = (ROOT / "lib/features/home/account_page.dart").read_text(encoding="utf-8")
        self.assertIn("'$sourceCodeRepository/tree/v${version.split(' ').first}'", page)

    def test_url_follows_pubspec_and_repository(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            (root / "lib/widgets").mkdir(parents=True)
            (root / "pubspec.yaml").write_text("name: app\nversion: 2.3.4+90\n", encoding="utf-8")
            (root / "lib/widgets/third_party_notices.dart").write_text(
                "String get sourceCodeRepository => PlatformFeatures.isIos\n"
                "    ? 'https://github.com/Example/ios'\n"
                "    : 'https://github.com/Example/android';\n", encoding="utf-8")
            self.assertEqual("https://github.com/Example/ios/tree/v2.3.4",
                             check_source_url.source_url(root))

    def test_missing_version_or_repository_is_an_error(self):
        with self.assertRaises(SystemExit):
            check_source_url.app_version("name: app\n")
        with self.assertRaises(SystemExit):
            check_source_url.app_version("version: 1.4\n")
        with self.assertRaises(SystemExit):
            check_source_url.ios_repository("const repository = 'https://example.com';")

    def test_request_is_anonymous_and_does_not_follow_redirects(self):
        run = Recorder("200")
        self.assertEqual(200, check_source_url.http_status("https://github.com/a/b/tree/v1.0.0", run))
        command, options = run.commands[0]
        self.assertEqual(["curl", "-q"], command[:2], "-q must come first to skip .curlrc")
        self.assertEqual("https://github.com/a/b/tree/v1.0.0", command[-1])
        for option in ("-L", "--location", "-u", "--user", "-n", "--netrc", "--netrc-optional",
                       "-H", "--header", "-b", "--cookie", "-K", "--config", "--oauth2-bearer"):
            self.assertNotIn(option, command)
        self.assertIn("=https", command)
        self.assertIn("timeout", options)

    def test_only_200_passes(self):
        url = "https://github.com/a/b/tree/v1.0.0"
        check_source_url.check(url, 200)
        for status in (301, 302, 401, 403, 404, 429, 500):
            with self.subTest(status=status):
                with self.assertRaisesRegex(SystemExit, "answered HTTP %d" % status):
                    check_source_url.check(url, status)

    def test_network_failures_are_errors(self):
        url = "https://github.com/a/b/tree/v1.0.0"
        for run in (Recorder("000", 6, "curl: (6) Could not resolve host"),
                    Recorder("", 127),
                    Recorder(error=FileNotFoundError("curl")),
                    Recorder(error=subprocess.TimeoutExpired("curl", 75))):
            with self.subTest(run=run.result.stdout):
                with self.assertRaisesRegex(SystemExit, "could not query"):
                    check_source_url.http_status(url, run)

    def test_main_fails_on_a_private_repository(self):
        with self.assertRaisesRegex(SystemExit, "answered HTTP 404"):
            check_source_url.main([], run=Recorder("404"))
        self.assertEqual(0, check_source_url.main([], run=Recorder("200")))

    def test_print_url_makes_no_request(self):
        run = Recorder()
        self.assertEqual(0, check_source_url.main(["--print-url"], run=run))
        self.assertEqual([], run.commands)


STUB_LIB = """set -euo pipefail
FUZE_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
fuze_die() { printf 'error: %s\\n' "$*" >&2; exit 1; }
fuze_check_xcode() { echo "xcode ${1:-default}" >> "$FUZE_ROOT/log"; }
"""
STUB_TOOL = """#!/usr/bin/env bash
echo "$(basename "$0") $*" >> "$(dirname "$0")/../log"
exit "${STUB_STATUS:-0}"
"""


@unittest.skipUnless(BASH, "bash is required")
class ArchivePhaseTests(unittest.TestCase):
    """Runs tools/build-native.sh as Xcode would, with stubbed tools."""

    def run_phase(self, **environment):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            (root / "tools/lib").mkdir(parents=True)
            script = (ROOT / "tools/build-native.sh").read_text(encoding="utf-8")
            # /usr/bin/python3 is absolute: point the copy at a recorder instead.
            self.assertEqual(1, script.count("/usr/bin/python3 -I "))
            script = script.replace("/usr/bin/python3 -I ", '"$FUZE_ROOT/tools/python3" -I ')
            (root / "tools/build-native.sh").write_text(script, encoding="utf-8", newline="\n")
            (root / "tools/lib/ios.sh").write_text(STUB_LIB, encoding="utf-8", newline="\n")
            for name in ("python3", "build-engine.sh", "build-openvpn.sh"):
                tool = root / "tools" / name
                tool.write_text(STUB_TOOL, encoding="utf-8", newline="\n")
                tool.chmod(tool.stat().st_mode | stat.S_IXUSR)
            env = {key: value for key, value in os.environ.items()
                   if key not in ("ACTION", "CONFIGURATION", "PLATFORM_NAME",
                                  "FUZE_SKIP_SOURCE_URL_CHECK", "STUB_STATUS")}
            env.update(ARCHS="arm64", **environment)
            result = subprocess.run([BASH, "tools/build-native.sh", "--from-xcode"], cwd=str(root),
                                    env=env, capture_output=True, text=True, timeout=60)
            log = (root / "log").read_text(encoding="utf-8").splitlines() if (root / "log").exists() else []
            return result, [line.replace(str(root), "ROOT") for line in log]

    def test_device_archive_checks_the_sources_before_building(self):
        for configuration in ("Release", "Profile"):
            with self.subTest(configuration=configuration):
                result, log = self.run_phase(ACTION="install", CONFIGURATION=configuration,
                                             PLATFORM_NAME="iphoneos")
                self.assertEqual(0, result.returncode, result.stderr)
                self.assertEqual("xcode release", log[0])
                self.assertRegex(log[1], r"^python3 -I \S*/tools/check_source_url\.py --require-head$")
                self.assertEqual(["build-engine.sh", "build-openvpn.sh"], [line.split()[0] for line in log[2:]])

    def test_failed_source_check_stops_the_archive(self):
        result, log = self.run_phase(ACTION="install", CONFIGURATION="Release",
                                     PLATFORM_NAME="iphoneos", STUB_STATUS="1")
        self.assertNotEqual(0, result.returncode)
        self.assertEqual(2, len(log), log)

    def test_override_skips_the_check_with_a_warning(self):
        result, log = self.run_phase(ACTION="install", CONFIGURATION="Release",
                                     PLATFORM_NAME="iphoneos", FUZE_SKIP_SOURCE_URL_CHECK="1")
        self.assertEqual(0, result.returncode, result.stderr)
        self.assertNotIn("check_source_url", " ".join(log))
        self.assertIn("warning: FUZE_SKIP_SOURCE_URL_CHECK=1: do not upload this archive", result.stderr)

    def test_builds_that_are_not_device_archives_do_not_query_github(self):
        cases = (
            ({"ACTION": "build", "CONFIGURATION": "Release", "PLATFORM_NAME": "iphoneos"}, "xcode release"),
            ({"ACTION": "build", "CONFIGURATION": "Debug", "PLATFORM_NAME": "iphoneos"}, "xcode default"),
            ({"ACTION": "install", "CONFIGURATION": "Release", "PLATFORM_NAME": "iphonesimulator"},
             "xcode default"),
        )
        for environment, xcode in cases:
            with self.subTest(**environment):
                result, log = self.run_phase(**environment)
                self.assertEqual(0, result.returncode, result.stderr)
                self.assertEqual(xcode, log[0])
                self.assertNotIn("check_source_url", " ".join(log))


class ReleasePathTests(unittest.TestCase):
    def test_archive_phase_runs_the_check_before_building(self):
        text = (ROOT / "tools/build-native.sh").read_text(encoding="utf-8")
        self.assertIn('"${ACTION:-}" == install && "${PLATFORM_NAME:-}" == iphoneos', text)
        check = text.index('/usr/bin/python3 -I "$FUZE_ROOT/tools/check_source_url.py" --require-head')
        self.assertLess(check, text.index("bash tools/build-engine.sh"))
        # The Xcode build phase calls this script for every build, Archive included.
        generator = (ROOT / "tools/xcode/generate_project.py").read_text(encoding="utf-8")
        self.assertIn('/bin/bash "$PROJECT_DIR/../tools/build-native.sh" --from-xcode', generator)

    def test_signed_development_builds_do_not_require_public_sources(self):
        # build-ios.sh --signed installs on development devices; the archive is gated.
        self.assertNotIn("check_source_url", (ROOT / "tools/build-ios.sh").read_text(encoding="utf-8"))

    def test_procedure_documents_the_check(self):
        for name in ("LICENSING.md", "docs/IOS.md"):
            with self.subTest(document=name):
                text = " ".join((ROOT / name).read_text(encoding="utf-8").split())
                self.assertIn("check_source_url.py", text)
                self.assertIn("tree/v<version>", text)
                self.assertIn("--require-head", text)
                self.assertIn("FUZE_SKIP_SOURCE_URL_CHECK", text)


if __name__ == "__main__":
    unittest.main()
