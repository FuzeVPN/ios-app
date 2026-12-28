import io
import json
import os
from pathlib import Path
import sys
import tarfile
import tempfile
import unittest
from unittest.mock import patch


sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "lib"))
import openvpn


class OpenVpnBuildTests(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.work = Path(work.name)

    def test_pins_cover_all_inputs(self):
        pins = json.loads(openvpn.PINS.read_text())
        self.assertEqual(set(pins), {"openvpn3", "openssl", "asio", "lz4", "fmt"})
        for pin in pins.values():
            self.assertRegex(pin["sha512"], r"^[0-9a-f]{128}$")
            self.assertTrue(pin["url"].startswith("https://"))

    def test_edit_while_querying_xcode_does_not_change_archive_selection(self):
        manifest = self.work / "pins.json"
        def revision(name):
            return json.dumps({"fmt": {"version": name}})

        def query(command, **kwargs):
            if command[0] == "xcrun":
                return "/sdk"
            self.assertEqual(["xcodebuild", "-version"], command)
            manifest.write_text(revision("B"))
            return b"Xcode 26"

        class SelectionObserved(Exception):
            pass

        cache = self.work / "cache"
        for sdk in openvpn.TARGETS:
            manifest.write_text(revision("A"))
            with self.subTest(sdk=sdk), patch.object(openvpn, "PINS", manifest), \
                    patch.object(openvpn.subprocess, "check_output", side_effect=query), \
                    patch.object(openvpn, "archive", side_effect=SelectionObserved) as fetch:
                with self.assertRaises(SelectionObserved):
                    openvpn.build(self.work, sdk, ["arm64"], cache)
                self.assertEqual(revision("B"), manifest.read_text())
                fetch.assert_called_once_with(cache, "fmt", {"version": "A"})

    def test_cached_products_include_all_headers_and_nonempty_libraries(self):
        for name in openvpn.LIBS:
            path = self.work / "lib" / f"lib{name}.a"
            path.parent.mkdir(exist_ok=True)
            path.write_bytes(b"archive")
        for name in ("include/openvpn/common/scoped_fd.hpp", "include/openssl/bio.h",
                     "openvpn-notices/openvpn3.txt"):
            path = self.work / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(b"header")
        original = openvpn.output_digest(self.work)
        self.assertTrue(original)
        for name in ("include/openvpn/common/scoped_fd.hpp", "include/openssl/bio.h",
                     "openvpn-notices/openvpn3.txt", "lib/libssl.a"):
            path = self.work / name
            data = path.read_bytes()
            path.unlink()
            self.assertNotEqual(original, openvpn.output_digest(self.work))
            for value in (b"", b"changed"):
                path.write_bytes(value)
                self.assertNotEqual(original, openvpn.output_digest(self.work))
            path.write_bytes(data)
            self.assertEqual(original, openvpn.output_digest(self.work))

    @patch.dict(os.environ, {"FUZE_OFFLINE": "1"})
    def test_offline_archive_needs_matching_digest(self):
        path = self.work / "source-1.tar.gz"
        path.write_bytes(b"first")
        pin = {"version": "1", "sha512": openvpn.digest(path)}
        self.assertEqual(openvpn.archive(self.work, "source", pin), path)
        path.write_bytes(b"second")
        with self.assertRaisesRegex(SystemExit, "offline"):
            openvpn.archive(self.work, "source", pin)
        path.unlink()
        with self.assertRaisesRegex(SystemExit, "offline"):
            openvpn.archive(self.work, "source", pin)

    def test_archive_cannot_write_outside_source_directory(self):
        path = self.work / "source.tar.gz"
        with tarfile.open(path, "w:gz") as archive:
            member = tarfile.TarInfo("source/../outside")
            member.size = 1
            archive.addfile(member, io.BytesIO(b"x"))
        with self.assertRaisesRegex(SystemExit, "unexpected archive entry"):
            openvpn.extract(path, self.work / "sources")
        self.assertFalse((self.work / "outside").exists())

    def test_device_and_simulator_use_distinct_arm64_configurations(self):
        targets = openvpn.TARGETS
        self.assertEqual(targets["iphoneos"], {"arm64": "ios64-xcrun"})
        self.assertEqual(targets["iphonesimulator"], {
            "arm64": "iossimulator-arm64-xcrun",
            "x86_64": "iossimulator-x86_64-xcrun",
        })

    def test_simulator_headers_select_the_right_configuration(self):
        trees = {}
        for arch in openvpn.TARGETS["iphonesimulator"]:
            tree = self.work / arch
            tree.mkdir()
            (tree / "configuration.h").write_text(arch)
            (tree / "ssl.h").write_text("common")
            (tree / "opensslv.h").write_text("common")
            trees[arch] = tree
        openvpn.openssl_headers(trees, self.work)
        destination = self.work / "openssl"
        self.assertEqual((destination / "ssl.h").read_text(), "common")
        wrapper = (destination / "configuration.h").read_text()
        for arch in trees:
            self.assertIn(f"defined(__{arch}__)", wrapper)
            self.assertIn(f'#include "{arch}/configuration.h"', wrapper)
            self.assertEqual((destination / arch / "configuration.h").read_text(), arch)


if __name__ == "__main__":
    unittest.main()
