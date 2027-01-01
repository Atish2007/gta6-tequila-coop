// gta6_coop plugin entry. Step 2: wire the lifecycle FSM to the real world.
// Menu + input bridge (step 3) and the shared camera pose (step 4) come later;
// until then the plugin is driven by keyboard intents and reports via the log.
#include "fsm.hpp"
#include "players.hpp"
#include "menu.hpp"

#include <shvi/shvi.h>
#include <shvi/shvi.hpp>

#include <windows.h>

#include <atomic>
#include <chrono>
#include <cstdio>

namespace {

coop::GameWorld* g_world = nullptr;
coop::Fsm* g_fsm = nullptr;
coop::menu::CoopMenu* g_menu = nullptr;
const shvi_api* g_api = nullptr;

std::atomic<int> g_add{0}, g_remove{0}, g_reunite{0}, g_status{0};
std::atomic<int> g_route{-1};  // -1 = no pending P1 device change
std::atomic<bool> g_ctrl{false};
std::atomic<bool> g_running{false};

void Sink(void*, const char* line) {
    if (g_api && g_api->log) g_api->log(line);
}

void OnKey(std::uint32_t vk, int down, void*) {
    if (g_menu) g_menu->OnKey(vk, down);
    if (vk == 0x11 || vk == 0xA2 || vk == 0xA3) { g_ctrl.store(down != 0); return; }
    if (!down || !g_ctrl.load()) return;
    switch (vk) {
        case 0x37: g_add.fetch_add(1); break;      // Ctrl+7  add a player
        case 0x38: g_remove.fetch_add(1); break;   // Ctrl+8  remove last player
        case 0x39: g_reunite.fetch_add(1); break;  // Ctrl+9  reunite now
        case 0x30: g_status.fetch_add(1); break;   // Ctrl+0  log status
        case 0x31: g_route.store(1); break;        // Ctrl+1  P1 = keyboard
        case 0x32: g_route.store(3); break;        // Ctrl+2  P1 = controller 1
        case 0x33: g_route.store(4); break;        // Ctrl+3  P1 = controller 2
        case 0x34: g_route.store(5); break;        // Ctrl+4  P1 = controller 3
        case 0x35: g_route.store(6); break;        // Ctrl+5  P1 = controller 4
        case 0x36: g_route.store(0); break;        // Ctrl+6  P1 = host default
        default: break;
    }
}

void DrainIntents() {
    while (g_add.exchange(0) > 0) {
        if (!g_fsm->RequestPlayer()) Sink(nullptr, "coop: add refused (busy/suspended/full)");
    }
    while (g_remove.exchange(0) > 0) {
        bool removed = false;
        for (int i = 2; i >= 0 && !removed; --i) removed = g_fsm->RemovePlayer(i);
        if (!removed) Sink(nullptr, "coop: remove refused (no live clone / gated)");
    }
    while (g_reunite.exchange(0) > 0) {
        if (!g_fsm->RequestReunite()) Sink(nullptr, "coop: reunite refused (state)");
    }
    while (g_status.exchange(0) > 0) {
        char line[192];
        std::snprintf(line, sizeof(line), "coop: state=%s players=%d pending=%d camera=%s countdown=%llums err=%s",
                      coop::StateName(g_fsm->state()), g_fsm->players(), g_fsm->pending(),
                      g_fsm->cameraOn() ? "on" : "off",
                      static_cast<unsigned long long>(g_fsm->stableCountdownMs()), g_fsm->lastError());
        Sink(nullptr, line);
        char in[160];
        std::snprintf(in, sizeof(in), "coop input: P1 route=%d  P2 pad=%d  P3 pad=%d  P4 pad=%d",
                      g_world->P1Route(), g_world->ClonePad(0), g_world->ClonePad(1), g_world->ClonePad(2));
        Sink(nullptr, in);
    }
    const int route = g_route.exchange(-1);
    if (route >= 0) g_world->SetP1Route(route);
}

void Fiber(void*) {
    g_running.store(true);
    std::uint64_t ticks = 0;
    double accUs = 0.0, peakUs = 0.0;
    auto prev = std::chrono::steady_clock::now();
    while (g_running.load()) {
        const auto t0 = std::chrono::steady_clock::now();
        coop::WorldSnapshot s;
        s.nowMs = GetTickCount64();
        s.readyGateOpen = true;
        s.guardLatched = g_api->is_blocked() != 0;
        std::uint64_t handle = 0;
        bool inVeh = false, dead = false, faded = false;
        const bool have = g_world->ReadPlayer(handle, s.x, s.y, s.z, inVeh, dead, faded);
        s.playerHandle = handle;
        s.gameplayVisible = have && !faded;
        s.playerDead = dead;
        s.screenFaded = faded;
        s.inVehicle = inVeh;
        g_fsm->Tick(s);
        DrainIntents();
        const coop::State st = g_fsm->state();
        g_world->TickCleanup(st == coop::State::Active || st == coop::State::Idle);
        const double dt = std::chrono::duration<double>(t0 - prev).count();
        prev = t0;
        const bool menuOpen = g_menu && g_menu->IsOpen();
        g_world->TickControl(st == coop::State::Active && !menuOpen, dt);
        if (g_menu) g_menu->Render(*g_fsm, *g_world);
        const auto us = std::chrono::duration_cast<std::chrono::microseconds>(
                            std::chrono::steady_clock::now() - t0).count();
        accUs += static_cast<double>(us);
        if (us > peakUs) peakUs = static_cast<double>(us);  // explicit: no C4244
        if (++ticks % 300 == 0) {
            char line[160];
            std::snprintf(line, sizeof(line), "coop perf: state=%s players=%d tick mean_us=%.1f peak_us=%.0f",
                          coop::StateName(g_fsm->state()), g_fsm->players(), accUs / 300.0, peakUs);
            Sink(nullptr, line);
            accUs = 0.0; peakUs = 0.0;
        }
        // Draw cadence must cover EVERY present. The host renders up to 240 fps,
        // but a 16 ms fiber refills the shared draw list only ~60x/s, so ~3 of 4
        // presents saw an empty list and the menu flickered/faded. The prior art
        // yields 0 while the menu is open (story_probe.cpp main loop:
        // script_wait((... || menu.IsOpen()) ? 0 : 30)) so the fiber refills before
        // every present. Match it: 0 while the menu is open, 16 while playing.
        shvi::wait((g_menu && g_menu->IsOpen()) ? 0u : 16u);
    }
}

}  // namespace

extern "C" SHVI_PLUGIN_EXPORT int shvi_plugin_load(const shvi_api* api) {
    if (!shvi_api_compatible(api)) return SHVI_E_ABI_MISMATCH;
    g_api = api;
    shvi::api() = api;
    g_world = new coop::GameWorld();
    g_fsm = new coop::Fsm(*g_world, &Sink, nullptr);
    g_menu = new coop::menu::CoopMenu();
    api->keyboard_register(&OnKey, nullptr);
    const int rc = api->script_register(SHVI_THIS_MODULE, &Fiber, nullptr);
    if (rc != SHVI_OK) {
        api->log("coop: script_register failed");
        delete g_fsm; g_fsm = nullptr;
        delete g_world; g_world = nullptr;
        return rc;
    }
    api->log("coop: gta6_coop loaded (FSM step 2; Ctrl+7 add, Ctrl+8 remove, Ctrl+9 reunite, Ctrl+0 status)");
    return SHVI_OK;
}

extern "C" SHVI_PLUGIN_EXPORT void shvi_plugin_unload() {
    g_running.store(false);
    if (g_fsm) g_fsm->Shutdown("plugin unload");
    if (g_api) g_api->module_unregister(SHVI_THIS_MODULE);
    delete g_menu; g_menu = nullptr;
    delete g_fsm; g_fsm = nullptr;
    delete g_world; g_world = nullptr;
    g_api = nullptr;
}
