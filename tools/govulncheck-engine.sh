#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
#
# Report known vulnerabilities reachable from the Go engine (ios/engine) on
# the iOS device target, with the pinned Go toolchain and govulncheck.
#
#   bash tools/govulncheck-engine.sh
#
# Needs the network (proxy.golang.org, sum.golang.org, vuln.go.dev): the
# result follows the day's vulnerability database, so this runs before each
# release and on the scheduled CI job, never as a check of ordinary pushes.
# Exit status 3 means govulncheck found a vulnerability the engine reaches.
#
# govulncheck is installed at the version of tools/dependency-pins.json; the
# go command checks every module it downloads against sum.golang.org. The
# scan reads the pristine module graph of ios/engine, without the
# fuzevpn_xray_patched tag: xray-ios.patch changes four files, not the module
# versions the database is matched against.

source "$(dirname "$0")/lib/common.sh"

[[ "$(uname -s)" == Darwin ]] || fuze_die "scanning the iOS engine requires macOS and Xcode"
fuze_require xcrun /usr/bin/python3
engine_dir="$FUZE_ROOT/$(fuze_pin go_modules.directory)"
go_version="$(fuze_pin go.version)"
package="$(fuze_pin govulncheck.package)"
version="$(fuze_pin govulncheck.version)"
[[ "$version" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || fuze_die "unexpected govulncheck version $version"
expected="go version go$go_version darwin/$(fuze_go_arch "$(uname -m)")"

# The same Go environment as tools/build-engine.sh, with downloads allowed.
unset GOFLAGS GOEXPERIMENT GOPRIVATE GONOPROXY GONOSUMDB GOINSECURE GOBIN GODEBUG GOROOT \
  GOOS GOARCH GOARM64 GOAMD64 CGO_ENABLED CGO_CFLAGS CGO_CPPFLAGS CGO_CXXFLAGS CGO_LDFLAGS CC CXX \
  SDKROOT IPHONEOS_DEPLOYMENT_TARGET MACOSX_DEPLOYMENT_TARGET
mkdir -p "$FUZE_TOOLCHAIN"
FUZE_TOOLCHAIN="$(cd "$FUZE_TOOLCHAIN" && pwd)"
export GOENV=off GOWORK=off GOTOOLCHAIN=local
export GOPATH="$FUZE_TOOLCHAIN/go" GOMODCACHE="$FUZE_TOOLCHAIN/go-modules"
export GOCACHE="$FUZE_TOOLCHAIN/go-build-cache"
export GOSUMDB=sum.golang.org GONOPROXY=none GONOSUMDB=none GOPROXY=https://proxy.golang.org

# tools/build-engine.sh --initialize installs the pinned Go and verifies the
# engine's modules when no matching Go is available yet.
go="$FUZE_TOOLCHAIN/go$go_version/bin/go"
if [[ ! -x "$go" ]]; then
  if command -v go >/dev/null && [[ "$(go version)" == "$expected" ]]; then
    go="$(command -v go)"
  else
    bash "$FUZE_ROOT/tools/build-engine.sh" --initialize
  fi
fi
reported="$("$go" version)"
[[ "$reported" == "$expected" ]] || fuze_die "expected $expected, found $reported"

tools="$FUZE_TOOLCHAIN/govulncheck-$version"
if [[ ! -x "$tools/govulncheck" ]]; then
  fuze_log "Installing govulncheck $version"
  (cd "$FUZE_TOOLCHAIN" && GOBIN="$tools" "$go" install "$package@$version")
fi

# govulncheck runs `go list` from PATH: it must find the pinned compiler.
export PATH="$(dirname "$go"):$PATH"
sdk="$(xcrun --sdk iphoneos --show-sdk-path)"
flags="-isysroot '$sdk' -target arm64-apple-ios$(fuze_deployment_target)"
fuze_log "govulncheck $version, Go $go_version, ios/arm64"
cd "$engine_dir"
GOFLAGS=-mod=readonly GOOS=ios GOARCH=arm64 CGO_ENABLED=1 \
  CC="$(xcrun --sdk iphoneos --find clang)" SDKROOT="$sdk" \
  CGO_CFLAGS="-O2 $flags" CGO_LDFLAGS="$flags" \
  "$tools/govulncheck" ./...
