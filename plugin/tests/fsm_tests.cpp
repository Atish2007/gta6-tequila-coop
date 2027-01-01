// Deterministic tests for the co-op lifecycle FSM. No game, no SDK, no GPU.
// Every rule R1..R6 and invariant I1/I2 from docs/PLUGIN-V1-SPEC.md is asserted
// here, including the two crash triggers the prior art shipped with.
#include "fsm.hpp"
#include "log.hpp"

#include <cstdio>
#include <string>
#include <vector>

namespace {

int g_failed = 0;
int g_checks = 0;
#define CHECK(c)                                                                           \
    do {                                                                                   \
        ++g_checks;                                                                        \
        if (!(c)) { ++g_failed; std::printf("  FAIL %s:%d: %s\n", __FILE__, __LINE__, #c); } \
    } while (0)

using coop::SpawnOutcome;
using coop::State;

struct FakeWorld : coop::IWorld {
    int beginSpawn = 0, pollSpawn = 0, abortSpawn = 0, suspendAll = 0;
    int cameraOn = 0, cameraOff = 0, inputLegacy = 0, removeSlot = 0, reunite = 0;
    SpawnOutcome beginResult = SpawnOutcome::Pending;
    SpawnOutcome pollResult = SpawnOutcome::Pending;
    bool reuniteOk = true;

    SpawnOutcome BeginSpawn(int) override { ++beginSpawn; return beginResult; }
    SpawnOutcome PollSpawn() override { ++pollSpawn; return pollResult; }
    bool ReuniteAll() override { ++reunite; return reuniteOk; }
    void RemoveSlot(int) override { ++removeSlot; }
    void CameraOn() override { ++cameraOn; }
    void AbortSpawn() override { ++abortSpawn; }
    void SuspendAll() override { ++suspendAll; }
    void CameraOff() override { ++cameraOff; }
    void InputLegacy() override { ++inputLegacy; }

    int creative() const { return beginSpawn + reunite + removeSlot + cameraOn; }
};

void Sink(void* user, const char* line) {
    static_cast<std::vector<std::string>*>(user)->emplace_back(line);
}

struct Harness {
    FakeWorld w;
    std::vector<std::string> logs;
    coop::Config cfg;
    coop::Fsm fsm;
    coop::WorldSnapshot s;

    explicit Harness(coop::Config c = coop::Config{}) : cfg(c), fsm(w, &Sink, &logs, cfg) {
        s.nowMs = 0;
        s.readyGateOpen = true;
        s.gameplayVisible = true;
        s.playerHandle = 100;
    }

    void Step(std::uint64_t dt = 1000) { s.nowMs += dt; fsm.Tick(s); }

    void BecomeStable() {
        Step();  // the first observation only establishes the position baseline
        for (int i = 0; i < 2; ++i) { s.x += 25.0f; Step(); }
        while (s.nowMs < cfg.stableVisibleMs + 2000) Step();
    }

    void StableWithOneClone() {
        BecomeStable();
        w.beginResult = SpawnOutcome::Confirmed;
        CHECK(fsm.RequestPlayer());
        Step();
    }

    bool Logged(const char* needle) const {
        for (const auto& l : logs)
            if (l.find(needle) != std::string::npos) return true;
        return false;
    }
};

void TestEarlySpawnIsQueuedNotExecuted() {
    std::printf("R1 early spawn queued\n");
    Harness h;
    h.Step();
    CHECK(h.fsm.state() == State::WaitWorldStable);
    CHECK(h.fsm.RequestPlayer());
    CHECK(h.fsm.pending() == 1);
    for (int i = 0; i < 10; ++i) h.Step();
    CHECK(h.w.beginSpawn == 0);  // trigger A cannot happen
    CHECK(h.fsm.stableCountdownMs() > 0);
    CHECK(h.fsm.players() == 0);
}

void TestStabilityNeedsTimeAndActions() {
    std::printf("R1 time AND actions\n");
    Harness h;
    h.Step();
    while (h.s.nowMs < 70000) h.Step();
    CHECK(h.fsm.state() == State::WaitWorldStable);
    CHECK(h.fsm.actionsDone() == 0);
    h.s.x += 25.0f; h.Step();
    CHECK(h.fsm.state() == State::WaitWorldStable);
    h.s.x += 25.0f; h.Step();
    CHECK(h.fsm.state() == State::Idle);
}

void TestVisibilityLossResetsStability() {
    std::printf("R1 brief fade keeps stability clock\n");
    Harness h;
    h.Step();                              // enter WAIT_WORLD_STABLE
    h.s.x += 25.0f; h.Step();              // action 1
    h.s.x += 25.0f; h.Step();              // action 2
    while (h.s.nowMs < 50000) h.Step();
    const auto before = h.fsm.stableCountdownMs();
    h.s.gameplayVisible = false; h.Step();  // a brief fade must NOT reset the clock
    CHECK(h.fsm.state() == State::WaitWorldStable);
    CHECK(h.fsm.actionsDone() == 2);
    h.s.gameplayVisible = true; h.Step();
    CHECK(h.fsm.stableCountdownMs() <= before);   // clock kept running through the fade
    while (h.s.nowMs < 62000) h.Step();
    CHECK(h.fsm.state() == State::Idle);          // reached stable despite the fade
}

void TestVehicleAndDrivingCountAsActions() {
    std::printf("R1 vehicle + drive actions\n");
    Harness h;
    h.Step();
    h.s.inVehicle = true; h.Step();
    CHECK(h.fsm.actionsDone() == 1);
    h.s.x += 120.0f; h.Step();
    CHECK(h.fsm.actionsDone() == 2);
    h.s.inVehicle = false; h.Step();
    while (h.s.nowMs < 62000) h.Step();
    CHECK(h.fsm.state() == State::Idle);
}

void TestSpawnConfirmAndAutoCamera() {
    std::printf("R2 confirm + auto camera\n");
    Harness h;
    h.BecomeStable();
    h.w.beginResult = SpawnOutcome::Confirmed;
    CHECK(h.fsm.RequestPlayer());
    h.Step();
    CHECK(h.fsm.state() == State::Active);
    CHECK(h.fsm.players() == 1);
    CHECK(h.w.cameraOn == 1);
    CHECK(h.fsm.cameraOn());
}

void TestSpawnTimeoutRetriesThenFailsCleanly() {
    std::printf("R2 timeout -> retries -> clean failure\n");
    Harness h;
    h.BecomeStable();
    CHECK(h.fsm.RequestPlayer());
    h.Step();
    CHECK(h.fsm.state() == State::Spawning);
    for (int i = 0; i < 40; ++i) h.Step(1000);
    CHECK(h.fsm.state() == State::Idle);
    CHECK(h.fsm.players() == 0);
    CHECK(h.fsm.pending() == 0);
    CHECK(h.w.beginSpawn == h.cfg.maxSpawnRetries);
    CHECK(h.w.abortSpawn >= h.cfg.maxSpawnRetries);
    CHECK(std::string(h.fsm.lastError()).find("spawn failed") != std::string::npos);
}

void TestMaxPlayersCap() {
    std::printf("R2 player cap\n");
    Harness h;
    h.StableWithOneClone();
    CHECK(h.fsm.RequestPlayer()); h.Step();
    CHECK(h.fsm.RequestPlayer()); h.Step();
    CHECK(h.fsm.players() == 3);
    CHECK(!h.fsm.RequestPlayer());
}

void TestEveryTransitionTriggerSuspendsImmediately() {
    std::printf("R4 all triggers\n");
    struct Case { const char* name; void (*apply)(coop::WorldSnapshot&); };
    const Case cases[] = {
        {"death", [](coop::WorldSnapshot& s) { s.playerDead = true; }},
        {"fade", [](coop::WorldSnapshot& s) { s.screenFaded = true; }},
        {"visibility", [](coop::WorldSnapshot& s) { s.gameplayVisible = false; }},
        {"ped change", [](coop::WorldSnapshot& s) { s.playerHandle = 999; }},
        {"teleport", [](coop::WorldSnapshot& s) { s.x += 5000.0f; }},
    };
    for (const auto& c : cases) {
        Harness h;
        h.StableWithOneClone();
        const int creativeBefore = h.w.creative();
        const int suspendBefore = h.w.suspendAll;
        c.apply(h.s);
        h.Step(16);
        CHECK(h.fsm.state() == State::Suspended);
        CHECK(h.w.suspendAll == suspendBefore + 1);
        CHECK(h.w.cameraOff >= 1);
        CHECK(h.w.creative() == creativeBefore);
        CHECK(!h.fsm.cameraOn());
    }
}

void TestSuspendedBlocksAllCreativeWork() {
    std::printf("R4/I1 suspended is inert\n");
    Harness h;
    h.StableWithOneClone();
    h.s.playerDead = true; h.Step();
    CHECK(h.fsm.state() == State::Suspended);
    const int creativeBefore = h.w.creative();
    CHECK(!h.fsm.RequestPlayer());
    CHECK(!h.fsm.RemovePlayer(0));
    CHECK(!h.fsm.ToggleCamera());
    for (int i = 0; i < 30; ++i) h.Step();
    CHECK(h.w.creative() == creativeBefore);
    CHECK(h.fsm.state() == State::Suspended);
}

void TestSpawnNeverStartsDuringTransition() {
    std::printf("R4 queued spawn cannot fire mid-transition\n");
    Harness h;
    h.BecomeStable();
    h.w.beginResult = SpawnOutcome::Confirmed;
    CHECK(h.fsm.RequestPlayer());
    h.s.screenFaded = true;
    h.Step();
    CHECK(h.w.beginSpawn == 0);
    CHECK(h.fsm.state() == State::Suspended);
    CHECK(h.fsm.pending() == 1);
}

void TestReunionWaitsForSettleThenRestoresCamera() {
    std::printf("R5 settle then reunite\n");
    Harness h;
    h.StableWithOneClone();
    h.s.playerDead = true; h.Step();
    CHECK(h.fsm.state() == State::Suspended);
    h.s.playerDead = false; h.s.playerHandle = 200; h.Step();
    CHECK(h.fsm.state() == State::Reuniting);
    const int before = h.w.reunite;
    h.Step(1000);
    CHECK(h.w.reunite == before);
    h.Step(2500);
    CHECK(h.w.reunite == before + 1);
    CHECK(h.fsm.state() == State::Active);
    CHECK(h.fsm.players() == 1);
    CHECK(h.fsm.cameraOn());
}

void TestRapidDoubleTransition() {
    std::printf("R5 rapid double transition\n");
    Harness h;
    h.StableWithOneClone();
    h.s.playerDead = true; h.Step();
    h.s.playerDead = false; h.s.playerHandle = 200; h.Step();
    CHECK(h.fsm.state() == State::Reuniting);
    h.s.playerHandle = 300; h.Step();
    CHECK(h.fsm.state() == State::Suspended);
    h.Step();
    CHECK(h.fsm.state() == State::Reuniting);
    h.Step(4000);
    CHECK(h.fsm.state() == State::Active);
}

void TestReunionExhaustionThenManualRetry() {
    std::printf("R5 exhaustion + manual retry\n");
    Harness h;
    h.StableWithOneClone();
    h.w.reuniteOk = false;
    h.s.playerDead = true; h.Step();
    h.s.playerDead = false; h.s.playerHandle = 200; h.Step();
    for (int i = 0; i < 80; ++i) h.Step(500);
    CHECK(h.fsm.state() == State::Suspended);
    CHECK(h.w.reunite == h.cfg.maxReuniteAttempts);
    CHECK(std::string(h.fsm.lastError()).find("reunion failed") != std::string::npos);
    h.w.reuniteOk = true;
    CHECK(h.fsm.RequestReunite());
    h.Step(4000);
    CHECK(h.fsm.state() == State::Active);
}

void TestShutdownFromEveryStateIsIdempotent() {
    std::printf("R6 shutdown\n");
    const State targets[] = {State::Boot, State::WaitWorldStable, State::Idle, State::Active, State::Suspended};
    for (State t : targets) {
        Harness h;
        if (t == State::Boot) { h.s.readyGateOpen = false; h.Step(); }
        else if (t == State::WaitWorldStable) { h.Step(); }
        else if (t == State::Idle) { h.BecomeStable(); }
        else if (t == State::Active) { h.StableWithOneClone(); }
        else { h.StableWithOneClone(); h.s.playerDead = true; h.Step(); }
        CHECK(h.fsm.state() == t);
        h.fsm.Shutdown("test");
        CHECK(h.fsm.state() == State::Shutdown);
        CHECK(h.w.inputLegacy == 1);
        CHECK(h.w.cameraOff >= 1);
        const int suspendAfter = h.w.suspendAll;
        const int creativeAfter = h.w.creative();
        h.fsm.Shutdown("again");
        for (int i = 0; i < 5; ++i) h.Step();
        CHECK(h.w.suspendAll == suspendAfter);
        CHECK(h.w.creative() == creativeAfter);
        CHECK(!h.fsm.RequestPlayer());
    }
}

void TestGuardLatchShutsDown() {
    std::printf("R6 guard latch\n");
    Harness h;
    h.StableWithOneClone();
    h.s.guardLatched = true; h.Step();
    CHECK(h.fsm.state() == State::Shutdown);
    CHECK(h.w.inputLegacy == 1);
}

void TestGateRefusesOutsideAllowedStates() {
    std::printf("I1 gate\n");
    Harness h;
    h.Step();
    CHECK(!h.fsm.RemovePlayer(0));
    CHECK(!h.fsm.ToggleCamera());
    CHECK(!h.fsm.RequestReunite());
    CHECK(h.w.creative() == 0);
    h.BecomeStable();
    CHECK(!h.fsm.ToggleCamera());
    CHECK(h.w.cameraOn == 0);
}

void TestTransitionsAreLogged() {
    std::printf("I2 logging\n");
    Harness h;
    h.StableWithOneClone();
    CHECK(h.Logged("BOOT -> WAIT_WORLD_STABLE"));
    CHECK(h.Logged("WAIT_WORLD_STABLE -> IDLE"));
    CHECK(h.Logged("IDLE -> SPAWNING"));
    CHECK(h.Logged("SPAWNING -> ACTIVE"));
    CHECK(h.Logged("tick="));
}

void TestRemoveLastCloneReleasesCamera() {
    std::printf("remove last clone\n");
    Harness h;
    h.StableWithOneClone();
    CHECK(h.fsm.RemovePlayer(0));
    CHECK(h.fsm.players() == 0);
    CHECK(!h.fsm.cameraOn());
    CHECK(h.fsm.state() == State::Idle);
}

void TestTargetedSlotCreate() {
    std::printf("targeted slot create (P3 while P2 empty)\n");
    Harness h;
    h.StableWithOneClone();
    CHECK(h.fsm.RemovePlayer(0));            // back to Idle, all slots empty
    CHECK(h.fsm.slotState(0) == 0);
    CHECK(h.fsm.RequestPlayer(2));           // ask for P4's clone slot (index 2)
    h.Step();                               // the queued request starts on a tick
    CHECK(h.fsm.slotState(2) == 2);          // created in the REQUESTED slot
    CHECK(h.fsm.slotState(0) == 0);          // P2 still absent
    CHECK(h.fsm.players() == 1);
    CHECK(!h.fsm.RequestPlayer(2));          // refuses a slot that already exists
    CHECK(h.fsm.RequestPlayer(0));           // and P2 can be added afterwards
    h.Step();
    CHECK(h.fsm.slotState(0) == 2);
    CHECK(h.fsm.players() == 2);
}

void TestRateLimiter() {
    std::printf("log rate limiter\n");
    coop::log::RateLimiter r(1000);
    CHECK(r.Allow(0));
    CHECK(!r.Allow(500));
    CHECK(!r.Allow(900));
    CHECK(r.Suppressed() == 2);
    CHECK(r.Allow(1000));
    CHECK(r.Suppressed() == 0);
    r.Reset();
    CHECK(r.Allow(0));
}

}  // namespace

int main() {
    TestEarlySpawnIsQueuedNotExecuted();
    TestStabilityNeedsTimeAndActions();
    TestVisibilityLossResetsStability();
    TestVehicleAndDrivingCountAsActions();
    TestSpawnConfirmAndAutoCamera();
    TestSpawnTimeoutRetriesThenFailsCleanly();
    TestMaxPlayersCap();
    TestEveryTransitionTriggerSuspendsImmediately();
    TestSuspendedBlocksAllCreativeWork();
    TestSpawnNeverStartsDuringTransition();
    TestReunionWaitsForSettleThenRestoresCamera();
    TestRapidDoubleTransition();
    TestReunionExhaustionThenManualRetry();
    TestShutdownFromEveryStateIsIdempotent();
    TestGuardLatchShutsDown();
    TestGateRefusesOutsideAllowedStates();
    TestTransitionsAreLogged();
    TestRemoveLastCloneReleasesCamera();
    TestTargetedSlotCreate();
    TestRateLimiter();
    std::printf("\n%d checks, %d failed\n", g_checks, g_failed);
    return g_failed == 0 ? 0 : 1;
}
