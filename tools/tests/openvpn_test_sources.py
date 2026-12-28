#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""Compile Core's publication path and Swift controller in standalone tests.

The macOS test job has no OpenVPN/Asio sources. Keep the adapters in
OpenVpnReconnectTests.cpp and take the production methods verbatim, including
the end of Connect on *both* sides of the client callback boundary.
"""

from pathlib import Path
import re
import sys


def section(source, start, end, filename="FZOpenVPNCore.cpp"):
    matches = list(re.finditer(start, source, re.MULTILINE))
    if len(matches) != 1:
        raise ValueError(f"Expected exactly one {start} in {filename}")
    offset = matches[0].start()
    stop = re.search(end, source[offset:], re.MULTILINE)
    if not stop:
        raise ValueError(f"Missing end of {start} in {filename}")
    line = source.count("\n", 0, offset) + 1
    text = source[offset:offset + stop.end()] + "\n"
    if filename.endswith(".swift"):
        return f'#sourceLocation(file: "{filename}", line: {line})\n{text}#sourceLocation()\n'
    return f'#line {line} "{filename}"\n' + text


def path_controller(tunnel):
    path = (tunnel / "Core/PathObserver.swift").read_text(encoding="utf-8")
    client = (tunnel / "OpenVPN/OpenVpnController.swift").read_text(encoding="utf-8")
    code = "import Foundation\nextension PathObserver {\n"
    code += section(path, r"^    struct State:", r"^    }$", "PathObserver.swift")
    code += "}\nextension OpenVpnController {\n"
    code += section(client, r"^    static let transportReconnectDelay:", r"$", "OpenVpnController.swift")
    for member in ("func systemDidWake", "func defaultPathDidChange", "private var currentPath",
                   "private func transportInterfaceIndex", "private func startWatchdog",
                   "private func coreStalled", "private func scheduleTransportReconnect",
                   "private func healthChanged"):
        code += section(client, rf"^    {member}\b", r"^    }$", "OpenVpnController.swift")
    # Test entry points for the controller's private callbacks.
    return code + """
    func openSocket() { _ = transportInterfaceIndex() }
    func health(_ healthy: Bool) { healthChanged(healthy) }
    func watch() { startWatchdog(clientStorage!) }
    func stalled(_ generation: UInt64) { coreStalled(generation) }
}
"""


def generate(output):
    core = Path(__file__).resolve().parents[2] / "ios/PacketTunnel/OpenVPN/FZOpenVPNCore.cpp"
    source = core.read_text(encoding="utf-8")
    methods = [
        section(source, r"^    std::atomic<std::uint64_t> ticks_", r"^    unsigned silent_samples_ = 0;$"),
        section(source, r"^    void clock_tick\(", r"^    }$"),
        section(source, r"^    void event\(", r"^    }$"),
    ]
    # WorkerFailed and WorkerFinished are one-line methods.
    for name in ("Wait", "Connected", "WorkerFailed", "WorkerFinished"):
        end = r"^    }$" if name in ("Wait", "Connected") else r"}$"
        methods.append(section(source, rf"^    bool {name}\(", end))
    callback = section(source, r"^void Engine::Impl::PeerHealth\(", r"^}$")
    for signature in ("std::string Engine::Impl::AttemptFailure", "void Engine::CheckLiveness",
                      "std::uint64_t Engine::StalledGeneration", "bool Engine::Connected",
                      "bool Engine::TrafficStatistics", "void Engine::ReconnectTransport"):
        callback += section(source, rf"^{signature}\(", r"^}$")
    # The caller may still have work to do between Wait returning and Connect
    # returning. Exercising that code is what distinguishes the two orders.
    tail = section(source, r"^    bool cancelled = false;\s+(?:const )?bool connected = connecting->Wait\(",
                   r"^(?=}$)")
    output.mkdir(parents=True, exist_ok=True)
    for name, text in (("Client", "".join(methods)), ("Callback", callback), ("Connect", tail)):
        (output / f"OpenVpn{name}.inc").write_text(text, encoding="utf-8")
    (output / "OpenVpnPathController.swift").write_text(path_controller(core.parent.parent), encoding="utf-8")


if __name__ == "__main__":
    generate(Path(sys.argv[1]))
