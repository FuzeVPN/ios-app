# SPDX-License-Identifier: MPL-2.0
"""tools/check_source_url.py: the MPL-2.0 source link must be public.

Third iOS audit, point 12: the linked tag exists publicly on the built commit.
Fourth iOS audit, point 12: every distributed build has its own tag,
ios-v<version>-<build>, named after the version and build number Xcode embeds,
and a published tag never moves.

No test makes a network request: curl is replaced by a recorder, and the
git tests use local repositories only.
"""

import base64
import io
import os
from pathlib import Path
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import unittest
from unittest import mock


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
        self.remote = ("%s\trefs/tags/ios-v1.4.0-12\n%s\trefs/tags/ios-v1.4.0-12^{}\n"
                       "%s\trefs/tags/ios-v1.4.0-123\n"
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
        if arguments[0] == "ls-files":
            return subprocess.CompletedProcess(command, 0, "H ios/engine/main.go\0", "")
        if arguments[0] == "rev-parse":
            if self.local_tag is None:
                return subprocess.CompletedProcess(command, 1, "", "")
            return subprocess.CompletedProcess(command, 0, self.local_tag + "\n", "")
        if arguments[0] == "ls-remote":
            return subprocess.CompletedProcess(command, 0, self.remote, "")
        raise AssertionError("unexpected command %r" % command)


def published_root(folder, version="1.4.0+12"):
    root = Path(folder)
    (root / "lib/widgets").mkdir(parents=True, exist_ok=True)
    (root / "pubspec.yaml").write_text("name: app\nversion: %s\n" % version, encoding="utf-8")
    (root / "lib/widgets/third_party_notices.dart").write_text(
        "String get sourceCodeRepository => PlatformFeatures.isIos\n"
        "    ? 'https://github.com/Example/ios'\n"
        "    : 'https://github.com/Example/android';\n", encoding="utf-8")
    return root


class RequireHeadTests(unittest.TestCase):
    def run_main(self, tools, *arguments):
        with tempfile.TemporaryDirectory() as folder:
            with mock.patch("sys.stdout", new_callable=io.StringIO):
                return check_source_url.main(["--require-head", *arguments], run=tools,
                                             root=published_root(folder))

    def test_tag_on_the_clean_head_passes(self):
        tools = FakeTools()
        self.assertEqual(0, self.run_main(tools))
        names = [command[0] if command[0] == "curl" else command[3] for command, _ in tools.commands]
        # Local checks come before any network request.
        self.assertEqual(["rev-parse", "status", "rev-parse", "ls-files", "ls-files",
                          "curl", "ls-remote"], names)
        self.assertEqual(["ls-files", "--cached", "-v", "-z"], tools.commands[3][0][3:])
        self.assertIn("--others", tools.commands[4][0])
        ls_remote = tools.commands[-1][0]
        self.assertEqual(["git", "-c", "credential.helper=", "ls-remote", "--tags",
                          "https://github.com/Example/ios"], ls_remote)
        self.assertEqual("0", tools.environment["GIT_TERMINAL_PROMPT"])
        self.assertIn("refs/tags/ios-v1.4.0-12^{commit}", tools.commands[2][0])
        curl = [command for command, _ in tools.commands if command[0] == "curl"][0]
        self.assertEqual("https://github.com/Example/ios/tree/ios-v1.4.0-12", curl[-1])

    def test_lightweight_public_tag_passes(self):
        self.assertEqual(0, self.run_main(FakeTools(remote="%s\trefs/tags/ios-v1.4.0-12\n" % HEAD)))

    def test_build_from_xcode_names_the_tag(self):
        tools = FakeTools(remote="%s\trefs/tags/ios-v1.4.0-13\n" % HEAD)
        self.assertEqual(0, self.run_main(tools, "--build-name", "1.4.0", "--build-number", "13"))
        self.assertIn("refs/tags/ios-v1.4.0-13^{commit}", tools.commands[2][0])
        curl = [command for command, _ in tools.commands if command[0] == "curl"][0]
        self.assertEqual("https://github.com/Example/ios/tree/ios-v1.4.0-13", curl[-1])

    def test_mismatches_fail(self):
        cases = (
            (FakeTools(changes=" M lib/app.dart\n"), "uncommitted changes to tracked files \\(lib/app.dart\\)"),
            (FakeTools(local_tag=None), "no local tag ios-v1.4.0-12"),
            (FakeTools(local_tag=OTHER), "tag ios-v1.4.0-12 names %s, not HEAD" % OTHER),
            (FakeTools(remote=""), "has no tag ios-v1.4.0-12"),
            (FakeTools(remote="%s\trefs/tags/ios-v1.4.0-123\n" % HEAD), "has no tag ios-v1.4.0-12"),
            (FakeTools(remote="%s\trefs/tags/v1.4.0\n" % HEAD), "has no tag ios-v1.4.0-12"),
            (FakeTools(remote="%s\trefs/tags/ios-v1.4.0-12\n%s\trefs/tags/ios-v1.4.0-12^{}\n"
                       % (TAG_OBJECT, OTHER)), "names %s, not HEAD" % OTHER),
            (FakeTools(head="not-a-commit"), "could not resolve HEAD"),
        )
        for tools, message in cases:
            with self.subTest(message=message):
                with self.assertRaisesRegex(SystemExit, message):
                    self.run_main(tools)

    def test_files_rewritten_by_pub_get_name_their_cause(self):
        generated = " M lib/l10n/generated/app_localizations_fr.dart\n"
        for changes, explained in (
            (generated, True),
            (" M analysis_options.yaml\n", True),
            (" M lib/app.dart\n" + generated, True),
            (" M lib/app.dart\n", False),
        ):
            with self.subTest(changes=changes):
                with self.assertRaisesRegex(SystemExit, "uncommitted changes") as failure:
                    self.run_main(FakeTools(changes=changes))
                self.assertEqual(explained, "flutter pub get" in str(failure.exception))

    def test_a_tag_on_another_commit_is_never_to_be_moved(self):
        published = FakeTools(remote="%s\trefs/tags/ios-v1.4.0-12\n" % OTHER)
        for tools in (FakeTools(local_tag=OTHER), published):
            with self.subTest(local=tools.local_tag):
                with self.assertRaises(SystemExit) as raised:
                    self.run_main(tools)
                message = str(raised.exception.code)
                self.assertIn("A published tag never moves", message)
                self.assertIn("new build number", message)
                for advice in (" -f", "--force", "delete", "move the tag", "push --tags"):
                    self.assertNotIn(advice, message)

    def test_private_repository_fails_before_listing_tags(self):
        tools = FakeTools(status="404")
        with self.assertRaisesRegex(SystemExit, "answered HTTP 404"):
            self.run_main(tools)
        self.assertNotIn("ls-remote", [command[3] for command, _ in tools.commands
                                       if command[0] == "git"])

    def test_without_the_option_git_is_not_used(self):
        tools = FakeTools()
        with tempfile.TemporaryDirectory() as folder:
            with mock.patch("sys.stdout", new_callable=io.StringIO):
                self.assertEqual(0, check_source_url.main([], run=tools, root=published_root(folder)))
        self.assertEqual(["curl"], [command[0] for command, _ in tools.commands])

    def test_print_url_excludes_require_head(self):
        with mock.patch("sys.stderr", new_callable=io.StringIO):
            with self.assertRaises(SystemExit):
                check_source_url.main(["--print-url", "--require-head"], run=FakeTools())


def printed_url(root, *arguments):
    with mock.patch("sys.stdout", new_callable=io.StringIO) as output:
        code = check_source_url.main(["--print-url", *arguments], run=FakeTools(), root=root)
    return code, output.getvalue().strip()


class BuildIdentityTests(unittest.TestCase):
    """Version and build number: from Xcode when passed, else pubspec.yaml."""

    def url(self, *arguments, version="1.4.0+12"):
        with tempfile.TemporaryDirectory() as folder:
            code, url = printed_url(published_root(folder, version), *arguments)
            self.assertEqual(0, code)
            return url

    def test_pubspec_is_the_fallback_outside_xcode(self):
        self.assertEqual("https://github.com/Example/ios/tree/ios-v1.4.0-12", self.url())

    def test_two_builds_of_one_version_have_two_tags(self):
        first = self.url("--build-name", "1.4.0", "--build-number", "80400")
        second = self.url("--build-name", "1.4.0", "--build-number", "80401")
        self.assertEqual("https://github.com/Example/ios/tree/ios-v1.4.0-80400", first)
        self.assertEqual("https://github.com/Example/ios/tree/ios-v1.4.0-80401", second)
        # The build number alone may differ from pubspec.yaml.
        self.assertEqual("https://github.com/Example/ios/tree/ios-v1.4.0-80401",
                         self.url("--build-number", "80401", version="1.4.0+80400"))

    def test_build_number_is_written_as_the_app_shows_it(self):
        # CFBundleVersion "080400" is read as the integer 80400.
        self.assertEqual("https://github.com/Example/ios/tree/ios-v1.4.0-80400",
                         self.url("--build-number", "080400"))

    def test_a_different_build_name_needs_an_acknowledgement(self):
        with tempfile.TemporaryDirectory() as folder:
            root = published_root(folder)
            with self.assertRaisesRegex(SystemExit, "build name 1.4.1 differs from version 1.4.0 "
                                        "of pubspec.yaml.*FUZE_ALLOW_BUILD_NAME_OVERRIDE=1"):
                check_source_url.main(["--print-url", "--build-name", "1.4.1"], root=root)
        with mock.patch("sys.stderr", new_callable=io.StringIO) as error:
            url = self.url("--build-name", "1.4.1", "--build-number", "3",
                           "--allow-build-name-override")
        # The tag is the one of the version the app shows, not pubspec.yaml's.
        self.assertEqual("https://github.com/Example/ios/tree/ios-v1.4.1-3", url)
        self.assertIn("warning: build name 1.4.1 overrides version 1.4.0", error.getvalue())

    def test_values_the_page_cannot_link_are_refused(self):
        cases = (
            (["--build-name", "1.4"], "build name '1.4' is not a version"),
            (["--build-name", "1.4.0-beta"], "is not a version"),
            (["--build-name", "01.4.0"], "is not a version"),
            (["--build-name", "1.4.0.1"], "is not a version"),
            (["--build-number", "1.2"], "build number '1.2' is not an integer"),
            (["--build-number", ""], "is not an integer"),
            (["--build-number", "2147483648"], "is not an integer build number up to 2147483647"),
        )
        for arguments, message in cases:
            with self.subTest(arguments=arguments):
                with tempfile.TemporaryDirectory() as folder:
                    with self.assertRaisesRegex(SystemExit, message):
                        check_source_url.main(["--print-url", *arguments],
                                              root=published_root(folder))

    def test_a_build_number_is_required(self):
        with tempfile.TemporaryDirectory() as folder:
            root = published_root(folder, "1.4.0")
            with self.assertRaisesRegex(SystemExit, "no build number"):
                check_source_url.main(["--print-url"], root=root)
        self.assertEqual("https://github.com/Example/ios/tree/ios-v1.4.0-7",
                         self.url("--build-number", "7", version="1.4.0"))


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
        with self.assertRaisesRegex(SystemExit, "no local tag ios-v1.4.0-1"):
            check_source_url.clean_head("ios-v1.4.0-1", subprocess.run, self.work)
        self.git(self.work, "tag", "ios-v1.4.0-1")
        (self.work / "file.txt").write_text("two\n", encoding="utf-8")
        with self.assertRaisesRegex(SystemExit, "uncommitted changes to tracked files \\(file.txt\\)"):
            check_source_url.clean_head("ios-v1.4.0-1", subprocess.run, self.work)
        self.git(self.work, "commit", "-q", "-am", "two")
        with self.assertRaisesRegex(SystemExit, "tag ios-v1.4.0-1 names %s, not HEAD" % self.head):
            check_source_url.clean_head("ios-v1.4.0-1", subprocess.run, self.work)
        # Untracked files (build outputs) do not count as changes.
        self.git(self.work, "tag", "ios-v1.4.0-2")
        (self.work / "untracked.txt").write_text("x\n", encoding="utf-8")
        check_source_url.clean_head("ios-v1.4.0-2", subprocess.run, self.work)

    def test_engine_inputs_must_come_from_the_tag_even_if_ignored(self):
        engine = self.work / "ios/engine"
        (engine / "include").mkdir(parents=True)
        (engine / "main.go").write_text("package main\n", encoding="utf-8")
        (self.work / ".gitignore").write_text("ignored.go\n*.h\n*.local.xcconfig\n", encoding="utf-8")
        self.git(self.work, "add", "ios", ".gitignore")
        self.git(self.work, "commit", "-qm", "engine")
        self.git(self.work, "tag", "build")
        for path in ("ios/Configs/Signing.local.xcconfig", "ios/Flutter/Generated.xcconfig",
                     "ios/Runner/GeneratedPluginRegistrant.m", "build/ios-native/include/fuzeengine.h"):
            output = self.work / path
            output.parent.mkdir(exist_ok=True, parents=True)
            output.touch()
        check_source_url.clean_head("build", subprocess.run, self.work)
        for path in ("ios/engine/local trace.go", "ios/engine/ignored.go", "ios/engine/include/extra.h",
                     "ios/engine/new.patch", "ios/engine/testdata/amneziawg/conn/ios_test.go",
                     "ios/engine/testdata/amneziawg/device/ios_test.go", "tools/lib/patch_engine_modules.py",
                     "tools/build-engine.sh", "tools/lib/common.sh"):
            with self.subTest(path=path):
                source = self.work / path
                source.parent.mkdir(parents=True, exist_ok=True)
                source.touch()
                try:
                    with self.assertRaisesRegex(SystemExit, re.escape(path)):
                        check_source_url.clean_head("build", subprocess.run, self.work)
                finally:
                    source.unlink()

    def test_hidden_index_flags_cannot_hide_changes_to_a_go_source(self):
        source = self.work / "ios/engine/main.go"
        source.parent.mkdir(parents=True)
        source.write_text("package main\n", encoding="utf-8")
        self.git(self.work, "add", "ios")
        self.git(self.work, "commit", "-qm", "engine")
        self.git(self.work, "tag", "build")
        for flag in ("assume-unchanged", "skip-worktree"):
            with self.subTest(flag=flag):
                self.git(self.work, "update-index", "--" + flag, "ios/engine/main.go")
                source.write_text("package main\nfunc init() {}\n", encoding="utf-8")
                with self.assertRaisesRegex(SystemExit, "main.go"):
                    check_source_url.clean_head("build", subprocess.run, self.work)
                source.write_text("package main\n", encoding="utf-8")
                self.git(self.work, "update-index", "--no-" + flag, "ios/engine/main.go")

    def test_native_targets_and_project_must_have_normal_index_flags(self):
        paths = ("ios/Runner/Platform/PlatformModule.swift", "ios/PacketTunnel/Core/Provider.swift",
                 "ios/Shared/Session.swift", "ios/Configs/Common.xcconfig",
                 "ios/Runner.xcodeproj/project.pbxproj", "ios/Runner/Info.plist",
                 "tools/flutter-pins.json")
        for path in paths:
            file = self.work / path
            file.parent.mkdir(parents=True, exist_ok=True)
            file.write_bytes(b"checked")
        self.git(self.work, "add", ".")
        self.git(self.work, "commit", "-qm", "native")
        self.git(self.work, "tag", "build")
        (self.work / "ios/Configs/Signing.local.xcconfig").touch()
        (self.work / "ios/Configs/ExportOptions.plist").touch()
        check_source_url.clean_head("build", subprocess.run, self.work)
        for flag in ("assume-unchanged", "skip-worktree"):
            for path in paths:
                with self.subTest(flag=flag, path=path):
                    self.git(self.work, "update-index", "--" + flag, path)
                    (self.work / path).write_bytes(b"changed")
                    with self.assertRaisesRegex(SystemExit, re.escape(path)):
                        check_source_url.clean_head("build", subprocess.run, self.work)
                    (self.work / path).write_bytes(b"checked")
                    self.git(self.work, "update-index", "--no-" + flag, path)
        check_source_url.clean_head("build", subprocess.run, self.work)

    def test_flutter_variants_must_be_tagged_even_when_ignored(self):
        flags = self.work / "assets/flags"
        flags.mkdir(parents=True)
        (flags / "fr.png").write_bytes(b"base")
        (self.work / ".gitignore").write_text("2.0x/\n")
        self.git(self.work, "add", "assets", ".gitignore")
        self.git(self.work, "commit", "-qm", "base")
        self.git(self.work, "tag", "build")
        check_source_url.clean_head("build", subprocess.run, self.work)
        for density in ("2.0x", "3.0x"):
            directory = flags / density
            directory.mkdir()
            variant = directory / "fr.png"
            variant.write_bytes(b"local")
            with self.assertRaisesRegex(SystemExit, "assets/flags/.*/fr.png"):
                check_source_url.clean_head("build", subprocess.run, self.work)
            variant.unlink()
        check_source_url.clean_head("build", subprocess.run, self.work)

    def test_two_successive_builds_of_one_version(self):
        """A first build, then a second one of the same version after a fix:
        each passes with its own tag, and the first tag stays where it was."""
        published_root(self.work, "1.4.0+80400")
        self.git(self.work, "add", "-A")
        self.git(self.work, "commit", "-q", "-m", "1.4.0")
        public = Path(self.folder.name) / "public.git"
        self.git(self.folder.name, "init", "-q", "--bare", str(public))

        def tools(command, **options):
            # GitHub answers 200, and the public tag listing is the bare repository.
            if command[0] == "curl":
                return subprocess.CompletedProcess(command, 0, "200", "")
            if command[3:5] == ["ls-remote", "--tags"]:
                command = command[:-1] + [str(public)]
            return subprocess.run(command, **options)

        def archive(number):
            with mock.patch("sys.stdout", new_callable=io.StringIO):
                return check_source_url.main(
                    ["--require-head", "--build-name", "1.4.0", "--build-number", number],
                    run=tools, root=self.work)

        first = self.git(self.work, "rev-parse", "HEAD")
        self.git(self.work, "tag", "-a", "ios-v1.4.0-80400", "-m", "1.4.0 (80400)")
        self.git(self.work, "push", "-q", str(public), "refs/tags/ios-v1.4.0-80400")
        self.assertEqual(0, archive("80400"))

        # The fix after an App Review rejection: a new commit, the next number.
        (self.work / "file.txt").write_text("fixed\n", encoding="utf-8")
        self.git(self.work, "commit", "-q", "-am", "fix")
        second = self.git(self.work, "rev-parse", "HEAD")
        with self.assertRaisesRegex(SystemExit, "A published tag never moves"):
            archive("80400")
        with self.assertRaisesRegex(SystemExit, "no local tag ios-v1.4.0-80401"):
            archive("80401")
        self.git(self.work, "tag", "-a", "ios-v1.4.0-80401", "-m", "1.4.0 (80401)")
        with self.assertRaisesRegex(SystemExit, "has no tag ios-v1.4.0-80401: push it"):
            archive("80401")
        self.git(self.work, "push", "-q", str(public), "refs/tags/ios-v1.4.0-80401")
        self.assertEqual(0, archive("80401"))

        # The first build still links to its own, unmoved sources.
        for repository in (self.work, public):
            with self.subTest(repository=str(repository)):
                self.assertEqual(first, self.git(repository, "rev-parse", "ios-v1.4.0-80400^{commit}"))
                self.assertEqual(second, self.git(repository, "rev-parse", "ios-v1.4.0-80401^{commit}"))


class SourceUrlTests(unittest.TestCase):
    def test_url_matches_the_license_page_of_this_build(self):
        pubspec = (ROOT / "pubspec.yaml").read_text(encoding="utf-8")
        version, build = re.search(r"(?m)^version:\s*([0-9.]+)\+([0-9]+)", pubspec).groups()
        self.assertEqual((0, "https://github.com/FuzeVPN/ios-app/tree/ios-v%s-%s" % (version, build)),
                         printed_url(ROOT))
        # The page links installedSourceCodeUrl('<version> (<build>)'), which
        # names the same tag as tag_name.
        page = (ROOT / "lib/features/home/account_page.dart").read_text(encoding="utf-8")
        self.assertIn("installedSourceCodeUrl(version)", page)
        self.assertNotIn("/tree/v", page)
        notices = (ROOT / "lib/widgets/third_party_notices.dart").read_text(encoding="utf-8")
        self.assertIn("String sourceCodeTag(String version, int build) => 'ios-v$version-$build';",
                      notices)
        self.assertIn("'$sourceCodeRepository/tree/${sourceCodeTag(version, build)}'", notices)
        self.assertEqual("ios-v1.4.0-80400", check_source_url.tag_name("1.4.0", "80400"))

    def test_page_and_script_accept_the_same_versions(self):
        notices = (ROOT / "lib/widgets/third_party_notices.dart").read_text(encoding="utf-8")
        dart = re.compile(re.search(r"_taggedVersion = RegExp\(\s*r'([^']+)'", notices).group(1))
        for value in ("1.4.0", "0.0.0", "10.20.30", "99999.0.1", "1.4", "1.4.0.1", "01.4.0",
                      "1.04.0", "100000.0.0", "1.4.0-beta", "1.4.0+1", "v1.4.0", ""):
            with self.subTest(version=value):
                self.assertEqual(bool(dart.fullmatch(value)),
                                 bool(check_source_url.BUILD_NAME.fullmatch(value)))
        # A git ref and a GitHub /tree/ path segment, with nothing to encode.
        self.assertRegex(check_source_url.tag_name("99999.0.1", "2147483647"),
                         r"^ios-v[0-9.]+-[0-9]+$")

    def test_url_follows_pubspec_and_repository(self):
        with tempfile.TemporaryDirectory() as folder:
            root = published_root(folder, "2.3.4+90")
            self.assertEqual((0, "https://github.com/Example/ios/tree/ios-v2.3.4-90"),
                             printed_url(root))

    def test_missing_version_or_repository_is_an_error(self):
        with self.assertRaises(SystemExit):
            check_source_url.pubspec_version("name: app\n")
        with self.assertRaises(SystemExit):
            check_source_url.pubspec_version("version: 1.4\n")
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
        for run in (Recorder("200", 18, "transfer closed early"),
                    Recorder("200", 28, "operation timed out"),
                    Recorder("000", 6, "curl: (6) Could not resolve host"),
                    Recorder("", 127),
                    Recorder(error=FileNotFoundError("curl")),
                    Recorder(error=subprocess.TimeoutExpired("curl", 75))):
            with self.subTest(run=run.result.stdout):
                with self.assertRaisesRegex(SystemExit, "could not query"):
                    check_source_url.http_status(url, run)

    def test_main_fails_on_a_private_repository(self):
        with self.assertRaisesRegex(SystemExit, "answered HTTP 404"):
            check_source_url.main([], run=Recorder("404"))
        with mock.patch("sys.stdout", new_callable=io.StringIO):
            self.assertEqual(0, check_source_url.main([], run=Recorder("200")))

    def test_print_url_makes_no_request(self):
        run = Recorder()
        with mock.patch("sys.stdout", new_callable=io.StringIO):
            self.assertEqual(0, check_source_url.main(["--print-url"], run=run))
        self.assertEqual([], run.commands)


STUB_LIB = """set -euo pipefail
FUZE_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
fuze_die() { printf 'error: %s\\n' "$*" >&2; exit 1; }
fuze_check_xcode() { echo "xcode ${1:-default}" >> "$FUZE_ROOT/log"; }
xcrun() {
  echo "xcrun $*" >> "$FUZE_ROOT/log"
  if [[ -n "${STUB_FAIL:-}" && "$*" == *"$STUB_FAIL"* ]]; then return 1; fi
}
"""
STUB_TOOL = """#!/usr/bin/env bash
echo "$(basename "$0") $*" >> "$(dirname "$0")/../log"
if [[ -n "${STUB_FAIL:-}" && "$*" == *"$STUB_FAIL"* ]]; then exit 1; fi
"""
XCODE_VERSION = {"FLUTTER_BUILD_NAME": "1.4.0", "FLUTTER_BUILD_NUMBER": "80400"}
VERSION_SETTINGS = ("FLUTTER_BUILD_NAME", "FLUTTER_BUILD_NUMBER", "MARKETING_VERSION",
                    "CURRENT_PROJECT_VERSION")


@unittest.skipUnless(BASH, "bash is required")
class ArchivePhaseTests(unittest.TestCase):
    """Runs tools/build-native.sh as Xcode would, with stubbed tools."""

    def run_phase(self, **environment):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            (root / "tools/lib").mkdir(parents=True)
            script = (ROOT / "tools/build-native.sh").read_text(encoding="utf-8")
            # /usr/bin/python3 is absolute: point the copy at a recorder instead.
            self.assertEqual(2, script.count("/usr/bin/python3 -I "))
            script = script.replace("/usr/bin/python3 -I ", '"$FUZE_ROOT/tools/python3" -I ')
            (root / "tools/build-native.sh").write_text(script, encoding="utf-8", newline="\n")
            (root / "tools/lib/ios.sh").write_text(STUB_LIB, encoding="utf-8", newline="\n")
            for name in ("python3", "build-engine.sh", "build-openvpn.sh"):
                tool = root / "tools" / name
                tool.write_text(STUB_TOOL, encoding="utf-8", newline="\n")
                tool.chmod(tool.stat().st_mode | stat.S_IXUSR)
            env = {key: value for key, value in os.environ.items()
                   if key not in ("ACTION", "CONFIGURATION", "PLATFORM_NAME", "STUB_FAIL", "DART_DEFINES",
                                  "FUZE_SKIP_SOURCE_URL_CHECK", "FUZE_ALLOW_BUILD_NAME_OVERRIDE",
                                  "FUZE_REQUIRE_EXPORT_COMPLIANCE") + VERSION_SETTINGS}
            env.update({"ARCHS": "arm64", **environment})
            result = subprocess.run([BASH, "tools/build-native.sh", "--from-xcode"], cwd=str(root),
                                    env=env, capture_output=True, text=True, timeout=60)
            log = (root / "log").read_text(encoding="utf-8").splitlines() if (root / "log").exists() else []
            return result, [line.replace(str(root), "ROOT") for line in log]

    def archive(self, **environment):
        settings = dict(XCODE_VERSION, ACTION="install", CONFIGURATION="Release", PLATFORM_NAME="iphoneos")
        settings.update(environment)
        return self.run_phase(**settings)

    def test_device_archive_checks_the_sources_before_building(self):
        for configuration in ("Release", "Profile"):
            with self.subTest(configuration=configuration):
                result, log = self.archive(CONFIGURATION=configuration)
                self.assertEqual(0, result.returncode, result.stderr)
                self.assertEqual("xcode release", log[0])
                self.assertRegex(log[1], r"^python3 -I \S*/tools/xcode/validate_project\.py "
                                         r"--export-compliance --flutter-archive$")
                # The tag of the version and build number Xcode embeds.
                self.assertRegex(log[2], r"^python3 -I \S*/tools/check_source_url\.py --require-head "
                                         r"--build-name 1\.4\.0 --build-number 80400$")
                self.assertEqual(["build-engine.sh", "build-openvpn.sh"], [line.split()[0] for line in log[3:]])

    def test_marketing_version_is_the_fallback(self):
        result, log = self.run_phase(ACTION="install", CONFIGURATION="Release", PLATFORM_NAME="iphoneos",
                                     MARKETING_VERSION="1.4.1", CURRENT_PROJECT_VERSION="80401")
        self.assertEqual(0, result.returncode, result.stderr)
        self.assertTrue(log[2].endswith("--require-head --build-name 1.4.1 --build-number 80401"), log)
        # FLUTTER_BUILD_* win: Info.plist reads them.
        result, log = self.archive(MARKETING_VERSION="9.9.9", CURRENT_PROJECT_VERSION="9")
        self.assertTrue(log[2].endswith("--build-name 1.4.0 --build-number 80400"), log)

    def test_archive_without_a_version_fails_before_building(self):
        result, log = self.run_phase(ACTION="install", CONFIGURATION="Release", PLATFORM_NAME="iphoneos",
                                     FLUTTER_BUILD_NAME="1.4.0")
        self.assertNotEqual(0, result.returncode)
        self.assertIn("Xcode did not set FLUTTER_BUILD_NAME and FLUTTER_BUILD_NUMBER", result.stderr)
        self.assertNotIn("check_source_url", " ".join(log))
        self.assertNotIn("build-engine.sh", " ".join(log))

    def test_build_name_override_is_passed_only_when_set(self):
        result, log = self.archive(FUZE_ALLOW_BUILD_NAME_OVERRIDE="1")
        self.assertEqual(0, result.returncode, result.stderr)
        self.assertTrue(log[2].endswith("--build-number 80400 --allow-build-name-override"), log)
        result, log = self.archive(FUZE_ALLOW_BUILD_NAME_OVERRIDE="yes")
        self.assertNotIn("--allow-build-name-override", " ".join(log))

    def test_failed_source_check_stops_the_archive(self):
        result, log = self.archive(STUB_FAIL="check_source_url")
        self.assertNotEqual(0, result.returncode)
        self.assertEqual(3, len(log), log)
        self.assertIn("check_source_url.py", log[-1])

    def test_export_compliance_warns_unless_the_delivery_requires_it(self):
        result, log = self.archive(FUZE_REQUIRE_EXPORT_COMPLIANCE="1")
        self.assertEqual(0, result.returncode, result.stderr)
        self.assertTrue(log[1].endswith("validate_project.py --export-compliance --flutter-archive "
                                        "--require-export-compliance"), log)
        result, log = self.archive(STUB_FAIL="--require-export-compliance",
                                   FUZE_REQUIRE_EXPORT_COMPLIANCE="1")
        self.assertNotEqual(0, result.returncode)
        self.assertEqual(2, len(log), log)

    def test_archive_uses_default_app_store_id_and_warns_on_invalid_override(self):
        warning = "warning: no --dart-define=FUZE_APP_STORE_ID=<id>"

        def defines(*values):
            # As Flutter writes them in Generated.xcconfig.
            return ",".join(base64.b64encode(value.encode()).decode() for value in values)

        flutter = "FLUTTER_VERSION=3.47.8"
        for values in ((flutter, "FUZE_APP_STORE_ID="), ("FUZE_APP_STORE_ID=abc",),
                       ("FUZE_APP_STORE_ID=123", "FUZE_APP_STORE_ID=abc"),
                       ("FUZE_APP_STORE_ID=123", flutter, "FUZE_APP_STORE_ID="),
                       ("FUZE_APP_STORE_ID=123", "FUZE_APP_STORE_ID=0"),
                       ("FUZE_APP_STORE_ID=123", "FUZE_APP_STORE_ID=234\n")):
            with self.subTest(values=values):
                # The variable of tools/build-ios.sh does not reach the app.
                result, log = self.archive(DART_DEFINES=defines(*values), FUZE_APP_STORE_ID="1234567890")
                self.assertEqual(0, result.returncode, result.stderr)
                self.assertIn(warning, result.stderr)
                self.assertIn("build-engine.sh", " ".join(log))
        result, _ = self.archive()
        self.assertNotIn(warning, result.stderr)
        for values in ((), (flutter,), ("OTHER_FUZE_APP_STORE_ID=1234567890",),
                       ("FUZE_APP_STORE_ID=1234567890",),
                       ("FUZE_APP_STORE_ID=abc", "FUZE_APP_STORE_ID=123"),
                       ("FUZE_APP_STORE_ID=123", "OTHER_FUZE_APP_STORE_ID=abc"),
                       (flutter, "FUZE_APP_STORE_ID=1234567890", "FLUTTER_CHANNEL=stable")):
            with self.subTest(values=values):
                result, _ = self.archive(DART_DEFINES=defines(*values))
                self.assertEqual(0, result.returncode, result.stderr)
                self.assertNotIn("warning", result.stderr)
        # Development builds may keep the search.
        result, _ = self.run_phase(ACTION="build", CONFIGURATION="Release", PLATFORM_NAME="iphoneos")
        self.assertNotIn(warning, result.stderr)

    def test_override_skips_the_check_with_a_warning(self):
        result, log = self.archive(FUZE_SKIP_SOURCE_URL_CHECK="1")
        self.assertEqual(0, result.returncode, result.stderr)
        self.assertNotIn("check_source_url", " ".join(log))
        # The export compliance check still runs.
        self.assertIn("validate_project.py --export-compliance", " ".join(log))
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
                self.assertNotIn("validate_project", " ".join(log))

    def test_simulator_consumers_share_verified_universal_archives(self):
        for archs in ("arm64", "x86_64", "x86_64 arm64"):
            with self.subTest(archs=archs):
                result, log = self.run_phase(PLATFORM_NAME="iphonesimulator", ARCHS=archs)
                self.assertEqual(0, result.returncode, result.stderr)
                builders = [line for line in log if line.startswith(("build-engine.sh ", "build-openvpn.sh "))]
                self.assertEqual(2, len(builders))
                for line in builders:
                    self.assertTrue(line.endswith("--sdk iphonesimulator --archs arm64 x86_64"), line)
                checks = [line for line in log if line.startswith("xcrun lipo ")]
                self.assertCountEqual([line.split("/")[-1] for line in checks],
                                      [f"lib{name}.a -verify_arch arm64 x86_64" for name in
                                       ("fuzeengine", "ssl", "crypto", "fmt", "lz4", "fuzexkey")])
        result, _ = self.run_phase(PLATFORM_NAME="iphonesimulator", STUB_FAIL="libfmt.a")
        self.assertNotEqual(0, result.returncode)
        for archs in ("arm64 arm64e", "arm64 arm64", "x86_64 arm64 x86_64", "   "):
            with self.subTest(archs=archs):
                result, log = self.run_phase(PLATFORM_NAME="iphonesimulator", ARCHS=archs)
                self.assertNotEqual(0, result.returncode)
                self.assertNotIn("build-engine.sh", " ".join(log))


class ReleasePathTests(unittest.TestCase):
    def test_archive_phase_runs_the_check_before_building(self):
        text = (ROOT / "tools/build-native.sh").read_text(encoding="utf-8")
        self.assertIn('"${ACTION:-}" == install && "${PLATFORM_NAME:-}" == iphoneos', text)
        check = text.index('/usr/bin/python3 -I "$FUZE_ROOT/tools/check_source_url.py" "${source_check[@]}"')
        self.assertLess(check, text.index("bash tools/build-engine.sh"))
        self.assertIn('source_check=(--require-head --build-name "$build_name" '
                      '--build-number "$build_number")', text)
        # The Xcode build phase calls this script for every build, Archive included.
        generator = (ROOT / "tools/xcode/generate_project.py").read_text(encoding="utf-8")
        self.assertIn('/bin/bash "$PROJECT_DIR/../tools/build-native.sh" --from-xcode', generator)

    def test_procedure_compiles_the_app_store_id_into_the_archive(self):
        text = " ".join((ROOT / "docs/IOS.md").read_text(encoding="utf-8").split())
        self.assertIn("flutter build ipa --dart-define=FUZE_APP_STORE_ID=<id>", text)

    def test_signed_development_builds_do_not_require_public_sources(self):
        # build-ios.sh --signed installs on development devices; the archive is gated.
        self.assertNotIn("check_source_url", (ROOT / "tools/build-ios.sh").read_text(encoding="utf-8"))

    def test_procedure_documents_the_check(self):
        for name in ("LICENSING.md", "docs/IOS.md"):
            with self.subTest(document=name):
                text = " ".join((ROOT / name).read_text(encoding="utf-8").split())
                self.assertIn("check_source_url.py", text)
                self.assertIn("tree/ios-v<version>-<build>", text)
                self.assertNotIn("tree/v<version>", text)
                self.assertIn("--require-head", text)
                self.assertIn("FUZE_SKIP_SOURCE_URL_CHECK", text)
                self.assertIn("FUZE_ALLOW_BUILD_NAME_OVERRIDE", text)
                self.assertIn("FLUTTER_BUILD_NUMBER", text)
                self.assertIn("Un tag publié ne se déplace jamais", text)
                # A manual check names the delivered build: pubspec.yaml may
                # name another one when the build number came from the command line.
                self.assertIn("--build-name <version> --build-number <build>", text)
        text = " ".join((ROOT / "docs/IOS.md").read_text(encoding="utf-8").split())
        checklist = text.split("Avant soumission, exécuter", 1)[1].split("Exécuter aussi", 1)[0]
        self.assertIn("`python3 tools/check_source_url.py --require-head --build-name <version> "
                      "--build-number <build>`", checklist)
        self.assertIn("--allow-build-name-override", checklist)
        # The archive fails when either value is missing, not only both.
        self.assertIn("ne fournit pas la version ou le numéro de build", text)
        self.assertNotIn("ni l’un ni l’autre", text)


if __name__ == "__main__":
    unittest.main()
