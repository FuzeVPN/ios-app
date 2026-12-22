// SPDX-License-Identifier: MPL-2.0
#ifndef FUZEVPN_IOS_OPENVPN_ACTIVATION_CONTRACT_HPP
#define FUZEVPN_IOS_OPENVPN_ACTIVATION_CONTRACT_HPP

// Network contract of an OpenVPN activation: the tunnel addresses, routes and
// resolvers the authenticated activation (never PUSH_REPLY) requires. Port of
// the Windows Core additions openvpn/win/activation_network_contract.hpp and
// openvpn/win/network_postcondition.hpp with POSIX inet_pton/inet_ntop. On
// iOS the contract is evaluated against the tun-builder plan before any
// network setting is applied (tun_builder_establish). The transport may only
// reach the activation endpoint (TransportReachesEndpoint).

#include <arpa/inet.h>
#include <netinet/in.h>
#include <sys/socket.h>

#include <algorithm>
#include <charconv>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <string>
#include <system_error>
#include <vector>

namespace fuzevpn::ovpn {

// Failure bits, as on Windows. Bit 1 (adapter down) and bit 16 (NRPT) have no
// iOS equivalent and are never produced.
inline constexpr unsigned kContractAddresses = 2u;
inline constexpr unsigned kContractRoutes = 4u;
inline constexpr unsigned kContractDns = 8u;

struct NetworkPostcondition {
    std::vector<std::string> addresses;
    std::vector<std::string> routes;
    std::vector<std::string> dns;
};

inline unsigned NetworkPostconditionFailures(const NetworkPostcondition &expected,
                                             const NetworkPostcondition &actual) {
    const auto contains_all = [](const auto &wanted, const auto &installed) {
        return std::all_of(wanted.begin(), wanted.end(), [&](const auto &value) {
            return std::find(installed.begin(), installed.end(), value) != installed.end();
        });
    };
    return (contains_all(expected.addresses, actual.addresses) ? 0u : kContractAddresses) |
           (contains_all(expected.routes, actual.routes) ? 0u : kContractRoutes) |
           (contains_all(expected.dns, actual.dns) ? 0u : kContractDns);
}

struct ActivationNetworkContract {
    bool enabled = false;
    NetworkPostcondition expected;
    std::vector<unsigned> address_prefixes;
};

// "address/prefix" to the canonical inet_ntop text of the address and its
// prefix. The address keeps its host bits (interface addresses).
inline bool CanonicalActivationAddress(const std::string &value, bool ipv6,
                                       std::string *address, unsigned *prefix) {
    const auto slash = value.find('/');
    if (!address || !prefix || value.find('\0') != std::string::npos ||
        slash == std::string::npos || !slash || slash + 1 == value.size()) return false;
    const auto prefix_text = value.substr(slash + 1);
    unsigned parsed_prefix = 0;
    const auto parsed = std::from_chars(prefix_text.data(), prefix_text.data() + prefix_text.size(),
                                        parsed_prefix);
    if (parsed.ec != std::errc{} || parsed.ptr != prefix_text.data() + prefix_text.size() ||
        parsed_prefix > (ipv6 ? 128u : 32u)) return false;
    const auto text = value.substr(0, slash);
    in_addr address4{};
    in6_addr address6{};
    void *bytes = ipv6 ? static_cast<void *>(&address6) : static_cast<void *>(&address4);
    const int family = ipv6 ? AF_INET6 : AF_INET;
    char canonical[INET6_ADDRSTRLEN]{};
    if (inet_pton(family, text.c_str(), bytes) != 1 ||
        !inet_ntop(family, bytes, canonical, sizeof(canonical))) return false;
    *address = canonical;
    *prefix = parsed_prefix;
    return true;
}

inline bool BuildActivationNetworkContract(const std::vector<std::string> &addresses,
                                           const std::vector<std::string> &dns,
                                           bool ipv6, ActivationNetworkContract *output) {
    if (!output || addresses.size() != (ipv6 ? 2u : 1u) || dns.empty()) return false;
    ActivationNetworkContract candidate;
    for (size_t index = 0; index < addresses.size(); ++index) {
        std::string address;
        unsigned prefix = 0;
        if (!CanonicalActivationAddress(addresses[index], index == 1, &address, &prefix)) return false;
        candidate.expected.addresses.push_back(std::move(address));
        candidate.address_prefixes.push_back(prefix);
    }
    candidate.expected.routes = {"0.0.0.0/1", "128.0.0.0/1"};
    if (ipv6) {
        candidate.expected.routes.emplace_back("::/1");
        candidate.expected.routes.emplace_back("8000::/1");
    }
    for (const auto &value : dns) {
        std::string address;
        unsigned prefix = 0;
        if (!CanonicalActivationAddress(value + "/32", false, &address, &prefix)) return false;
        candidate.expected.dns.push_back(std::move(address));
    }
    candidate.enabled = true;
    *output = std::move(candidate);
    return true;
}

// Split tunnelling: the tunnel must carry these routes instead of, or in
// addition to, the full-tunnel halves. Values come from the validated local
// policy, never from PUSH_REPLY.
inline bool SetActivationContractRoutes(const std::vector<std::string> &routes,
                                        bool keep_full_tunnel,
                                        ActivationNetworkContract *contract) {
    if (!contract || !contract->enabled) return false;
    std::vector<std::string> next;
    if (keep_full_tunnel) next = contract->expected.routes;
    for (const auto &route : routes) {
        std::string address;
        unsigned prefix = 0;
        if (!CanonicalActivationAddress(route, route.find(':') != std::string::npos, &address, &prefix))
            return false;
        next.push_back(address + "/" + std::to_string(prefix));
    }
    contract->expected.routes = std::move(next);
    return true;
}

inline unsigned ActivationNetworkContractFailures(const ActivationNetworkContract &contract,
                                                  const NetworkPostcondition &pushed,
                                                  const std::vector<unsigned> &prefixes) {
    if (!contract.enabled) return kContractAddresses | kContractRoutes | kContractDns;
    auto canonical = pushed;
    for (auto &address : canonical.addresses) {
        unsigned prefix = 0;
        const bool ipv6 = address.find(':') != std::string::npos;
        if (!CanonicalActivationAddress(address + (ipv6 ? "/128" : "/32"), ipv6, &address, &prefix))
            return kContractAddresses;
    }
    for (auto &address : canonical.dns) {
        unsigned prefix = 0;
        const bool ipv6 = address.find(':') != std::string::npos;
        if (!CanonicalActivationAddress(address + (ipv6 ? "/128" : "/32"), ipv6, &address, &prefix))
            return kContractDns;
    }
    unsigned failures = NetworkPostconditionFailures(contract.expected, canonical);
    // The API allocates hosts (/32 IPv4, /128 IPv6). OpenVPN's ifconfig netmask
    // and ifconfig-ipv6 prefix describe the interface subnets, not different
    // host allocations: keep exact host and family checks and validate the
    // pushed interface prefixes independently of the allocation CIDRs.
    bool valid_prefixes = prefixes.size() == canonical.addresses.size() &&
                          prefixes.size() == contract.address_prefixes.size();
    if (valid_prefixes) {
        for (size_t index = 0; index < prefixes.size(); ++index) {
            const auto bits = canonical.addresses[index].find(':') == std::string::npos ? 32u : 128u;
            valid_prefixes &= prefixes[index] > 0 && prefixes[index] <= bits;
        }
    }
    if (contract.expected.addresses != canonical.addresses || !valid_prefixes)
        failures |= kContractAddresses;
    return failures;
}

// Host part of the transport address text Core passes to socket_protect and
// tun_builder_set_remote_address: IP::Addr::to_string(), that is Asio's
// inet_ntop. Asio 1.36.0 appends "%<scope id>" to every IPv6 address whose
// sin6_scope_id is not zero, global ones included, and iOS getaddrinfo()
// sometimes returns a scope for the address NAT64 synthesizes (OpenVPN 3
// Asio patch 0001, not applied). Only that decimal suffix is removed: an
// interface name follows link-local addresses only, which never qualify.
inline bool TransportHostText(const std::string &address, std::string *host) {
    constexpr std::size_t kMaxHostText = 45;     // INET6_ADDRSTRLEN - 1
    constexpr std::size_t kMaxScopeDigits = 10;  // decimal 32-bit sin6_scope_id
    if (!host || address.find('\0') != std::string::npos) return false;
    const auto percent = address.find('%');
    const std::size_t length = percent == std::string::npos ? address.size() : percent;
    if (!length || length > kMaxHostText) return false;
    if (percent != std::string::npos) {
        const std::size_t digits = address.size() - percent - 1;
        const char *first = address.data() + percent + 1;
        const char *last = first + digits;
        if (!digits || digits > kMaxScopeDigits ||
            !std::all_of(first, last, [](char value) { return value >= '0' && value <= '9'; }))
            return false;
        std::uint32_t scope = 0;
        const auto parsed = std::from_chars(first, last, scope);
        if (parsed.ec != std::errc{} || parsed.ptr != last || !scope) return false;
    }
    host->assign(address, 0, length);
    return true;
}

// Transport directives of the generated client profile. `proto udp` keeps
// both families: Core resolves the IPv4 literal on every connection, which
// yields the NAT64 address on an IPv6-only network. When getaddrinfo()
// returns a scope for that address (TransportHostText), the kernel reports
// each reply without it, and Core would drop them all as sent by another
// host. `float` only disables that comparison: the socket stays connected to
// this endpoint, and tls-crypt-v2 authenticates the control channel.
inline std::string TransportDirectives(const std::string &endpoint) {
    return "proto udp\nremote " + endpoint + " 1194\nfloat\nnobind\n";
}

// The transport reaches the authorized IPv4 endpoint, either directly or,
// on an IPv6-only network, through the IPv6 address NAT64 synthesized for
// it. Core resolves the literal itself on every (re)connection with the
// system resolver (AF_UNSPEC, no flags): the answer is the literal, or that
// IPv6 address carrying it in its last 32 bits (RFC 6052 prefix of /96),
// possibly with a scope suffix (TransportHostText). ::/80 forms
// (IPv4-compatible, IPv4-mapped), link-local and multicast addresses never
// qualify: the rule of nat64Origin in the Go engine, whose IsGlobalUnicast
// accepts the same unicast space.
inline bool TransportReachesEndpoint(const std::string &address, bool ipv6, const std::string &endpoint) {
    in_addr origin{};
    if (endpoint.empty() || endpoint.size() > 15 || endpoint.find('\0') != std::string::npos ||
        inet_pton(AF_INET, endpoint.c_str(), &origin) != 1) return false;
    if (!ipv6) {
        in_addr remote{};
        return !address.empty() && address.size() <= 15 && address.find('\0') == std::string::npos &&
               inet_pton(AF_INET, address.c_str(), &remote) == 1 && remote.s_addr == origin.s_addr;
    }
    std::string host;
    in6_addr remote{};
    if (!TransportHostText(address, &host) || inet_pton(AF_INET6, host.c_str(), &remote) != 1) return false;
    const unsigned char *bytes = remote.s6_addr;
    if (std::all_of(bytes, bytes + 10, [](unsigned char value) { return value == 0; })) return false;
    if (bytes[0] == 0xff || (bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80)) return false;
    return std::memcmp(bytes + 12, &origin.s_addr, 4) == 0;
}

}  // namespace fuzevpn::ovpn

#endif  // FUZEVPN_IOS_OPENVPN_ACTIVATION_CONTRACT_HPP
