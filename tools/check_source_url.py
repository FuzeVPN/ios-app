#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""Fail unless the MPL-2.0 source link of the iOS license page is public.

Every distributed build has its own tag, ios-v<version>-<build>, where
<version> and <build> are the CFBundleShortVersionString and CFBundleVersion
of the build ($(FLUTTER_BUILD_NAME) and $(FLUTTER_BUILD_NUMBER)). The license
page links to <sourceCodeRepository>/tree/ios-v<version>-<build>
(installedSourceCodeUrl in lib/widgets/third_party_notices.dart), with the
version and build number it reads from the installed bundle. Before a build is
distributed, that exact address must answer 200 to an anonymous request: the
repository is public and the tag exists. A redirect is refused, since the
binary names this address.

The version and build number come from --build-name and --build-number, which
build-native.sh passes from the Xcode build settings, or else from the
version x.y.z+build of pubspec.yaml. A build name other than pubspec.yaml's
fails unless --allow-build-name-override acknowledges it; a build number other
than pubspec.yaml's is accepted (flutter build ipa --build-number).

With --require-head, the tracked files have no uncommitted change, no extra
Go source or Flutter asset is picked up by the build and both the local tag and the
tag of the public repository resolve to HEAD. A published tag never moves:
a second build of the same version gets a new build number, hence a new tag.

    python3 tools/check_source_url.py [--print-url | --require-head]
        [--build-name x.y.z] [--build-number n] [--allow-build-name-override]

build-native.sh runs it with --require-head for every device Archive
(ACTION=install). Ordinary CI pushes do not.
"""

import argparse
import os
import re
import subprocess
import sys
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
TIMEOUT = 60
COMMIT = re.compile(r"[0-9a-f]{40}(?:[0-9a-f]{24})?")
PUBSPEC_VERSION = re.compile(r"(?m)^version:\s*([^\s+]+)(?:\+([^\s]+))?\s*$")
# The versions the app reports and links (DiagnosticMetadata.fromJson): three
# numeric components without leading zeros.
BUILD_NAME = re.compile(r"(?:0|[1-9][0-9]{0,4})(?:\.(?:0|[1-9][0-9]{0,4})){2}")
# CFBundleVersion as the app reads it: an integer up to 2147483647.
BUILD_NUMBER = re.compile(r"[0-9]{1,10}")
MAX_BUILD_NUMBER = 2147483647
REPOSITORY = re.compile(
    r"isIos\s*\?\s*'(https://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)'"
)


def tag_name(version, build):
    """Tag of one distributed build; sourceCodeTag in third_party_notices.dart."""
    return "ios-v%s-%s" % (version, build)


def build_name(value, origin):
    if not BUILD_NAME.fullmatch(value or ""):
        raise SystemExit(
            "error: %s %r is not a version x.y.z: the license page would not link "
            "to the tag of this build." % (origin, value))
    return value


def build_number(value, origin):
    """The build number as the app shows it: the integer, without leading zeros."""
    if not BUILD_NUMBER.fullmatch(value or "") or int(value) > MAX_BUILD_NUMBER:
        raise SystemExit(
            "error: %s %r is not an integer build number up to %d: the license "
            "page would not link to the tag of this build."
            % (origin, value, MAX_BUILD_NUMBER))
    return str(int(value))


def pubspec_version(pubspec):
    """(x.y.z, build or None) of pubspec.yaml's version line."""
    match = PUBSPEC_VERSION.search(pubspec)
    if not match:
        raise SystemExit("error: pubspec.yaml has no version x.y.z[+build]")
    version = build_name(match.group(1), "pubspec.yaml version")
    build = match.group(2)
    return version, None if build is None else build_number(build, "pubspec.yaml build number")


def ios_repository(notices):
    """The iOS value of sourceCodeRepository."""
    match = REPOSITORY.search(notices)
    if not match:
        raise SystemExit(
            "error: no iOS sourceCodeRepository in lib/widgets/third_party_notices.dart"
        )
    return match.group(1)


def build_identity(pubspec, version=None, build=None, allow_override=False):
    """(version, build) of the build being checked.

    Values passed from Xcode win, since the bundle embeds them; pubspec.yaml
    is the fallback outside Xcode.
    """
    declared, declared_build = pubspec_version(pubspec)
    if version is None:
        version = declared
    else:
        version = build_name(version, "build name")
        if version != declared:
            if not allow_override:
                raise SystemExit(
                    "error: build name %s differs from version %s of pubspec.yaml. "
                    "Update pubspec.yaml, or set FUZE_ALLOW_BUILD_NAME_OVERRIDE=1 "
                    "if this build is meant to show %s." % (version, declared, version))
            print("warning: build name %s overrides version %s of pubspec.yaml"
                  % (version, declared), file=sys.stderr)
    if build is None:
        if declared_build is None:
            raise SystemExit(
                "error: no build number: pass --build-number or declare "
                "version: %s+<build> in pubspec.yaml." % version)
        build = declared_build
    else:
        build = build_number(build, "build number")
    return version, build


def source(root=ROOT, version=None, build=None, allow_override=False):
    """(repository, tag) linked by the license page of this build."""
    pubspec = (root / "pubspec.yaml").read_text(encoding="utf-8")
    notices = (root / "lib/widgets/third_party_notices.dart").read_text(encoding="utf-8")
    version, build = build_identity(pubspec, version, build, allow_override)
    return ios_repository(notices), tag_name(version, build)


def http_status(url, run=subprocess.run):
    """Status of an anonymous GET, without following redirects.

    -q comes first so that no .curlrc is read, and no netrc, user or header
    option is passed: the request carries no credentials.
    """
    command = [
        "curl", "-q", "--silent", "--show-error", "--proto", "=https",
        "--tlsv1.2", "--max-time", str(TIMEOUT), "--output", os.devnull,
        "--write-out", "%{http_code}", url,
    ]
    try:
        result = run(command, capture_output=True, text=True, timeout=TIMEOUT + 15)
    except (OSError, subprocess.TimeoutExpired) as error:
        raise SystemExit("error: could not query %s: %s" % (url, error))
    code = result.stdout.strip()
    if result.returncode or not re.fullmatch(r"[0-9]{3}", code) or code == "000":
        detail = result.stderr.strip() or "curl exit status %d" % result.returncode
        raise SystemExit("error: could not query %s: %s" % (url, detail))
    return int(code)


def check(url, status):
    if status != 200:
        raise SystemExit(
            "error: %s answered HTTP %d without authentication. Publish the "
            "repository and push the tag of this build on its commit before "
            "distributing it (LICENSING.md, docs/IOS.md)." % (url, status)
        )


def git(arguments, run, root, allow_failure=False):
    """Output of a git command in root, or None if it fails and allow_failure.

    No credential helper and no prompt: the public repository needs none.
    """
    command = ["git", "-c", "credential.helper="] + list(arguments)
    environment = dict(os.environ, GIT_TERMINAL_PROMPT="0")
    try:
        result = run(command, cwd=str(root), env=environment, capture_output=True,
                     text=True, timeout=TIMEOUT + 15)
    except (OSError, subprocess.TimeoutExpired) as error:
        raise SystemExit("error: git %s failed: %s" % (arguments[0], error))
    if result.returncode != 0:
        if allow_failure:
            return None
        detail = result.stderr.strip() or "exit status %d" % result.returncode
        raise SystemExit("error: git %s failed: %s" % (arguments[0], detail))
    return result.stdout


def commit_of(text, what):
    value = (text or "").strip()
    if not COMMIT.fullmatch(value):
        raise SystemExit("error: could not resolve %s to a commit" % what)
    return value


def taken(tag, where, commit, head):
    """The tag already names another commit: never advise moving it."""
    return SystemExit(
        "error: tag %s%s names %s, not HEAD %s. A published tag never moves: the "
        "builds already distributed link to it. Give this build a new build "
        "number (version x.y.z+<build> in pubspec.yaml, or --build-number) and "
        "tag HEAD with its own ios-v<version>-<build> tag." % (tag, where, commit, head))


def check_build_inputs(run, root):
    """Include the AmneziaWG test overlay and Flutter resolution variants.

    The patcher needs the files under testdata even during initialization.
    With no --exclude-standard, Git also returns files ignored by local rules.
    -v marks assume-unchanged and skip-worktree entries, which status can miss.
    Only ordinary tracked files (H) can be checked against the tagged commit.
    """
    # Native sources, shared settings, resources and the Xcode project are
    # tracked too. Check index flags independently of generated local files.
    records = git(["ls-files", "--cached", "-v", "-z"], run, root)
    records += git(["ls-files", "--others", "-v", "-z", "--",
                   ":(glob)ios/engine/**/*.go", "ios/engine/include",
                   "ios/engine/go.mod", "ios/engine/go.sum", ":(glob)ios/engine/*.patch",
                   "tools/build-engine.sh", "tools/lib/common.sh",
                   "tools/dependency-pins.json", "tools/lib/patch_engine_modules.py",
                   "ios/PacketTunnel/OpenVPN/Overrides", "ios/Runner/Assets.xcassets",
                   ":(exclude,glob)ios/**/.DS_Store", ":(exclude,glob)assets/**/.DS_Store",
                   ":(exclude,glob)licenses/**/.DS_Store",
                   "assets", "licenses", "pubspec.yaml", "pubspec.lock", "l10n.yaml",
                   ":(glob)lib/**/*.dart", ":(glob)lib/l10n/*.arb"],
                  run, root)
    unexpected = [item[2:] for item in records.split("\0") if item and not item.startswith("H ")]
    if unexpected:
        raise SystemExit(
            "error: untracked or hidden build inputs (%s). Check the files and "
            "their Git index flags before archiving the tagged commit."
            % ", ".join(unexpected[:5]))


def clean_head(tag, run, root):
    """HEAD, once the tracked files are committed and the local tag names it."""
    head = commit_of(git(["rev-parse", "--verify", "HEAD^{commit}"], run, root), "HEAD")
    changed = [line for line in git(["status", "--porcelain", "--untracked-files=no"],
                                    run, root).splitlines() if line.strip()]
    if changed:
        paths = [line[3:] for line in changed]
        hint = ""
        if any(path == "analysis_options.yaml" or path.startswith("lib/l10n/generated/")
               for path in paths):
            hint = (" \"flutter pub get\" rewrites analysis_options.yaml and "
                    "lib/l10n/generated: commit its exact output, then tag that commit.")
        raise SystemExit(
            "error: uncommitted changes to tracked files (%s): this build would "
            "not match tag %s.%s" % (", ".join(paths[:5]), tag, hint)
        )
    local = git(["rev-parse", "--verify", "--quiet", "refs/tags/%s^{commit}" % tag],
                run, root, allow_failure=True)
    if local is None:
        raise SystemExit("error: no local tag %s: tag the commit of this build "
                         "(git tag -a %s) and push it." % (tag, tag))
    local = commit_of(local, "tag " + tag)
    if local != head:
        raise taken(tag, "", local, head)
    check_build_inputs(run, root)
    return head


def remote_tag_commit(listing, tag):
    """Commit a `git ls-remote --tags` listing gives for refs/tags/<tag>.

    An annotated tag is listed twice; its peeled ^{} line names the commit.
    """
    plain = peeled = None
    for line in listing.splitlines():
        fields = line.split("\t")
        if len(fields) != 2 or not COMMIT.fullmatch(fields[0]):
            continue
        if fields[1] == "refs/tags/" + tag:
            plain = fields[0]
        elif fields[1] == "refs/tags/%s^{}" % tag:
            peeled = fields[0]
    return peeled or plain


def require_public_tag(repository, tag, head, run, root):
    """The tag of the public repository names HEAD too."""
    remote = remote_tag_commit(git(["ls-remote", "--tags", repository], run, root), tag)
    if remote is None:
        raise SystemExit("error: %s has no tag %s: push it." % (repository, tag))
    if remote != head:
        raise taken(tag, " of " + repository, remote, head)


def main(argv=None, run=subprocess.run, root=ROOT):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    choice = parser.add_mutually_exclusive_group()
    choice.add_argument("--print-url", action="store_true",
                        help="print the checked address without querying it")
    choice.add_argument("--require-head", action="store_true",
                        help="also require the local and public tag to name the clean HEAD")
    parser.add_argument("--build-name",
                        help="CFBundleShortVersionString of the build (default: pubspec.yaml)")
    parser.add_argument("--build-number",
                        help="CFBundleVersion of the build (default: pubspec.yaml)")
    parser.add_argument("--allow-build-name-override", action="store_true",
                        help="accept a build name other than the version of pubspec.yaml")
    options = parser.parse_args(argv)
    repository, tag = source(root, options.build_name, options.build_number,
                             options.allow_build_name_override)
    url = "%s/tree/%s" % (repository, tag)
    if options.print_url:
        print(url)
        return 0
    # Local checks first: they need no network.
    head = clean_head(tag, run, root) if options.require_head else None
    check(url, http_status(url, run))
    if head:
        require_public_tag(repository, tag, head, run, root)
        print("Tag %s of %s names this build (%s)." % (tag, repository, head))
    print("MPL-2.0 sources are public at %s" % url)
    return 0


if __name__ == "__main__":
    sys.exit(main())
