"""Prepare OpenVPN 3 Core and build its static libraries for PacketTunnel.

The extension compiles client/ovpncli.cpp and crypto/data_epoch.cpp in
FZOpenVPNCore.cpp. Only the two external PKI translation units are C.
"""

import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tarfile
import tempfile


TOOLS = Path(__file__).resolve().parents[1]
PINS = TOOLS / "openvpn-pins.json"
RECIPE = Path(__file__).read_bytes()
TARGETS = {
    "iphoneos": {"arm64": "ios64-xcrun"},
    "iphonesimulator": {
        "arm64": "iossimulator-arm64-xcrun",
        "x86_64": "iossimulator-x86_64-xcrun",
    },
}
MIN_VERSION = "16.0"
LIBS = ("ssl", "crypto", "fmt", "lz4", "fuzexkey")
NOTICES = {
    "openvpn3": "openvpn3/LICENSE.md",
    "openvpn3-MPL-2.0": "openvpn3/LICENSES/MPL-2.0.txt",
    "openvpn3-http": "openvpn3/openvpn/http/LICENSE_1_0.txt",
    "openssl": "openssl/LICENSE.txt",
    "asio": "asio/asio/LICENSE_1_0.txt",
    "lz4": "lz4/lib/LICENSE",
    "fmt": "fmt/LICENSE",
}


def digest(path):
    result = hashlib.sha512()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            result.update(block)
    return result.hexdigest()


def archive(cache, name, pin):
    path = cache / f"{name}-{pin['version']}.tar.gz"
    if path.is_file() and digest(path) == pin["sha512"]:
        return path
    if os.getenv("FUZE_OFFLINE") == "1":
        raise SystemExit(f"error: offline build, missing or altered archive {path}")
    tmp = path.with_suffix(".partial")
    print(f"Downloading {path.name}", flush=True)
    subprocess.run(
        ["curl", "--fail", "--silent", "--show-error", "--location",
         "--proto", "=https", "--tlsv1.2", "--retry", "3",
         "--output", tmp, pin["url"]],
        check=True,
    )
    if digest(tmp) != pin["sha512"]:
        tmp.unlink()
        raise SystemExit(f"error: SHA-512 mismatch for {path.name}")
    tmp.replace(path)
    return path


def verified_sources(cache, manifest):
    return {name: archive(cache, name, pin)
            for name, pin in json.loads(manifest).items()}


def extract(path, destination):
    # These pinned archives contain a single top-level source directory
    # and no symlinks. Skip sample keys and unused Core test fixtures.
    with tarfile.open(path, "r:gz") as bundle:
        for member in bundle:
            if member.isdir():
                continue
            parts = member.name.split("/")[1:]
            if not member.isfile() or not parts or any(
                part in ("", ".", "..") or "\\" in part or ":" in part for part in parts
            ):
                raise SystemExit(f"error: unexpected archive entry in {path.name}")
            if destination.name == "openvpn3" and parts[0] not in (
                "client", "openvpn", "LICENSE.md", "LICENSES"
            ):
                continue
            if destination.name == "asio" and parts[:2] not in (
                ["asio", "include"], ["asio", "LICENSE_1_0.txt"]
            ):
                continue
            target = destination.joinpath(*parts)
            target.parent.mkdir(parents=True, exist_ok=True)
            with bundle.extractfile(member) as source, target.open("xb") as output:
                shutil.copyfileobj(source, output)
            if member.mode & 0o111:
                target.chmod(0o755)


def source_headers(src, include, notices):
    include.mkdir()
    for folder in ("openvpn", "client"):
        shutil.copytree(src / "openvpn3" / folder, include / folder)
    shutil.copytree(src / "asio/asio/include", include, dirs_exist_ok=True)
    shutil.copytree(src / "fmt/include/fmt", include / "fmt")
    shutil.copyfile(src / "lz4/lib/lz4.h", include / "lz4.h")
    notices.mkdir()
    for name, relative in NOTICES.items():
        shutil.copyfile(src / relative, notices / f"{name}.txt")


def openssl_headers(trees, include):
    """Keep architecture-specific configuration out of the other slice."""
    (include / "openssl").mkdir()
    headers = {h.name for tree in trees.values() for h in tree.glob("*.h")}
    if not {"configuration.h", "opensslv.h", "ssl.h"} <= headers:
        raise SystemExit("error: missing generated OpenSSL headers")
    for name in sorted(headers):
        copies = {arch: (tree / name).read_bytes() for arch, tree in trees.items()}
        dest = include / "openssl" / name
        if len(set(copies.values())) == 1:
            dest.write_bytes(next(iter(copies.values())))
            continue
        lines = []
        for arch, body in copies.items():
            directory = dest.parent / arch
            directory.mkdir(exist_ok=True)
            (directory / name).write_bytes(body)
            directive = "#if" if not lines else "#elif"
            lines += [f"{directive} defined(__{arch}__)", f'#include "{arch}/{name}"']
        lines += ["#else", '#error "Unsupported OpenSSL architecture"', "#endif", ""]
        dest.write_text("\n".join(lines))


def build_slice(sdk, arch, sysroot, src, tmp, headers):
    triple = f"{arch}-apple-ios{MIN_VERSION}"
    if sdk == "iphonesimulator":
        triple += "-simulator"
    print(f"Building OpenVPN dependencies for {triple}", flush=True)
    # Avoid inheriting the Runner target's compiler, flags and host SDK paths.
    env = {k: os.environ[k] for k in ("HOME", "TMPDIR", "DEVELOPER_DIR") if k in os.environ}
    env.update(PATH="/usr/bin:/bin:/usr/sbin:/sbin", SDKROOT=sysroot,
               IPHONEOS_DEPLOYMENT_TARGET=MIN_VERSION, LC_ALL="C", ZERO_AR_DATE="1")

    def run(*cmd, cwd=tmp):
        subprocess.run(cmd, check=True, env=env, cwd=cwd)

    tmp.mkdir()
    ssl = tmp / "openssl"
    shutil.copytree(src / "openssl", ssl)
    # OpenSSL sets -arch and invokes xcrun for the matching SDK. Pass an
    # explicit triple as well, as the arm64 device and simulator ABIs differ.
    run("perl", "Configure", TARGETS[sdk][arch], "no-shared", "no-module",
        "no-apps", "no-tests", "no-docs", "no-autoload-config",
        f"-target {triple}", "-fvisibility=hidden", "-fapplication-extension", cwd=ssl)
    run("make", "-s", "-j", str(os.cpu_count() or 2), "build_libs", cwd=ssl)
    generated = ssl / "include/openssl"
    if "define OPENSSL_NO_AUTOLOAD_CONFIG" not in (generated / "configuration.h").read_text():
        raise SystemExit("error: OpenSSL auto-loading must be disabled")
    for name in ("ssl", "crypto"):
        (ssl / f"lib{name}.a").replace(tmp / f"lib{name}.a")

    def library(name, paths, cpp=False):
        objects = []
        for source in paths:
            obj = tmp / f"{source.stem}.o"
            run("xcrun", "--sdk", sdk, "clang++" if cpp else "clang",
                "-target", triple, "-isysroot", sysroot, "-Os", "-DNDEBUG",
                "-fapplication-extension", "-fvisibility=hidden", "-DUSE_OPENSSL=1",
                "-std=c++20" if cpp else "-std=gnu11",
                "-I", headers, "-I", ssl / "include", "-c", source, "-o", obj)
            objects.append(obj)
        run("xcrun", "--sdk", sdk, "libtool", "-static", "-o", f"lib{name}.a", *objects)

    # Only the client-side LZ4 block API and fmt formatting are used by Core.
    library("lz4", [src / "lz4/lib/lz4.c"])
    library("fmt", [src / "fmt/src/format.cc"], cpp=True)
    xkey = src / "openvpn3/openvpn/openssl/xkey"
    library("fuzexkey", [xkey / "xkey_provider.c", xkey / "xkey_helper.c"])
    return generated


def output_digest(destination):
    """Include every generated header, source, notice and static archive."""
    libraries = [destination / "lib" / f"lib{name}.a" for name in LIBS]
    include = destination / "include"
    notices = destination / "openvpn-notices"
    if not include.is_dir() or not notices.is_dir():
        return None
    result = hashlib.sha256()
    files = libraries + sorted(include.rglob("*")) + sorted(notices.rglob("*"))
    for path in files:
        if path.is_dir() and path not in libraries:
            continue
        if not path.is_file() or (path in libraries and path.stat().st_size == 0):
            return None
        result.update(path.relative_to(destination).as_posix().encode() + b"\0")
        result.update(digest(path).encode())
    return result.hexdigest()


def build(output, sdk, archs, cache, manifest=None):
    # Keep one immutable manifest from the input digest to source selection.
    if manifest is None:
        manifest = PINS.read_bytes()
    destination = output / sdk
    lib = destination / "lib"
    lib.mkdir(parents=True, exist_ok=True)
    sysroot = subprocess.check_output(
        ["xcrun", "--sdk", sdk, "--show-sdk-path"], text=True
    ).strip()
    fingerprint = hashlib.sha256(
        RECIPE + manifest
        + subprocess.check_output(["xcodebuild", "-version"])
        + json.dumps([sdk, sysroot, archs]).encode()
    ).hexdigest()
    stamp = lib / ".openvpn.stamp"
    if stamp.is_file():
        saved = stamp.read_bytes().splitlines()
        if len(saved) == 2 and saved[0] == fingerprint.encode():
            contents = output_digest(destination)
            if contents and saved[1] == contents.encode():
                print(f"OpenVPN dependencies are current for {sdk} ({' '.join(archs)})")
                return

    with tempfile.TemporaryDirectory(prefix="openvpn-", dir=output) as folder:
        work = Path(folder)
        src = work / "sources"
        for name, path in verified_sources(cache, manifest).items():
            extract(path, src / name)
        include = work / "include"
        source_headers(src, include, work / "openvpn-notices")
        trees = {arch: build_slice(sdk, arch, sysroot, src, work / arch, include)
                 for arch in archs}
        openssl_headers(trees, include)
        for name in LIBS:
            path = work / f"lib{name}.a"
            slices = [work / arch / path.name for arch in archs]
            if len(slices) == 1:
                slices[0].replace(path)
            else:
                subprocess.run(["xcrun", "lipo", "-create", *slices, "-output", path], check=True)
            subprocess.run(["xcrun", "lipo", path, "-verify_arch", *archs], check=True)

        # Publish only complete builds. Leave Go's library and headers alone.
        stamp.unlink(missing_ok=True)
        for folder in ("include", "openvpn-notices"):
            dest = destination / folder
            if dest.exists():
                dest.replace(work / f"previous-{folder}")
            (work / folder).replace(dest)
        for name in LIBS:
            (work / f"lib{name}.a").replace(lib / f"lib{name}.a")
        contents = output_digest(destination)
        if not contents:
            raise SystemExit(f"error: incomplete OpenVPN build for {sdk}")
        stamp.write_text(f"{fingerprint}\n{contents}\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sdk", choices=TARGETS)
    parser.add_argument("--archs", help="space-separated architectures")
    parser.add_argument("--output", type=Path, default=TOOLS.parent / "build/ios-native")
    parser.add_argument("--initialize", action="store_true", help="verify the source cache only")
    parser.add_argument("--offline", action="store_true", help="disallow downloads")
    args = parser.parse_args()
    if sys.platform != "darwin":
        parser.error("building OpenVPN for iOS requires macOS and Xcode")
    import fcntl
    if args.offline:
        os.environ["FUZE_OFFLINE"] = "1"
    output = args.output.resolve()
    toolchain = Path(os.environ.get("FUZE_TOOLCHAIN") or TOOLS.parent / ".toolchain")
    cache = toolchain.resolve() / "downloads/openvpn"
    cache.mkdir(parents=True, exist_ok=True)
    with (cache / ".openvpn.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        manifest = PINS.read_bytes()
        if args.initialize:
            verified_sources(cache, manifest)
            return
        # Different toolchain caches can publish to the same Xcode products.
        output.mkdir(parents=True, exist_ok=True)
        with (output / ".openvpn-build.lock").open("a") as publication:
            fcntl.flock(publication, fcntl.LOCK_EX)
            for sdk in ([args.sdk] if args.sdk else TARGETS):
                archs = list(TARGETS[sdk]) if args.archs is None else args.archs.split()
                if not archs or len(set(archs)) != len(archs) or set(archs) - set(TARGETS[sdk]):
                    parser.error(f"unsupported architectures for {sdk}: {archs}")
                build(output, sdk, archs, cache, manifest)


if __name__ == "__main__":
    try:
        main()
    except (OSError, subprocess.CalledProcessError, tarfile.TarError) as error:
        sys.exit(f"error: OpenVPN build failed: {error}")
