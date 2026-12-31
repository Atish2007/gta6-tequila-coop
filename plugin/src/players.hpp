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

private:
    struct Impl;
    Impl* p_;
};

}  // namespace coop
