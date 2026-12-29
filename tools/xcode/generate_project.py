#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""Generate ios/Runner.xcodeproj/project.pbxproj.

The project keeps the app objects of the Flutter iOS template under its
original identifiers (the Flutter tool looks some of them up) and adds:

* the Packet Tunnel app extension target (Swift, Objective-C++);
* the shared Swift sources compiled into both the app and the extension;
* the embedding of the app extension in Runner.app/PlugIns;
* the phase that builds the native engines before the extension compiles.

Source files are discovered on disk, so adding or removing a file only needs
`python3 tools/xcode/generate_project.py`; `--check` fails when the committed
project differs from the generated one (used by CI).

Only the Python standard library is used.
"""

from __future__ import annotations

import argparse
import hashlib
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
IOS = ROOT / "ios"
OUTPUT = IOS / "Runner.xcodeproj" / "project.pbxproj"

APP_PRODUCT = "Runner.app"
EXTENSION_PRODUCT = "PacketTunnel.appex"

SOURCE_SUFFIXES = {
    ".swift": "sourcecode.swift",
    ".m": "sourcecode.c.objc",
    ".mm": "sourcecode.cpp.objcpp",
    ".c": "sourcecode.c.c",
    ".cpp": "sourcecode.cpp.cpp",
}
HEADER_SUFFIXES = {
    ".h": "sourcecode.c.h",
    ".hpp": "sourcecode.cpp.h",
}
OTHER_TYPES = {
    ".plist": "text.plist.xml",
    ".entitlements": "text.plist.entitlements",
    ".xcconfig": "text.xcconfig",
    ".strings": "text.plist.strings",
    ".xcprivacy": "text.xml",
}


def ident(*parts: str) -> str:
    """Stable 24-character identifier for an object added by this script."""
    digest = hashlib.sha1("\0".join(("fuzevpn",) + parts).encode()).hexdigest()
    return digest[:24].upper()


# --------------------------------------------------------------------------
# Serialisation (OpenStep property list, as written by Xcode)
# --------------------------------------------------------------------------

_BARE = re.compile(r"^[A-Za-z0-9_$./]+$")


def quote(value: str) -> str:
    if value and _BARE.match(value) and not value.startswith("//"):
        return value
    escaped = (
        value.replace("\\", "\\\\")
        .replace('"', '\\"')
        .replace("\n", "\\n")
        .replace("\t", "\\t")
    )
    return f'"{escaped}"'


class Project:
    def __init__(self) -> None:
        self.objects: dict[str, dict] = {}
        self.comments: dict[str, str] = {}

    def add(self, oid: str, comment: str, body: dict) -> str:
        if oid in self.objects:
            raise SystemExit(f"duplicate object identifier {oid} ({comment})")
        self.objects[oid] = body
        self.comments[oid] = comment
        return oid

    def ref(self, oid: str) -> str:
        comment = self.comments.get(oid)
        return f"{oid} /* {comment} */" if comment else oid

    def render_value(self, value, indent: int) -> str:
        pad = "\t" * indent
        if isinstance(value, dict):
            lines = ["{"]
            for key, item in value.items():
                lines.append(
                    f"{pad}\t{quote(key)} = {self.render_value(item, indent + 1)};"
                )
            lines.append(f"{pad}}}")
            return "\n".join(lines)
        if isinstance(value, list):
            lines = ["("]
            for item in value:
                lines.append(f"{pad}\t{self.render_value(item, indent + 1)},")
            lines.append(f"{pad})")
            return "\n".join(lines)
        if isinstance(value, int):
            return str(value)
        if isinstance(value, Ref):
            if value.oid not in self.objects:
                raise SystemExit(f"dangling reference {value.oid}")
            return self.ref(value.oid)
        return quote(str(value))

    def render_compact(self, value) -> str:
        if isinstance(value, dict):
            inner = "".join(f"{quote(k)} = {self.render_compact(v)}; " for k, v in value.items())
            return f"{{{inner}}}"
        if isinstance(value, list):
            inner = "".join(f"{self.render_compact(v)}, " for v in value)
            return f"({inner})"
        return self.render_value(value, 0)

    def render_inline(self, oid: str, body: dict) -> str:
        parts = []
        for key, item in body.items():
            parts.append(f"{quote(key)} = {self.render_compact(item)}; ")
        return f"\t\t{self.ref(oid)} = {{{''.join(parts)}}};"

    def render(self, root: str) -> str:
        sections: dict[str, list[str]] = {}
        for oid in sorted(self.objects):
            body = self.objects[oid]
            isa = body["isa"]
            if isa in ("PBXBuildFile", "PBXFileReference"):
                text = self.render_inline(oid, body)
            else:
                text = f"\t\t{self.ref(oid)} = {self.render_value(body, 2)};"
            sections.setdefault(isa, []).append(text)
        out = [
            "// !$*UTF8*$!",
            "{",
            "\tarchiveVersion = 1;",
            "\tclasses = {",
            "\t};",
            "\tobjectVersion = 54;",
            "\tobjects = {",
        ]
        for isa in sorted(sections):
            out.append("")
            out.append(f"/* Begin {isa} section */")
            out.extend(sections[isa])
            out.append(f"/* End {isa} section */")
        out.append("\t};")
        out.append(f"\trootObject = {self.ref(root)};")
        out.append("}")
        return "\n".join(out) + "\n"


class Ref:
    def __init__(self, oid: str) -> None:
        self.oid = oid


# --------------------------------------------------------------------------
# File discovery
# --------------------------------------------------------------------------


def discover(folder: pathlib.Path) -> list[pathlib.Path]:
    if not folder.is_dir():
        return []
    found = (
        p
        for p in folder.rglob("*")
        if p.is_file()
        and not any(part.startswith(".") for part in p.relative_to(IOS).parts)
        and not p.name.endswith(".local.xcconfig")
        # Manual signing uses this local file only for xcodebuild -exportArchive.
        and p != IOS / "Configs" / "ExportOptions.plist"
        and not any(part.endswith(".xcassets") for part in p.parts)
        and p.suffix in {**SOURCE_SUFFIXES, **HEADER_SUFFIXES, **OTHER_TYPES}
    )
    # Host-independent order: Windows paths compare case-insensitively,
    # POSIX paths case-sensitively.
    return sorted(found, key=lambda p: p.relative_to(IOS).as_posix())


class Tree:
    """Builds PBXGroup objects that mirror the folders on disk."""

    def __init__(self, project: Project) -> None:
        self.project = project
        self.groups: dict[pathlib.Path, list] = {}
        self.group_ids: dict[pathlib.Path, str] = {}
        self.file_ids: dict[pathlib.Path, str] = {}

    def file(self, path: pathlib.Path) -> str:
        if path in self.file_ids:
            return self.file_ids[path]
        rel = path.relative_to(IOS).as_posix()
        suffix = path.suffix
        kind = {**SOURCE_SUFFIXES, **HEADER_SUFFIXES, **OTHER_TYPES}[suffix]
        body = {"isa": "PBXFileReference"}
        if suffix in (".swift", ".m", ".mm", ".c", ".cpp", ".h", ".hpp"):
            body["fileEncoding"] = 4
        body["lastKnownFileType"] = kind
        body["path"] = path.name
        body["sourceTree"] = "<group>"
        oid = self.project.add(FILE_IDS.get(rel, ident("file", rel)), path.name, body)
        self.file_ids[path] = oid
        self.groups.setdefault(path.parent, []).append(oid)
        self._ensure_group(path.parent)
        return oid

    def _ensure_group(self, folder: pathlib.Path) -> None:
        if folder in self.group_ids or folder == IOS:
            return
        rel = folder.relative_to(IOS).as_posix()
        self.group_ids[folder] = T["runner_group"] if rel == "Runner" else ident("group", rel)
        self.groups.setdefault(folder.parent, [])
        if folder.parent != IOS:
            self._ensure_group(folder.parent)

    def emit_groups(self) -> list[str]:
        """Creates group objects; returns the top-level group identifiers."""
        top = []
        for folder in sorted(self.group_ids, key=lambda p: p.as_posix()):
            children = []
            subfolders = sorted(
                (f for f in self.group_ids if f.parent == folder),
                key=lambda p: p.name.lower(),
            )
            children.extend(Ref(self.group_ids[f]) for f in subfolders)
            files = sorted(self.groups.get(folder, []), key=lambda o: self.project.comments[o].lower())
            children.extend(Ref(o) for o in files)
            self.project.add(
                self.group_ids[folder],
                folder.name,
                {
                    "isa": "PBXGroup",
                    "children": children,
                    "path": folder.name,
                    "sourceTree": "<group>",
                },
            )
            if folder.parent == IOS:
                top.append(self.group_ids[folder])
        return top


# --------------------------------------------------------------------------
# Project content
# --------------------------------------------------------------------------

# Preserve iOS template IDs used by the scheme and Flutter migrations.
T = {
    "project": "97C146E61CF9000F007C117D",
    "main_group": "97C146E51CF9000F007C117D",
    "products": "97C146EF1CF9000F007C117D",
    "flutter_group": "9740EEB11CF90186004384FC",
    "runner_group": "97C146F01CF9000F007C117D",
    "runner": "97C146ED1CF9000F007C117D",
    "app_ref": "97C146EE1CF9000F007C117D",
    "runner_sources": "97C146EA1CF9000F007C117D",
    "runner_frameworks": "97C146EB1CF9000F007C117D",
    "runner_resources": "97C146EC1CF9000F007C117D",
    "embed_frameworks": "9705A1C41CF9048500538489",
    "thin_binary": "3B06AD1E1E4923F5004D2608",
    "run_script": "9740EEB61CF901F6004384FC",
    "assets": "97C146FD1CF9000F007C117D",
    "assets_build": "97C146FE1CF9000F007C117D",
    "app_framework_info": "3B3967151E833CAA004F5970",
    "app_framework_build": "3B3967161E833CAA004F5970",
    "flutter_debug": "9740EEB21CF90195004384FC",
    "flutter_release": "7AFA3C8E1D35360C0083082E",
    "flutter_generated": "9740EEB31CF90195004384FC",
    "spm_ref": "78E0A7A72DC9AD7400C4905E",
    "spm_build": "78A318202AECB46A00862997",
    "spm_product": "78A3181F2AECB46A00862997",
    "spm_package": "781AD8BC2B33823900A9FFBB",
    "cfg_project_debug": "97C147031CF9000F007C117D",
    "cfg_project_release": "97C147041CF9000F007C117D",
    "cfg_project_profile": "249021D3217E4FDB00AE95B9",
    "cfg_runner_debug": "97C147061CF9000F007C117D",
    "cfg_runner_release": "97C147071CF9000F007C117D",
    "cfg_runner_profile": "249021D4217E4FDB00AE95B9",
    "cfglist_project": "97C146E91CF9000F007C117D",
    "cfglist_runner": "97C147051CF9000F007C117D",
}

FILE_IDS = {
    "Runner/AppDelegate.swift": "74858FAE1ED2DC5600515810",
    "Runner/SceneDelegate.swift": "7884E8672EC3CC0400C636F2",
    "Runner/Runner-Bridging-Header.h": "74858FAD1ED2DC5600515810",
    "Runner/GeneratedPluginRegistrant.h": "1498D2321E8E86230040F4C2",
    "Runner/GeneratedPluginRegistrant.m": "1498D2331E8E89220040F4C2",
    "Runner/Info.plist": "97C147021CF9000F007C117D",
}

BUILD_IDS = {
    "Runner/AppDelegate.swift": "74858FAF1ED2DC5600515810",
    "Runner/SceneDelegate.swift": "7884E8682EC3CC0700C636F2",
    "Runner/GeneratedPluginRegistrant.m": "1498D2341E8E89220040F4C2",
}

STORYBOARDS = {
    "Main.storyboard": ("97C146FA1CF9000F007C117D", "97C146FB1CF9000F007C117D", "97C146FC1CF9000F007C117D"),
    "LaunchScreen.storyboard": ("97C146FF1CF9000F007C117D", "97C147001CF9000F007C117D", "97C147011CF9000F007C117D"),
}

PROJECT_SETTINGS = {
    "ALWAYS_SEARCH_USER_PATHS": "NO",
    "ASSETCATALOG_COMPILER_GENERATE_SWIFT_ASSET_SYMBOL_EXTENSIONS": "YES",
    "CLANG_ANALYZER_NONNULL": "YES",
    "CLANG_ANALYZER_NUMBER_OBJECT_CONVERSION": "YES_AGGRESSIVE",
    "CLANG_CXX_LANGUAGE_STANDARD": "c++20",
    "CLANG_CXX_LIBRARY": "libc++",
    "CLANG_ENABLE_MODULES": "YES",
    "CLANG_ENABLE_OBJC_ARC": "YES",
    "CLANG_WARN_BLOCK_CAPTURE_AUTORELEASING": "YES",
    "CLANG_WARN_BOOL_CONVERSION": "YES",
    "CLANG_WARN_CONSTANT_CONVERSION": "YES",
    "CLANG_WARN_DEPRECATED_OBJC_IMPLEMENTATIONS": "YES",
    "CLANG_WARN_DIRECT_OBJC_ISA_USAGE": "YES_ERROR",
    "CLANG_WARN_DOCUMENTATION_COMMENTS": "YES",
    "CLANG_WARN_EMPTY_BODY": "YES",
    "CLANG_WARN_ENUM_CONVERSION": "YES",
    "CLANG_WARN_INFINITE_RECURSION": "YES",
    "CLANG_WARN_INT_CONVERSION": "YES",
    "CLANG_WARN_NON_LITERAL_NULL_CONVERSION": "YES",
    "CLANG_WARN_OBJC_LITERAL_CONVERSION": "YES",
    "CLANG_WARN_OBJC_ROOT_CLASS": "YES_ERROR",
    "CLANG_WARN_RANGE_LOOP_ANALYSIS": "YES",
    "CLANG_WARN_SUSPICIOUS_MOVE": "YES",
    "COPY_PHASE_STRIP": "NO",
    "DEAD_CODE_STRIPPING": "YES",
    "ENABLE_STRICT_OBJC_MSGSEND": "YES",
    "ENABLE_USER_SCRIPT_SANDBOXING": "NO",
    "GCC_C_LANGUAGE_STANDARD": "gnu11",
    "GCC_NO_COMMON_BLOCKS": "YES",
    "GCC_WARN_64_TO_32_BIT_CONVERSION": "YES",
    "GCC_WARN_ABOUT_RETURN_TYPE": "YES_ERROR",
    "GCC_WARN_UNINITIALIZED_AUTOS": "YES_AGGRESSIVE",
    "GCC_WARN_UNUSED_FUNCTION": "YES",
    "GCC_WARN_UNUSED_VARIABLE": "YES",
    "IPHONEOS_DEPLOYMENT_TARGET": "16.0",
    "SDKROOT": "iphoneos",
    "SUPPORTED_PLATFORMS": "iphoneos iphonesimulator",
    "SUPPORTS_MACCATALYST": "NO",
    "TARGETED_DEVICE_FAMILY": "1,2",
}


def project_config(name: str) -> dict:
    settings = dict(PROJECT_SETTINGS)
    if name == "Debug":
        settings.update(
            {
                "DEBUG_INFORMATION_FORMAT": "dwarf",
                "ENABLE_TESTABILITY": "YES",
                "GCC_DYNAMIC_NO_PIC": "NO",
                "GCC_OPTIMIZATION_LEVEL": "0",
                "GCC_PREPROCESSOR_DEFINITIONS": ["DEBUG=1", "$(inherited)"],
                "MTL_ENABLE_DEBUG_INFO": "YES",
                "ONLY_ACTIVE_ARCH": "YES",
                "SWIFT_ACTIVE_COMPILATION_CONDITIONS": "DEBUG",
                "SWIFT_OPTIMIZATION_LEVEL": "-Onone",
            }
        )
    else:
        settings.update(
            {
                "DEBUG_INFORMATION_FORMAT": "dwarf-with-dsym",
                "ENABLE_NS_ASSERTIONS": "NO",
                "MTL_ENABLE_DEBUG_INFO": "NO",
                "VALIDATE_PRODUCT": "YES",
                "SWIFT_COMPILATION_MODE": "wholemodule",
                "SWIFT_OPTIMIZATION_LEVEL": "-O",
            }
        )
        if name == "Profile":
            settings["SWIFT_ACTIVE_COMPILATION_CONDITIONS"] = "PROFILE"
    return dict(sorted(settings.items()))


def build_project() -> Project:
    p = Project()
    tree = Tree(p)
    runner = IOS / "Runner"
    tunnel = IOS / "PacketTunnel"
    sources = {"Runner": [], "PacketTunnel": []}
    resources = {"Runner": [], "PacketTunnel": []}

    # Keep the generated registrant in clean checkouts and after flutter clean.
    paths = {runner / "GeneratedPluginRegistrant.h", runner / "GeneratedPluginRegistrant.m"}
    for folder in (runner, tunnel, IOS / "Shared", IOS / "Configs"):
        paths.update(discover(folder))

    for path in sorted(paths, key=lambda x: x.relative_to(IOS).as_posix()):
        file_id = tree.file(path)
        root = path.relative_to(IOS).parts[0]
        if path.suffix in SOURCE_SUFFIXES:
            destination, phase = sources, "Sources"
        elif path.suffix in (".strings", ".xcprivacy"):
            destination, phase = resources, "Resources"
        else:
            continue
        for target in (["Runner", "PacketTunnel"] if root == "Shared" else [root]):
            rel = path.relative_to(IOS).as_posix()
            oid = BUILD_IDS.get(rel, ident("build", target, rel))
            p.add(oid, f"{path.name} in {phase}", {"isa": "PBXBuildFile", "fileRef": Ref(file_id)})
            destination[target].append(Ref(oid))

    def app_resource(file_id: str, build_id: str, label: str) -> None:
        resources["Runner"].append(Ref(p.add(build_id, f"{label} in Resources", {
            "isa": "PBXBuildFile", "fileRef": Ref(file_id)})))

    for name, (group_id, base_id, build_id) in STORYBOARDS.items():
        p.add(base_id, "Base", {
            "isa": "PBXFileReference", "lastKnownFileType": "file.storyboard",
            "name": "Base", "path": f"Base.lproj/{name}", "sourceTree": "<group>"})
        p.add(group_id, name, {
            "isa": "PBXVariantGroup", "children": [Ref(base_id)], "name": name, "sourceTree": "<group>"})
        tree.groups[runner].append(group_id)
        app_resource(group_id, build_id, name)

    p.add(T["assets"], "Assets.xcassets", {
        "isa": "PBXFileReference", "lastKnownFileType": "folder.assetcatalog",
        "path": "Assets.xcassets", "sourceTree": "<group>"})
    tree.groups[runner].append(T["assets"])
    app_resource(T["assets"], T["assets_build"], "Assets.xcassets")

    package = "FlutterGeneratedPluginSwiftPackage"
    package_path = f"Flutter/ephemeral/Packages/{package}"
    flutter_files = [
        ("spm_ref", package, "wrapper", package_path),
        ("app_framework_info", "AppFrameworkInfo.plist", "text.plist.xml", "Flutter/AppFrameworkInfo.plist"),
        ("flutter_debug", "Debug.xcconfig", "text.xcconfig", "Flutter/Debug.xcconfig"),
        ("flutter_release", "Release.xcconfig", "text.xcconfig", "Flutter/Release.xcconfig"),
        ("flutter_generated", "Generated.xcconfig", "text.xcconfig", "Flutter/Generated.xcconfig"),
    ]
    for key, name, kind, path in flutter_files:
        p.add(T[key], name, {
            "isa": "PBXFileReference", "lastKnownFileType": kind, "name": name,
            "path": path, "sourceTree": "<group>"})
    app_resource(T["app_framework_info"], T["app_framework_build"], "AppFrameworkInfo.plist")
    p.add(T["flutter_group"], "Flutter", {
        "isa": "PBXGroup", "name": "Flutter", "sourceTree": "<group>",
        "children": [Ref(T[key]) for key, *_ in flutter_files]})
    p.add(T["spm_build"], f"{package} in Frameworks", {
        "isa": "PBXBuildFile", "productRef": Ref(T["spm_product"])})
    p.add(T["spm_product"], package, {
        "isa": "XCSwiftPackageProductDependency", "productName": package})
    p.add(T["spm_package"], f'XCLocalSwiftPackageReference "{package_path}"', {
        "isa": "XCLocalSwiftPackageReference", "relativePath": package_path})

    common = ["NetworkExtension", "Network", "Security", "CryptoKit"]
    app_frameworks = common + ["AuthenticationServices", "WebKit", "StoreKit"]
    tunnel_frameworks = common + ["CoreFoundation", "SystemConfiguration"]
    frameworks = {}
    for name in sorted(set(app_frameworks + tunnel_frameworks)):
        frameworks[name] = p.add(ident("sdkframework", name), f"{name}.framework", {
            "isa": "PBXFileReference", "lastKnownFileType": "wrapper.framework",
            "name": f"{name}.framework", "path": f"System/Library/Frameworks/{name}.framework",
            "sourceTree": "SDKROOT"})
    libresolv = p.add(ident("sdklibrary", "libresolv.tbd"), "libresolv.tbd", {
        "isa": "PBXFileReference", "lastKnownFileType": "sourcecode.text-based-dylib-definition",
        "name": "libresolv.tbd", "path": "usr/lib/libresolv.tbd", "sourceTree": "SDKROOT"})

    def link(target: str, ref_id: str) -> Ref:
        label = p.comments[ref_id]
        return Ref(p.add(ident("link", target, label), f"{label} in Frameworks",
                         {"isa": "PBXBuildFile", "fileRef": Ref(ref_id)}))

    runner_links = [Ref(T["spm_build"])] + [link("Runner", frameworks[n]) for n in app_frameworks]
    tunnel_links = [link("PacketTunnel", frameworks[n]) for n in tunnel_frameworks]
    tunnel_links.append(link("PacketTunnel", libresolv))
    framework_group = p.add(ident("group", "Frameworks"), "Frameworks", {
        "isa": "PBXGroup", "children": [Ref(f) for f in frameworks.values()] + [Ref(libresolv)],
        "name": "Frameworks", "sourceTree": "<group>"})

    p.add(T["app_ref"], APP_PRODUCT, {
        "isa": "PBXFileReference", "explicitFileType": "wrapper.application", "includeInIndex": 0,
        "path": APP_PRODUCT, "sourceTree": "BUILT_PRODUCTS_DIR"})
    ext_ref = p.add(ident("product", "PacketTunnel"), EXTENSION_PRODUCT, {
        "isa": "PBXFileReference", "explicitFileType": "wrapper.app-extension", "includeInIndex": 0,
        "path": EXTENSION_PRODUCT, "sourceTree": "BUILT_PRODUCTS_DIR"})
    p.add(T["products"], "Products", {
        "isa": "PBXGroup", "children": [Ref(T["app_ref"]), Ref(ext_ref)],
        "name": "Products", "sourceTree": "<group>"})
    children = [T["flutter_group"], *tree.emit_groups(), framework_group, T["products"]]
    p.add(T["main_group"], "", {
        "isa": "PBXGroup", "children": [Ref(g) for g in children], "sourceTree": "<group>"})

    def phase(oid: str, isa: str, label: str, files: list, **extra) -> str:
        return p.add(oid, label, {
            "isa": isa, "buildActionMask": 2147483647, **extra,
            "files": files, "runOnlyForDeploymentPostprocessing": 0})

    def script(oid: str, label: str, command: str, inputs=()) -> str:
        return p.add(oid, label, {
            "isa": "PBXShellScriptBuildPhase", "alwaysOutOfDate": 1, "buildActionMask": 2147483647,
            "files": [], "inputPaths": list(inputs), "name": label, "outputPaths": [],
            "runOnlyForDeploymentPostprocessing": 0, "shellPath": "/bin/sh", "shellScript": command})

    backend = '/bin/sh "$FLUTTER_ROOT/packages/flutter_tools/bin/xcode_backend.sh"'
    # Check Runner's effective settings as well as those of PacketTunnel.
    # Xcode can override the two targets independently.
    script(T["run_script"], "Run Script",
           'set -e\nif [ "$ACTION" = install ] && [ "$PLATFORM_NAME" = iphoneos ]; then\n'
           '  /usr/bin/python3 -I "$PROJECT_DIR/../tools/xcode/validate_project.py" --flutter-archive\n'
           f'fi\n{backend} build')
    phase(T["runner_sources"], "PBXSourcesBuildPhase", "Sources", sources["Runner"])
    phase(T["runner_frameworks"], "PBXFrameworksBuildPhase", "Frameworks", runner_links)
    phase(T["runner_resources"], "PBXResourcesBuildPhase", "Resources", resources["Runner"])
    phase(T["embed_frameworks"], "PBXCopyFilesBuildPhase", "Embed Frameworks", [],
          dstPath="", dstSubfolderSpec=10, name="Embed Frameworks")

    # Embedding must precede Thin Binary, which consumes the app's processed Info.plist.
    embed_name = "Embed Foundation Extensions"
    embed_build = p.add(ident("embed", "PacketTunnel"), f"{EXTENSION_PRODUCT} in {embed_name}", {
        "isa": "PBXBuildFile", "fileRef": Ref(ext_ref),
        "settings": {"ATTRIBUTES": ["RemoveHeadersOnCopy"]}})
    embed_phase = phase(ident("phase", "embed-foundation-extensions"), "PBXCopyFilesBuildPhase",
                        embed_name, [Ref(embed_build)], dstPath="", dstSubfolderSpec=13, name=embed_name)
    script(T["thin_binary"], "Thin Binary", f"{backend} embed_and_thin",
           ["${TARGET_BUILD_DIR}/${INFOPLIST_PATH}"])
    tunnel_phases = [
        script(ident("phase", "native-engines"), "Build native engines",
               'set -e\n/bin/bash "$PROJECT_DIR/../tools/build-native.sh" --from-xcode\n'),
        phase(ident("phase", "tunnel-sources"), "PBXSourcesBuildPhase", "Sources", sources["PacketTunnel"]),
        phase(ident("phase", "tunnel-frameworks"), "PBXFrameworksBuildPhase", "Frameworks", tunnel_links),
        phase(ident("phase", "tunnel-resources"), "PBXResourcesBuildPhase", "Resources", resources["PacketTunnel"]),
    ]

    tunnel_target = ident("target", "PacketTunnel")
    proxy_tunnel = p.add(ident("proxy", "PacketTunnel"), "PBXContainerItemProxy", {
        "isa": "PBXContainerItemProxy", "containerPortal": Ref(T["project"]), "proxyType": 1,
        "remoteGlobalIDString": tunnel_target, "remoteInfo": "PacketTunnel"})
    dep_tunnel = p.add(ident("dependency", "PacketTunnel"), "PBXTargetDependency", {
        "isa": "PBXTargetDependency", "target": Ref(tunnel_target), "targetProxy": Ref(proxy_tunnel)})

    # Build configurations.
    def cfg(oid: str, name: str, settings: dict, base: str | None = None) -> str:
        body = {"isa": "XCBuildConfiguration"}
        if base:
            body["baseConfigurationReference"] = Ref(base)
        body["buildSettings"] = dict(sorted(settings.items()))
        body["name"] = name
        return p.add(oid, name, body)

    def cfg_list(oid: str, comment: str, ids: list[str]) -> str:
        return p.add(oid, comment, {
            "isa": "XCConfigurationList", "buildConfigurations": [Ref(i) for i in ids],
            "defaultConfigurationIsVisible": 0, "defaultConfigurationName": "Release"})

    # The Flutter xcconfigs must be attached at target level only.
    project_cfgs, runner_cfgs, tunnel_cfgs = [], [], []
    tunnel_base = tree.file_ids[IOS / "Configs" / "PacketTunnel.xcconfig"]
    for name in ("Debug", "Release", "Profile"):
        debug = name == "Debug"
        project_cfgs.append(cfg(T["cfg_project_" + name.lower()], name, project_config(name)))
        runner_cfgs.append(cfg(T["cfg_runner_" + name.lower()], name, {
            "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
            "CLANG_ENABLE_MODULES": "YES",
            "CODE_SIGN_ENTITLEMENTS": "Runner/Runner.entitlements",
            "CURRENT_PROJECT_VERSION": "$(FLUTTER_BUILD_NUMBER)",
            "ENABLE_BITCODE": "NO",
            "INFOPLIST_FILE": "Runner/Info.plist",
            "LD_RUNPATH_SEARCH_PATHS": ["$(inherited)", "@executable_path/Frameworks"],
            "MARKETING_VERSION": "$(FLUTTER_BUILD_NAME)",
            "PRODUCT_BUNDLE_IDENTIFIER": "$(FUZE_BUNDLE_ID)",
            "PRODUCT_NAME": "$(TARGET_NAME)",
            "SWIFT_OBJC_BRIDGING_HEADER": "Runner/Runner-Bridging-Header.h",
            "SWIFT_VERSION": "5.0",
            "VERSIONING_SYSTEM": "apple-generic",
            **({"SWIFT_OPTIMIZATION_LEVEL": "-Onone"} if debug else {}),
        }, T["flutter_debug" if debug else "flutter_release"]))
        tunnel_cfgs.append(cfg(ident("config", "PacketTunnel", name), name, {
            "SWIFT_VERSION": "5.0",
            **({"SWIFT_OPTIMIZATION_LEVEL": "-Onone"} if debug else {}),
        }, tunnel_base))
    cfg_list(T["cfglist_project"], 'Build configuration list for PBXProject "Runner"', project_cfgs)
    cfg_list(T["cfglist_runner"], 'Build configuration list for PBXNativeTarget "Runner"', runner_cfgs)
    tunnel_cfglist = cfg_list(ident("configlist", "PacketTunnel"),
                              'Build configuration list for PBXNativeTarget "PacketTunnel"', tunnel_cfgs)

    p.add(T["runner"], "Runner", {
        "isa": "PBXNativeTarget", "buildConfigurationList": Ref(T["cfglist_runner"]),
        "buildPhases": [Ref(T["run_script"]), Ref(T["runner_sources"]), Ref(T["runner_frameworks"]),
                        Ref(T["runner_resources"]), Ref(T["embed_frameworks"]), Ref(embed_phase),
                        Ref(T["thin_binary"])],
        "buildRules": [], "dependencies": [Ref(dep_tunnel)], "name": "Runner",
        "packageProductDependencies": [Ref(T["spm_product"])], "productName": "Runner",
        "productReference": Ref(T["app_ref"]), "productType": "com.apple.product-type.application"})
    p.add(tunnel_target, "PacketTunnel", {
        "isa": "PBXNativeTarget", "buildConfigurationList": Ref(tunnel_cfglist),
        "buildPhases": [Ref(x) for x in tunnel_phases], "buildRules": [], "dependencies": [],
        "name": "PacketTunnel", "productName": "PacketTunnel",
        "productReference": Ref(ext_ref), "productType": "com.apple.product-type.app-extension"})

    # Only the app reads the Keychain; the packet tunnel has no access group.
    shared_capabilities = {
        "com.apple.ApplicationGroups.iOS": {"enabled": 1},
        "com.apple.NetworkExtensions.iOS": {"enabled": 1},
    }
    p.add(T["project"], "Project object", {
        "isa": "PBXProject",
        "attributes": {
            "BuildIndependentTargetsInParallel": "YES",
            "LastUpgradeCheck": "1510",
            "ORGANIZATIONNAME": "FuzeVPN",
            "TargetAttributes": {
                T["runner"]: {
                    "CreatedOnToolsVersion": "7.3.1", "LastSwiftMigration": "1100",
                    "SystemCapabilities": {
                        **shared_capabilities,
                        "com.apple.InAppPurchase": {"enabled": 1},
                        "com.apple.SignInWithApple": {"enabled": 1},
                        "com.apple.Keychain": {"enabled": 1},
                    },
                },
                tunnel_target: {"CreatedOnToolsVersion": "16.0", "SystemCapabilities": shared_capabilities},
            },
        },
        "buildConfigurationList": Ref(T["cfglist_project"]),
        "compatibilityVersion": "Xcode 9.3",
        "developmentRegion": "en",
        "hasScannedForEncodings": 0,
        "knownRegions": ["en", "Base"],
        "mainGroup": Ref(T["main_group"]),
        "packageReferences": [Ref(T["spm_package"])],
        "productRefGroup": Ref(T["products"]),
        "projectDirPath": "",
        "projectRoot": "",
        "targets": [Ref(T["runner"]), Ref(tunnel_target)],
    })

    return p


def build() -> str:
    return build_project().render(T["project"])


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--check", action="store_true", help="fail if the project is out of date")
    args = parser.parse_args()
    contents = build().encode("utf-8")
    if args.check:
        if not OUTPUT.exists() or OUTPUT.read_bytes() != contents:
            print(f"{OUTPUT.relative_to(ROOT)} is out of date; run tools/xcode/generate_project.py",
                  file=sys.stderr)
            return 1
        return 0
    OUTPUT.parent.mkdir(parents=True, exist_ok=True)
    OUTPUT.write_bytes(contents)
    print(f"wrote {OUTPUT.relative_to(ROOT)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
