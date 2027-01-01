# step3b-menu.ps1 -- STEP 3b: the F8 co-op menu, on the SDK's own ui toolkit.
# Adds plugin/src/menu.{hpp,cpp} (shvi::ui::Menu + shvi::vi::EngineBackend, which the
# core already binds to the shared draw list) and wires it into main.cpp. While the
# menu is open the fiber freezes clone movement and the backend calls
# UI_DISABLE_MENU_CONTROLS each frame, so navigation never leaks into the game.
#   F8 open/close   arrows navigate   Enter select   Esc/Backspace back
#   Add/Remove player, Reunite, P1 device choice, Toggle camera, live status.
$ErrorActionPreference = 'Stop'
$Project = 'C:\Arshia\GTA VI Co-oP'
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$bk = Join-Path $Project "backup\step3b-menu-$stamp"
New-Item -ItemType Directory -Force -Path $bk | Out-Null
function Sha([string]$s) {
  [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($s))).Replace('-','').ToLowerInvariant()
}
function New-File([string]$rel,[string]$content,[string]$sha) {
  $path = Join-Path $Project $rel
  $norm = $content -replace "`r`n","`n"
  if ((Sha $norm) -ne $sha) { throw "content hash mismatch for $rel" }
  $parent = Split-Path $path -Parent
  if (-not (Test-Path -LiteralPath $parent -PathType Container)) { New-Item -ItemType Directory -Force -Path $parent | Out-Null }
  if (Test-Path -LiteralPath $path -PathType Leaf) { Copy-Item -LiteralPath $path -Destination (Join-Path $bk (Split-Path $path -Leaf)) -Force }
  [IO.File]::WriteAllText($path, $norm, (New-Object Text.UTF8Encoding($false)))
  Write-Host "[OK] $rel  sha256=$sha (new)"
}
function Patch-File([string]$rel,[string]$curSha,[object[]]$edits,[string]$newSha) {
  $path = Join-Path $Project $rel
  if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "missing: $path" }
  $raw = [IO.File]::ReadAllText($path)
  $eol = if ($raw.Contains("`r`n")) { "`r`n" } else { "`n" }
  $t = $raw -replace "`r`n","`n"
  if ((Sha $t) -ne $curSha) { throw "$rel is not the expected revision - run the earlier fixes first" }
  foreach ($e in $edits) {
    $a = ($e[0] -replace "`r`n","`n"); $r = ($e[1] -replace "`r`n","`n")
    $cnt = ([regex]::Matches($t,[regex]::Escape($a))).Count
    if ($cnt -ne 1) { throw "anchor matched $cnt times in $rel - nothing changed" }
    $t = $t.Replace($a,$r)
  }
  if ((Sha $t) -ne $newSha) { throw "result hash mismatch for $rel - nothing changed" }
  Copy-Item -LiteralPath $path -Destination (Join-Path $bk (Split-Path $path -Leaf)) -Force
  [IO.File]::WriteAllText($path, ($t -replace "`n",$eol), (New-Object Text.UTF8Encoding($false)))
  Write-Host "[OK] $rel  sha256=$newSha"
}

$mh = @'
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

'@

$mc = @'
#include "menu.hpp"
#include "fsm.hpp"
#include "players.hpp"

#include <shvi/ui.hpp>
#include <shvi/vi_ui.hpp>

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
};

CoopMenu::CoopMenu() : p_(new Impl) {}
CoopMenu::~CoopMenu() { delete p_; }

bool CoopMenu::IsOpen() const { return p_->open; }

void CoopMenu::OnKey(std::uint32_t vk, int down) {
    if (!down) return;
    using A = shvi::ui::Action;
    A a = A::None;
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
    for (shvi::ui::Action a : local) p_->menu.Handle(a);
    p_->open = p_->menu.IsOpen();
    if (!p_->open) return false;

    // Rebuild each frame so labels/status are live; RestorePath keeps the cursor.
    const std::vector<int> path = p_->menu.Path();
    p_->menu = shvi::ui::Menu("CO-OP");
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

'@

$a0 = @'
#include "fsm.hpp"
#include "players.hpp"
'@

$n0 = @'
#include "fsm.hpp"
#include "players.hpp"
#include "menu.hpp"
'@

$a1 = @'
coop::Fsm* g_fsm = nullptr;
const shvi_api* g_api = nullptr;
'@

$n1 = @'
coop::Fsm* g_fsm = nullptr;
coop::menu::CoopMenu* g_menu = nullptr;
const shvi_api* g_api = nullptr;
'@

$a2 = @'
void OnKey(std::uint32_t vk, int down, void*) {

'@

$n2 = @'
void OnKey(std::uint32_t vk, int down, void*) {
    if (g_menu) g_menu->OnKey(vk, down);

'@

$a3 = @'
        g_world->TickControl(st == coop::State::Active, dt);
'@

$n3 = @'
        const bool menuOpen = g_menu && g_menu->IsOpen();
        g_world->TickControl(st == coop::State::Active && !menuOpen, dt);
        if (g_menu) g_menu->Render(*g_fsm, *g_world);
'@

$a4 = @'
    g_fsm = new coop::Fsm(*g_world, &Sink, nullptr);
    api->keyboard_register(&OnKey, nullptr);
'@

$n4 = @'
    g_fsm = new coop::Fsm(*g_world, &Sink, nullptr);
    g_menu = new coop::menu::CoopMenu();
    api->keyboard_register(&OnKey, nullptr);
'@

$a5 = @'
    delete g_fsm; g_fsm = nullptr;
    delete g_world; g_world = nullptr;
    g_api = nullptr;
'@

$n5 = @'
    delete g_menu; g_menu = nullptr;
    delete g_fsm; g_fsm = nullptr;
    delete g_world; g_world = nullptr;
    g_api = nullptr;
'@

$ca = @'
add_library(gta6_coop MODULE src/main.cpp src/players.cpp src/input.cpp)
'@

$cn = @'
add_library(gta6_coop MODULE src/main.cpp src/players.cpp src/input.cpp src/menu.cpp)
'@


New-File 'plugin\src\menu.hpp' $mh 'a3ec2937b58c1d37fa81e4b9c054b68e4158a702378519298c5dcb191d7d734c'
New-File 'plugin\src\menu.cpp' $mc '0afb5e337b6f1ea652f96f3d78cf6e47960157333e8b7f3b41b60e28a5284ac5'
Patch-File 'plugin\src\main.cpp' '1df85a193ab2d353388b83f9ab4e6bc6ef6f256eb063642a66ae5575ac60059e' @( @($a0,$n0), @($a1,$n1), @($a2,$n2), @($a3,$n3), @($a4,$n4), @($a5,$n5) ) '5e3293f2284fb0e3cdcd96cb8758007da4204c25247b46bc535720fdf1a2198d'
Patch-File 'plugin\CMakeLists.txt' '63e72f3087d6a6a1e1085bd4c89aea7f1db4559395140fa744d96b3a3e559a41' @( ,@($ca,$cn) ) '404e5862ce4e58e43c5726871cbc68bc836a57c32f8fd9ceb50fd5302b870306'
Write-Host "Backup: $bk"
Write-Host 'NEXT: powershell -NoProfile -ExecutionPolicy Bypass -File "C:\Arshia\GTA VI Co-oP\scripts\build-plugin.ps1"'
