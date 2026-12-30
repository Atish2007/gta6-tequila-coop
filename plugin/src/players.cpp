#include "players.hpp"

#include "trainer.hpp"  // SDK sample: brings shvi.hpp + nativedb (namespace A) + ui

#include <shvi/shvi.hpp>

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

Vec3 SpotNearPlayer(Ref player, int cloneIdx) {
    Vec3 pos = A::GET_ENTITY_COORDS(player, true);
    if (!Dispatched() || !Finite(pos)) return Vec3{NAN, NAN, NAN};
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
        A::SET_ENTITY_COORDS(p_->live[i], spot, false, false, false, false, 0.0f);
        if (!Dispatched()) all = false;
    }
    if (all) Log("coop: clones reunited at protagonist");
    return all;
}

void GameWorld::RemoveSlot(int cloneIndex) {
    if (cloneIndex < 0 || cloneIndex > 2) return;
    Ref copy = p_->live[cloneIndex];
    if (!Valid(copy)) return;
    if (shvi::native_exists("SET_ENTITY_AS_MISSION_ENTITY"))
        A::SET_ENTITY_AS_MISSION_ENTITY(copy, true, false);
    if (shvi::native_exists("DELETE_PED")) A::DELETE_PED(shvi_p2u(&copy));
    p_->live[cloneIndex] = Ref{};
    Log("coop: clone removal requested");
}

void GameWorld::CameraOn() { Log("coop: shared camera requested (step 4 wires the pose)"); }
void GameWorld::CameraOff() { Log("coop: shared camera released"); }
void GameWorld::InputLegacy() { Log("coop: input route reset to legacy (step 3 wires the bridge)"); }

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
