// Clone registry + the real IWorld implementation. Spawn reuses the SDK's own
// trainer sample ("spawn.clone") exactly as the prior-art probe did - we do NOT
// reimplement the CreatePed script-call pipeline. Every world-changing call is
// issued only when the FSM's Gate() allows it (see fsm.cpp).
#pragma once
#include "fsm.hpp"

#include <cstdint>

namespace coop {

class GameWorld : public IWorld {
public:
    GameWorld();
    ~GameWorld() override;

    SpawnOutcome BeginSpawn(int cloneIndex) override;
    SpawnOutcome PollSpawn() override;
    bool ReuniteAll() override;
    void RemoveSlot(int cloneIndex) override;
    void CameraOn() override;

    void AbortSpawn() override;
    void SuspendAll() override;
    void CameraOff() override;
    void InputLegacy() override;

    bool ReadPlayer(std::uint64_t& handle, float& x, float& y, float& z, bool& inVehicle,
                    bool& dead, bool& faded);
    int liveClones() const;

    // Deferred, confirmed clone deletion. allowMutate=false pauses all world
    // writes (used while the FSM is SUSPENDED across a transition).
    void TickCleanup(bool allowMutate);

    // Per-player control: drive each live clone from its own pad. allowMutate
    // must be false unless the FSM is ACTIVE, so a transition issues no tasks.
    void TickControl(bool allowMutate, double dt);
    void SetP1Route(int code);            // 0 legacy, 1 keyboard, 3..6 controller 1..4
    int P1Route() const;
    int ClonePad(int cloneIndex) const;   // -1 = no device assigned
    bool CloneAlive(int cloneIndex) const;
    // Manual device override from the menu: pad 0..3, or -1 = automatic.
    void SetClonePad(int cloneIndex, int pad);
    int ClonePadOverride(int cloneIndex) const;

    // Per-player operations (the engine layer was already per-index; the menu
    // now exposes it): bring ONE clone to the protagonist, and read its health.
    bool ReuniteOne(int cloneIndex);
    int CloneHealthPercent(int cloneIndex) const;  // -1 = unknown

private:
    struct Impl;
    Impl* p_;
};

}  // namespace coop
