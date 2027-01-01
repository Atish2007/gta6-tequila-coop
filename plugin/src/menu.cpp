#include "menu.hpp"
#include "fsm.hpp"
#include "players.hpp"

#include <shvi/shvi.hpp>
#include <shvi/ui.hpp>
#include <shvi/vi_ui.hpp>

#include <windows.h>

#include <atomic>
#include <cstdio>
#include <deque>
#include <mutex>
#include <string>
#include <vector>

namespace coop::menu {

struct CoopMenu::Impl {
    shvi::ui::Menu menu{"CO-OP"};
    shvi::ui::Style style;
    shvi::vi::EngineBackend backend;
    std::mutex mu;
    std::deque<shvi::ui::Action> q;
    int deviceIndex = 0;
    bool open = false;
    std::uint64_t lastF8Ms = 0;   // window thread only
    std::atomic<int> f8Count{0};  // logged from the fiber
};

CoopMenu::CoopMenu() : p_(new Impl) {}
CoopMenu::~CoopMenu() { delete p_; }

bool CoopMenu::IsOpen() const { return p_->open; }

void CoopMenu::OnKey(std::uint32_t vk, int down) {
    if (!down) return;
    using A = shvi::ui::Action;
    A a = A::None;
    if (vk == 0x77) {
        // Key repeat arrives as extra downs; without a debounce a held F8
        // would toggle the menu open/closed many times per second.
        const std::uint64_t now = GetTickCount64();
        if (now - p_->lastF8Ms < 250) return;
        p_->lastF8Ms = now;
        p_->f8Count.fetch_add(1);
    }
    switch (vk) {
        case 0x77: a = A::Open; break;    // F8
        case 0x26: a = A::Up; break;      // arrow up
        case 0x28: a = A::Down; break;    // arrow down
        case 0x25: a = A::Left; break;    // arrow left
        case 0x27: a = A::Right; break;   // arrow right
        case 0x0D: a = A::Select; break;  // Enter
        case 0x08: a = A::Back; break;    // Backspace
        case 0x1B: a = A::Back; break;    // Esc
        default: return;
    }
    std::lock_guard<std::mutex> lock(p_->mu);
    if (p_->q.size() < 64) p_->q.push_back(a);
}

bool CoopMenu::Render(coop::Fsm& fsm, coop::GameWorld& world) {
    std::deque<shvi::ui::Action> local;
    {
        std::lock_guard<std::mutex> lock(p_->mu);
        local.swap(p_->q);
    }
    if (p_->f8Count.exchange(0) > 0) {
        if (shvi::api() && shvi::api()->log) shvi::api()->log("coop menu: F8 received");
    }
    for (shvi::ui::Action a : local) p_->menu.Handle(a);
    const bool nowOpen = p_->menu.IsOpen();
    if (nowOpen != p_->open) {
        p_->open = nowOpen;
        if (shvi::api() && shvi::api()->log) {
            shvi::api()->log(nowOpen ? "coop menu: open" : "coop menu: closed");
            if (nowOpen) {
                char line[128];
                std::snprintf(line, sizeof(line), "coop menu: draw natives rect=%d text=%d",
                              shvi::native_exists(shvi::vi::engine::UI_DRAW_RECT) ? 1 : 0,
                              shvi::native_exists(shvi::vi::engine::UI_DRAW_TEXT) ? 1 : 0);
                shvi::api()->log(line);
            }
        }
    }
    if (!p_->open) return false;

    // Rebuild each frame so labels/status are live; RestorePath keeps the cursor.
    const std::vector<int> path = p_->menu.Path();
    p_->menu = shvi::ui::Menu("CO-OP");
    // THE FIX: a freshly constructed Menu starts CLOSED. We rebuild every frame
    // for live labels, so without SetOpen(true) the rebuilt menu rendered nothing
    // and the next tick read IsOpen()==false and treated it as closed again - F8
    // appeared to do nothing. Re-assert the open state on every rebuild.
    p_->menu.SetOpen(true);
    shvi::ui::Page& root = p_->menu.Root();

    root.Section("PLAYERS");
    root.Button("Add player (P2-P4)", [&fsm] { fsm.RequestPlayer(); });
    root.Button("Remove last player", [&fsm] {
        for (int i = 2; i >= 0; --i) if (fsm.RemovePlayer(i)) break;
    });
    root.Button("Reunite now", [&fsm] { fsm.RequestReunite(); });

    root.Section("PLAYER 1 INPUT");
    // index -> route: 0 host default, 1 keyboard, 2..5 controller 1..4
    const int route = world.P1Route();
    p_->deviceIndex = route == 0 ? 0 : route == 1 ? 1 : (route >= 3 && route <= 6 ? route - 1 : 0);
    root.Choice("P1 device", &p_->deviceIndex,
                {"Host default", "Keyboard", "Controller 1", "Controller 2", "Controller 3", "Controller 4"},
                [&world, this] {
                    static const int kMap[6] = {0, 1, 3, 4, 5, 6};
                    const int idx = p_->deviceIndex < 0 ? 0 : (p_->deviceIndex > 5 ? 5 : p_->deviceIndex);
                    world.SetP1Route(kMap[idx]);
                });

    root.Section("CAMERA");
    root.Button("Toggle dynamic camera", [&fsm] { fsm.ToggleCamera(); });

    root.Section("STATUS");
    char line[128];
    std::snprintf(line, sizeof(line), "State: %s   Players: %d", coop::StateName(fsm.state()), fsm.players());
    root.Section(line);
    const std::uint64_t cd = fsm.stableCountdownMs();
    if (cd > 0) {
        std::snprintf(line, sizeof(line), "World stabilising: %llu s", static_cast<unsigned long long>(cd / 1000 + 1));
        root.Section(line);
    }
    if (fsm.lastError()[0]) root.Section(fsm.lastError());
    root.Section("F8 close   Enter select   Esc back");

    p_->menu.RestorePath(path);
    const shvi::ui::DrawList dl = p_->menu.Layout(p_->style);
    shvi::ui::Submit(p_->backend, dl);
    shvi::vi::DisableMenuControls();
    return true;
}

}  // namespace coop::menu
