# fix-menu-open.ps1 -- THE menu bug: a rebuilt Menu starts CLOSED.
# Render() rebuilds the menu every frame for live labels. shvi::ui::Menu's
# constructor starts closed, so the frame that processed F8 rebuilt a CLOSED menu,
# Layout() returned nothing, and the NEXT tick read IsOpen()==false and treated the
# menu as closed again. F8 appeared to do nothing; no crash. Fix: SetOpen(true)
# after every rebuild. Also: debounce F8 (key repeat arrives as extra downs and
# would toggle rapidly), and add evidence logs: "F8 received", "open"/"closed",
# and whether the draw natives are bound. Include shvi.hpp directly (IWYU).
$ErrorActionPreference = 'Stop'
$Project = 'C:\Arshia\GTA VI Co-oP'
$path = Join-Path $Project 'plugin\src\menu.cpp'
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$bk = Join-Path $Project "backup\menu-open-$stamp"
New-Item -ItemType Directory -Force -Path $bk | Out-Null
function Sha([string]$s) {
  [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($s))).Replace('-','').ToLowerInvariant()
}
$raw = [IO.File]::ReadAllText($path)
$eol = if ($raw.Contains("`r`n")) { "`r`n" } else { "`n" }
$t = $raw -replace "`r`n", "`n"
if ((Sha $t) -ne '0afb5e337b6f1ea652f96f3d78cf6e47960157333e8b7f3b41b60e28a5284ac5') {
  throw 'menu.cpp is not the expected revision - nothing changed'
}

$a0 = @'
#include <shvi/ui.hpp>
#include <shvi/vi_ui.hpp>

#include <cstdio>
'@

$n0 = @'
#include <shvi/shvi.hpp>
#include <shvi/ui.hpp>
#include <shvi/vi_ui.hpp>

#include <windows.h>

#include <atomic>
#include <cstdio>
'@

$a1 = @'
    int deviceIndex = 0;
    bool open = false;
'@

$n1 = @'
    int deviceIndex = 0;
    bool open = false;
    std::uint64_t lastF8Ms = 0;   // window thread only
    std::atomic<int> f8Count{0};  // logged from the fiber
'@

$a2 = @'
    using A = shvi::ui::Action;
    A a = A::None;
    switch (vk) {
'@

$n2 = @'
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
'@

$a3 = @'
    for (shvi::ui::Action a : local) p_->menu.Handle(a);
    p_->open = p_->menu.IsOpen();
    if (!p_->open) return false;
'@

$n3 = @'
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
'@

$a4 = @'
    p_->menu = shvi::ui::Menu("CO-OP");
    shvi::ui::Page& root = p_->menu.Root();
'@

$n4 = @'
    p_->menu = shvi::ui::Menu("CO-OP");
    // THE FIX: a freshly constructed Menu starts CLOSED. We rebuild every frame
    // for live labels, so without SetOpen(true) the rebuilt menu rendered nothing
    // and the next tick read IsOpen()==false and treated it as closed again - F8
    // appeared to do nothing. Re-assert the open state on every rebuild.
    p_->menu.SetOpen(true);
    shvi::ui::Page& root = p_->menu.Root();
'@


foreach ($e in @( @($a0,$n0), @($a1,$n1), @($a2,$n2), @($a3,$n3), @($a4,$n4) )) {
  $a = ($e[0] -replace "`r`n","`n"); $r = ($e[1] -replace "`r`n","`n")
  $cnt = ([regex]::Matches($t, [regex]::Escape($a))).Count
  if ($cnt -ne 1) { throw "anchor matched $cnt times - nothing changed" }
  $t = $t.Replace($a, $r)
}
if ($t -notmatch 'SetOpen\(true\)') { throw 'fix missing - nothing changed' }
if ((Sha $t) -ne 'f7b6d6ee5e785f67e89a3c92e73bd06a6a0bc054e34f8df513fc7afe53ed50c4') { throw 'result hash mismatch - nothing changed' }
Copy-Item -LiteralPath $path -Destination (Join-Path $bk 'menu.cpp') -Force
[IO.File]::WriteAllText($path, ($t -replace "`n",$eol), (New-Object Text.UTF8Encoding($false)))
Write-Host ("[OK] menu.cpp  sha256=" + (Sha $t))
Add-Content -LiteralPath (Join-Path $Project 'docs\KNOWN-ISSUES.md') -Encoding UTF8 -Value @"

## Menu never appeared - rebuilt Menu starts closed (fixed)
Render() rebuilds shvi::ui::Menu each frame for live labels; the constructor starts
CLOSED, so the F8 frame drew nothing and the next tick saw IsOpen()==false. Fix:
SetOpen(true) after every rebuild. F8 is debounced 250 ms (key repeat = extra downs).
Evidence logs added: "coop menu: F8 received", "open"/"closed", draw-native binding.
"@
Write-Host "Backup: $bk"
Write-Host 'NEXT: powershell -NoProfile -ExecutionPolicy Bypass -File "C:\Arshia\GTA VI Co-oP\scripts\build-plugin.ps1"'
