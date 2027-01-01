// F8 co-op menu, built on the SDK's own shvi::ui toolkit (header-only) and the
// GTA VI draw backend (shvi::vi::EngineBackend), which the core already binds to
// the shared draw list. The menu owns navigation while open; the fiber freezes
// clone movement and the backend calls UI_DISABLE_MENU_CONTROLS each frame.
#pragma once
#include <cstdint>

namespace coop { class Fsm; class GameWorld; }

namespace coop::menu {

class CoopMenu {
public:
    CoopMenu();
    ~CoopMenu();
    void OnKey(std::uint32_t vk, int down);            // window thread: queue a nav action
    bool Render(coop::Fsm& fsm, coop::GameWorld& world); // fiber: draw; true while open
    bool IsOpen() const;
private:
    struct Impl;
    Impl* p_;
};

}  // namespace coop::menu
