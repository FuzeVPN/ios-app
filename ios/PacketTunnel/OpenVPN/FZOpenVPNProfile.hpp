// SPDX-License-Identifier: MPL-2.0
#ifndef FUZEVPN_IOS_OPENVPN_PROFILE_HPP
#define FUZEVPN_IOS_OPENVPN_PROFILE_HPP

// Profile preparation for openvpn.importAndConnect: strict validation of the
// activation, canonical PEM material and the generated client profile. Port
// of the Windows CoreConnectAttempt::PrepareProfile / BuildProfile and their
// helpers (openvpn_core_module.cpp, openvpn_ip_validation.h,
// openvpn_identity_selection.h). The only difference is the origin of the
// private key: the application passes it with the request (secret
// privateKeyPem); the extension never stores it. Included by the Core
// translation unit only (OpenSSL headers).

#include <arpa/inet.h>
#include <netinet/in.h>

#include <openssl/bio.h>
#include <openssl/err.h>
#include <openssl/evp.h>
#include <openssl/pem.h>
#include <openssl/x509.h>

#include <algorithm>
#include <string>
#include <string_view>
#include <vector>

#include "FZActivationContract.hpp"
#include "FZOpenVPNEngine.hpp"
#include "FZSplitTunnelPolicy.hpp"

namespace fuzevpn::ovpn::profile {

inline void Erase(std::string *value) noexcept { SecureErase(value); }
inline void EraseAll(std::vector<std::string> *values) noexcept { SecureEraseAll(values); }

inline bool IPv4(const std::string &value) {
    if (value.empty() || value.size() > 15 || value.find('\0') != std::string::npos) return false;
    in_addr address{};
    char canonical[INET_ADDRSTRLEN]{};
    return inet_pton(AF_INET, value.c_str(), &address) == 1 &&
           inet_ntop(AF_INET, &address, canonical, sizeof(canonical)) && value == canonical;
}

inline bool IPv4HostCidr(const std::string &value) {
    return value.ends_with("/32") && IPv4(value.substr(0, value.size() - 3));
}

inline bool UlaIPv6HostCidr(const std::string &value) {
    if (value.find('\0') != std::string::npos) return false;
    const size_t slash = value.find('/');
    if (slash == std::string::npos || value.substr(slash + 1) != "128") return false;
    const std::string ip = value.substr(0, slash);
    in6_addr address{};
    return inet_pton(AF_INET6, ip.c_str(), &address) == 1 && (address.s6_addr[0] & 0xfe) == 0xfc;
}

inline bool Name(const std::string &value) {
    if (value.empty() || value.size() > 253) return false;
    if (value[0] == '.' || value[0] == '-' || value[0] == '_') return false;
    for (const char c : value) {
        if (!((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '.' ||
              c == '-' || c == '_'))
            return false;
    }
    return true;
}

inline bool Ciphers(const std::vector<std::string> &values) {
    if (values.empty() || values.size() > 3) return false;
    for (const auto &value : values) {
        if (value != "AES-256-GCM" && value != "AES-128-GCM" && value != "CHACHA20-POLY1305") return false;
        if (std::count(values.begin(), values.end(), value) != 1) return false;
    }
    return true;
}

inline bool NormalizeLineEndings(const std::string &value, size_t max_size, std::string *normalized) {
    if (!normalized || value.empty() || value.size() > max_size || value.find('\0') != std::string::npos)
        return false;
    normalized->clear();
    normalized->reserve(value.size());
    for (size_t i = 0; i < value.size(); ++i) {
        if (value[i] == '\r') {
            if (i + 1 >= value.size() || value[i + 1] != '\n') return false;
            normalized->push_back('\n');
            ++i;
        } else {
            normalized->push_back(value[i]);
        }
    }
    return true;
}

inline bool ValidBase64Payload(const std::string &payload) {
    if (payload.empty() || payload.size() % 4 != 0) return false;
    size_t padding = 0;
    while (padding < 2 && payload[payload.size() - padding - 1] == '=') ++padding;
    for (size_t i = 0; i < payload.size() - padding; ++i) {
        const char c = payload[i];
        if (!((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '+' ||
              c == '/'))
            return false;
    }
    for (size_t i = payload.size() - padding; i < payload.size(); ++i) {
        if (payload[i] != '=') return false;
    }
    return true;
}

// Exact armor lines, 1..64 base64 characters per payload line, blank lines
// only between blocks. Every intermediate copy is wiped on every path.
inline bool ParseArmoredBlocks(const std::string &value, const std::string &label, size_t max_size,
                               bool allow_multiple, std::vector<std::string> *blocks) {
    if (!blocks) return false;
    EraseAll(blocks);

    std::string normalized;
    std::vector<std::string> lines;
    std::string payload;
    std::string canonical;
    struct Wipe {
        std::string *normalized;
        std::vector<std::string> *lines;
        std::string *payload;
        std::string *canonical;
        std::vector<std::string> *blocks;
        bool keep_blocks;
        ~Wipe() {
            Erase(normalized);
            EraseAll(lines);
            Erase(payload);
            Erase(canonical);
            if (!keep_blocks) EraseAll(blocks);
        }
    } wipe{&normalized, &lines, &payload, &canonical, blocks, false};
    if (!NormalizeLineEndings(value, max_size, &normalized)) return false;

    // Short lines live inside the string object itself; a reallocation of
    // this vector would free such copies without wiping them.
    lines.reserve(static_cast<size_t>(std::count(normalized.begin(), normalized.end(), '\n')) + 2);
    size_t start = 0;
    while (true) {
        const size_t newline = normalized.find('\n', start);
        if (newline == std::string::npos) {
            lines.push_back(normalized.substr(start));
            break;
        }
        lines.push_back(normalized.substr(start, newline - start));
        start = newline + 1;
        if (start == normalized.size()) {
            lines.emplace_back();
            break;
        }
    }

    const std::string begin = "-----BEGIN " + label + "-----";
    const std::string end = "-----END " + label + "-----";
    size_t index = 0;
    while (index < lines.size() && !lines[index].empty()) {
        if (lines[index++] != begin) return false;

        Erase(&payload);
        Erase(&canonical);
        payload.reserve(normalized.size());
        canonical.reserve(normalized.size() + 2 * end.size());
        canonical.append(begin).push_back('\n');
        size_t payload_lines = 0;
        while (index < lines.size() && lines[index] != end) {
            const std::string &line = lines[index++];
            if (line.empty() || line.size() > 64) return false;
            for (const char c : line) {
                if (!((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') ||
                      c == '+' || c == '/' || c == '='))
                    return false;
            }
            payload.append(line);
            canonical.append(line).push_back('\n');
            ++payload_lines;
        }
        if (payload_lines == 0 || index >= lines.size() || lines[index++] != end ||
            !ValidBase64Payload(payload))
            return false;

        canonical.append(end).push_back('\n');
        blocks->push_back(std::move(canonical));
        while (index < lines.size() && lines[index].empty()) ++index;
        if (!allow_multiple && index < lines.size()) return false;
    }

    wipe.keep_blocks = !blocks->empty() && (allow_multiple || blocks->size() == 1);
    return wipe.keep_blocks;
}

inline bool CanonicalizeCertificates(const std::string &value, bool allow_multiple, std::string *canonical) {
    if (!canonical) return false;
    canonical->clear();
    std::vector<std::string> blocks;
    if (!ParseArmoredBlocks(value, "CERTIFICATE", 64 * 1024, allow_multiple, &blocks)) return false;

    for (const auto &block : blocks) {
        BIO *input = BIO_new_mem_buf(block.data(), static_cast<int>(block.size()));
        X509 *certificate = input ? PEM_read_bio_X509(input, nullptr, nullptr, nullptr) : nullptr;
        BIO *output = certificate ? BIO_new(BIO_s_mem()) : nullptr;
        const bool written = output && PEM_write_bio_X509(output, certificate) == 1;
        char *data = nullptr;
        const long size = written ? BIO_get_mem_data(output, &data) : 0;
        if (!written || size <= 0 || !data) {
            if (output) BIO_free(output);
            if (certificate) X509_free(certificate);
            if (input) BIO_free(input);
            ERR_clear_error();
            Erase(canonical);
            return false;
        }
        canonical->append(data, static_cast<size_t>(size));
        BIO_free(output);
        X509_free(certificate);
        BIO_free(input);
    }
    return !canonical->empty();
}

inline bool NormalizeTlsCryptV2Key(const std::string &value, std::string *normalized) {
    if (!normalized) return false;
    std::vector<std::string> blocks;
    if (!ParseArmoredBlocks(value, "OpenVPN tls-crypt-v2 client key", 8 * 1024, false, &blocks)) return false;
    Erase(normalized);
    *normalized = std::move(blocks.front());
    EraseAll(&blocks);
    return true;
}

// Normalize one unencrypted P-256 identity from CryptoKit to PKCS#8.
inline bool CanonicalizePrivateKey(std::string *key) {
    if (!key) return false;
    std::vector<std::string> blocks;
    const auto label = key->starts_with("-----BEGIN EC PRIVATE KEY-----") ? "EC PRIVATE KEY" : "PRIVATE KEY";
    if (!ParseArmoredBlocks(*key, label, 64 * 1024, false, &blocks)) return false;
    BIO *input = BIO_new_mem_buf(blocks.front().data(), static_cast<int>(blocks.front().size()));
    EVP_PKEY *private_key = input ? PEM_read_bio_PrivateKey(input, nullptr, nullptr, nullptr) : nullptr;
    BIO *output = private_key ? BIO_new(BIO_s_mem()) : nullptr;
    const bool written =
        output && PEM_write_bio_PrivateKey(output, private_key, nullptr, nullptr, 0, nullptr, nullptr) == 1;
    char *data = nullptr;
    const long size = written ? BIO_get_mem_data(output, &data) : 0;
    if (!written || size <= 0 || !data) {
        if (output) BIO_free(output);
        if (private_key) EVP_PKEY_free(private_key);
        if (input) BIO_free(input);
        ERR_clear_error();
        EraseAll(&blocks);
        return false;
    }
    Erase(key);
    key->assign(data, static_cast<size_t>(size));
    // OpenSSL clears the memory BIO and the key when they are freed.
    BIO_free(output);
    EVP_PKEY_free(private_key);
    BIO_free(input);
    EraseAll(&blocks);
    return true;
}

// The key the application supplied must belong to the activation certificate
// (Windows SelectCertificateIdentity, one candidate).
inline bool KeyMatchesCertificate(const std::string &certificate, const std::string &key) {
    if (certificate.size() > 65536 || key.size() > 65536) return false;
    BIO *input = BIO_new_mem_buf(certificate.data(), static_cast<int>(certificate.size()));
    X509 *cert = input ? PEM_read_bio_X509(input, nullptr, nullptr, nullptr) : nullptr;
    BIO *key_input = cert ? BIO_new_mem_buf(key.data(), static_cast<int>(key.size())) : nullptr;
    EVP_PKEY *private_key = key_input ? PEM_read_bio_PrivateKey(key_input, nullptr, nullptr, nullptr) : nullptr;
    const bool matched = private_key && EVP_PKEY_is_a(private_key, "EC") == 1 &&
                         EVP_PKEY_get_bits(private_key) == 256 && X509_check_private_key(cert, private_key) == 1;
    if (!matched) ERR_clear_error();
    if (private_key) EVP_PKEY_free(private_key);
    if (key_input) BIO_free(key_input);
    if (cert) X509_free(cert);
    if (input) BIO_free(input);
    return matched;
}

// Prepared material of one attempt. Destruction wipes every secret.
struct PreparedProfile {
    ActivationNetworkContract contract;
    std::string split_directives;
    std::string certificate;
    std::string ca_certificates;
    std::string tls_crypt_v2;
    std::string key;
    std::string text;

    PreparedProfile() = default;
    PreparedProfile(const PreparedProfile &) = delete;
    PreparedProfile &operator=(const PreparedProfile &) = delete;
    ~PreparedProfile() {
        EraseRemoteMaterial();
        Erase(&key);
        Erase(&text);
    }
    void EraseRemoteMaterial() noexcept {
        Erase(&certificate);
        Erase(&ca_certificates);
        Erase(&tls_crypt_v2);
    }
};

// Windows PrepareProfile. Returns nullptr on success or the failure code.
// `private_key_pem` is consumed (moved into `prepared` or wiped).
inline const char *PrepareProfile(const ActivationInput &a, std::string *private_key_pem,
                                  PreparedProfile *prepared) {
    std::string owned_key;
    if (private_key_pem) {
        owned_key = std::move(*private_key_pem);
        Erase(private_key_pem);
    }
    struct KeyWipe {
        std::string *key;
        ~KeyWipe() { Erase(key); }
    } key_wipe{&owned_key};

    if (!a.remote_cert_tls_server) return "openvpn_tls_verification_required";
    if (!Ciphers(a.ciphers)) return "openvpn_cipher_invalid";
    if (!IPv4(a.endpoint) || !IPv4HostCidr(a.address) || !Name(a.server_name) || a.dns.empty() ||
        a.dns.size() > 8 || a.addresses.empty() || a.addresses.front() != a.address)
        return "openvpn_profile_rejected";
    if (a.ipv6_enabled) {
        if (a.addresses.size() != 2 || !UlaIPv6HostCidr(a.addresses[1]) || a.allowed_ips.size() != 2 ||
            a.allowed_ips[0] != "0.0.0.0/0" || a.allowed_ips[1] != "::/0")
            return "openvpn_profile_rejected";
    } else if (a.addresses.size() != 1 || a.allowed_ips.size() > 1 ||
               (!a.allowed_ips.empty() && a.allowed_ips[0] != "0.0.0.0/0")) {
        return "openvpn_profile_rejected";
    }
    for (const auto &dns : a.dns) {
        if (!IPv4(dns)) return "openvpn_profile_rejected";
    }
    if (!BuildActivationNetworkContract(a.addresses, a.dns, a.ipv6_enabled, &prepared->contract))
        return "openvpn_profile_rejected";
    // Split tunnelling is a validated local policy. Its tunnel routes extend
    // (exclusion) or replace (inclusion) the full-tunnel routes the activation
    // contract later requires.
    const auto &split = a.protection.split;
    if (split.active()) {
        std::vector<std::string> split_routes;
        prepared->split_directives = fuzevpn::OpenVpnSplitTunnelDirectives(
            split, fuzevpn::SplitTunnelHostPrefixes(a.dns), fuzevpn::SplitTunnelHostPrefixes({a.endpoint}),
            a.ipv6_enabled, &split_routes);
        if (!SetActivationContractRoutes(split_routes, split.mode != fuzevpn::SplitTunnelMode::include,
                                         &prepared->contract))
            return "openvpn_profile_rejected";
    }
    if (!CanonicalizeCertificates(a.certificate_pem, false, &prepared->certificate) ||
        !CanonicalizeCertificates(a.ca_certificate_pem, true, &prepared->ca_certificates) ||
        !NormalizeTlsCryptV2Key(a.tls_crypt_v2_client_key, &prepared->tls_crypt_v2)) {
        prepared->EraseRemoteMaterial();
        return "openvpn_profile_rejected";
    }
    // Local identity: the key the application holds for this certificate.
    if (owned_key.empty() || !CanonicalizePrivateKey(&owned_key) ||
        !KeyMatchesCertificate(prepared->certificate, owned_key)) {
        prepared->EraseRemoteMaterial();
        return "openvpn_local_identity_failed";
    }
    Erase(&prepared->key);
    prepared->key = std::move(owned_key);
    return nullptr;
}

// The remote material and the key are wiped once they are inlined.
inline void BuildProfile(const ActivationInput &a, PreparedProfile *prepared) {
    const auto &split = a.protection.split;
    const bool split_active = split.active();
    const bool split_include = split.mode == fuzevpn::SplitTunnelMode::include;
    // The inline <tls-crypt-v2> block is the complete client directive.
    // OpenVPN 3 treats topology/ifconfig as push-only directives: the server
    // owns the static address. `proto udp` keeps both families: Core
    // resolves the IPv4 literal on every connection, which yields the NAT64
    // address on an IPv6-only network.
    std::string profile = "client\ndev tun\nproto udp\nremote " + a.endpoint +
                          " 1194\nnobind\nremote-cert-tls server\nverify-x509-name " + a.server_name +
                          " name\nallow-compression no\nauth-nocache\n";
    if (!split_include) {
        profile += "redirect-gateway def1";
        if (a.ipv6_enabled) profile += " ipv6";
        if (!split_active) profile += " block-local";
        profile += "\n";
    }
    if (a.protection.dns_protection) profile += "block-outside-dns\n";
    if (!a.ipv6_enabled) {
        profile += split_active ? "pull-filter ignore \"block-ipv6\"\n" : "block-ipv6\n";
        profile += "pull-filter ignore \"route-ipv6\"\npull-filter ignore \"ifconfig-ipv6\"\n";
    }
    profile += prepared->split_directives;
    for (const auto &dns : a.dns) profile += "dhcp-option DNS " + dns + "\n";
    profile += "data-ciphers ";
    for (size_t i = 0; i < a.ciphers.size(); ++i) {
        if (i) profile += ':';
        profile += a.ciphers[i];
    }
    // As on Android, reject a pushed cipher outside the activation.
    for (const auto &cipher : a.ciphers) profile += "\npull-filter accept \"cipher " + cipher + "\"";
    profile += "\npull-filter reject cipher";
    // Append the key material after a single reservation: neither a
    // concatenation temporary nor a growing reallocation may free an unwiped
    // copy of the private or tls-crypt-v2 key.
    const std::string_view inline_material[] = {"\n<ca>\n",       prepared->ca_certificates,
                                                "</ca>\n<cert>\n", prepared->certificate,
                                                "</cert>\n<key>\n", prepared->key,
                                                "</key>\n<tls-crypt-v2>\n", prepared->tls_crypt_v2,
                                                "</tls-crypt-v2>\n"};
    size_t profile_size = profile.size();
    for (const auto part : inline_material) profile_size += part.size();
    profile.reserve(profile_size);
    for (const auto part : inline_material) profile.append(part);
    Erase(&prepared->text);
    prepared->text = std::move(profile);
    prepared->EraseRemoteMaterial();
    Erase(&prepared->key);
}

}  // namespace fuzevpn::ovpn::profile

#endif  // FUZEVPN_IOS_OPENVPN_PROFILE_HPP
