// SPDX-License-Identifier: MPL-2.0
//
// Run with bash tools/tests/openvpn.sh. Checks the transport address rule of
// the packet tunnel (FZActivationContract.hpp) on the address text Core
// reports to socket_protect and tun_builder_set_remote_address, which Asio
// writes with a "%<scope id>" suffix whenever getaddrinfo() returned a scope,
// and the transport directives of the generated profile, which let Core
// accept the replies of such an address.

#include <cstdio>
#include <string>

#include "FZActivationContract.hpp"

namespace {

using fuzevpn::ovpn::TransportDirectives;
using fuzevpn::ovpn::TransportHostText;
using fuzevpn::ovpn::TransportReachesEndpoint;

int failures = 0;

void Expect(bool actual, bool expected, const char *label) {
    if (actual == expected) return;
    std::fprintf(stderr, "FAIL %s: expected %s\n", label, expected ? "true" : "false");
    ++failures;
}

void Reaches(const std::string &address, bool ipv6, bool expected, const char *endpoint = "192.0.2.1") {
    if (TransportReachesEndpoint(address, ipv6, endpoint) == expected) return;
    std::fprintf(stderr, "FAIL TransportReachesEndpoint(\"%s\", %s, \"%s\"): expected %s\n", address.c_str(),
                 ipv6 ? "true" : "false", endpoint, expected ? "true" : "false");
    ++failures;
}

}  // namespace

int main() {
    // NAT64 synthesis of the endpoint, with and without the scope Asio keeps.
    Reaches("64:ff9b::c000:201%4", true, true);
    Reaches("64:ff9b::c000:201", true, true);
    Reaches("64:ff9b::192.0.2.1%4", true, true);
    Reaches("64:ff9b::c000:201%4294967295", true, true);
    Reaches("2001:db8:1:2:3:4:c000:201%17", true, true);
    Reaches("2001:0db8:0001:0002:0003:0004:c000:0201%4294967295", true, true);

    // Only the synthesis of this endpoint qualifies.
    Reaches("64:ff9b::c000:202%4", true, false);
    Reaches("64:ff9b::c000:202", true, false);
    Reaches("64:ff9b::c000:201%4", true, false, "192.0.2.2");

    // Link-local, multicast and ::/80 forms stay refused, scope or not.
    Reaches("fe80::1%4", true, false);
    Reaches("fe80::c000:201%4", true, false);
    Reaches("fe80::c000:201", true, false);
    Reaches("febf::c000:201%4", true, false);
    Reaches("ff02::1%1", true, false);
    Reaches("ff02::c000:201%1", true, false);
    Reaches("ff0e::c000:201", true, false);
    Reaches("::c000:201%4", true, false);
    Reaches("::ffff:192.0.2.1%4", true, false);
    Reaches("::ffff:192.0.2.1", true, false);

    // Malformed or unexpected scope suffixes.
    Reaches("%4", true, false);
    Reaches("%", true, false);
    Reaches("", true, false);
    Reaches("64:ff9b::c000:201%", true, false);
    Reaches("64:ff9b::c000:201%0", true, false);
    Reaches("64:ff9b::c000:201%en0", true, false);
    Reaches("64:ff9b::c000:201%4%4", true, false);
    Reaches("64:ff9b::c000:201%+4", true, false);
    Reaches("64:ff9b::c000:201%-4", true, false);
    Reaches("64:ff9b::c000:201% 4", true, false);
    Reaches("64:ff9b::c000:201%4 ", true, false);
    Reaches("64:ff9b::c000:201%4294967296", true, false);
    Reaches("64:ff9b::c000:201%00000000004", true, false);
    Reaches("64:ff9b::c000:201%4/96", true, false);
    Reaches(std::string("64:ff9b::c000:201%4\0", 20), true, false);
    Reaches(std::string("64:ff9b::c000:201\0%4", 20), true, false);
    Reaches(std::string(46, '1') + "%4", true, false);

    // IPv4: the exact endpoint only, never with a suffix or as IPv6 text.
    Reaches("192.0.2.1", false, true);
    Reaches("192.0.2.2", false, false);
    Reaches("192.0.2.1%4", false, false);
    Reaches("64:ff9b::c000:201", false, false);
    Reaches("192.0.2.1", true, false);
    Reaches(std::string("192.0.2.1\0", 10), false, false);

    // The endpoint is the activation's IPv4 literal.
    Reaches("64:ff9b::c000:201%4", true, false, "");
    Reaches("64:ff9b::c000:201%4", true, false, "64:ff9b::c000:201");
    Reaches("192.0.2.1", false, false, "192.0.2.1%4");

    std::string host;
    Expect(TransportHostText("64:ff9b::c000:201%4", &host) && host == "64:ff9b::c000:201", true, "scope removed");
    Expect(TransportHostText("64:ff9b::c000:201", &host) && host == "64:ff9b::c000:201", true, "text kept");
    Expect(TransportHostText("64:ff9b::c000:201%4", nullptr), false, "null output");

    // Core compares the scope of a sender unless the profile has `float`.
    Expect(TransportDirectives("192.0.2.1") == "proto udp\nremote 192.0.2.1 1194\nfloat\nnobind\n", true,
           "transport directives");

    if (failures) {
        std::fprintf(stderr, "%d OpenVPN transport check(s) failed\n", failures);
        return 1;
    }
    std::puts("OpenVPN transport checks passed");
    return 0;
}
