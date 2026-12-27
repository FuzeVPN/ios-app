# SPDX-License-Identifier: MPL-2.0
"""Apply the iOS changes to disposable copies of both pinned Go modules."""

import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import zipfile


def patch_module(go, root, name, pin):
    module = pin["module"]
    source = module + "@" + pin["version"]
    archive = json.loads(subprocess.check_output([go, "mod", "download", "-json", source]))
    with zipfile.ZipFile(archive["Zip"]) as package:
        package.extractall("unpacked")
    destination = Path(name)
    (Path("unpacked") / source).rename(destination)

    # Keep Git out of the surrounding checkout, even under the build/ directory.
    env = dict(os.environ, GIT_CEILING_DIRECTORIES=str(Path.cwd().parent))
    command = ["git", "-c", "core.autocrlf=false", "apply", "--unidiff-zero"]
    patch = str(root / pin["patch"])
    stats = subprocess.check_output(command + ["--numstat", "-z", patch], env=env)
    changed = {line.split(b"\t", 2)[2].decode() for line in stats.split(b"\0") if line}
    if changed != set(pin["patched_files_sha256"]):
        sys.exit("unexpected files in " + patch)
    subprocess.run(command + ["--directory=" + name, patch], env=env, check=True)
    for path, digest in pin["patched_files_sha256"].items():
        if hashlib.sha256((destination / path).read_bytes()).hexdigest() != digest:
            sys.exit("patched file mismatch: " + name + "/" + path)
    subprocess.run([go, "mod", "edit", "-replace=" + module + "=./" + name], check=True)


def main(go, pins_file):
    root = pins_file.resolve().parents[1]
    pins = json.loads(pins_file.read_text(encoding="utf-8"))
    engine = root / pins["go_modules"]["directory"]
    if Path.cwd().samefile(engine):
        sys.exit("run this helper from a temporary copy of the engine")
    manifest = json.loads(subprocess.check_output([go, "mod", "edit", "-json"]))
    if manifest["Module"]["Path"] != pins["go_modules"]["module"] or manifest.get("Replace"):
        sys.exit("unexpected module name or replacement")
    versions = {req["Path"]: req["Version"] for req in manifest["Require"]}
    for name in ("xray", "amneziawg"):
        pin = pins[name]
        if versions.get(pin["module"]) != pin["version"]:
            sys.exit("go.mod mismatch for " + name)
        patch_module(go, root, name, pin)

    # Keep the dependency's own test-only requirements outside the engine graph.
    # The overlay is used only by the two host regression tests, never by a build.
    replacements = {}
    for package in ("conn", "device"):
        directory = Path.cwd() / "amneziawg" / package
        replacements.update({str(path): "" for path in directory.glob("*_test.go")})
        test = engine / "testdata" / "amneziawg" / package / "ios_test.go"
        if not test.is_file():
            sys.exit("missing engine regression tests: " + str(test))
        replacements[str(directory / "fuze_patch_test.go")] = str(test)
    Path("amneziawg-tests.json").write_text(json.dumps({"Replace": replacements}), encoding="utf-8")


if __name__ == "__main__":
    main(sys.argv[1], Path(sys.argv[2]))
