// SPDX-License-Identifier: MPL-2.0
// Included by OpenVpnReconnectTests.cpp with the production Core methods.

void CheckWatchdog() {
    Engine engine;
    ClientAtReturn client(engine.impl);
    engine.impl.client = &client;
    client.event({"CONNECTED"});
    Expect(engine.impl.FinishConnect(&client).succeeded, "watchdog session committed");
    const auto sample = [&](bool healthy) {
        std::int64_t received = -1, sent = -1;
        const auto counters = engine.TrafficStatistics(&received, &sent);
        Expect(engine.Connected() == healthy && counters == healthy, "connection and counter proof agree");
        Expect(received == (healthy ? 100 : -1) && sent == (healthy ? 75 : -1), "no stale counters");
    };
    for (int i = 1; i <= 30; ++i) {
        if (i % 15 == 0) client.clock_tick();
        engine.CheckLiveness();
        sample(true);
    }
    for (int i = 1; i <= 30; ++i) {
        engine.CheckLiveness();
        sample(i < 15);
        const auto stops = i < 15 ? 0 : 1;
        Expect(client.stops == stops && client.aborts == stops, "stop and abort once at 15 silent samples");
        Expect(engine.StalledGeneration() == (i < 15 ? 0 : client.attempt_), "stall identifies the worker");
    }
    // Neither the stop nor the socket shutdown has released the worker.
    // Even late ticks and callbacks must not resurrect this generation.
    client.clock_tick();
    client.event({"RECONNECTING"});
    client.event({"CONNECTED"});
    for (int i = 0; i < 16; ++i) engine.CheckLiveness();
    engine.ReconnectTransport();
    sample(false);
    Expect(client.stops == 1 && client.aborts == 1 && client.reconnects == 0 &&
           engine.impl.platform.notifications.empty() && engine.impl.Failure() == "openvpn_core_stalled",
           "stalled worker cannot reconnect or publish late health");

    // Simulate the confirmed stop followed by a new attempt on the same engine.
    engine.impl.committed.store(false);
    engine.impl.generation.fetch_add(1);
    ClientAtReturn fresh(engine.impl);
    engine.impl.client = &fresh;
    fresh.event({"CONNECTED"});
    Expect(engine.impl.FinishConnect(&fresh).succeeded && !engine.StalledGeneration(), "fresh generation recovers");
    sample(true);
    engine.ReconnectTransport();
    Expect(fresh.reconnects == 1, "new healthy session can move");
    engine.impl.stopping.store(true);
    sample(false);
    engine.ReconnectTransport();
    Expect(fresh.reconnects == 1, "stop pending cannot move");
}

void CheckRecovery() {
    CheckWatchdog();
    const openvpn::ClientAPI::Event transport{"TRANSPORT_ERROR", true, false};
    for (const auto *name : {"TRANSPORT_ERROR", "TUN_ERROR", "CLIENT_RESTART"}) {
        OpenVpnConnectionState state;
        state.Event(name, true, false);
        Expect(!state.connected && !state.terminal, "Core can retry its nonfatal events");
        state.Event("DISCONNECTED", false, false);
        state.Event("CONNECTED", false, false);
        Expect(!state.connected && state.terminal, "disconnect ends even a retryable attempt");
    }
    {
        Engine::Impl engine;
        ClientAtReturn client(engine);
        client.event(transport);
        std::thread retry;
        // Wait invokes this callback while holding its mutex. The worker
        // delivers the retry only after Wait has actually begun waiting.
        const auto result = engine.FinishConnect(&client, [&] {
            if (!retry.joinable()) {
                retry = std::thread([&] {
                    client.event({"RECONNECTING"});
                    client.event({"CONNECTED"});
                });
            }
            return false;
        });
        if (retry.joinable()) retry.join();
        Expect(result.succeeded && client.Connected() && engine.stops == 0, "transport retry wins first handshake");
        client.event(transport);
        Expect(!client.Connected(), "post-commit transport error revokes proof");
        client.event({"RECONNECTING"});
        client.event({"CONNECTED"});
        Expect(client.Connected(), "post-commit transport recovery");
    }
    {
        Engine::Impl engine;
        ClientAtReturn client(engine);
        client.event(transport);
        const auto start = std::chrono::steady_clock::now();
        const auto result = engine.FinishConnect(&client);
        Expect(!result.succeeded && engine.stops == 1 && result.code == "openvpn_transport_failed" &&
               std::chrono::steady_clock::now() - start >= kConnectionDeadline,
               "persistent transport failure waits for the connection deadline");
    }
    {
        Engine::Impl engine;
        ClientAtReturn client(engine);
        client.event(transport);
        int polls = 0;
        const auto result = engine.FinishConnect(&client, [&] { return ++polls == 2; });
        Expect(!result.succeeded && result.code == "connection_cancelled" && engine.stops == 1,
               "cancellation during transport retry");
    }
    for (const auto &event : {openvpn::ClientAPI::Event{"AUTH_FAILED", true, true},
                              openvpn::ClientAPI::Event{"CERT_VERIFY_FAIL", true, true},
                              openvpn::ClientAPI::Event{"TRANSPORT_ERROR", true, true}}) {
        Engine::Impl engine;
        ClientAtReturn client(engine);
        client.event(transport);
        client.event(event);
        client.event({"CONNECTED"});
        int polls = 0;
        const auto result = engine.FinishConnect(&client, [&] { ++polls; return true; });
        Expect(!result.succeeded && polls == 0 && result.code == ClassifyOpenVpnCoreEvent(event.name) &&
               engine.stops == 1, "fatal event ends the retry immediately");
    }
    Engine::Impl engine;
    engine.established = false;
    ClientAtReturn client(engine);
    client.event(transport);
    client.event({"CONNECTED"});
    const auto result = engine.FinishConnect(&client);
    Expect(!result.succeeded && result.code == "network_protection_failed" && !client.Connected(),
           "transport retry must still establish tunnel settings");
}
