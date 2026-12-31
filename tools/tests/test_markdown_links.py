# SPDX-License-Identifier: Apache-2.0
"""Local links of the repository's Markdown documents lead to an existing file."""
from pathlib import Path
import re
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]


def broken_links(root):
    errors = []
    for document in [*root.glob("*.md"), *root.glob("docs/*.md"), *root.glob("assets/fonts/*.md")]:
        text = document.read_text(encoding="utf-8-sig")
        for match in re.finditer(r"\[[^\]]*\]\((?:<([^>]+)>|([^\s)]+))\)", text):
            target = match.group(1) or match.group(2)
            if re.match(r"[a-zA-Z][a-zA-Z0-9+.-]*:", target) or target.startswith("#"):
                continue
            path = (document.parent / target.split("#", 1)[0]).resolve()
            if not path.exists() or not path.is_relative_to(root.resolve()):
                errors.append(f"{document.relative_to(root).as_posix()}: broken local link {target}")
    return errors


class MarkdownLinkTests(unittest.TestCase):
    def test_repository_documents_have_no_broken_local_link(self):
        self.assertEqual([], broken_links(ROOT))

    def test_missing_target_is_reported(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "README.md").write_text("[report](docs/missing.md) [web](https://example.invalid/a.md)", encoding="utf-8")
            self.assertEqual(["README.md: broken local link docs/missing.md"], broken_links(root))


if __name__ == "__main__":
    unittest.main()
