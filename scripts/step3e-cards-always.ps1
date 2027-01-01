# step3e-cards-always.ps1 -- always-present P1..P4 cards + per-slot Create.
# Menu now mirrors ownership: four player rows exist permanently; each opens a
# card with its own device choice and actions. Create is per-slot, so P3 can be
# created while P2 is absent (new Fsm::RequestPlayer(int) + slotState()).
# FSM tests extended (targeted-slot create); all rules unchanged otherwise.
$ErrorActionPreference = 'Stop'
$Project = 'C:\Arshia\GTA VI Co-oP'
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$bk = Join-Path $Project "backup\step3e-$stamp"
New-Item -ItemType Directory -Force -Path $bk | Out-Null
function Sha([string]$s){[BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($s))).Replace('-','').ToLowerInvariant()}
function Patch-File([string]$rel,[string]$curSha,[object[]]$edits,[string]$newSha) {
  $path = Join-Path $Project $rel
  if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "missing: $path" }
  $raw=[IO.File]::ReadAllText($path); $eol= if($raw.Contains("`r`n")){"`r`n"}else{"`n"}
  $t=$raw -replace "`r`n","`n"
  if ((Sha $t) -ne $curSha) { throw "$rel is not the expected revision - nothing changed" }
  foreach ($e in $edits) {
    $a=($e[0] -replace "`r`n","`n"); $r=($e[1] -replace "`r`n","`n")
    if (([regex]::Matches($t,[regex]::Escape($a))).Count -ne 1) { throw "anchor not unique in $rel - nothing changed" }
    $t=$t.Replace($a,$r)
  }
  if ((Sha $t) -ne $newSha) { throw "result hash mismatch for $rel - nothing changed" }
  Copy-Item -LiteralPath $path -Destination (Join-Path $bk (Split-Path $path -Leaf)) -Force
  [IO.File]::WriteAllText($path,($t -replace "`n",$eol),(New-Object Text.UTF8Encoding($false)))
  Write-Host "[OK] $rel  sha256=$newSha"
}
function Replace-File([string]$rel,[string]$curSha,[string]$content,[string]$newSha) {
  $path = Join-Path $Project $rel
  if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "missing: $path" }
  $raw=[IO.File]::ReadAllText($path); $eol= if($raw.Contains("`r`n")){"`r`n"}else{"`n"}
  $t=$raw -replace "`r`n","`n"
  if ((Sha $t) -ne $curSha) { throw "$rel is not the expected revision - nothing changed" }
  $n=$content -replace "`r`n","`n"
  if ((Sha $n) -ne $newSha) { throw "content hash mismatch for $rel - nothing changed" }
  Copy-Item -LiteralPath $path -Destination (Join-Path $bk (Split-Path $path -Leaf)) -Force
  [IO.File]::WriteAllText($path,($n -replace "`n",$eol),(New-Object Text.UTF8Encoding($false)))
  Write-Host "[OK] $rel  sha256=$newSha (replaced)"
}

$h0 = @'
    bool RequestPlayer();
    bool RemovePlayer(int cloneIndex);
'@

$g0 = @'
    bool RequestPlayer();                 // next free slot
    // Targeted create: the menu's per-player card asks for ITS OWN slot, so P3
    // can be created while P2 is absent. -1 means "next free" (same as above).
    bool RequestPlayer(int cloneIndex);
    bool RemovePlayer(int cloneIndex);
    // Per-slot view for the menu: 0 empty, 1 spawning, 2 live.
    int slotState(int cloneIndex) const;
'@

$h1 = @'
    int pending_ = 0;
    int spawnSlot_ = -1;
'@

$g1 = @'
    int pending_ = 0;
    int wantSlot_ = -1;   // hint: which slot the next spawn should use
    int spawnSlot_ = -1;
'@

$c0 = @'
bool Fsm::RequestPlayer() {
    if (state_ == State::Shutdown || state_ == State::Suspended || state_ == State::Reuniting) return false;
'@

$d0 = @'
bool Fsm::RequestPlayer() { return RequestPlayer(-1); }

bool Fsm::RequestPlayer(int cloneIndex) {
    if (state_ == State::Shutdown || state_ == State::Suspended || state_ == State::Reuniting) return false;
    if (cloneIndex >= 0) {
        if (cloneIndex > 2) return false;
        if (slots_[cloneIndex] != Slot::Empty) return false;  // already live/creating
    }
'@

$c1 = @'
    ++pending_;
    if (sink_) {
        char line[96];
        std::snprintf(line, sizeof(line), "fsm: spawn queued (pending=%d, countdown=%llums)", pending_,
'@

$d1 = @'
    ++pending_;
    // A targeted request wins for the NEXT spawn; if several are queued the last
    // hint is used first and the rest fall back to the lowest free slot, so every
    // queued request still gets created (order may differ, none is lost).
    if (cloneIndex >= 0) wantSlot_ = cloneIndex;
    if (sink_) {
        char line[96];
        std::snprintf(line, sizeof(line), "fsm: spawn queued (pending=%d, countdown=%llums)", pending_,
'@

$c2 = @'
void Fsm::StartSpawn() {
    int idx = -1;
    for (int i = 0; i < 3; ++i)
        if (slots_[i] == Slot::Empty) { idx = i; break; }
    if (idx < 0) { pending_ = 0; return; }
'@

$d2 = @'
void Fsm::StartSpawn() {
    int idx = -1;
    if (wantSlot_ >= 0 && wantSlot_ <= 2 && slots_[wantSlot_] == Slot::Empty) idx = wantSlot_;
    wantSlot_ = -1;
    if (idx < 0) {
        for (int i = 0; i < 3; ++i)
            if (slots_[i] == Slot::Empty) { idx = i; break; }
    }
    if (idx < 0) { pending_ = 0; return; }
'@

$c3 = @'
bool Fsm::RemovePlayer(int cloneIndex) {
'@

$d3 = @'
int Fsm::slotState(int cloneIndex) const {
    if (cloneIndex < 0 || cloneIndex > 2) return 0;
    switch (slots_[cloneIndex]) {
        case Slot::Spawning: return 1;
        case Slot::Live: return 2;
        default: return 0;
    }
}

bool Fsm::RemovePlayer(int cloneIndex) {
'@

$t0 = @'
void TestRateLimiter() {
'@

$u0 = @'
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
'@

$t1 = @'
    TestRemoveLastCloneReleasesCamera();
    TestRateLimiter();
'@

$u1 = @'
    TestRemoveLastCloneReleasesCamera();
    TestTargetedSlotCreate();
    TestRateLimiter();
'@

$menu_new = @'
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

'@


Patch-File 'plugin\src\fsm.hpp' 'a9e679f760f82b113baa0c8e3e97dd5ea33aaa869d39685280a814b30e3239d3' @( @($h0,$g0), @($h1,$g1) ) 'edfe77dcecde9e94ee7e58edb5bc58a1907f9a7e5bcdce3ead20d9626b47ba46'
Patch-File 'plugin\src\fsm.cpp' '564accac19e67bb866b8ee180d78a2034bfb0205e3125ed00d31a4b38057fe8b' @( @($c0,$d0), @($c1,$d1), @($c2,$d2), @($c3,$d3) ) '2f7d13ffc87277c00e4324ed403fce2b7785cdc70be72cc51593f415c95d7056'
Patch-File 'plugin\tests\fsm_tests.cpp' '4df87e24f109a8374695082c807f70d6dc263f6f848473ac5573fbfdac956843' @( @($t0,$u0), @($t1,$u1) ) '30de3063a55c59852db72c8a195fff8818e25a54cddcb3fdf619294fbd318296'
Replace-File 'plugin\src\menu.cpp' '0a49ba149a17592c2e7366ea6a533cfa3d01d52c8625e35e081419cdee8445b7' $menu_new '857f213037aefc40a48e58a39752094b71af7f692f430905aba534751ae2be68'
Add-Content -LiteralPath (Join-Path $Project 'docs\KNOWN-ISSUES.md') -Encoding UTF8 -Value @"

## STEP 3e - always-present player cards + per-slot create
Four player rows (P1..P4) exist permanently; each opens its own card with device
choice and actions. Create is per-slot via Fsm::RequestPlayer(int) (wantSlot_ hint,
StartSpawn prefers it), so P3 can be created while P2 is absent. Fsm::slotState(i)
exposes empty/creating/live for the card. Queued targeted requests are never lost:
the last hint spawns first, the rest fall back to the lowest free slot.
FSM tests: 170 checks (added targeted-slot create).
"@
Write-Host "Backup: $bk"
Write-Host 'NEXT: powershell -NoProfile -ExecutionPolicy Bypass -File "C:\Arshia\GTA VI Co-oP\scripts\build-plugin.ps1"'
