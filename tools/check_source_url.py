#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""Fail unless the MPL-2.0 source link of the iOS license page is public.

The license page links to <sourceCodeRepository>/tree/v<version>
(lib/features/home/account_page.dart), with the repository of
lib/widgets/third_party_notices.dart and the version of pubspec.yaml.
Before a build is distributed, that exact address must answer 200 to an
anonymous request: the repository is public and the v<version> tag exists.
A redirect is refused, since the binary names this address.

With --require-head, the tag must also name the commit being built: the
tracked files have no uncommitted change, and both the local tag and the
tag of the public repository resolve to HEAD.

    python3 tools/check_source_url.py [--print-url | --require-head]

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
VERSION = re.compile(r"(?m)^version:\s*([0-9]+\.[0-9]+\.[0-9]+)(?:\+[0-9]+)?\s*$")
REPOSITORY = re.compile(
    r"isIos\s*\?\s*'(https://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)'"
)


def app_version(pubspec):
    """The x.y.z part of pubspec.yaml's version, as CFBundleShortVersionString."""
    match = VERSION.search(pubspec)
    if not match:
        raise SystemExit("error: pubspec.yaml has no version x.y.z[+build]")
    return match.group(1)


def ios_repository(notices):
    """The iOS value of sourceCodeRepository."""
    match = REPOSITORY.search(notices)
    if not match:
        raise SystemExit(
            "error: no iOS sourceCodeRepository in lib/widgets/third_party_notices.dart"
        )
    return match.group(1)


def source(root=ROOT):
    """(repository, tag) linked by the license page."""
    pubspec = (root / "pubspec.yaml").read_text(encoding="utf-8")
    notices = (root / "lib/widgets/third_party_notices.dart").read_text(encoding="utf-8")
    return ios_repository(notices), "v" + app_version(pubspec)


def source_url(root=ROOT):
    repository, tag = source(root)
    return "%s/tree/%s" % (repository, tag)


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
    if not re.fullmatch(r"[0-9]{3}", code) or code == "000":
        detail = result.stderr.strip() or "curl exit status %d" % result.returncode
        raise SystemExit("error: could not query %s: %s" % (url, detail))
    return int(code)


def check(url, status):
    if status != 200:
        raise SystemExit(
            "error: %s answered HTTP %d without authentication. Publish the "
            "repository and push the tag on the commit of this build before "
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


def clean_head(tag, run, root):
    """HEAD, once the tracked files are committed and the local tag names it."""
    head = commit_of(git(["rev-parse", "--verify", "HEAD^{commit}"], run, root), "HEAD")
    changed = [line for line in git(["status", "--porcelain", "--untracked-files=no"],
                                    run, root).splitlines() if line.strip()]
    if changed:
        raise SystemExit(
            "error: uncommitted changes to tracked files (%s): this build would "
            "not match tag %s." % (", ".join(line[3:] for line in changed[:5]), tag)
        )
    local = git(["rev-parse", "--verify", "--quiet", "refs/tags/%s^{commit}" % tag],
                run, root, allow_failure=True)
    if local is None:
        raise SystemExit("error: no local tag %s: tag the commit of this build." % tag)
    local = commit_of(local, "tag " + tag)
    if local != head:
        raise SystemExit("error: tag %s names %s, not HEAD %s." % (tag, local, head))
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
        raise SystemExit("error: tag %s of %s names %s, not HEAD %s."
                         % (tag, repository, remote, head))


def main(argv=None, run=subprocess.run, root=ROOT):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    choice = parser.add_mutually_exclusive_group()
    choice.add_argument("--print-url", action="store_true",
                        help="print the checked address without querying it")
    choice.add_argument("--require-head", action="store_true",
                        help="also require the local and public tag to name the clean HEAD")
    options = parser.parse_args(argv)
    repository, tag = source(root)
    url = source_url(root)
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
