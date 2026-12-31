// SPDX-License-Identifier: MPL-2.0
#ifndef FUZEVPN_IOS_OPENVPN_FAILURE_HPP
#define FUZEVPN_IOS_OPENVPN_FAILURE_HPP

// Failure classification and connection state of an OpenVPN attempt. Ports of
// the Windows runner headers openvpn_attempt_failure.h,
// openvpn_connection_state.h and openvpn_worker_completion.h. The Windows
// command/postcondition evidence is replaced by the iOS TunApplyFailure
// recorded in tun_builder_establish.
// Portable C++: no platform or Core headers.

#include <atomic>
#include <condition_variable>
#include <cstdint>
#include <mutex>
#include <string>
#include <string_view>
#include <utility>

namespace fuzevpn::ovpn {

// Map a Core event name (or terminal status name) to a public failure code.
// The detail text is only searched, never retained. Rule order and strings
// are those of the Windows ClassifyOpenVpnCoreEvent.
inline const char *ClassifyOpenVpnCoreEvent(std::string_view name, std::string_view detail = {}) {
    const auto contains = [](std::string_view text, std::string_view part) {
        return text.find(part) != std::string_view::npos;
    };
    if (name == "AUTH_FAILED") return "openvpn_auth_failed";
    if (name == "CONNECTION_TIMEOUT") return "openvpn_connection_timeout";
    if (name == "INACTIVE_TIMEOUT") return "openvpn_inactive_timeout";
    if (name == "CLIENT_RESTART") return "openvpn_client_restart";
    if (name == "CLIENT_SETUP") return "openvpn_client_setup_failed";
    if (name == "CLIENT_HALT") return "openvpn_client_halted";
    if (name == "SESSION_EXPIRED") return "openvpn_session_expired";
    if (name == "NEED_CREDS") return "openvpn_credentials_required";
    if (name == "DYNAMIC_CHALLENGE") return "openvpn_dynamic_challenge_required";
    if (name == "PROXY_NEED_CREDS") return "openvpn_proxy_credentials_required";
    if (name == "PROXY_ERROR") return "openvpn_proxy_failed";
    if (name == "RELAY_ERROR") return "openvpn_relay_failed";
    if (name == "COMPRESS_ERROR") return "openvpn_compression_failed";
    if (name == "NTLM_MISSING_CRYPTO") return "openvpn_ntlm_crypto_unavailable";
    if (name == "UNSUPPORTED_FEATURE") return "openvpn_feature_unsupported";
    if (contains(detail, "tls-crypt") || contains(detail, "static key"))
        return "openvpn_profile_crypto_failed";
    if (contains(detail, "private key") || contains(detail, "PEM"))
        return "openvpn_local_identity_mismatch";
    // With OpenSSL, Core emits TLS_ALERT_* only for an alert the server sent,
    // that is its verdict while verifying our chain. A local failure to verify
    // the server certificate is CERT_VERIFY_FAIL.
    if (name == "TLS_ALERT_CERTIFICATE_EXPIRED")
        return "openvpn_certificate_expired";
    if (name == "TLS_ALERT_BAD_CERTIFICATE" || name == "TLS_ALERT_CERTIFICATE_REQUIRED" ||
        name == "TLS_ALERT_CERTIFICATE_REVOKED" || name == "TLS_ALERT_UNKNOWN_CA" ||
        name == "TLS_ALERT_UNSUPPORTED_CERTIFICATE" ||
        (name == "TLS_ALERT_MISC" &&
         (contains(detail, "[certificate unknown]") || contains(detail, "[access denied]"))))
        return "openvpn_client_certificate_rejected";
    if (name == "SSL_CA_MD_TOO_WEAK" || name == "SSL_CA_KEY_TOO_SMALL")
        return "openvpn_certificate_validation_failed";
    if (contains(name, "CERT") || contains(name, "VERIFY"))
        return "openvpn_certificate_validation_failed";
    if (contains(name, "AUTH") || contains(name, "TLS"))
        return "openvpn_tls_handshake_failed";
    if (contains(name, "TUN") || contains(name, "DCO"))
        return "openvpn_adapter_failed";
    if (name == "ERR_INVALID_CONFIG" || name == "ERR_INVALID_OPTION_VAL" || name == "UNUSED_OPTIONS_ERROR")
        return "openvpn_client_config_failed";
    if (name == "ERR_INVALID_OPTION_CRYPTO")
        return "openvpn_profile_crypto_failed";
    if (name == "TRANSPORT_ERROR" || name == "UDP_CONNECT_ERROR")
        return "openvpn_transport_failed";
    return "openvpn_connection_failed";
}

// What tun_builder_establish refused or failed to apply. Replaces the Windows
// first failed command and postcondition bits.
enum class TunApplyFailure { none, addresses, routes, dns, settings_apply };

// Classify the evidence of a failed wait. nullptr preserves the code already
// recorded (a specific Core error). iOS has no DCO peer: a tunnel that was
// opened but never connected means the server stopped answering.
inline const char *ClassifyOpenVpnAttemptFailure(std::string_view progress, TunApplyFailure tun) {
    switch (tun) {
    case TunApplyFailure::dns:
        return "openvpn_dns_configuration_failed";
    case TunApplyFailure::addresses:
    case TunApplyFailure::routes:
    case TunApplyFailure::settings_apply:
        return "openvpn_network_configuration_failed";
    case TunApplyFailure::none:
        break;
    }
    if (progress == "openvpn_transport_started") return "openvpn_no_server_response";
    if (progress == "openvpn_adapter_opened") return "openvpn_no_server_response";
    if (progress == "openvpn_connection_failed") return "openvpn_core_stalled";
    return nullptr;
}

// Caller provides synchronization. CONNECTED counts only once the tunnel
// settings of the attempt are applied (protection_ready).
struct OpenVpnConnectionState {
    bool connected = false;
    bool terminal = false;
    void Event(std::string_view name, bool error, bool fatal, bool protection_ready = true) {
        if (terminal) return;
        if (name == "CONNECTED") {
            connected = protection_ready && !error && !fatal;
            terminal = !connected;
        } else if (name == "RECONNECTING" || name == "DISCONNECTED" || name == "PAUSE" ||
                   name == "RESUME" || error || fatal) {
            connected = false;
        }
        // Core schedules its own retry for these nonfatal events. Wait
        // keeps the original deadline, including during the first handshake.
        const bool retry = name == "TRANSPORT_ERROR" || name == "CLIENT_RESTART" || name == "TUN_ERROR";
        if (name == "DISCONNECTED" || fatal || (error && !retry)) terminal = true;
    }
    void Complete() {
        connected = false;
        terminal = true;
    }
};

// Publishes completion of the Core worker even when Core or its completion
// callback throws, so the owner can always join the thread.
class OpenVpnWorkerCompletion {
  public:
    template <typename Work, typename Complete>
    void Run(std::mutex &state_mutex, std::condition_variable &ready, Work &&work,
             Complete &&complete) noexcept {
        bool failed = false;
        try {
            auto result = std::forward<Work>(work)();
            std::forward<Complete>(complete)(result);
        } catch (...) {
            failed = true;
        }
        {
            // Share the waiter's mutex so completion cannot fall between its
            // final predicate check and wait, losing the only notification.
            std::lock_guard<std::mutex> lock(state_mutex);
            failed_.store(failed, std::memory_order_release);
            finished_.store(true, std::memory_order_release);
        }
        ready.notify_all();
    }
    bool finished() const noexcept { return finished_.load(std::memory_order_acquire); }
    bool failed() const noexcept { return failed_.load(std::memory_order_acquire); }

  private:
    std::atomic<bool> finished_{false};
    std::atomic<bool> failed_{false};
};

}  // namespace fuzevpn::ovpn

#endif  // FUZEVPN_IOS_OPENVPN_FAILURE_HPP
