# step3c-devices.ps1 -- device management in the menu, on exact disk bytes.
#  1) P1 device list shows ONLY connected pads (+ Host default / Keyboard).
#  2) Every live clone gets a menu row: P2/P3/P4 device = Auto or a specific pad.
#     The override wins while its pad is connected and free; otherwise auto.
#  3) Identification without guessing: wiggle any stick/trigger and its row shows
#     [active] for 1.5 s - you SEE which physical pad each "Controller N" is.
#     (Real device NAMES need a host-page v2 that carries identity; the host fills
#     slots dynamically - verified in our host patch - so plugin-side name mapping
#     would be a guess. Identity-by-activity is exact; names come with host v2.)
# All edits are exact-anchor with hash gates; menu.cpp is a full-file replacement
# gated on its current hash. Originals are backed up.
$ErrorActionPreference = 'Stop'
$Project = 'C:\Arshia\GTA VI Co-oP'
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$bk = Join-Path $Project "backup\step3c-$stamp"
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

$ih_a = @'
bool Available();
'@

$ih_n = @'
bool Available();
// Bitmask of live pads (bit k = Controller k+1). 0 when the page is absent.
std::uint32_t ConnectedMask();
'@

$ic_a = @'
bool Available() { return Cached() != nullptr; }
'@

$ic_n = @'
bool Available() { return Cached() != nullptr; }

std::uint32_t ConnectedMask() {
    Page* page = Cached();
    return page ? page->connected.load(std::memory_order_relaxed) : 0u;
}
'@

$pa0 = @'
    struct Control {
        int pad = -1;
'@

$pn0 = @'
    struct Control {
        int pad = -1;
        int padOverride = -1;  // menu override: -1 auto, 0..3 fixed pad
'@

$pa1 = @'
        if (c.pad >= 0 && c.pad < 4 && snap.pads[c.pad].connected && !used[c.pad]) {
            used[c.pad] = true;
        } else {
            c.pad = -1;
            c.wasMoving = false;
            for (int k = 0; k < 4; ++k) {
                if (!used[k] && snap.pads[k].connected) { c.pad = k; used[k] = true; break; }
            }
        }
'@

$pn1 = @'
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
'@

$pa2 = @'
int GameWorld::ClonePad(int cloneIndex) const {
    if (cloneIndex < 0 || cloneIndex > 2) return -1;
    return p_->ctrl[cloneIndex].pad;
}
'@

$pn2 = @'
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
    std::snprintf(line, sizeof(line), "coop: P%d device override = %s%d", cloneIndex + 2,
                  pad < 0 ? "auto" : "controller ", pad < 0 ? 0 : pad + 1);
    Log(line);
}

int GameWorld::ClonePadOverride(int cloneIndex) const {
    if (cloneIndex < 0 || cloneIndex > 2) return -1;
    return p_->ctrl[cloneIndex].padOverride;
}
'@

$pa3 = @'
    for (int i = 0; i < 3; ++i) {
        p_->ctrl[i].pad = -1;
        p_->ctrl[i].wasMoving = false;
        p_->loggedPads[i] = -2;
    }
'@

$pn3 = @'
    for (int i = 0; i < 3; ++i) {
        p_->ctrl[i].pad = -1;
        p_->ctrl[i].padOverride = -1;
        p_->ctrl[i].wasMoving = false;
        p_->loggedPads[i] = -2;
    }
'@

$ha = @'
    int ClonePad(int cloneIndex) const;   // -1 = no device assigned
'@

$hn = @'
    int ClonePad(int cloneIndex) const;   // -1 = no device assigned
    bool CloneAlive(int cloneIndex) const;
    // Manual device override from the menu: pad 0..3, or -1 = automatic.
    void SetClonePad(int cloneIndex, int pad);
    int ClonePadOverride(int cloneIndex) const;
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
    // Choice mappings rebuilt every frame; callbacks fired by Handle() use the
    // PREVIOUS frame's mapping, which matches what is on screen at that moment.
    std::vector<int> p1Routes;    // choice index -> route code
    int p1Index = 0;
    std::vector<int> clonePads[3];// choice index -> pad (-1 = auto)
    int cloneIndex[3] = {0, 0, 0};
    std::uint64_t lastActiveMs[4] = {0, 0, 0, 0};  // stick/button activity per pad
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

    root.Section("PLAYERS");
    root.Button("Add player (P2-P4)", [&fsm] { fsm.RequestPlayer(); });
    root.Button("Remove last player", [&fsm] {
        for (int i = 2; i >= 0; --i) if (fsm.RemovePlayer(i)) break;
    });
    root.Button("Reunite now", [&fsm] { fsm.RequestReunite(); });

    // P1 device: ONLY what is actually connected (plus keyboard / host default).
    root.Section("PLAYER 1 INPUT");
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
    root.Choice("P1 device", &p_->p1Index, p1Options, [this, &world] {
        const int j = p_->p1Index;
        if (j >= 0 && j < static_cast<int>(p_->p1Routes.size())) world.SetP1Route(p_->p1Routes[j]);
    });

    // Per-clone device rows: registered as soon as the clone is alive.
    for (int i = 0; i < 3; ++i) {
        if (!world.CloneAlive(i)) continue;
        char sec[32];
        std::snprintf(sec, sizeof(sec), "PLAYER %d", i + 2);
        root.Section(sec);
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
        char lbl[32];
        std::snprintf(lbl, sizeof(lbl), "P%d device", i + 2);
        root.Choice(lbl, &p_->cloneIndex[i], opts, [this, &world, i] {
            const int j = p_->cloneIndex[i];
            if (j >= 0 && j < static_cast<int>(p_->clonePads[i].size())) world.SetClonePad(i, p_->clonePads[i][j]);
        });
        const int cur = world.ClonePad(i);
        char nowl[64];
        std::snprintf(nowl, sizeof(nowl), cur < 0 ? "Using: none (no free pad)" : "Using: Controller %d", cur + 1);
        root.Section(nowl);
    }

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
    root.Section("Wiggle a stick: its row shows [active]");
    root.Section("F8 close   Enter select   Esc back");

    p_->menu.RestorePath(path);
    const shvi::ui::DrawList dl = p_->menu.Layout(p_->style);
    shvi::ui::Submit(p_->backend, dl);
    shvi::vi::DisableMenuControls();
    return true;
}

}  // namespace coop::menu

'@


Patch-File 'plugin\src\input.hpp'   'ea9d662ebb209be4e2ec35bee40dde2372f1f4c10c0609599b03906e982196ef' @( ,@($ih_a,$ih_n) ) '879f61047a2f291dcce5716dc652b690725f084751009385ec566ed9cefc4e38'
Patch-File 'plugin\src\input.cpp'   '1a2ca22751cb0aeea0d67e4d3e16615fa9c06f5252f45e11e04a6e663612918f' @( ,@($ic_a,$ic_n) ) 'da2f95e755e701674a342afc9cc29cae5e7f35e6fdcfac0126b9c233ffb8c95a'
Patch-File 'plugin\src\players.cpp' '8d12c391421ba6c75f97ed309294cbf6ec2bd337a7338a806c350e725cce1fd9' @( @($pa0,$pn0), @($pa1,$pn1), @($pa2,$pn2), @($pa3,$pn3) ) 'f843ef3552b3ad7bec32aef01e33830a67c9cb1fbfaad725566cde641925c2bc'
Patch-File 'plugin\src\players.hpp' '0e3cc205e488862b3ab76c2ad81ab50aa8ea4355b5fc1c41369980f8c548ebc2' @( ,@($ha,$hn) ) '5373ef30928752e0107888dc407e7cc81b33544ab34fe78962d21feee99ea7a4'
Replace-File 'plugin\src\menu.cpp'  'f7b6d6ee5e785f67e89a3c92e73bd06a6a0bc054e34f8df513fc7afe53ed50c4' $menu_new '83c2f239d926ba023a327ce4c08efb07f3601ca94fdf34747e01a53a5901a9a0'
Add-Content -LiteralPath (Join-Path $Project 'docs\KNOWN-ISSUES.md') -Encoding UTF8 -Value @"

## STEP 3c - device management in the menu
P1 device list is built from the live connected mask (no phantom options). Each
live clone registers a menu row with Auto/fixed pad choice; the override wins while
its pad is connected and free. Identification: wiggling a stick marks its row
[active] for 1.5 s. Real device NAMES are deferred: the host assigns bridge slots
dynamically (verified in patches/tequila-0.8.2-coop.patch, CoopSlots::sample), so a
plugin-side name table would be a guess; names arrive with a host page v2 carrying
per-slot identity. Known: only 2 of 3 physical pads reach the host (mask 3) - a
host/enumeration issue to chase separately.
"@
Write-Host "Backup: $bk"
Write-Host 'NEXT: powershell -NoProfile -ExecutionPolicy Bypass -File "C:\Arshia\GTA VI Co-oP\scriptsuild-plugin.ps1"'
