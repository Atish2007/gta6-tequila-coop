// The co-op lifecycle state machine. This is the crash-critical core of the
// plugin: docs/KNOWN-ISSUES.md proved the prior art crashed because clone work
// continued across world/player transitions. Here that is impossible by
// construction - every world-changing call goes through Gate().
//
// DESIGN RULE (non-negotiable): this header and its .cpp include NO game or SDK
// headers. Observations arrive as a WorldSnapshot value; effects leave through
// the IWorld interface. That is what lets CI test every rule without the game.
#pragma once
#include "log.hpp"

#include <cstdint>

namespace coop {

enum class State : std::uint8_t {
    Boot,             // nothing observed yet / gate closed
    WaitWorldStable,  // R1: counting visible time + world actions
    Idle,             // stable, no clones
    Spawning,         // R2: one clone in flight
    Active,           // R3: clones live
    Suspended,        // R4: transition in progress, we touch nothing
    Reuniting,        // R5: settling, then bringing clones back
    Shutdown          // R6: inert, idempotent
};

const char* StateName(State s);

struct Config {
    std::uint64_t stableVisibleMs = 60000;   // R1: continuous gameplay visibility
    int requiredActions = 2;                 // R1: deliberate world actions
    float walkActionMeters = 20.0f;          // R1: on-foot distance per action
    float driveActionMeters = 100.0f;        // R1: driven distance per action
    std::uint64_t spawnTimeoutMs = 10000;    // R2: pinned-task confirmation window
    int maxSpawnRetries = 3;                 // R2: attempts before reporting failure
    std::uint64_t respawnSettleMs = 3000;    // R5: new ped must hold this long
    std::uint64_t reuniteRetryMs = 500;      // R5: spacing between reunion attempts
    int maxReuniteAttempts = 20;             // R5: then fall back to Suspended
    float teleportDeltaMeters = 250.0f;      // R4: one-tick jump = teleport
    int maxPlayers = 4;                      // P1 + up to 3 clones
    bool autoCameraWithFirstClone = true;    // shared camera comes up with P2
};

// One tick of observed world state. Produced by the game-facing layer.
struct WorldSnapshot {
    std::uint64_t nowMs = 0;
    bool readyGateOpen = false;
    bool gameplayVisible = false;
    bool guardLatched = false;   // online/anti-cheat guard: go inert
    bool playerDead = false;
    bool screenFaded = false;
    bool inVehicle = false;
    std::uint64_t playerHandle = 0;  // 0 = none
    float x = 0.0f, y = 0.0f, z = 0.0f;
};

enum class SpawnOutcome : std::uint8_t { Pending, Confirmed, Failed };

// Effects the FSM may have on the world. Implemented against the real engine in
// main.cpp / players.cpp; implemented by a fake in the tests.
//
// Two classes of call, deliberately separated:
//   CREATIVE (BeginSpawn, ReuniteAll, RemoveSlot, CameraOn) change the world.
//            They REQUIRE Gate() and run only in Spawning/Active/Reuniting.
//   RELEASE  (AbortSpawn, SuspendAll, CameraOff, InputLegacy) only remove our
//            influence. Idempotent and allowed from ANY state - the fail-safe
//            path must never be blocked by the gate it protects.
class IWorld {
public:
    virtual ~IWorld() = default;

    // creative
    virtual SpawnOutcome BeginSpawn(int cloneIndex) = 0;
    virtual SpawnOutcome PollSpawn() = 0;
    virtual bool ReuniteAll() = 0;
    virtual void RemoveSlot(int cloneIndex) = 0;
    virtual void CameraOn() = 0;

    // release
    virtual void AbortSpawn() = 0;
    virtual void SuspendAll() = 0;
    virtual void CameraOff() = 0;
    virtual void InputLegacy() = 0;
};

class Fsm {
public:
    Fsm(IWorld& world, log::Fn sink, void* sinkUser, const Config& cfg = Config{});

    // Drive one tick. Cheap: no allocation, no engine call unless a rule fires.
    void Tick(const WorldSnapshot& s);

    // Menu intents. RequestPlayer queues (never silently dropped) while the
    // world is not yet stable; it is refused while suspended/shutdown.
    bool RequestPlayer();                 // next free slot
    // Targeted create: the menu's per-player card asks for ITS OWN slot, so P3
    // can be created while P2 is absent. -1 means "next free" (same as above).
    bool RequestPlayer(int cloneIndex);
    bool RemovePlayer(int cloneIndex);
    // Per-slot view for the menu: 0 empty, 1 spawning, 2 live.
    int slotState(int cloneIndex) const;
    bool ToggleCamera();
    bool RequestReunite();          // manual retry after an exhausted reunion
    void Shutdown(const char* reason);

    State state() const { return state_; }
    int players() const;            // live clones (P2..P4)
    int pending() const { return pending_; }
    bool cameraOn() const { return cameraOn_; }
    std::uint64_t stableCountdownMs() const;  // 0 once stable; for the menu
    int actionsDone() const { return actions_; }
    const char* lastError() const { return lastError_; }
    std::uint64_t tickCount() const { return tick_; }

private:
    enum class Slot : std::uint8_t { Empty, Spawning, Live };

    bool Gate(const char* what);            // I1: creative calls only
    void Enter(State next, const char* reason);
    void EnterSuspended(const char* reason);
    void EnterShutdown(const char* reason);
    void ResetStability();
    void TrackMovement(const WorldSnapshot& s);
    const char* DetectTransition(const WorldSnapshot& s) const;
    void StartSpawn();
    void FinishSpawn(bool ok);

    IWorld& world_;
    log::Fn sink_;
    void* sinkUser_;
    Config cfg_;

    State state_ = State::Boot;
    std::uint64_t tick_ = 0;
    Slot slots_[3] = {Slot::Empty, Slot::Empty, Slot::Empty};
    int pending_ = 0;
    int wantSlot_ = -1;   // hint: which slot the next spawn should use
    int spawnSlot_ = -1;
    int spawnTries_ = 0;
    std::uint64_t spawnStartMs_ = 0;
    bool cameraOn_ = false;
    bool cameraWasOn_ = false;

    // stability (R1)
    std::uint64_t visibleSinceMs_ = 0;
    WorldSnapshot last_{};
    int actions_ = 0;
    float walkAcc_ = 0.0f;
    float driveAcc_ = 0.0f;
    bool havePos_ = false;
    float px_ = 0.0f, py_ = 0.0f, pz_ = 0.0f;
    bool prevInVehicle_ = false;
    bool haveVehicle_ = false;

    // transition tracking (R4) / settle (R5)
    std::uint64_t knownHandle_ = 0;
    std::uint64_t settleHandle_ = 0;
    std::uint64_t settleSinceMs_ = 0;
    int reuniteTries_ = 0;
    std::uint64_t lastReuniteMs_ = 0;
    bool reuniteStarted_ = false;
    bool reunionBlocked_ = false;  // exhausted: wait for a manual retry or a new transition

    char lastError_[96] = {};
    log::RateLimiter refuseLog_{5000};
};

}  // namespace coop
