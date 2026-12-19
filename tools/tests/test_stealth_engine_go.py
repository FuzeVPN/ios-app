# SPDX-License-Identifier: Apache-2.0
"""The Go tests of the stealth engine (libwg-go/stealth) run offline in CI.

They guard what only a traffic capture on a device would show otherwise: the
source filter (only 127.0.0.1:<WireGuard port> is carried), the dialer
controller (closed by default, the current candidate only, protected sockets),
the entry port that is never WireGuard's, Stop/Switch, which leave no
session, pending dial or pooled XHTTP connection towards the previous
candidate, and the count of datagrams handed to WireGuard since Start or
Switch, by which the application tells a reply of the candidate from a late
reply to a direct handshake initiation.

The package is copied with libwg-go's go.mod and go.sum into a temporary module.
Modules come only from the reviewed source distribution (prepare_go_proxy.py),
with no network access and the local toolchain (GOTOOLCHAIN=local). Vet and
tests use the production Xray overlay in a temporary vendor tree. The comparison
with Xray's infra/conf needs modules that go.sum does not pin: it is behind
the stealth_infraconf build tag and does not run here.

GoBackendPeerUpdateTests check the endpoint and keepalive update of the running
peer (GoBackend.updatePeerEndpoint) against wgSetConfig's filter and the pinned
wireguard-go, from the same offline module source.

AmneziaEngineGoTests runs the v3.1 startup and bidirectional UDP loopback
tests against that archive, using the same Go bridge as the Android build.

A Go toolchain is required: FUZEVPN_GO names go.exe, otherwise go is looked up
on PATH.
"""
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import unittest

TOOLS = Path(__file__).resolve().parents[1]
REPOSITORY = TOOLS.parent
LIBWG_GO = REPOSITORY / "android/third_party/wireguard-android/tunnel/tools/libwg-go"
STEALTH = LIBWG_GO / "stealth"
PREPARE_PROXY = REPOSITORY / "android/source-distribution/prepare_go_proxy.py"
INFRA_CONF_TAG = "stealth_infraconf"
OFFLINE_TESTS = (
    "TestStrictDecoding",
    "TestMaxParallelConnectionsCapsXMUX",
    "TestOneInstancePerProcess",
    "TestOnlyTheWireGuardSourceIsCarried",
    "TestDialerControllerRefusesAnythingButTheCandidate",
    "TestSwitchReplacesTheOutboundOnly",
    "TestStopLeavesNoSocket",
    "TestStopCancelsPendingDials",
    "TestPortInUse",
    "TestEntryPortIsNeverTheWireGuardPort",
    "TestStopAndSwitchCloseXHTTPConnections",
    "TestXHTTPPoolsFollowOutboundLifetime",
    "TestVersion",
    "TestDownlinkPacketsCountWhatReachesWireGuardSinceStartOrSwitch",
    "TestDownlinkCountsEachDatagramBeforeItIsWritten",
)
INFRA_CONF_TESTS = ("TestInstanceConfigIsWhatInfraConfBuildsForTheLabClient",)


def go():
    explicit = os.environ.get("FUZEVPN_GO")
    return explicit if explicit else shutil.which("go")


def build_tag(source: str):
    match = re.search(r"(?m)^//go:build (.+)$", source)
    return match[1].strip() if match else None


def offline_go_module(test: unittest.TestCase):
    """Create an isolated module and caches served only by the reviewed archives."""
    toolchain = go()
    test.assertTrue(toolchain and Path(toolchain).is_file(), "a Go toolchain is required: set FUZEVPN_GO or put go on PATH")
    temporary = tempfile.TemporaryDirectory(ignore_cleanup_errors=True)
    test.addCleanup(temporary.cleanup)
    root = Path(temporary.name).resolve()
    proxy = subprocess.run([sys.executable, "-B", str(PREPARE_PROXY), str(root / "proxy")],
                           capture_output=True, text=True, check=True).stdout.strip()
    test.assertEqual((root / "proxy").as_uri(), proxy)
    module = root / "module"
    module.mkdir()
    for name in ("go.mod", "go.sum"):
        shutil.copyfile(LIBWG_GO / name, module / name)
    environment = {key: value for key, value in os.environ.items() if not key.startswith("GO")}
    environment.update({
        "GOPROXY": proxy, "GOSUMDB": "off", "GOFLAGS": "-modcacherw", "GOTOOLCHAIN": "local",
        "GOWORK": "off", "GOENV": "off", "CGO_ENABLED": "0", "GOMAXPROCS": "2",
        "GOPATH": str(root / "gopath"), "GOMODCACHE": str(root / "modcache"), "GOCACHE": str(root / "gocache"),
    })

    def run(*arguments):
        result = subprocess.run([toolchain, *arguments], cwd=module, env=environment, capture_output=True,
                                text=True, encoding="utf-8", errors="replace", timeout=1500)
        return result.returncode, result.stdout + result.stderr

    return module, run


class AmneziaEngineGoTests(unittest.TestCase):
    def test_amnezia_startup_and_protected_loopback_offline(self):
        module, run = offline_go_module(self)
        for name in ("amnezia-android.go", "amnezia_test.go"):
            shutil.copyfile(LIBWG_GO / name, module / name)
        code, output = run("test", "-mod=readonly", "-count=1", "-v", ".")
        self.assertEqual(0, code, output)
        for name in ("TestAmneziaStartupFailure", "TestAmneziaProtectedLoopback"):
            self.assertRegex(output, rf"(?m)^--- PASS: {name} ", output)
        self.assertNotRegex(output, r"(?m)^--- (FAIL|SKIP)")
        for name in ("go.mod", "go.sum"):
            self.assertEqual((LIBWG_GO / name).read_bytes(), (module / name).read_bytes(), name)


class StealthEngineGoTests(unittest.TestCase):
    def xray_overlay(self, module: Path) -> Path:
        # Go refuses overlays within the module cache. Follow the Android
        # build's vendor + overlay path, using the reviewed source copies.
        manifest = json.loads((LIBWG_GO / "xray-udp-queue.json").read_text(encoding="utf-8"))
        name, version = manifest["module"], manifest["version"]
        vendor = module / "vendor"
        self.assertIn(f"# {name} {version}", (vendor / "modules.txt").read_text(encoding="utf-8").splitlines())
        changed = PREPARE_PROXY.parent / "modified" / f"{name}@{version}"
        replacements = {}
        for entry in manifest["files"]:
            original = (vendor / name / entry["path"]).resolve()
            patched = (changed / entry["path"]).resolve()
            self.assertTrue(original.is_relative_to(vendor) and patched.is_relative_to(PREPARE_PROXY.parent / "modified"))
            self.assertEqual(entry["original_sha256"], hashlib.sha256(original.read_bytes()).hexdigest(), original)
            self.assertEqual(entry["patched_sha256"], hashlib.sha256(patched.read_bytes()).hexdigest(), patched)
            self.assertNotIn(str(original), replacements)
            replacements[str(original)] = str(patched)
        self.assertIn(str(vendor / name / "app/proxyman/inbound/worker.go"), replacements)
        output = module / "overlay.json"
        output.write_text(json.dumps({"Replace": replacements}), encoding="utf-8")
        return output

    def test_only_the_infra_conf_comparison_is_behind_its_build_tag(self):
        sources = {path.name: path.read_text(encoding="utf-8") for path in sorted(STEALTH.glob("*.go"))}
        self.assertIn("infraconf_test.go", sources)
        for name, source in sources.items():
            with self.subTest(file=name):
                tagged = build_tag(source) == INFRA_CONF_TAG
                self.assertEqual(name == "infraconf_test.go", tagged)
                self.assertEqual(tagged, '"github.com/xtls/xray-core/infra/conf"' in source)
                declared = set(re.findall(r"(?m)^func (Test\w+)\(t \*testing\.T\)", source))
                self.assertEqual(set(INFRA_CONF_TESTS) if tagged else set(), declared & set(INFRA_CONF_TESTS))
        declared = {test for source in sources.values() for test in re.findall(r"(?m)^func (Test\w+)\(t \*testing\.T\)", source)}
        self.assertEqual(set(OFFLINE_TESTS) | set(INFRA_CONF_TESTS), declared, "update the lists of this test")

    def test_engine_security_tests_pass_offline(self):
        module, run = offline_go_module(self)
        (module / "stealth").mkdir()
        for source in STEALTH.glob("*.go"):
            # go mod vendor considers all tags, even when go test would skip this file.
            if source.name == "infraconf_test.go":
                continue
            shutil.copyfile(source, module / "stealth" / source.name)
        go_mod = (module / "go.mod").read_bytes()
        go_sum = (module / "go.sum").read_bytes()

        code, output = run("mod", "vendor")
        self.assertEqual(0, code, "go mod vendor:\n" + output)
        flags = ("-mod=vendor", f"-overlay={self.xray_overlay(module)}")
        code, output = run("vet", *flags, "./stealth")
        self.assertEqual(0, code, "go vet ./stealth:\n" + output)
        code, output = run("test", *flags, "-count=1", "-p", "2", "-v", "./stealth")
        self.assertEqual(0, code, "go test ./stealth:\n" + output)
        for test in OFFLINE_TESTS:
            self.assertRegex(output, rf"(?m)^--- PASS: {test} ", output)
        for test in INFRA_CONF_TESTS:
            self.assertNotIn(test, output)
        self.assertNotRegex(output, r"(?m)^--- (FAIL|SKIP)")
        self.assertEqual(go_mod, (module / "go.mod").read_bytes(), "go.mod changed during the test")
        self.assertEqual(go_sum, (module / "go.sum").read_bytes(), "go.sum changed: a module is missing from it")


class UpstreamMakefileTests(unittest.TestCase):
    """The upstream Makefile (CMake/Gradle path of wireguard-android) builds in
    module mode, without the vendored overlay of xray-udp-queue.patch: its
    libwg-go.so target must refuse rather than link the unpatched Xray-core."""

    MAKEFILE = LIBWG_GO / "Makefile"

    def recipe(self):
        text = self.MAKEFILE.read_text(encoding="utf-8")
        rules = re.findall(r"(?m)^\$\(DESTDIR\)/libwg-go\.so:(.*)\n((?:\t.*\n)*)", text)
        self.assertEqual(1, len(rules), "one rule for $(DESTDIR)/libwg-go.so")
        return rules[0]

    def test_libwg_go_target_refuses_and_names_the_reviewed_build(self):
        prerequisites, commands = self.recipe()
        self.assertEqual("", prerequisites.strip(), "the refusal must come before any Go download")
        self.assertNotIn("go build", commands)
        self.assertIn("xray-udp-queue.patch", commands)
        self.assertIn("tools/build_wireguard_native.ps1", commands)
        self.assertRegex(commands, r"(?m)^\t@?(exit 1|false)\s*$")

    @unittest.skipUnless(shutil.which("make"), "make is unavailable on this platform")
    def test_make_fails_without_downloading_or_building(self):
        temporary = tempfile.TemporaryDirectory(ignore_cleanup_errors=True)
        self.addCleanup(temporary.cleanup)
        root = Path(temporary.name)
        shutil.copyfile(self.MAKEFILE, root / "Makefile")
        arguments = [shutil.which("make"), "-C", str(root), f"GRADLE_USER_HOME={root / 'gradle'}",
                     "ANDROID_ARCH_NAME=arm64", f"DESTDIR={root / 'out'}", f"BUILDDIR={root / 'build'}"]
        # make and the shell it starts write in the console code page (850 on a French Windows),
        # whatever Python decodes with (UTF-8 under PYTHONUTF8=1): the names checked are ASCII.
        decoding = {"capture_output": True, "encoding": "utf-8", "errors": "replace", "timeout": 120}
        planned = subprocess.run([*arguments, "-n"], **decoding)
        self.assertNotIn("curl", planned.stdout)
        self.assertNotIn("go build", planned.stdout)
        result = subprocess.run(arguments, **decoding)
        self.assertNotEqual(0, result.returncode)
        self.assertIn("tools/build_wireguard_native.ps1", result.stderr)
        self.assertEqual(["Makefile"], sorted(path.name for path in root.iterdir()))



GO_BACKEND = REPOSITORY / ("android/third_party/wireguard-android/tunnel/src/main/java/com/wireguard/android/"
                           "backend/GoBackend.java")
PEER_UPDATE_TEST = r"""package peerupdate

import (
	"strings"
	"sync/atomic"
	"testing"

	"golang.zx2c4.com/wireguard/conn"
	"golang.zx2c4.com/wireguard/device"
	"golang.zx2c4.com/wireguard/tun/tuntest"
)

type countingBind struct {
	conn.Bind
	opens atomic.Int32
}

func TestWireGuardLogOnlyReportsFixedCategories(t *testing.T) {
	var reports []string
	report := func(code string) { reports = append(reports, code) }
	logger := wireGuardLogger(report)
	logger.Verbosef("Receiving from %v", "192.0.2.1:51820")
	for i := 0; i < 2; i++ {
		logger.Errorf("%v - Failed to send data packets: %v", "peer(abc…xyz)", "192.0.2.1:51820")
	}
	logger.Errorf("IpcSet: %v", "peer identifier")
	logger.Errorf("unrecognized [2001:db8::1]:51820")
	wireGuardLogger(report).Errorf("IpcSet: %v", "new tunnel")
	if got := strings.Join(reports, ","); got != "wg_send,wg_config,wg_engine_error,wg_config" {
		t.Fatal(got)
	}
}

func (b *countingBind) Open(port uint16) ([]conn.ReceiveFunc, uint16, error) {
	b.opens.Add(1)
	return b.Bind.Open(port)
}

func value(config, key string) string {
	for _, line := range strings.Split(config, "\n") {
		if v, ok := strings.CutPrefix(line, key+"="); ok {
			return v
		}
	}
	return ""
}

func TestUpdateOnlyEndpointAndKeepaliveKeepTheSockets(t *testing.T) {
	bind := &countingBind{Bind: conn.NewStdNetBind()}
	dev := device.NewDevice(tuntest.NewChannelTUN().TUN(), bind, device.NewLogger(device.LogLevelSilent, ""))
	defer dev.Close()
	peer := strings.Repeat("00", 31) + "09"
	if err := dev.IpcSet("private_key=" + strings.Repeat("11", 32) + "\nlisten_port=0\n"); err != nil {
		t.Fatal(err)
	}
	if err := dev.Up(); err != nil {
		t.Fatal(err)
	}
	if err := dev.IpcSet("public_key=" + peer + "\nendpoint=127.0.0.1:51820\npersistent_keepalive_interval=25\nallowed_ip=0.0.0.0/0\n"); err != nil {
		t.Fatal(err)
	}
	before, _ := dev.IpcGet()
	opens := bind.opens.Load()
	for _, c := range []struct{ update, endpoint, keepalive string }{
		// GoBackend.updatePeerEndpoint(tunnel, "127.0.0.1:41234", 15)
		{"public_key=" + peer + "\nupdate_only=true\nendpoint=127.0.0.1:41234\npersistent_keepalive_interval=15\n", "127.0.0.1:41234", "15"},
		// GoBackend.updatePeerEndpoint(tunnel, "203.0.113.10:51820"): the interval stays.
		{"public_key=" + peer + "\nupdate_only=true\nendpoint=203.0.113.10:51820\n", "203.0.113.10:51820", "15"},
		// GoBackend.updatePeerEndpoint(tunnel, "203.0.113.10:51820", 0)
		{"public_key=" + peer + "\nupdate_only=true\nendpoint=203.0.113.10:51820\npersistent_keepalive_interval=0\n", "203.0.113.10:51820", "0"},
	} {
		if !isPeerOnlyConfig(c.update) {
			t.Fatalf("wgSetConfig refuses %q", c.update)
		}
		if err := dev.IpcSet(c.update); err != nil {
			t.Fatal(err)
		}
		after, _ := dev.IpcGet()
		if bind.opens.Load() != opens {
			t.Fatalf("the update reopened the sockets (%d -> %d)", opens, bind.opens.Load())
		}
		for _, key := range []string{"private_key", "listen_port"} {
			if value(after, key) != value(before, key) {
				t.Errorf("%s changed: %q -> %q", key, value(before, key), value(after, key))
			}
		}
		if value(after, "endpoint") != c.endpoint || value(after, "persistent_keepalive_interval") != c.keepalive {
			t.Errorf("after %q:\n%s", c.update, after)
		}
		if strings.Count(after, "public_key=") != 1 || value(after, "allowed_ip") != "0.0.0.0/0" {
			t.Errorf("the peer set changed:\n%s", after)
		}
	}
	if err := dev.IpcSet("public_key=" + peer + "\nupdate_only=true\npersistent_keepalive_interval=65536\n"); err == nil {
		t.Error("an interval of 65536 was accepted")
	}
}
"""


class GoBackendPeerUpdateTests(unittest.TestCase):
    """GoBackend.updatePeerEndpoint(tunnel, endpoint, persistentKeepalive) moves the
    only peer and sets its persistent keepalive in one update_only UAPI operation:
    wgSetConfig's filter (isPeerOnlyConfig, api-android.go) must let it through,
    and the pinned wireguard-go must apply it without reopening the sockets that
    Android protected or touching private_key and listen_port."""

    def backend_source(self):
        return GO_BACKEND.read_text(encoding="utf-8")

    def test_three_argument_update_sends_only_peer_fields(self):
        source = self.backend_source()
        self.assertRegex(source, r"public synchronized void updatePeerEndpoint\(final Tunnel tunnel, final String endpoint\) "
                                 r"throws Exception \{\s*updateRunningPeer\(tunnel, endpoint, null\);\s*\}")
        three = re.search(r"public synchronized void updatePeerEndpoint\(final Tunnel tunnel, final String endpoint,\s*"
                          r"final int persistentKeepalive\) throws Exception \{(.*?)\n    \}", source, re.S)
        self.assertIsNotNone(three, "GoBackend lacks updatePeerEndpoint(Tunnel, String, int)")
        self.assertRegex(three[1], r"if \(persistentKeepalive < 0 \|\| persistentKeepalive > 65535\)\s*"
                                   r"throw new IllegalArgumentException")
        self.assertIn("updateRunningPeer(tunnel, endpoint, persistentKeepalive);", three[1])
        body = re.search(r"private void updateRunningPeer\((.*?)\n    \}", source, re.S)
        self.assertIsNotNone(body)
        keys = re.findall(r'"(\w+)=', body[1])
        self.assertEqual(["public_key", "update_only", "endpoint", "persistent_keepalive_interval"], keys)
        self.assertRegex(body[1], r'if \(persistentKeepalive != null\)\s*settings \+= "persistent_keepalive_interval="')

    def test_pinned_wireguard_go_applies_the_update_without_reopening_sockets(self):
        api = (LIBWG_GO / "api-android.go").read_text(encoding="utf-8").replace("\r\n", "\n")
        peer_filter = re.search(r"(?ms)^func isPeerOnlyConfig\(settings string\) bool \{\n.*?^\}\n", api)
        self.assertIsNotNone(peer_filter, "api-android.go lacks isPeerOnlyConfig")
        logger = re.search(r"(?ms)^func wireGuardLogger\(report func\(string\)\) \*device.Logger \{\n.*?^\}\n", api)
        self.assertIsNotNone(logger, "api-android.go lacks wireGuardLogger")
        self.assertIn("logger := wireGuardLogger(func(code string)", api)
        self.assertEqual(1, api.count("C.__android_log_write("))
        self.assertIn('C.__android_log_write(C.ANDROID_LOG_ERROR, cstring("FuzeVPN/WireGuard"), cstring(code))', api)
        module, run = offline_go_module(self)
        go_mod = (module / "go.mod").read_text(encoding="utf-8")
        (module / "go.mod").write_text(re.sub(r"(?m)^module .*$", "module fuzevpn.tests/peerupdate", go_mod, count=1),
                                       encoding="utf-8", newline="\n")
        (module / "filter.go").write_text('package peerupdate\n\nimport "strings"\n\n// From libwg-go/api-android.go.\n'
                                          + peer_filter[0], encoding="utf-8", newline="\n")
        (module / "logger.go").write_text('package peerupdate\n\nimport "sync"\nimport "golang.zx2c4.com/wireguard/device"\n\n'
                                          + logger[0], encoding="utf-8", newline="\n")
        (module / "peer_update_test.go").write_text(PEER_UPDATE_TEST, encoding="utf-8", newline="\n")
        code, output = run("test", "-mod=readonly", "-count=1", "-v", ".")
        self.assertEqual(0, code, output)
        self.assertIn("--- PASS: TestUpdateOnlyEndpointAndKeepaliveKeepTheSockets", output)
        self.assertIn("--- PASS: TestWireGuardLogOnlyReportsFixedCategories", output)


if __name__ == "__main__":
    unittest.main()
