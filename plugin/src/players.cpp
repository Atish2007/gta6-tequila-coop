#include "players.hpp"
#include "input.hpp"

#include "trainer.hpp"  // SDK sample: brings shvi.hpp + nativedb (namespace A) + ui

#include <shvi/shvi.hpp>

#include <chrono>
#include <cmath>
#include <cstdio>
#include <memory>

namespace coop {
namespace {

using Ref = shvi_entity_ref;
using Vec3 = shvi::nativedb::Vec3;
// Per-translation-unit alias: trainer.hpp scopes its own A inside namespace trainer,
// so each .cpp that calls natives must declare its own (story_probe.cpp does the same).
namespace A = shvi::nativedb::all;

bool Valid(const Ref& r) { return r.lo != 0 || r.hi != 0; }
bool Same(const Ref& a, const Ref& b) { return a.lo == b.lo && a.hi == b.hi; }
bool Finite(const Vec3& v) { return std::isfinite(v.x) && std::isfinite(v.y) && std::isfinite(v.z); }
bool Dispatched() { return shvi::api() && shvi::api()->native_call_succeeded() != 0; }

void Log(const char* m) {
    if (shvi::api() && shvi::api()->log) shvi::api()->log(m);
}

std::uint64_t NowMs() {
    return static_cast<std::uint64_t>(std::chrono::duration_cast<std::chrono::milliseconds>(
        std::chrono::steady_clock::now().time_since_epoch()).count());
}

float Clampf(float v, float lo, float hi) { return v < lo ? lo : (v > hi ? hi : v); }

float WrapRad(float r) {
    constexpr float kTwoPi = 6.28318530718f;
    r = std::fmod(r, kTwoPi);
    if (r < 0.0f) r += kTwoPi;
    return r;
}

float AngleDiff(float a, float b) {
    constexpr float kPi = 3.14159265359f, kTwoPi = 6.28318530718f;
    return std::fabs(std::fmod(a - b + kPi * 3.0f, kTwoPi) - kPi);
}

Vec3 SpotNearPlayer(Ref player, int cloneIdx) {
    Vec3 pos = A::GET_ENTITY_COORDS(player, true);
    if (!Dispatched() || !Finite(pos)) return Vec3{NAN, NAN, NAN, 0.0f};
    float fx = 1.0f, fy = 0.0f;
    if (shvi::native_exists("GET_ENTITY_FORWARD_VECTOR")) {
        Vec3 fwd = A::GET_ENTITY_FORWARD_VECTOR(player);
        float len = std::hypot(fwd.x, fwd.y);
        if (Dispatched() && Finite(fwd) && len > 0.001f) { fx = fwd.x / len; fy = fwd.y / len; }
    }
    float rx = fy, ry = -fx;
    float side = (cloneIdx == 0) ? 0.0f : ((cloneIdx == 1) ? 1.6f : -1.6f);
    pos.x += fx * 2.5f + rx * side;
    pos.y += fy * 2.5f + ry * side;
    return pos;
}

trainer::Trainer::ScriptCall CloneCreation(int slot, trainer::Trainer::ScriptCall call) {
    return [slot, call](std::uint32_t program, std::uint32_t offset, const std::uint64_t* args,
                        std::uint32_t count, std::uint64_t* result, std::uint32_t results) -> int {
        if (program != 0x48391B87u || offset != 0x18247u)
            return call(program, offset, args, count, result, results);
        std::uint64_t request[13] = {};
        if (!args || count != 13 || slot < 0 || slot > 2) return SHVI_E_INVALID_ARG;
        const Ref player = A::PLAYER_PED_ID();
        if (!Dispatched() || !Valid(player)) return SHVI_E_NOT_READY;
        const Vec3 target = SpotNearPlayer(player, slot);
        if (!Finite(target)) return SHVI_E_NOT_READY;
        for (std::uint32_t i = 0; i < 13; ++i) request[i] = args[i];
        request[1] = shvi_f2u(target.x) | (shvi_f2u(target.y) << 32);
        request[2] = shvi_f2u(target.z);
        return call(program, offset, request, count, result, results);
    };
}

}  // namespace

struct GameWorld::Impl {
    std::unique_ptr<trainer::Trainer> inflight[3];
    Ref live[3] = {};
    int spawnIdx = -1;
    struct Removal {
        Ref actor{};
        int attempts = 0;
        int contextMisses = 0;
        int ownerMisses = 0;
        bool prepared = false;
        bool claimed = false;
        bool diagLogged = false;
        std::uint64_t startMs = 0;
        std::uint64_t nextAttemptMs = 0;
    };
    Removal removals[3];
    struct Control {
        int pad = -1;
        int padOverride = -1;  // menu override: -1 auto, 0..3 fixed pad
        bool wasMoving = false;
        bool prevL3 = false;   // L3 rising edge advances the gait
        bool gaitPending = false;  // latched so a press while standing is not lost
        int gaitMode = 1;      // 1 walk, 2 run, 3 sprint
        std::uint16_t lastButtons = 0xFFFFu;  // diagnostic: log the raw mask on change
        std::uint64_t stopSinceMs = 0;  // stop hysteresis
        int taskGait = 0;               // gait the current walk task was issued for
        std::uint64_t lastTaskLogMs = 0;
        std::uint64_t lastMoveLogMs = 0;
        float diagX = 0.0f, diagY = 0.0f;
        float holdLx = 0.0f, holdLy = 0.0f;
        std::uint64_t lastGoodStickMs = 0;
        std::uint64_t lastHoldLogMs = 0;
        float lastHdg = -10.0f;
        float lastPace = 0.0f;
        float smoothedPace = 0.0f;
        std::uint64_t lastTaskMs = 0;
        int lastGait = 0;  // 1 walk, 2 run, 3 sprint (logged on change)
    };
    Control ctrl[3];
    int p1Route = 0;
    int loggedPads[3] = {-2, -2, -2};
    std::uint64_t lastAiLockMs = 0;
    std::uint64_t lastBasisLogMs = 0;
    bool bridgeWarned = false;
    void ResetInflight(int i) { if (i >= 0 && i < 3) inflight[i].reset(); }
};

GameWorld::GameWorld() : p_(new Impl) {}
GameWorld::~GameWorld() { delete p_; }

int GameWorld::liveClones() const {
    int n = 0;
    for (const Ref& r : p_->live) if (Valid(r)) ++n;
    return n;
}

SpawnOutcome GameWorld::BeginSpawn(int cloneIndex) {
    if (cloneIndex < 0 || cloneIndex > 2) return SpawnOutcome::Failed;
    const shvi_api* api = shvi::api();
    if (!api || !SHVI_API_HAS(api, script_object_pin) || !SHVI_API_HAS(api, script_function_call)) {
        Log("coop: spawn needs task pins + script_function_call (ABI 1.6/1.7)");
        return SpawnOutcome::Failed;
    }
    p_->inflight[cloneIndex] = std::make_unique<trainer::Trainer>();
    auto& t = *p_->inflight[cloneIndex];
    t.SetScriptCall([] { return shvi::api() && SHVI_API_HAS(shvi::api(), script_function_call); },
                    CloneCreation(cloneIndex, shvi::script_function_call));
    t.settings.requireSpawnTaskResult = true;
    t.settings.allowExperimental = true;
    t.settings.showStatus = false;
    t.Refresh();
    t.Tick();
    auto* feat = t.Find("spawn.clone");
    if (!feat || !t.Activate(*feat)) {
        Log("coop: spawn.clone unavailable in this build");
        p_->ResetInflight(cloneIndex);
        return SpawnOutcome::Failed;
    }
    p_->spawnIdx = cloneIndex;
    return SpawnOutcome::Pending;
}

SpawnOutcome GameWorld::PollSpawn() {
    const int i = p_->spawnIdx;
    if (i < 0 || !p_->inflight[i]) return SpawnOutcome::Failed;
    auto& t = *p_->inflight[i];
    if (t.SpawnPinLost()) { p_->ResetInflight(i); p_->spawnIdx = -1; return SpawnOutcome::Failed; }
    t.Tick();
    const Ref confirmed = t.ConfirmedSpawn();
    if (Valid(confirmed)) {
        const Ref player = A::PLAYER_PED_ID();
        const bool playerChecked = Dispatched();
        const bool exists = A::DOES_ENTITY_EXIST(confirmed);
        if (!Dispatched() || !playerChecked) return SpawnOutcome::Pending;
        if (!exists || Same(confirmed, player)) {
            Log("coop: clone identity check failed");
            p_->ResetInflight(i); p_->spawnIdx = -1;
            return SpawnOutcome::Failed;
        }
        p_->live[i] = confirmed;
        p_->ResetInflight(i);
        p_->spawnIdx = -1;
        char line[80];
        std::snprintf(line, sizeof(line), "coop: P%d actor confirmed", i + 2);
        Log(line);
        return SpawnOutcome::Confirmed;
    }
    if (!t.SpawnUncertain() && !t.SpawnPending()) {
        p_->ResetInflight(i); p_->spawnIdx = -1;
        return SpawnOutcome::Failed;
    }
    return SpawnOutcome::Pending;
}

bool GameWorld::ReuniteAll() {
    const Ref player = A::PLAYER_PED_ID();
    if (!Dispatched() || !Valid(player)) return false;
    bool all = true;
    for (int i = 0; i < 3; ++i) {
        if (!Valid(p_->live[i])) continue;
        if (shvi::native_exists("DOES_ENTITY_EXIST") && !A::DOES_ENTITY_EXIST(p_->live[i])) {
            p_->live[i] = Ref{};
            continue;
        }
        const Vec3 spot = SpotNearPlayer(player, i);
        if (!Finite(spot)) { all = false; continue; }
        // Cancel the clone's movement task BEFORE teleporting. Teleporting a ped
        // that is mid walk-task corrupts the game's task thread (null write at
        // +0x2215c35) - the crash when "Reunite all" is pressed while clones walk.
        if (shvi::native_exists("SET_PED_KEEP_TASK")) A::SET_PED_KEEP_TASK(p_->live[i], false);
        if (shvi::native_exists("CLEAR_PED_TASKS")) A::CLEAR_PED_TASKS(p_->live[i], false, false);
        p_->ctrl[i].wasMoving = false;
        p_->ctrl[i].lastHdg = -10.0f;
        p_->ctrl[i].taskGait = 0;
        p_->ctrl[i].lastTaskMs = 0;
        A::SET_ENTITY_COORDS(p_->live[i], spot, false, false, false, false, 0.0f);
        if (!Dispatched()) all = false;
    }
    if (all) Log("coop: clones reunited at protagonist");
    return all;
}

bool GameWorld::ReuniteOne(int cloneIndex) {
    if (cloneIndex < 0 || cloneIndex > 2) return false;
    const Ref actor = p_->live[cloneIndex];
    if (!Valid(actor)) return false;
    const Ref player = A::PLAYER_PED_ID();
    if (!Dispatched() || !Valid(player)) return false;
    if (shvi::native_exists("DOES_ENTITY_EXIST") && !A::DOES_ENTITY_EXIST(actor)) {
        p_->live[cloneIndex] = Ref{};
        return false;
    }
    const Vec3 spot = SpotNearPlayer(player, cloneIndex);
    if (!Finite(spot)) return false;
    // Cancel the movement task before teleporting (same task-thread crash guard).
    if (shvi::native_exists("SET_PED_KEEP_TASK")) A::SET_PED_KEEP_TASK(actor, false);
    if (shvi::native_exists("CLEAR_PED_TASKS")) A::CLEAR_PED_TASKS(actor, false, false);
    p_->ctrl[cloneIndex].wasMoving = false;
    p_->ctrl[cloneIndex].lastHdg = -10.0f;
    p_->ctrl[cloneIndex].taskGait = 0;
    p_->ctrl[cloneIndex].lastTaskMs = 0;
    A::SET_ENTITY_COORDS(actor, spot, false, false, false, false, 0.0f);
    if (!Dispatched()) return false;
    char line[96];
    std::snprintf(line, sizeof(line), "coop: P%d brought to protagonist", cloneIndex + 2);
    Log(line);
    return true;
}

int GameWorld::CloneHealthPercent(int cloneIndex) const {
    if (cloneIndex < 0 || cloneIndex > 2) return -1;
    const Ref actor = p_->live[cloneIndex];
    if (!Valid(actor)) return -1;
    if (!shvi::native_exists("GET_ENTITY_HEALTH")) return -1;
    const int cur = A::GET_ENTITY_HEALTH(actor);
    if (!Dispatched()) return -1;
    int maxv = 0;
    if (shvi::native_exists("GET_ENTITY_MAX_HEALTH")) {
        maxv = A::GET_ENTITY_MAX_HEALTH(actor, false);
        if (!Dispatched()) maxv = 0;
    }
    if (maxv <= 0) maxv = 100;  // engine default when the max is not exposed
    if (cur < 0) return 0;
    const int pct = static_cast<int>((static_cast<long long>(cur) * 100) / maxv);
    return pct > 100 ? 100 : pct;
}

void GameWorld::RemoveSlot(int cloneIndex) {
    if (cloneIndex < 0 || cloneIndex > 2) return;
    const Ref actor = p_->live[cloneIndex];
    p_->live[cloneIndex] = Ref{};
    if (!Valid(actor)) return;
    // Streamed-out or already gone: nothing to delete, slot is simply freed.
    if (shvi::native_exists("DOES_ENTITY_EXIST") && !A::DOES_ENTITY_EXIST(actor)) {
        Log("coop: clone already gone; slot freed");
        return;
    }
    Impl::Removal rr;
    rr.actor = actor;
    rr.startMs = NowMs();
    p_->removals[cloneIndex] = rr;
    Log("coop: clone removal queued");
}

// Hardened deletion, mirroring the prior art's poll_removal: direct delete first,
// claim-as-mission only once on a retry, confirm via DOES_ENTITY_EXIST, bounded
// attempts, and never touch the world while the FSM is suspended.
void GameWorld::TickCleanup(bool allowMutate) {
    if (!allowMutate) return;
    const std::uint64_t now = NowMs();
    for (int i = 0; i < 3; ++i) {
        Impl::Removal& r = p_->removals[i];
        if (!Valid(r.actor)) continue;
        if (now < r.nextAttemptMs) continue;  // TIME-based spacing, never per-tick
        const Ref actor = r.actor;
        if (shvi::native_exists("DOES_ENTITY_EXIST")) {
            const bool exists = A::DOES_ENTITY_EXIST(actor);
            if (!Dispatched()) { r.nextAttemptMs = now + 250; continue; }
            if (!exists) {
                r.actor = Ref{};
                Log("coop: clone removal confirmed");
                continue;
            }
        }
        if (now - r.startMs > 20000) {
            Log("coop: clone still present after 20s; untracked (may linger as ambient)");
            r.actor = Ref{};
            continue;
        }
        // Context gate (prior art poll_removal): the clone was created by a game
        // script instance; deleting it needs a tick under that instance. The core
        // bridge arms those extra ticks. Proceed only once it reports armed.
        const bool hasContext = shvi::native_exists("VI_COOP_REQUEST_PED_REMOVAL_CONTEXT");
        if (hasContext) {
            const std::int32_t armed =
                shvi::invoke<std::int32_t>(shvi_engine_hash("VI_COOP_REQUEST_PED_REMOVAL_CONTEXT"));
            if (!armed) {
                ++r.contextMisses;
                r.nextAttemptMs = now + 250;
                if (r.contextMisses == 1) Log("coop: removal waiting for script context");
                continue;
            }
        }
        // Mission / ownership reads. A mission ped owned by ANOTHER script must
        // never be mutated from here; wait until the owning context runs it.
        int mission = -1, owner = -1;
        if (shvi::native_exists("IS_ENTITY_A_MISSION_ENTITY")) {
            mission = A::IS_ENTITY_A_MISSION_ENTITY(actor) ? 1 : 0;
            if (!Dispatched()) { r.nextAttemptMs = now + 250; continue; }
        }
        if (shvi::native_exists("DOES_ENTITY_BELONG_TO_THIS_SCRIPT")) {
            owner = A::DOES_ENTITY_BELONG_TO_THIS_SCRIPT(actor) ? 1 : 0;
            if (!Dispatched()) { r.nextAttemptMs = now + 250; continue; }
        }
        if (!r.diagLogged) {
            r.diagLogged = true;
            char line[160];
            std::snprintf(line, sizeof(line), "coop: removal diag context=%d mission=%d owner=%d",
                          hasContext ? 1 : 0, mission, owner);
            Log(line);
        }
        if (mission == 1 && owner != 1) {
            ++r.ownerMisses;
            r.nextAttemptMs = now + 250;
            if (r.ownerMisses == 1) Log("coop: removal waiting for owning script (mission ped)");
            continue;
        }
        ++r.attempts;
        r.nextAttemptMs = now + (r.attempts == 1 ? 250u : r.attempts == 2 ? 500u : 1000u);
        if (!r.prepared) {
            if (shvi::native_exists("SET_PED_KEEP_TASK")) {
                A::SET_PED_KEEP_TASK(actor, false);
                if (!Dispatched()) continue;
            }
            if (shvi::native_exists("CLEAR_PED_TASKS")) {
                A::CLEAR_PED_TASKS(actor, false, false);
                if (!Dispatched()) continue;
            }
            if (shvi::native_exists("CLEAR_PED_SECONDARY_TASK")) {
                A::CLEAR_PED_SECONDARY_TASK(actor);
                if (!Dispatched()) continue;
            }
            r.prepared = true;
        }
        // Claim only a known non-mission, non-owned clone, once, after a direct
        // attempt (prior art). Never transfer another script's mission entity.
        if (r.attempts > 1 && !r.claimed && mission == 0 && owner == 0 &&
            shvi::native_exists("SET_ENTITY_AS_MISSION_ENTITY")) {
            r.claimed = true;
            A::SET_ENTITY_AS_MISSION_ENTITY(actor, true, false);
            if (!Dispatched()) continue;
        }
        if (shvi::native_exists("DELETE_PED")) {
            Ref copy = actor;
            A::DELETE_PED(shvi_p2u(&copy));
            if (!Dispatched()) continue;
        }
    }
}

void GameWorld::SetP1Route(int code) {
    if (code < 0) code = 0;
    if (code > 6) code = 6;
    if (code == 2) code = 0;  // a muted P1 is not reachable from the shortcuts
    p_->p1Route = code;
    coop::input::SetRoute(code);
    char line[112];
    std::snprintf(line, sizeof(line), "coop: P1 route=%d (0 legacy, 1 keyboard, 3..6 controller 1..4)", code);
    Log(line);
}

int GameWorld::P1Route() const { return p_->p1Route; }

int GameWorld::ClonePad(int cloneIndex) const {
    if (cloneIndex < 0 || cloneIndex > 2) return -1;
    return p_->ctrl[cloneIndex].pad;
}

bool GameWorld::CloneAlive(int cloneIndex) const {
    if (cloneIndex < 0 || cloneIndex > 2) return false;
    return Valid(p_->live[cloneIndex]);
}

void GameWorld::SetClonePad(int cloneIndex, int pad) {
    if (cloneIndex < 0 || cloneIndex > 2) return;
    if (pad < -1 || pad > 3) return;
    p_->ctrl[cloneIndex].padOverride = pad;
    p_->loggedPads[cloneIndex] = -2;  // force one device log line on the next tick
    char line[112];
    if (pad < 0) std::snprintf(line, sizeof(line), "coop: P%d device override = auto", cloneIndex + 2);
    else std::snprintf(line, sizeof(line), "coop: P%d device override = controller %d", cloneIndex + 2, pad + 1);
    Log(line);
}

int GameWorld::ClonePadOverride(int cloneIndex) const {
    if (cloneIndex < 0 || cloneIndex > 2) return -1;
    return p_->ctrl[cloneIndex].padOverride;
}

// Per-player control. Reads the host's raw pads and drives each live clone with
// its own device; the HOST keeps player 1 isolated to the route we selected.
// Movement mirrors the prior art's proven on-foot path: a short navmesh target
// (4.5 m), desired heading + move-blend ratio, and a refresh threshold so we do
// not re-issue a task every tick. No world writes at all unless allowMutate.
void GameWorld::TickControl(bool allowMutate, double dt) {
    coop::input::Snapshot snap;
    if (!coop::input::Read(snap)) {
        // Only a genuinely absent page is a configuration problem. A transient
        // seqlock miss is normal and must not be reported as "unavailable".
        if (!coop::input::Available() && !p_->bridgeWarned) {
            p_->bridgeWarned = true;
            Log("coop: host input page absent (host must run with TEQUILA_COOP=1)");
        }
        return;
    }
    (void)dt;  // discrete gait: the engine blends speed; no per-tick smoothing here
    const std::uint64_t now = NowMs();

    // Reserve P1's device, then give every clone the lowest free connected pad.
    const int p1Pad = p_->p1Route >= 3 ? p_->p1Route - 3 : -1;
    bool used[4] = {false, false, false, false};
    if (p1Pad >= 0 && p1Pad < 4) used[p1Pad] = true;
    for (int i = 0; i < 3; ++i) {
        Impl::Control& c = p_->ctrl[i];
        if (!Valid(p_->live[i])) { c.pad = -1; c.wasMoving = false; continue; }
        // A menu override wins when its pad is connected and free; otherwise we
        // fall back to the lowest free pad (and say so in the device log).
        const int want = c.padOverride;
        if (want >= 0 && want < 4 && snap.pads[want].connected && !used[want]) {
            if (c.pad != want) { c.pad = want; c.wasMoving = false; }
            used[want] = true;
        } else if (c.pad >= 0 && c.pad < 4 && snap.pads[c.pad].connected && !used[c.pad]) {
            used[c.pad] = true;
        } else {
            c.pad = -1;
            c.wasMoving = false;
            for (int k = 0; k < 4; ++k) {
                if (!used[k] && snap.pads[k].connected) { c.pad = k; used[k] = true; break; }
            }
        }
        if (p_->loggedPads[i] != c.pad) {
            p_->loggedPads[i] = c.pad;
            char line[96];
            std::snprintf(line, sizeof(line), "coop: P%d device = controller %d (connected mask %u)",
                          i + 2, c.pad + 1, static_cast<unsigned>(snap.connected));
            Log(line);
        }
    }
    if (!allowMutate) return;

    const Ref player = A::PLAYER_PED_ID();
    if (!Dispatched() || !Valid(player)) return;
    const Vec3 ppos = A::GET_ENTITY_COORDS(player, true);
    if (!Dispatched() || !Finite(ppos)) return;

    // Camera-relative 2D basis. GTA headings run clockwise from +Y, so a camera
    // yaw of z degrees gives forward (-sin z, cos z). The sign convention is
    // CHECKED, not assumed: the camera looks at the player, so if our forward
    // points away from (player - camera) we flip it.
    float fx = 0.0f, fy = 1.0f;
    bool haveBasis = false;
    if (shvi::native_exists("GET_GAMEPLAY_CAM_ROT")) {
        const Vec3 rot = A::GET_GAMEPLAY_CAM_ROT(2);
        if (Dispatched() && Finite(rot)) {
            // THIS BUILD RETURNS RADIANS. Verified in the prior art, which names the
            // value gameplayRotRad / rotRad and feeds it straight to sin/cos
            // (story_probe.cpp:984 wrap_rad(gameplayRotRad.z) and :1088 float yaw =
            // rotRad.z). We were multiplying by pi/180 again, which collapsed yaw to
            // ~0 and pinned "forward" to world +Y no matter where the camera looked -
            // exactly the wrong-direction symptom reported.
            const float yaw = rot.z;
            fx = -std::sin(yaw);
            fy = std::cos(yaw);
            haveBasis = true;
            // The camera looks AT the player, so forward must point along
            // (player - camera). This also covers look-behind without guessing.
            if (shvi::native_exists("GET_GAMEPLAY_CAM_COORD")) {
                const Vec3 cp = A::GET_GAMEPLAY_CAM_COORD();
                if (Dispatched() && Finite(cp)) {
                    const float vx = ppos.x - cp.x, vy = ppos.y - cp.y;
                    if (std::hypot(vx, vy) > 0.5f && (fx * vx + fy * vy) < 0.0f) { fx = -fx; fy = -fy; }
                }
            }
            if (now - p_->lastBasisLogMs >= 1000) {
                p_->lastBasisLogMs = now;
                char bl[144];
                std::snprintf(bl, sizeof(bl), "coop: cam yaw=%.2frad fwd=(%.2f,%.2f) right=(%.2f,%.2f)",
                              static_cast<double>(yaw), static_cast<double>(fx), static_cast<double>(fy),
                              static_cast<double>(fy), static_cast<double>(-fx));
                Log(bl);
            }
        }
    }
    if (!haveBasis) {
        const Vec3 f = A::GET_ENTITY_FORWARD_VECTOR(player);
        if (Dispatched() && Finite(f)) {
            const float len = std::hypot(f.x, f.y);
            if (len > 0.001f) { fx = f.x / len; fy = f.y / len; haveBasis = true; }
        }
    }
    if (!haveBasis) return;
    const float rx = fy, ry = -fx;

    // Keep the city's ambient AI from reclaiming our clones (prior art: every 1 s).
    if (now - p_->lastAiLockMs >= 1000) {
        p_->lastAiLockMs = now;
        for (int i = 0; i < 3; ++i) {
            if (!Valid(p_->live[i])) continue;
            if (shvi::native_exists("SET_BLOCKING_OF_NON_TEMPORARY_EVENTS"))
                A::SET_BLOCKING_OF_NON_TEMPORARY_EVENTS(p_->live[i], true);
            if (shvi::native_exists("SET_PED_KEEP_TASK")) A::SET_PED_KEEP_TASK(p_->live[i], true);
            // The prior art normalises the ped's move rate (story_probe.cpp:7386);
            // without it a clone can stay capped below the pace we ask for.
            if (shvi::native_exists("SET_PED_MOVE_RATE_OVERRIDE")) A::SET_PED_MOVE_RATE_OVERRIDE(p_->live[i], 1.0f);
        }
    }

    for (int i = 0; i < 3; ++i) {
        Impl::Control& c = p_->ctrl[i];
        const Ref actor = p_->live[i];
        if (!Valid(actor) || c.pad < 0) continue;
        if (shvi::native_exists("DOES_ENTITY_EXIST") && !A::DOES_ENTITY_EXIST(actor)) continue;
        // Vehicles are a later step: never fight the driver's own tasks.
        if (shvi::native_exists("IS_PED_IN_ANY_VEHICLE") && A::IS_PED_IN_ANY_VEHICLE(actor, false, false, false)) continue;
        const coop::input::Pad& pad = snap.pads[c.pad];
        // The game's own model: stick magnitude gives DIRECTION only. Each L3
        // press advances walk -> run -> sprint. No jump: spamming the jump task
        // on a ped running a move task crashed the game (removed this step).
        const bool l3 = pad.Down(coop::input::btn::LeftStick);
        // Latch the press OUTSIDE the movement test. The old code consumed the
        // edge every tick but only acted on it while the stick was pushed, so an
        // L3 tap while standing still was silently lost - that is why the gait
        // never left walk.
        if (l3 && !c.prevL3) c.gaitPending = true;
        c.prevL3 = l3;
        if (pad.buttons != c.lastButtons) {
            c.lastButtons = pad.buttons;
            char b[128];
            std::snprintf(b, sizeof(b), "coop: P%d buttons=0x%04X (L3 bit=0x1000) stick=%.2f", i + 2,
                          static_cast<unsigned>(pad.buttons),
                          static_cast<double>(std::hypot(pad.lx, pad.ly)));
            Log(b);
        }

        // Stick hold: a single dropped HID report (seen on the PS4/DualShock path,
        // not on XInput) reads as a zero stick and would stop the ped + reset the
        // gait, producing the walk/stop/run stutter on P3. Reuse the last good
        // stick for a short window so one missed sample cannot interrupt motion.
        float elx = pad.lx, ely = pad.ly;
        float mag = std::hypot(elx, ely);
        if (mag > 0.05f) {
            c.holdLx = elx; c.holdLy = ely; c.lastGoodStickMs = now;
        } else if (c.wasMoving && c.lastGoodStickMs != 0 && now - c.lastGoodStickMs < 150) {
            elx = c.holdLx; ely = c.holdLy; mag = std::hypot(elx, ely);
            if (now - c.lastHoldLogMs >= 1000) {
                c.lastHoldLogMs = now;
                char hl[96];
                std::snprintf(hl, sizeof(hl), "coop: P%d stick hold (dropped pad sample bridged)", i + 2);
                Log(hl);
            }
        }
        if (mag > 0.05f) {
            c.stopSinceMs = 0;
            const Vec3 cpos = A::GET_ENTITY_COORDS(actor, true);
            if (!Dispatched() || !Finite(cpos)) continue;
            float dx = fx * ely + rx * elx;
            float dy = fy * ely + ry * elx;
            const float len = std::hypot(dx, dy);
            if (len < 0.001f) continue;
            dx /= len;
            dy /= len;
            const float heading = WrapRad(std::atan2(-dx, dy));
            // L3 never returns to walk: walk -> run -> sprint -> run -> sprint.
            // Only a sustained stop resets to walk (see the stop branch below).
            if (c.gaitPending) {
                c.gaitPending = false;
                c.gaitMode = c.gaitMode >= 3 ? 2 : c.gaitMode + 1;
            }
            const int gait = c.gaitMode;
            const float target = Clampf(static_cast<float>(gait), 1.0f, 3.0f);
            if (gait != c.lastGait) {
                c.lastGait = gait;
                char g[128];
                std::snprintf(g, sizeof(g), "coop: P%d gait=%s pace=%.2f (L3 toggles run/sprint)", i + 2,
                              gait == 3 ? "sprint" : gait == 2 ? "run" : "walk",
                              static_cast<double>(target));
                Log(g);
                // A ped's own cap can refuse a sprint; raise it to the gait asked.
                if (shvi::native_exists("SET_PED_MAX_MOVE_BLEND_RATIO"))
                    shvi::invoke<void>(shvi_engine_hash("SET_PED_MAX_MOVE_BLEND_RATIO"), actor.lo, actor.hi,
                                       static_cast<float>(gait));
            }
            // Discrete gait: the ENGINE blends speed toward the move-blend target.
            // A second smoothing layer on top made blend and task speed disagree
            // during run<->sprint flips (the brief stop on the second sprint).
            c.smoothedPace = target;
            const float turn = c.lastHdg >= 0.0f ? AngleDiff(heading, c.lastHdg) : 3.2f;
            const std::uint64_t elapsed = now - c.lastTaskMs;
            // The task is a long "keep going that way" order, NOT a 4.5 m hop.
            // A short target made the ped arrive and brake several times a second,
            // and re-issuing it restarted the sprint ramp before it could build -
            // that is why sprint never happened and movement stuttered/stopped.
            // Continuous steering is SET_PED_DESIRED_HEADING below, so the task only
            // needs re-issuing on a real turn, a gait change, or a rare keep-alive.
            // Restore the prior art's PROVEN combination now that the gait is
            // discrete. Two facts from story_probe.cpp:
            //  :7414 "Keep the navmesh target close (4.5 m) so it stays on the local
            //         navmesh near walls/curbs/vehicles instead of projecting inside
            //         obstacles."  Our 18/26/34 m targets landed inside buildings, so
            //         the ped faced the direction but could not path -> it stood and
            //         turned, or detoured diagonally. That is the reported bug.
            //  :4021 refresh_walk_task: turn>0.22, or 35 ms with turn>0.10 or a pace
            //         change >0.25, else 340 ms. This did NOT spam in the prior art
            //         because its pace is stable; ours spammed only while the pace was
            //         ANALOG. With the discrete gait the pace is constant, so the
            //         original thresholds are safe again and arrival never happens.
            const bool gaitChanged = gait != c.taskGait;
            // Hard floor: never re-issue a movement task faster than ~9 Hz. Start is
            // immediate; turns/gait/pace changes wait for the floor; a 340 ms keep-alive
            // refreshes a long goal. This caps task allocations on the game's task thread
            // during frantic sprint + sharp turns (the crash conditions).
            const bool startNow = !c.wasMoving || c.lastHdg < 0.0f;
            const std::uint64_t keepAlive = (gait >= 3) ? 250 : 340;
            const bool refresh = startNow ||
                                 (elapsed >= 110 && (turn > 0.22f || gaitChanged || std::fabs(target - c.lastPace) > 0.25f)) ||
                                 elapsed >= keepAlive;
            if (refresh && shvi::native_exists("TASK_GO_TO_COORD_ANY_MEANS")) {
                // Reach scales with pace so a sprinter never catches its own goal
                // between refreshes (the arrive/brake stutter).
                const float reach = 4.5f + target * 3.0f;  // 7.5 / 10.5 / 13.5 m
                const Vec3 dest{cpos.x + dx * reach, cpos.y + dy * reach, cpos.z, 0.0f};
                A::TASK_GO_TO_COORD_ANY_MEANS(actor, dest, target, Ref{}, false, 0, 0.0f);
                if (Dispatched()) {
                    c.lastTaskMs = now;
                    c.lastHdg = heading;
                    c.lastPace = target;
                    c.taskGait = gait;
                } else {
                    // Dispatched != accepted. If the engine did not take the task the
                    // ped keeps its OLD goal and brakes into it ~1.6 s later (the
                    // periodic sprint stall). Force an immediate re-issue next tick.
                    c.lastTaskMs = 0;
                    c.lastHdg = -10.0f;
                    if (now - c.lastTaskLogMs >= 1000) {
                        c.lastTaskLogMs = now;
                        Log("coop: walk task not accepted; retrying");
                    }
                }
            }
            // Evidence line: what we asked for vs what the ped actually did over the
            // last second. want ~= did means the task is followed; did ~= 0 means the
            // path is blocked; a different direction means the basis is wrong.
            if (c.lastMoveLogMs == 0) {
                c.lastMoveLogMs = now;
                c.diagX = cpos.x;
                c.diagY = cpos.y;
            } else if (now - c.lastMoveLogMs >= 1000) {
                const float spd = shvi::native_exists("GET_ENTITY_SPEED") ? A::GET_ENTITY_SPEED(actor) : -1.0f;
                char mv[192];
                std::snprintf(mv, sizeof(mv),
                              "coop: P%d move want=(%.2f,%.2f) did=(%.2f,%.2f) hdg=%.2f pace=%.2f spd=%.2f", i + 2,
                              static_cast<double>(dx), static_cast<double>(dy),
                              static_cast<double>(cpos.x - c.diagX), static_cast<double>(cpos.y - c.diagY),
                              static_cast<double>(heading), static_cast<double>(target),
                              static_cast<double>(spd));
                Log(mv);
                c.lastMoveLogMs = now;
                c.diagX = cpos.x;
                c.diagY = cpos.y;
            }
            if (shvi::native_exists("SET_PED_DESIRED_HEADING")) A::SET_PED_DESIRED_HEADING(actor, heading);
            if (shvi::native_exists("SET_PED_DESIRED_MOVE_BLEND_RATIO"))
                A::SET_PED_DESIRED_MOVE_BLEND_RATIO(actor, c.smoothedPace);
            c.wasMoving = true;
        } else if (c.wasMoving) {
            // Hysteresis: one low sample (deadzone edge, a dropped pad read) must not
            // stop the ped and reset the gait. Require a sustained release.
            if (c.stopSinceMs == 0) c.stopSinceMs = now;
            if (now - c.stopSinceMs < 220) continue;
            c.wasMoving = false;
            c.lastHdg = -10.0f;
            c.smoothedPace = 0.0f;
            c.lastGait = 0;
            c.taskGait = 0;
            c.stopSinceMs = 0;
            c.lastMoveLogMs = 0;
            c.lastGoodStickMs = 0;
            c.gaitMode = 1;  // standing still returns to walk, like the game
            if (shvi::native_exists("SET_PED_DESIRED_MOVE_BLEND_RATIO")) A::SET_PED_DESIRED_MOVE_BLEND_RATIO(actor, 0.0f);
            if (shvi::native_exists("TASK_STAND_STILL")) A::TASK_STAND_STILL(actor, -1);
            else if (shvi::native_exists("CLEAR_PED_TASKS")) A::CLEAR_PED_TASKS(actor, false, false);
        }
    }
}

void GameWorld::CameraOn() { Log("coop: shared camera requested (step 4 wires the pose)"); }
void GameWorld::CameraOff() { Log("coop: shared camera released"); }
void GameWorld::InputLegacy() {
    p_->p1Route = 0;
    coop::input::SetRoute(0);
    coop::input::SetCameraRoute(0);
    coop::input::SetPassengerCombat(false);
    for (int i = 0; i < 3; ++i) {
        p_->ctrl[i].pad = -1;
        p_->ctrl[i].padOverride = -1;
        p_->ctrl[i].wasMoving = false;
        p_->loggedPads[i] = -2;
    }
    Log("coop: input routes reset to legacy");
}

void GameWorld::AbortSpawn() {
    if (p_->spawnIdx >= 0) { p_->ResetInflight(p_->spawnIdx); p_->spawnIdx = -1; }
}

void GameWorld::SuspendAll() {
    for (int i = 0; i < 3; ++i) p_->ResetInflight(i);
    p_->spawnIdx = -1;
    Log("coop: suspended across world transition");
}

bool GameWorld::ReadPlayer(std::uint64_t& handle, float& x, float& y, float& z, bool& inVehicle,
                           bool& dead, bool& faded) {
    const shvi_api* api = shvi::api();
    if (!api) return false;
    const Ref player = A::PLAYER_PED_ID();
    if (!Dispatched() || !Valid(player)) { handle = 0; return false; }
    handle = player.lo ? player.lo : player.hi;
    const Vec3 pos = A::GET_ENTITY_COORDS(player, true);
    if (Dispatched() && Finite(pos)) { x = pos.x; y = pos.y; z = pos.z; }
    dead = false;
    if (shvi::native_exists("GET_ENTITY_HEALTH")) dead = A::GET_ENTITY_HEALTH(player) <= 0;
    inVehicle = false;
    if (shvi::native_exists("GET_VEHICLE_PED_IS_USING")) {
        const Ref veh = A::GET_VEHICLE_PED_IS_USING(player, false);
        inVehicle = Dispatched() && Valid(veh);
    }
    faded = false;
    // This SDK binds IS_SCREEN_FADED_IN (the probe uses it too); "not fully faded in"
    // covers fading-out / faded-out, which is what the FSM treats as a transition.
    if (shvi::native_exists("IS_SCREEN_FADED_IN")) faded = !A::IS_SCREEN_FADED_IN();
    return true;
}

}  // namespace coop
