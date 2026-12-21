#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
#
# Build libfuzeengine.a for the packet tunnel app extension. Device and
# simulator live in separate SDK directories because both contain arm64.
# Defaults: iphoneos/arm64 and iphonesimulator/{arm64,x86_64}.
#
#   --sdk iphoneos|iphonesimulator   select one SDK
#   --archs "arm64 x86_64"           select slices within that SDK
#   --output DIR                     default: build/ios-native
#   --initialize                     populate and verify the module cache
#   --offline                        disallow downloads
#   --test / --test-only             vet and test the patched host build
#   --force                          rebuild even when inputs match
#
# The committed header, not cgo's generated header, is the public API.
# Each slice must export all 13 symbols and link with that header.

source "$(dirname "$0")/lib/common.sh"

sdks=(iphoneos iphonesimulator)
archs=
initialize=0
run_tests=0
build=1
force=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --sdk|--archs|--output)
      [[ $# -gt 1 && -n "$2" ]] || fuze_die "$1 needs a value"
      case "$1" in
        --sdk)
          case "$2" in
            iphoneos|iphonesimulator) sdks=("$2") ;;
            *) fuze_die "unsupported SDK $2" ;;
          esac ;;
        --archs) archs="$2" ;;
        --output) FUZE_NATIVE_DIR="$2" ;;
      esac
      shift ;;
    --initialize) initialize=1 ;;
    --offline) export FUZE_OFFLINE=1 ;;
    --test) run_tests=1 ;;
    --test-only) run_tests=1; build=0 ;;
    --force) force=1 ;;
    *) fuze_die "unknown option $1" ;;
  esac
  shift
done

[[ "$(uname -s)" == Darwin ]] || fuze_die "building the iOS engine requires macOS and Xcode"
fuze_require xcrun lipo shasum unzip git tar curl /usr/bin/python3
mkdir -p "$FUZE_NATIVE_DIR" "$FUZE_TOOLCHAIN" "$FUZE_ROOT/build"
FUZE_NATIVE_DIR="$(cd "$FUZE_NATIVE_DIR" && pwd)"
FUZE_TOOLCHAIN="$(cd "$FUZE_TOOLCHAIN" && pwd)"
engine_dir="$FUZE_ROOT/$(fuze_pin go_modules.directory)"
go_version="$(fuze_pin go.version)"
xray_module="$(fuze_pin xray.module)"
xray_version="$(fuze_pin xray.version)"
stealth_build="$(fuze_pin xray.stealth_build)"
patch="$FUZE_ROOT/$(fuze_pin xray.patch)"
header="$FUZE_NATIVE_DIR/include/fuzeengine.h"
deployment_target="$(fuze_deployment_target)"
go_host="$(fuze_go_arch "$(uname -m)")"
expected="go version go$go_version darwin/$go_host"

# Keep Xcode's host, target and compiler flags out of both host tests and
# the per-slice tools. Only the script supplies target and SDK arguments.
unset GOFLAGS GOEXPERIMENT GOPRIVATE GONOPROXY GONOSUMDB GOINSECURE GOBIN GODEBUG GOROOT \
  GOOS GOARCH GOARM64 GOAMD64 CGO_ENABLED CGO_CFLAGS CGO_CPPFLAGS CGO_CXXFLAGS CGO_LDFLAGS CC CXX \
  SDKROOT IPHONEOS_DEPLOYMENT_TARGET MACOSX_DEPLOYMENT_TARGET
export GOENV=off GOWORK=off GOTOOLCHAIN=local
export GOPATH="$FUZE_TOOLCHAIN/go" GOMODCACHE="$FUZE_TOOLCHAIN/go-modules"
export GOCACHE="$FUZE_TOOLCHAIN/go-build-cache"
export GOFLAGS=-mod=readonly GOSUMDB=sum.golang.org GONOPROXY=none GONOSUMDB=none
export GOAMD64=v1 GOARM64=v8.0
if [[ "${FUZE_OFFLINE:-0}" == 1 ]]; then
  export GOPROXY=off
else
  export GOPROXY=https://proxy.golang.org
fi

stage="$(mktemp -d "$FUZE_ROOT/build/engine-stage.XXXXXX")"
cleanup() { rm -rf "${stage:?}"; }
trap cleanup EXIT

# Use a matching local SDK or install the pinned Go archive. Xcode build
# phases need not inherit a developer's shell PATH.
go="$FUZE_TOOLCHAIN/go$go_version/bin/go"
if [[ ! -x "$go" ]]; then
  if command -v go >/dev/null && [[ "$(go version)" == "$expected" ]]; then
    go="$(command -v go)"
  else
    archive="$FUZE_TOOLCHAIN/downloads/$(fuze_pin "go.darwin.$go_host.name")"
    fuze_fetch "$(fuze_pin "go.darwin.$go_host.url")" "$(fuze_pin "go.darwin.$go_host.hash")" "$archive"
    tar -xzf "$archive" -C "$stage"
    mv "$stage/go" "$FUZE_TOOLCHAIN/go$go_version"
  fi
fi
reported="$("$go" version)"
[[ "$reported" == "$expected" ]] || fuze_die "expected $expected, found $reported"

cd "$engine_dir"
# The stamp is SDK-specific. Include compiler, architecture list and
# deployment target to avoid reusing a device archive for a simulator.
source_hash="$(
  shasum -a 256 "$FUZE_ROOT/tools/build-engine.sh" "$FUZE_ROOT/tools/lib/common.sh" \
    "$FUZE_PINS" go.mod go.sum include/fuzeengine.h "$patch" *.go | shasum -a 256 | awk '{print $1}'
)"
pending=()
for platform in "${sdks[@]}"; do
  architectures=()
  while read -r arch; do
    case "$platform/$arch" in
      iphoneos/arm64|iphonesimulator/arm64|iphonesimulator/x86_64) architectures+=("$arch") ;;
      *) fuze_die "unsupported slice $platform/$arch" ;;
    esac
  done < <(ARCHS="$archs" PLATFORM_NAME="$platform" fuze_architectures)
  [[ ${#architectures[@]} -gt 0 ]] || fuze_die "empty architecture list"
  sdk_version="$(xcrun --sdk "$platform" --show-sdk-version)"
  cc="$(xcrun --sdk "$platform" --find clang)"
  clang_version="$("$cc" --version | sed -n 1p)"
  printf '%s\n' "$source_hash" "$reported" "$platform" "$sdk_version" "$clang_version" \
    "$deployment_target" "${architectures[*]}" > "$stage/$platform.stamp"
  printf '%s\n' "${architectures[*]}" > "$stage/$platform.archs"
  directory="$FUZE_NATIVE_DIR/$platform/lib"
  if [[ "$force" == 0 && -s "$directory/libfuzeengine.a" ]] &&
     cmp -s "$stage/$platform.stamp" "$directory/.fuzeengine.stamp" &&
     cmp -s include/fuzeengine.h "$header"; then
    fuze_log "Go engine for $platform is up to date"
  else
    pending+=("$platform")
  fi
done
if [[ "$initialize" == 0 && "$run_tests" == 0 && ${#pending[@]} == 0 ]]; then
  exit 0
fi

# Never change the checkout or edit the module cache. Stage the engine
# alongside a disposable, patched copy of the exact Xray module archive.
cp *.go go.mod go.sum "$stage/"
cp -R include "$stage/include"
cd "$stage"
"$go" mod download || fuze_die "Go modules missing: run bash tools/build-engine.sh --initialize online"
"$go" mod verify
cmp -s "$engine_dir/go.sum" go.sum && cmp -s "$engine_dir/go.mod" go.mod \
  || fuze_die "the downloaded module graph differs from ios/engine"
"$go" mod edit -json > module.json
/usr/bin/python3 -I - "$FUZE_PINS" <<'PY'
import json, sys
pins = json.load(open(sys.argv[1]))
module = json.load(open("module.json"))
expected = pins["go_modules"]
if module["Module"]["Path"] != expected["module"] or module.get("Replace"):
    sys.exit("unexpected module name or replacement")
versions = {req["Path"]: req["Version"] for req in module["Require"]}
for name, version in {**expected["require"], **expected["indirect"]}.items():
    if versions.get(name) != version:
        sys.exit("go.mod mismatch for " + name)
if versions.get(pins["xray"]["module"]) != pins["xray"]["version"]:
    sys.exit("Xray version mismatch")
# go.mod records the pinned compiler as its toolchain; its go line is the
# minimum language version and must not require a newer compiler.
go_version = pins["go"]["version"]
if module.get("Toolchain") != "go" + go_version:
    sys.exit("go.mod toolchain must be go" + go_version)
if tuple(map(int, module["Go"].split("."))) > tuple(map(int, go_version.split("."))):
    sys.exit("go.mod go line is newer than Go " + go_version)
PY

xray_zip="$("$go" mod download -json "$xray_module@$xray_version" | /usr/bin/python3 -I -c '
import json, sys
print(json.load(sys.stdin)["Zip"])
')" || fuze_die "could not locate $xray_module $xray_version in the module cache"
unzip -q "$xray_zip" -d unpacked
mv "unpacked/$xray_module@$xray_version" xray
chmod -R u+w xray
GIT_CEILING_DIRECTORIES="$(dirname "$stage")" \
  git -c core.autocrlf=false apply --unidiff-zero --directory=xray "$patch" \
  || fuze_die "xray-ios.patch does not apply to $xray_module $xray_version"
/usr/bin/python3 -I - "$FUZE_PINS" <<'PY'
import hashlib, json, pathlib, sys
pins = json.load(open(sys.argv[1]))
for path, digest in pins["xray"]["patched_files_sha256"].items():
    if hashlib.sha256((pathlib.Path("xray") / path).read_bytes()).hexdigest() != digest:
        sys.exit("patched Xray file mismatch: " + path)
PY
"$go" mod edit -replace="$xray_module=./xray"

if [[ "$initialize" == 1 ]]; then
  for arch in arm64 amd64; do
    GOOS=ios GOARCH=$arch CGO_ENABLED=1 "$go" list -test -deps -tags fuzevpn_xray_patched ./... >/dev/null
  done
  fuze_log "Go modules verified in $GOMODCACHE"
  exit 0
fi

if [[ "$run_tests" == 1 ]]; then
  fuze_log "Testing the engine on macOS with patched Xray $stealth_build"
  (
    export GOOS=darwin GOARCH=$go_host CGO_ENABLED=1
    export CC="$(xcrun --sdk macosx --find clang)" SDKROOT="$(xcrun --sdk macosx --show-sdk-path)"
    "$go" vet -tags fuzevpn_xray_patched ./...
    "$go" test -count=1 -tags fuzevpn_xray_patched \
      -ldflags="-X $(fuze_pin go_modules.module).stealthBuild=$stealth_build" ./...
  )
  [[ "$build" == 1 && ${#pending[@]} -gt 0 ]] || exit 0
fi

# Every function of the committed header must be exported by every slice,
# and the header must compile and link against it as the extension does.
exports=()
while read -r name; do exports+=("$name"); done < <(
  /usr/bin/python3 -I - include/fuzeengine.h <<'PY'
import re, sys
text = re.sub(r"//[^\n]*|/\*.*?\*/", "", open(sys.argv[1]).read(), flags=re.S)
for name in sorted(set(re.findall(r"\b(fuze_[a-z_]+)\s*\(", text))):
    print(name)
PY
)
[[ ${#exports[@]} -eq 13 ]] || fuze_die "unexpected function list in fuzeengine.h"
# Keep the check's main() out of the directory cgo compiles.
mkdir link-check
cat > link-check/main.c <<'C'
#include "fuzeengine.h"
int main(void) {
  void *const functions[] = {
    (void *)fuze_set_logger, (void *)fuze_engine_info, (void *)fuze_free, (void *)fuze_awg_start,
    (void *)fuze_wg_start, (void *)fuze_tunnel_status_get, (void *)fuze_tunnel_solicit,
    (void *)fuze_tunnel_path_changed, (void *)fuze_tunnel_stop, (void *)fuze_stealth_start,
    (void *)fuze_stealth_alive, (void *)fuze_stealth_stop, (void *)fuze_stop_all,
  };
  return functions[0] == 0;
}
C

for platform in "${pending[@]}"; do
  read -r -a architectures < "$stage/$platform.archs"
  sdk="$(xcrun --sdk "$platform" --show-sdk-path)"
  cc="$(xcrun --sdk "$platform" --find clang)"
  work="$stage/$platform"
  mkdir -p "$work"
  slices=()
  for arch in "${architectures[@]}"; do
    triple="$arch-apple-ios$deployment_target"
    if [[ "$platform" == iphonesimulator ]]; then
      triple="$triple-simulator"
    fi
    flags="-isysroot '$sdk' -target $triple"
    slice="$work/$arch/libfuzeengine.a"
    mkdir -p "$(dirname "$slice")"
    fuze_log "Building libfuzeengine.a for $triple"
    GOOS=ios GOARCH="$(fuze_go_arch "$arch")" CGO_ENABLED=1 CC="$cc" SDKROOT="$sdk" \
      CGO_CFLAGS="-O2 $flags '-ffile-prefix-map=$stage=fuzeengine'" CGO_LDFLAGS="$flags" \
      "$go" build -buildmode=c-archive -trimpath -buildvcs=false -tags fuzevpn_xray_patched \
      -ldflags="-s -w -X main.stealthBuild=$stealth_build" -o "$slice" .
    [[ "$(lipo -archs "$slice")" == "$arch" ]] || fuze_die "wrong architecture for $triple"
    symbols="$(xcrun nm -gU "$slice" 2>/dev/null)"
    for name in "${exports[@]}"; do
      grep -q " T _$name\$" <<<"$symbols" || fuze_die "libfuzeengine.a ($triple) does not export $name"
    done
    "$cc" -target "$triple" -isysroot "$sdk" -Wall -Werror -fapplication-extension \
      -Iinclude link-check/main.c "$slice" -framework CoreFoundation -framework Security -lresolv \
      -o "$work/link-check-$arch" || fuze_die "link check failed for $triple"
    slices+=("$slice")
  done

  library="$FUZE_NATIVE_DIR/$platform/lib/libfuzeengine.a"
  mkdir -p "$(dirname "$library")" "$(dirname "$header")"
  if [[ ${#slices[@]} == 1 ]]; then
    cp "${slices[0]}" "$library.partial"
  else
    lipo -create "${slices[@]}" -output "$library.partial"
  fi
  mv "$library.partial" "$library"
  cp include/fuzeengine.h "$header"
  cp "$stage/$platform.stamp" "$(dirname "$library")/.fuzeengine.stamp"
  fuze_log "$library ($(lipo -archs "$library"))"
done
