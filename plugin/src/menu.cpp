#include "menu.hpp"
#include "fsm.hpp"
#include "players.hpp"
#include "input.hpp"

#include <shvi/shvi.hpp>
#include <shvi/ui.hpp>
#include <shvi/vi_ui.hpp>

#include <windows.h>

#include <atomic>
#include <cmath>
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
    bool open = false;
    std::uint64_t lastF8Ms = 0;   // window thread only
    std::atomic<int> f8Count{0};  // logged from the fiber
    // Choice mappings rebuilt every frame; a callback fired by Handle() uses the
    // PREVIOUS frame's mapping, which is what is on screen at that moment.
    std::vector<int> p1Routes;    // choice index -> route code
    int p1Index = 0;
    std::vector<int> clonePads[3];// choice index -> pad (-1 = auto)
    int cloneIndex[3] = {0, 0, 0};
    std::uint64_t lastActiveMs[4] = {0, 0, 0, 0};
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

    // Activity probe: wiggle a stick and its row shows [active] - that is how you
    // tell WHICH physical pad a "Controller N" row is, without guessing names.
    const std::uint64_t now = GetTickCount64();
    coop::input::Snapshot snap;
    if (coop::input::Read(snap)) {
        for (int k = 0; k < 4; ++k) {
            const coop::input::Pad& pad = snap.pads[k];
            if (pad.connected && (pad.buttons != 0 || std::hypot(pad.lx, pad.ly) > 0.25f ||
                                  std::hypot(pad.rx, pad.ry) > 0.25f || pad.lt > 0.2f || pad.rt > 0.2f))
                p_->lastActiveMs[k] = now;
        }
    }
    const std::uint32_t mask = coop::input::ConnectedMask();
    auto padLabel = [&](int k) {
        std::string s = "Controller " + std::to_string(k + 1);
        if (p_->lastActiveMs[k] != 0 && now - p_->lastActiveMs[k] < 1500) s += "  [active]";
        return s;
    };

    // Rebuild each frame so labels/status are live; RestorePath keeps the cursor.
    const std::vector<int> path = p_->menu.Path();
    p_->menu = shvi::ui::Menu("CO-OP");
    // A freshly constructed Menu starts CLOSED; re-assert open on every rebuild.
    p_->menu.SetOpen(true);
    shvi::ui::Page& root = p_->menu.Root();

    // ---- P1 card: the protagonist. Always present. --------------------------
    shvi::ui::Page& p1 = p_->menu.AddPage("PLAYER 1");
    p1.Section("Protagonist (the game's own player)");
    p1.Section("INPUT");
    p_->p1Routes.clear();
    std::vector<std::string> p1Options;
    p_->p1Routes.push_back(0); p1Options.push_back("Host default");
    p_->p1Routes.push_back(1); p1Options.push_back("Keyboard");
    for (int k = 0; k < 4; ++k) {
        if (mask & (1u << k)) { p_->p1Routes.push_back(3 + k); p1Options.push_back(padLabel(k)); }
    }
    const int route = world.P1Route();
    p_->p1Index = 0;
    for (int j = 0; j < static_cast<int>(p_->p1Routes.size()); ++j)
        if (p_->p1Routes[j] == route) { p_->p1Index = j; break; }
    p1.Choice("Device", &p_->p1Index, p1Options, [this, &world] {
        const int j = p_->p1Index;
        if (j >= 0 && j < static_cast<int>(p_->p1Routes.size())) world.SetP1Route(p_->p1Routes[j]);
    });
    p1.Section("ACTIONS");
    p1.Button("Reunite team here", [&fsm] { fsm.RequestReunite(); });
    p1.Section("Wiggle a stick: its row shows [active]");

    // ---- P2..P4 cards: always present, create/remove inside -----------------
    shvi::ui::Page* cards[3] = {nullptr, nullptr, nullptr};
    for (int i = 0; i < 3; ++i) {
        char title[24];
        std::snprintf(title, sizeof(title), "PLAYER %d", i + 2);
        shvi::ui::Page& card = p_->menu.AddPage(title);
        cards[i] = &card;
        const int st = fsm.slotState(i);   // 0 empty, 1 creating, 2 live
        if (st == 0) {
            card.Section("Not created");
        } else if (st == 1) {
            card.Section("Creating...");
        } else {
            const int hp = world.CloneHealthPercent(i);
            char hpline[48];
            if (hp < 0) std::snprintf(hpline, sizeof(hpline), "Health: unknown");
            else std::snprintf(hpline, sizeof(hpline), "Health: %d%%", hp);
            card.Section(hpline);
            const int cur = world.ClonePad(i);
            char use[48];
            std::snprintf(use, sizeof(use), cur < 0 ? "Using: none (no free pad)" : "Using: Controller %d", cur + 1);
            card.Section(use);
        }

        card.Section("ACTIONS");
        if (st == 0) card.Button("Create player", [&fsm, i] { fsm.RequestPlayer(i); });
        if (st == 2) {
            card.Button("Bring to me", [&world, i] { world.ReuniteOne(i); });
            card.Button("Remove this player", [&fsm, i] { fsm.RemovePlayer(i); });
        }

        card.Section("INPUT");
        p_->clonePads[i].clear();
        std::vector<std::string> opts;
        p_->clonePads[i].push_back(-1); opts.push_back("Auto (lowest free)");
        for (int k = 0; k < 4; ++k) {
            if (mask & (1u << k)) { p_->clonePads[i].push_back(k); opts.push_back(padLabel(k)); }
        }
        const int ov = world.ClonePadOverride(i);
        p_->cloneIndex[i] = 0;
        for (int j = 0; j < static_cast<int>(p_->clonePads[i].size()); ++j)
            if (p_->clonePads[i][j] == ov) { p_->cloneIndex[i] = j; break; }
        card.Choice("Device", &p_->cloneIndex[i], opts, [this, &world, i] {
            const int j = p_->cloneIndex[i];
            if (j >= 0 && j < static_cast<int>(p_->clonePads[i].size())) world.SetClonePad(i, p_->clonePads[i][j]);
        });
        card.Section("Wiggle a stick: its row shows [active]");
    }

    // ---- root: one row per player, always four ------------------------------
    root.Section("PLAYERS");
    {
        const int r = world.P1Route();
        char lbl[64];
        if (r == 1) std::snprintf(lbl, sizeof(lbl), "Player 1  (Keyboard)");
        else if (r >= 3 && r <= 6) std::snprintf(lbl, sizeof(lbl), "Player 1  (Controller %d)", r - 2);
        else std::snprintf(lbl, sizeof(lbl), "Player 1  (Host default)");
        root.Submenu(lbl, p1);
    }
    for (int i = 0; i < 3; ++i) {
        const int st = fsm.slotState(i);
        const int cur = world.ClonePad(i);
        char state[24];
        if (st == 0) std::snprintf(state, sizeof(state), "not created");
        else if (st == 1) std::snprintf(state, sizeof(state), "creating...");
        else if (cur < 0) std::snprintf(state, sizeof(state), "no pad");
        else std::snprintf(state, sizeof(state), "Controller %d", cur + 1);
        char row[64];
        std::snprintf(row, sizeof(row), "Player %d  (%s)", i + 2, state);
        root.Submenu(row, *cards[i]);
    }

    root.Section("TEAM");
    root.Button("Reunite all now", [&fsm] { fsm.RequestReunite(); });

    root.Section("CAMERA");
    root.Button("Toggle dynamic camera", [&fsm] { fsm.ToggleCamera(); });

    root.Section("STATUS");
    char line[128];
    std::snprintf(line, sizeof(line), "State: %s   Players: %d", coop::StateName(fsm.state()), fsm.players() + 1);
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
