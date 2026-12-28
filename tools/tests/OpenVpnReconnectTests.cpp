// SPDX-License-Identifier: MPL-2.0
//
// Standalone publication-order checks. openvpn_test_sources.py supplies the
// production methods. Only Core, the worker and the platform are simulated.

#include "FZOpenVPNFailure.hpp"

#include <algorithm>
#include <chrono>
#include <cstdio>
#include <functional>
#include <memory>
#include <thread>
#include <vector>

namespace openvpn::ClientAPI {
struct Event {
    std::string name;
    bool error = false, fatal = false;
    std::string info{};
};
struct OpenVPNClient {
    virtual ~OpenVPNClient() = default;
    virtual void event(const Event &) = 0;
    virtual void clock_tick() = 0;
};
}  // namespace openvpn::ClientAPI

namespace {
using namespace fuzevpn::ovpn;
using namespace std::chrono_literals;
constexpr auto kConnectionDeadline = 1s;
constexpr auto kWaitSlice = 100ms;

struct Platform {
    std::vector<bool> notifications;
    void PeerHealthChanged(bool healthy) { notifications.push_back(healthy); }
};

struct Outcome {
    bool succeeded = false;
    std::string code;
};

struct CoreClient;
struct ClientAtReturn;
struct Engine {
    struct Impl {
        mutable std::mutex client_mutex;
        CoreClient *client = nullptr;
        std::mutex lifecycle_mutex;
        std::atomic<std::uint64_t> generation{10};
        std::atomic<bool> committed{false}, stopping{false};
        bool worker_ended = false;
        int stops = 0;
        std::string failure_code = "none";
        std::atomic<int> tun_failure{0};
        Platform platform;
        bool established = true;
        bool EstablishedFor(std::uint64_t) { return established; }
        std::string Failure() const { return failure_code; }
        void SetFailure(const char *code) { failure_code = code; }
        void PeerHealth(std::uint64_t attempt, bool healthy);
        std::string AttemptFailure(bool);
        bool StopLocked(std::string *) { ++stops; return true; }
        Outcome FinishConnect(ClientAtReturn *connecting, const std::function<bool()> &cancel_requested = {});
    };
    Impl impl;
    Impl *impl_ = &impl;
    void CheckLiveness();
    std::uint64_t StalledGeneration() const;
    bool Connected() const;
    bool TrafficStatistics(std::int64_t *, std::int64_t *) const;
    void ReconnectTransport();
};

struct CoreClient : openvpn::ClientAPI::OpenVPNClient {
    Engine::Impl &impl_;
    const std::uint64_t attempt_;
    std::shared_ptr<OpenVpnDiagnosticState> diagnostics_ = std::make_shared<OpenVpnDiagnosticState>();
    mutable std::mutex mutex_;
    std::condition_variable condition_;
    OpenVpnConnectionState connection_;
    OpenVpnWorkerCompletion worker_completion_;
    explicit CoreClient(Engine::Impl &impl) : impl_(impl), attempt_(impl.generation.load()) {}
    int stops = 0, aborts = 0, reconnects = 0;
    void stop() { ++stops; }
    void AbortTransport() { ++aborts; }
    void reconnect(int) { ++reconnects; }
    struct Stats { int bytesIn = 100, bytesOut = 75; };
    Stats transport_stats() const { return {}; }
#include "OpenVpnClient.inc"
};

#include "OpenVpnCallback.inc"

// Inject the event immediately after Wait releases the connection lock,
// before its result reaches Engine::Impl. No thread timing or sleep involved.
struct ClientAtReturn : CoreClient {
    using CoreClient::CoreClient;
    bool reconnect = false;
    bool Wait(const std::function<bool()> &cancel, bool *cancelled) {
        const bool ok = CoreClient::Wait(cancel, cancelled);
        if (ok && reconnect) event({"RECONNECTING"});
        return ok;
    }
};

Outcome Engine::Impl::FinishConnect(ClientAtReturn *connecting, const std::function<bool()> &cancel_requested) {
    Outcome outcome;
    const auto fail = [](const std::string &code) { return Outcome{false, code}; };
#include "OpenVpnConnect.inc"
}

int failures = 0;
void Expect(bool actual, const char *test) {
    if (actual) return;
    std::fprintf(stderr, "FAIL %s\n", test);
    ++failures;
}

enum class Order { uninterrupted, beforeReturn, afterReturn };

void Check(Order order) {
    Engine::Impl engine;
    ClientAtReturn client(engine);
    client.event({"CONNECTED"});
    Expect(engine.platform.notifications.empty(), "no health callback before initial commit");
    client.reconnect = order == Order::beforeReturn;
    Expect(engine.FinishConnect(&client).succeeded, "initial connection succeeded");
    if (order == Order::afterReturn) client.event({"RECONNECTING"});
    const auto &events = engine.platform.notifications;
    if (order == Order::uninterrupted) {
        Expect(client.Connected() && events.empty(), "no spurious callback on normal connection");
        return;
    }
    Expect(!client.Connected(), "unhealthy while reconnecting");
    Expect(events == std::vector<bool>{false}, order == Order::beforeReturn
        ? "lost or duplicate unhealthy callback immediately after Wait"
        : "lost or duplicate unhealthy callback after Connect returned");
    const auto lost = events.size();
    client.event({"CONNECTED"});
    Expect(client.Connected() && events.size() == lost + 1 && events.back(), "recovery callback");
    const auto recovered = events.size();
    engine.stopping.store(true);
    client.event({"RECONNECTING"});
    engine.stopping.store(false);
    engine.generation.fetch_add(1);
    client.event({"CONNECTED"});
    Expect(events.size() == recovered, "no callback during stop or from a replaced attempt");
}

void CheckAbandonedProof() {
    // CONNECTED was genuine, but the worker's lifetime ended before Wait
    // could hand the connection to the caller.
    for (bool stopping : {false, true}) {
        Engine::Impl engine;
        ClientAtReturn client(engine);
        client.event({"CONNECTED"});
        engine.stopping.store(stopping);
        engine.worker_ended = !stopping;
        const auto result = engine.FinishConnect(&client);
        Expect(!result.succeeded && !engine.committed.load() && engine.platform.notifications.empty(),
               stopping ? "cannot publish a stopping attempt" : "cannot publish a finished worker");
    }
}

#include "OpenVpnRecoveryCases.hpp"
}  // namespace

int main() {
    for (auto order : {Order::uninterrupted, Order::beforeReturn, Order::afterReturn}) Check(order);
    Engine::Impl engine;
    ClientAtReturn client(engine);
    client.event({"CONNECTED"});
    client.event({"RECONNECTING"});
    const auto result = engine.FinishConnect(&client, [] { return true; });
    Expect(!result.succeeded && result.code == "connection_cancelled" && !engine.committed.load() &&
           engine.platform.notifications.empty(), "withdrawn proof cannot publish or commit");
    CheckAbandonedProof();
    CheckRecovery();
    if (failures) return 1;
    std::puts("OpenVPN reconnect publication checks passed");
    return 0;
}
