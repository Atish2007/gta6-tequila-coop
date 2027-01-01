#include "fsm.hpp"

#include <cmath>
#include <cstdio>

namespace coop {
namespace {

float Distance(float ax, float ay, float az, float bx, float by, float bz) {
    const float dx = ax - bx, dy = ay - by, dz = az - bz;
    return std::sqrt(dx * dx + dy * dy + dz * dz);
}

}  // namespace

const char* StateName(State s) {
    switch (s) {
        case State::Boot: return "BOOT";
        case State::WaitWorldStable: return "WAIT_WORLD_STABLE";
        case State::Idle: return "IDLE";
        case State::Spawning: return "SPAWNING";
        case State::Active: return "ACTIVE";
        case State::Suspended: return "SUSPENDED";
        case State::Reuniting: return "REUNITING";
        case State::Shutdown: return "SHUTDOWN";
    }
    return "?";
}

Fsm::Fsm(IWorld& world, log::Fn sink, void* sinkUser, const Config& cfg)
    : world_(world), sink_(sink), sinkUser_(sinkUser), cfg_(cfg) {
    if (cfg_.maxPlayers < 2) cfg_.maxPlayers = 2;
    if (cfg_.maxPlayers > 4) cfg_.maxPlayers = 4;
    if (cfg_.maxSpawnRetries < 1) cfg_.maxSpawnRetries = 1;
}

int Fsm::players() const {
    int n = 0;
    for (Slot s : slots_)
        if (s == Slot::Live) ++n;
    return n;
}

std::uint64_t Fsm::stableCountdownMs() const {
    if (state_ != State::Boot && state_ != State::WaitWorldStable) return 0;
    if (visibleSinceMs_ == 0) return cfg_.stableVisibleMs;
    const std::uint64_t held = last_.nowMs - visibleSinceMs_;
    return held >= cfg_.stableVisibleMs ? 0 : cfg_.stableVisibleMs - held;
}

// I2: every transition is logged with tick, both state names and the reason.
void Fsm::Enter(State next, const char* reason) {
    if (state_ == next) return;
    const State prev = state_;
    state_ = next;
    if (sink_) {
        char line[192];
        std::snprintf(line, sizeof(line), "fsm: %s -> %s (%s) tick=%llu", StateName(prev), StateName(next),
                      reason ? reason : "-", static_cast<unsigned long long>(tick_));
        sink_(sinkUser_, line);
    }
}

// I1: the single choke point for every world-CHANGING call.
bool Fsm::Gate(const char* what) {
    if (state_ == State::Spawning || state_ == State::Active || state_ == State::Reuniting) return true;
    if (sink_ && refuseLog_.Allow(last_.nowMs)) {
        char line[160];
        std::snprintf(line, sizeof(line), "fsm: refused '%s' in %s (transition guard)", what ? what : "-",
                      StateName(state_));
        sink_(sinkUser_, line);
    }
    return false;
}

void Fsm::ResetStability() {
    visibleSinceMs_ = 0;
    actions_ = 0;
    walkAcc_ = 0.0f;
    driveAcc_ = 0.0f;
    havePos_ = false;
    haveVehicle_ = false;
}

void Fsm::EnterSuspended(const char* reason) {
    if (state_ == State::Suspended) return;
    // Release only: idempotent, and must work from any state.
    if (spawnSlot_ >= 0) {
        world_.AbortSpawn();
        slots_[spawnSlot_] = Slot::Empty;
        spawnSlot_ = -1;
    }
    if (cameraOn_) cameraWasOn_ = true;  // remember intent across re-suspends
    world_.SuspendAll();
    world_.CameraOff();
    cameraOn_ = false;
    reuniteTries_ = 0;
    reuniteStarted_ = false;
    reunionBlocked_ = false;
    Enter(State::Suspended, reason);
}

void Fsm::EnterShutdown(const char* reason) {
    if (state_ == State::Shutdown) return;
    world_.AbortSpawn();
    world_.SuspendAll();
    world_.CameraOff();
    world_.InputLegacy();
    for (Slot& s : slots_) s = Slot::Empty;
    spawnSlot_ = -1;
    pending_ = 0;
    cameraOn_ = false;
    cameraWasOn_ = false;
    Enter(State::Shutdown, reason);
}

const char* Fsm::DetectTransition(const WorldSnapshot& s) const {
    if (!s.gameplayVisible) return "gameplay not visible";
    if (s.playerDead) return "player died";
    if (s.screenFaded) return "screen faded";
    if (knownHandle_ != 0 && s.playerHandle != 0 && s.playerHandle != knownHandle_) return "player ped changed";
    if (havePos_ && Distance(px_, py_, pz_, s.x, s.y, s.z) > cfg_.teleportDeltaMeters) return "teleport";
    return nullptr;
}

void Fsm::TrackMovement(const WorldSnapshot& s) {
    if (havePos_) {
        const float d = Distance(px_, py_, pz_, s.x, s.y, s.z);
        if (d <= cfg_.teleportDeltaMeters) {  // a jump is a transition, not exercise
            if (s.inVehicle) {
                driveAcc_ += d;
                if (driveAcc_ >= cfg_.driveActionMeters) { driveAcc_ = 0.0f; ++actions_; }
            } else {
                walkAcc_ += d;
                if (walkAcc_ >= cfg_.walkActionMeters) { walkAcc_ = 0.0f; ++actions_; }
            }
        }
    }
    if (haveVehicle_ && s.inVehicle != prevInVehicle_) ++actions_;
    if (actions_ > cfg_.requiredActions) actions_ = cfg_.requiredActions;
}

void Fsm::FinishSpawn(bool ok) {
    const int idx = spawnSlot_;
    spawnSlot_ = -1;
    if (ok) {
        slots_[idx] = Slot::Live;
        lastError_[0] = '\0';
        Enter(State::Active, "clone ready");
        if (sink_) {
            char line[96];
            std::snprintf(line, sizeof(line), "fsm: P%d ready (players=%d)", idx + 2, players());
            sink_(sinkUser_, line);
        }
        if (cfg_.autoCameraWithFirstClone && !cameraOn_ && players() == 1 && Gate("camera on")) {
            world_.CameraOn();
            cameraOn_ = true;
        }
    } else {
        slots_[idx] = Slot::Empty;
        std::snprintf(lastError_, sizeof(lastError_), "P%d spawn failed after %d attempts", idx + 2, spawnTries_);
        if (sink_) sink_(sinkUser_, lastError_);
        Enter(players() > 0 ? State::Active : State::Idle, "spawn failed");
    }
}

void Fsm::StartSpawn() {
    int idx = -1;
    if (wantSlot_ >= 0 && wantSlot_ <= 2 && slots_[wantSlot_] == Slot::Empty) idx = wantSlot_;
    wantSlot_ = -1;
    if (idx < 0) {
        for (int i = 0; i < 3; ++i)
            if (slots_[i] == Slot::Empty) { idx = i; break; }
    }
    if (idx < 0) { pending_ = 0; return; }
    --pending_;
    spawnSlot_ = idx;
    slots_[idx] = Slot::Spawning;
    spawnTries_ = 1;
    spawnStartMs_ = last_.nowMs;
    Enter(State::Spawning, "spawn requested");
    SpawnOutcome cur = Gate("spawn") ? world_.BeginSpawn(idx) : SpawnOutcome::Failed;
    // Bounded: every failure increments spawnTries_, so this terminates.
    for (;;) {
        if (cur == SpawnOutcome::Confirmed) { FinishSpawn(true); return; }
        if (cur == SpawnOutcome::Pending) return;
        world_.AbortSpawn();
        if (spawnTries_ >= cfg_.maxSpawnRetries) { FinishSpawn(false); return; }
        ++spawnTries_;
        spawnStartMs_ = last_.nowMs;
        cur = Gate("spawn retry") ? world_.BeginSpawn(idx) : SpawnOutcome::Failed;
    }
}

void Fsm::Tick(const WorldSnapshot& s) {
    ++tick_;
    last_ = s;
    if (state_ == State::Shutdown) return;  // R6: inert and idempotent
    if (s.guardLatched) { EnterShutdown("guard latched"); return; }

    // R4: transitions win over everything else, in the same tick.
    if (state_ == State::Idle || state_ == State::Spawning || state_ == State::Active ||
        state_ == State::Reuniting) {
        if (const char* why = DetectTransition(s)) {
            EnterSuspended(why);
            knownHandle_ = s.playerHandle;
            px_ = s.x; py_ = s.y; pz_ = s.z; havePos_ = true;
            prevInVehicle_ = s.inVehicle; haveVehicle_ = true;
            return;
        }
    }

    switch (state_) {
        case State::Boot:
        case State::WaitWorldStable: {
            if (!s.readyGateOpen || !s.gameplayVisible) {
                // A brief fade or a closed gate must NOT restart the stability
                // clock: the game fades in/out during normal play (interiors,
                // missions, camera cuts). Only the FIRST visible frame starts the
                // clock; from then it runs monotonically. Resetting on every fade
                // starved early spawn requests (they never reached 60 s).
                if (state_ == State::WaitWorldStable) break;
                ResetStability();
                Enter(State::Boot, "world not ready");
                break;
            }
            if (state_ == State::Boot) {
                Enter(State::WaitWorldStable, "gate open, gameplay visible");
                visibleSinceMs_ = s.nowMs;
                havePos_ = false;
                haveVehicle_ = false;
            }
            TrackMovement(s);
            if (s.nowMs - visibleSinceMs_ >= cfg_.stableVisibleMs && actions_ >= cfg_.requiredActions)
                Enter(State::Idle, "world stable");
            break;
        }
        case State::Idle:
            if (pending_ > 0) StartSpawn();
            break;
        case State::Spawning: {
            SpawnOutcome o = SpawnOutcome::Pending;
            if (s.nowMs - spawnStartMs_ > cfg_.spawnTimeoutMs) {
                world_.AbortSpawn();
                if (spawnTries_ >= cfg_.maxSpawnRetries) { FinishSpawn(false); break; }
                ++spawnTries_;
                spawnStartMs_ = s.nowMs;
                o = Gate("spawn retry") ? world_.BeginSpawn(spawnSlot_) : SpawnOutcome::Failed;
            } else {
                o = world_.PollSpawn();
                if (o == SpawnOutcome::Failed) {
                    world_.AbortSpawn();
                    if (spawnTries_ >= cfg_.maxSpawnRetries) { FinishSpawn(false); break; }
                    ++spawnTries_;
                    spawnStartMs_ = s.nowMs;
                    o = Gate("spawn retry") ? world_.BeginSpawn(spawnSlot_) : SpawnOutcome::Failed;
                }
            }
            if (o == SpawnOutcome::Confirmed) FinishSpawn(true);
            else if (o == SpawnOutcome::Failed) {
                world_.AbortSpawn();
                if (spawnTries_ >= cfg_.maxSpawnRetries) FinishSpawn(false);
            }
            break;
        }
        case State::Active:
            if (pending_ > 0) StartSpawn();
            break;
        case State::Suspended:
            // R5: wait for a visible, living, unfaded world before settling.
            if (!reunionBlocked_ && s.gameplayVisible && !s.playerDead && !s.screenFaded && s.playerHandle != 0) {
                settleHandle_ = s.playerHandle;
                settleSinceMs_ = s.nowMs;
                reuniteTries_ = 0;
                reuniteStarted_ = false;
                Enter(State::Reuniting, "world visible again");
            }
            break;
        case State::Reuniting: {
            if (s.playerHandle != settleHandle_) { settleHandle_ = s.playerHandle; settleSinceMs_ = s.nowMs; break; }
            if (s.nowMs - settleSinceMs_ < cfg_.respawnSettleMs) break;
            if (reuniteStarted_ && s.nowMs - lastReuniteMs_ < cfg_.reuniteRetryMs) break;
            reuniteStarted_ = true;
            lastReuniteMs_ = s.nowMs;
            ++reuniteTries_;
            if (Gate("reunite") && world_.ReuniteAll()) {
                lastError_[0] = '\0';
                if (cameraWasOn_ && players() > 0 && Gate("camera restore")) { world_.CameraOn(); cameraOn_ = true; }
                cameraWasOn_ = false;
                reunionBlocked_ = false;
                Enter(players() > 0 ? State::Active : State::Idle, "reunited");
            } else if (reuniteTries_ >= cfg_.maxReuniteAttempts) {
                std::snprintf(lastError_, sizeof(lastError_), "reunion failed after %d attempts", reuniteTries_);
                if (sink_) sink_(sinkUser_, lastError_);
                EnterSuspended("reunion attempts exhausted");
                reunionBlocked_ = true;  // never hammer the engine: wait for a manual retry
            }
            break;
        }
        case State::Shutdown:
            break;
    }

    knownHandle_ = s.playerHandle;
    px_ = s.x; py_ = s.y; pz_ = s.z; havePos_ = true;
    prevInVehicle_ = s.inVehicle; haveVehicle_ = true;
}

bool Fsm::RequestPlayer() { return RequestPlayer(-1); }

bool Fsm::RequestPlayer(int cloneIndex) {
    if (state_ == State::Shutdown || state_ == State::Suspended || state_ == State::Reuniting) return false;
    if (cloneIndex >= 0) {
        if (cloneIndex > 2) return false;
        if (slots_[cloneIndex] != Slot::Empty) return false;  // already live/creating
    }
    const int inFlight = (spawnSlot_ >= 0) ? 1 : 0;
    if (players() + inFlight + pending_ >= cfg_.maxPlayers - 1) return false;
    ++pending_;
    // A targeted request wins for the NEXT spawn; if several are queued the last
    // hint is used first and the rest fall back to the lowest free slot, so every
    // queued request still gets created (order may differ, none is lost).
    if (cloneIndex >= 0) wantSlot_ = cloneIndex;
    if (sink_) {
        char line[96];
        std::snprintf(line, sizeof(line), "fsm: spawn queued (pending=%d, countdown=%llums)", pending_,
                      static_cast<unsigned long long>(stableCountdownMs()));
        sink_(sinkUser_, line);
    }
    return true;
}

int Fsm::slotState(int cloneIndex) const {
    if (cloneIndex < 0 || cloneIndex > 2) return 0;
    switch (slots_[cloneIndex]) {
        case Slot::Spawning: return 1;
        case Slot::Live: return 2;
        default: return 0;
    }
}

bool Fsm::RemovePlayer(int cloneIndex) {
    if (cloneIndex < 0 || cloneIndex > 2) return false;
    if (slots_[cloneIndex] != Slot::Live) return false;
    if (!Gate("remove")) return false;
    world_.RemoveSlot(cloneIndex);
    slots_[cloneIndex] = Slot::Empty;
    if (players() == 0) {
        world_.CameraOff();
        cameraOn_ = false;
        Enter(State::Idle, "last clone removed");
    }
    return true;
}

bool Fsm::ToggleCamera() {
    if (state_ != State::Active || players() == 0) return false;
    if (!Gate("camera toggle")) return false;
    cameraOn_ = !cameraOn_;
    if (cameraOn_) world_.CameraOn();
    else world_.CameraOff();
    return true;
}

bool Fsm::RequestReunite() {
    if (state_ == State::Active) {
        if (!Gate("manual reunite")) return false;
        return world_.ReuniteAll();
    }
    if (state_ != State::Suspended) return false;
    if (!last_.gameplayVisible || last_.playerDead || last_.screenFaded || last_.playerHandle == 0) return false;
    settleHandle_ = last_.playerHandle;
    settleSinceMs_ = last_.nowMs;
    reuniteTries_ = 0;
    reuniteStarted_ = false;
    reunionBlocked_ = false;
    Enter(State::Reuniting, "manual reunite");
    return true;
}

void Fsm::Shutdown(const char* reason) { EnterShutdown(reason); }

}  // namespace coop
