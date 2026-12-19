# SPDX-License-Identifier: Apache-2.0
"""Audit 9/12, B3 and B4: the approved WireGuard AAR's provenance names the sources it was built from.

The metadata of the approved AAR (dist/tunnel-1.0.20260102-fuzevpn-fgs.metadata.json)
record the SHA-256 of each patch of the reviewed series, as the import metadata do: a
patch regenerated without rebuilding the AAR (with a change to GoBackend.java or to the
stealth engine, for instance) fails here.
tools/build_wireguard_patched_aar.ps1 also records GoBackend.java and the tunnel manifest
(tunnelSourceHashes), compiled and merged outside libwg-go, compared here with the tree.
The approved AAR records them since its rebuild of 10/12/2026 (the same bytes as on
6/12/2026): no approved AAR predates that key, so metadata without it (an AAR from an
earlier script) fail here, without exception.
The thirteen nativeBuild.sourceHashes are compared with the tree by
tools/tests/test_generate_release_sbom.py.

tools/build_wireguard_native.ps1 compiles only the inputs it hashes ($nativeInputs)
and refuses any other file it would copy: that list must name every non-test .go,
.c and .h file of libwg-go (outside build/ and out/, as the build selects them;
in a clean checkout, the tracked ones), and be the list the approved AAR records.
"""
import hashlib
import json
from pathlib import Path
import re
import unittest

TOOLS = Path(__file__).resolve().parents[1]
REPOSITORY = TOOLS.parent
WIREGUARD = REPOSITORY / "android/third_party/wireguard-android"
AAR_METADATA = WIREGUARD / "dist/tunnel-1.0.20260102-fuzevpn-fgs.metadata.json"
IMPORT_METADATA = WIREGUARD / "FUZEVPN-IMPORT-METADATA.json"
PATCHES = REPOSITORY / "patches/wireguard-android"
AAR_BUILD = TOOLS / "build_wireguard_patched_aar.ps1"
NATIVE_BUILD = TOOLS / "build_wireguard_native.ps1"
LIBWG_GO = REPOSITORY / "android/third_party/wireguard-android/tunnel/tools/libwg-go"
# Relative to WIREGUARD, with the script variable that names each file.
TUNNEL_SOURCES = {"tunnel/src/main/java/com/wireguard/android/backend/GoBackend.java": "$sourceFile",
                  "tunnel/src/main/AndroidManifest.xml": "$sourceManifest"}


def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def recorded_tunnel_sources(script: str) -> dict:
    """The 'relative path' = $variable lines of the $tunnelSources table of the AAR build."""
    table = re.search(r"(?ms)^\$tunnelSources = \[ordered\]@\{$(.*?)^\}$", script)
    return dict(re.findall(r"(?m)^\s*'([^']+)' = (\$\w+)\s*$", table[1])) if table else {}


class WireGuardAarPatchProvenanceTests(unittest.TestCase):
    def test_patch_series_and_tunnel_sources_match_the_approved_aar_provenance(self):
        aar = json.loads(AAR_METADATA.read_text(encoding="utf-8"))
        imported = json.loads(IMPORT_METADATA.read_text(encoding="utf-8"))
        series = (WIREGUARD / "patches/fuzevpn/series").read_text(encoding="utf-8").split()
        # Import metadata: {"path": "patches/fuzevpn/<patch>", "sha256": ...} under <entry>; the AAR: <entry>Sha256.
        entries = {key: value for key, value in imported.items()
                   if isinstance(value, dict) and str(value.get("path", "")).startswith("patches/fuzevpn/")}
        names = {key: Path(value["path"]).name for key, value in entries.items()}
        self.assertTrue(series)
        self.assertEqual(sorted(series), sorted(names.values()))
        self.assertEqual({key + "Sha256" for key in entries},
                         {key for key in aar if re.fullmatch(r"(?:patch|[a-z][A-Za-z]*Patch)Sha256", key)})
        for key, name in names.items():
            with self.subTest(patch=name):
                digest = sha256(PATCHES / name)
                self.assertEqual(entries[key]["sha256"], digest, "import metadata")
                self.assertEqual(aar[key + "Sha256"], digest, "approved AAR metadata")
                self.assertEqual(digest, sha256(WIREGUARD / entries[key]["path"]), "copy of the series")
        recorded = aar.get("tunnelSourceHashes")
        self.assertIsNotNone(recorded, "the approved AAR's metadata record tunnelSourceHashes (rebuilt on 10/12/2026)")
        self.assertEqual(set(TUNNEL_SOURCES), set(recorded))
        for relative, digest in recorded.items():
            self.assertEqual(digest, sha256(WIREGUARD / relative), relative)

    def test_aar_build_records_the_tunnel_sources_it_compiles(self):
        script = AAR_BUILD.read_text(encoding="utf-8")
        self.assertEqual(TUNNEL_SOURCES, recorded_tunnel_sources(script))
        for relative, variable in TUNNEL_SOURCES.items():
            windows = relative.replace("/", "\\")
            self.assertIn(f"{variable} = Join-Path $sourceRoot '{windows}'", script)
        self.assertRegex(script, r"(?m)^\s*& \$javac .* \$sourceFile\s*$")
        self.assertIn("-SourceXml (Get-Content -LiteralPath $sourceManifest -Raw)", script)
        # Hashed before compiling, hashed again after packaging, and written into the metadata.
        before = script.index("$tunnelSourceHashes = Get-TunnelSourceHashes")
        after = script.index("$compiledTunnelSources = Get-TunnelSourceHashes")
        result = script.index("$result = [ordered]@{")
        self.assertLess(before, script.index("& $javac"))
        self.assertLess(script.index("& $jar --create"), after)
        self.assertLess(after, result)
        self.assertRegex(script[result:script.index("} | ConvertTo-Json", result)],
                         r"(?m)^\s*tunnelSourceHashes = \$tunnelSourceHashes\s*$")

    def test_only_the_inspected_archive_is_published_with_its_serialized_provenance(self):
        script = AAR_BUILD.read_text(encoding="utf-8")
        verify = script.index("& $jar xf $temporaryAar classes.jar AndroidManifest.xml jni")
        serialized = script.index("} | ConvertTo-Json", verify)
        publish = script.index("Publish-WireGuardAar $root ")
        self.assertLess(verify, script.index("& $jar tf $temporaryAar"))
        self.assertLess(serialized, publish)
        self.assertIn("Get-FileHash -LiteralPath $temporaryAar", script[verify:serialized])
        self.assertNotIn("-Destination $outputAar", script)
        self.assertIn("$temporaryAar ($result.Replace", script[publish:])


class WireGuardNativeInputTests(unittest.TestCase):
    def test_ndk_provenance_is_independent_of_the_build_workstation(self):
        ndk = json.loads(AAR_METADATA.read_text(encoding="utf-8"))["nativeBuild"]["ndk"]
        self.assertEqual({"version", "revision", "sourcePropertiesSha256"}, set(ndk))
        self.assertEqual(ndk["version"], ndk["revision"])
        self.assertRegex(ndk["revision"], r"^\d+\.\d+\.\d+$")
        self.assertRegex(ndk["sourcePropertiesSha256"], r"^[a-f0-9]{64}$")

    def native_inputs(self):
        script = NATIVE_BUILD.read_text(encoding="utf-8")
        declaration = re.search(r"(?ms)^\$nativeInputs = @\((.*?)\)\s*$", script)
        self.assertIsNotNone(declaration, "build_wireguard_native.ps1 no longer declares $nativeInputs")
        return script, re.findall(r"'([^']+)'", declaration[1])

    def test_native_inputs_are_the_sources_the_build_copies_and_the_approved_provenance(self):
        _, inputs = self.native_inputs()
        self.assertEqual(len(inputs), len(set(inputs)))
        # The selection of New-VendoredBuildTree (PowerShell compares names case-insensitively).
        present = {path.relative_to(LIBWG_GO).as_posix() for path in LIBWG_GO.rglob("*") if path.is_file()}
        present = {name for name in present if name.split("/")[0].lower() not in ("build", "out")}
        sources = {name for name in present
                   if name.lower().endswith((".go", ".c", ".h")) and not name.lower().endswith("_test.go")}
        self.assertIn("api-android.go", sources)
        self.assertIn("amnezia-android.go", sources)
        self.assertEqual(sources, {name for name in inputs if name.endswith((".go", ".c", ".h"))})
        self.assertLessEqual(set(inputs), present)
        self.assertLessEqual({"go.mod", "go.sum"}, set(inputs))
        # The approved AAR was built from this list: a list changed without rebuilding it fails here.
        aar = json.loads(AAR_METADATA.read_text(encoding="utf-8"))
        self.assertEqual(set(inputs), set(aar["nativeBuild"]["sourceHashes"]))

    def test_native_build_refuses_every_copied_file_it_does_not_hash(self):
        script, _ = self.native_inputs()
        function = re.search(r"(?ms)^function New-VendoredBuildTree \{$(.*?)^\}$", script)
        self.assertIsNotNone(function)
        loop = function[1]
        loop = loop[loop.index("foreach ($item in Get-ChildItem -LiteralPath $source"):loop.index("Copy-Item -LiteralPath $item.FullName")]
        self.assertRegex(loop, r"if \(\$nativeInputs -notcontains \$relative\.Replace\('\\', '/'\)\) \{\s*throw ")
        # After the selection of the sources to copy, so that the Makefile or .gitignore are still skipped.
        self.assertLess(loop.index("-notmatch '\\.(go|c|h)$'"), loop.index("$nativeInputs -notcontains"))
        # sourceHashes, written into metadata.json, hashes that same list.
        self.assertRegex(script, r"(?m)^foreach \(\$inputName in \$nativeInputs\) \{\s*\$sourceHashes\[\$inputName\] = ")
        self.assertRegex(script, r"(?m)^\s*sourceHashes = \$sourceHashes\s*$")


if __name__ == "__main__":
    unittest.main()
