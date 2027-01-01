# step3d-cards.ps1 -- per-player CARDS in the menu (architecture for future
# per-player features). Each live clone owns a submenu page:
#   Health / Using / Bring to me / Remove THIS player / Device
# so "remove P3, keep P2+P4" is now possible. The engine layer was already
# per-index (Fsm::RemovePlayer(i), GameWorld::RemoveSlot(i)); this exposes it and
# adds ReuniteOne(i) + CloneHealthPercent(i). Future inventory/outfit/character
# rows go INSIDE the same card - no menu redesign.
$ErrorActionPreference = 'Stop'
$Project = 'C:\Arshia\GTA VI Co-oP'
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$bk = Join-Path $Project "backup\step3d-$stamp"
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

$ha = @'
    int ClonePadOverride(int cloneIndex) const;
'@

$hn = @'
    int ClonePadOverride(int cloneIndex) const;

    // Per-player operations (the engine layer was already per-index; the menu
    // now exposes it): bring ONE clone to the protagonist, and read its health.
    bool ReuniteOne(int cloneIndex);
    int CloneHealthPercent(int cloneIndex) const;  // -1 = unknown
'@

$pa = @'
void GameWorld::RemoveSlot(int cloneIndex) {
'@

$pn = @'
bool GameWorld::ReuniteOne(int cloneIndex) {
    if (cloneIndex < 0 || cloneIndex > 2) return false;
    const Ref actor = p_->live[cloneIndex];
    if (!Valid(actor)) return false;
    const Ref player = A::PLAYER_PED_ID();
    if (!Dispatched() || !Valid(player)) return false;
    if (shvi::native_exists("DOES_ENTITY_EXIST") && !A::DOES_ENTITY_EXIST(actor)) {
        p_->live[cloneIndex] = Ref{};
        return false;
    }
    const Vec3 spot = SpotNearPlayer(player, cloneIndex);
    if (!Finite(spot)) return false;
    A::SET_ENTITY_COORDS(actor, spot, false, false, false, false, 0.0f);
    if (!Dispatched()) return false;
    char line[96];
    std::snprintf(line, sizeof(line), "coop: P%d brought to protagonist", cloneIndex + 2);
    Log(line);
    return true;
}

int GameWorld::CloneHealthPercent(int cloneIndex) const {
    if (cloneIndex < 0 || cloneIndex > 2) return -1;
    const Ref actor = p_->live[cloneIndex];
    if (!Valid(actor)) return -1;
    if (!shvi::native_exists("GET_ENTITY_HEALTH")) return -1;
    const int cur = A::GET_ENTITY_HEALTH(actor);
    if (!Dispatched()) return -1;
    int maxv = 0;
    if (shvi::native_exists("GET_ENTITY_MAX_HEALTH")) {
        maxv = A::GET_ENTITY_MAX_HEALTH(actor, false);
        if (!Dispatched()) maxv = 0;
    }
    if (maxv <= 0) maxv = 100;  // engine default when the max is not exposed
    if (cur < 0) return 0;
    const int pct = static_cast<int>((static_cast<long long>(cur) * 100) / maxv);
    return pct > 100 ? 100 : pct;
}

void GameWorld::RemoveSlot(int cloneIndex) {
'@

$ma = @'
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


'@

$mn = @'
    // Per-player CARDS: each live clone owns a page, so future per-player
    // features (inventory, outfit, character) are rows inside that page rather
    // than a redesign of the menu. The engine layer is already per-index.
    for (int i = 0; i < 3; ++i) {
        if (!world.CloneAlive(i)) continue;
        char title[24];
        std::snprintf(title, sizeof(title), "PLAYER %d", i + 2);
        shvi::ui::Page& card = p_->menu.AddPage(title);

        const int hp = world.CloneHealthPercent(i);
        char hpline[48];
        if (hp < 0) std::snprintf(hpline, sizeof(hpline), "Health: unknown");
        else std::snprintf(hpline, sizeof(hpline), "Health: %d%%", hp);
        card.Section(hpline);
        const int cur = world.ClonePad(i);
        char use[48];
        std::snprintf(use, sizeof(use), cur < 0 ? "Using: none (no free pad)" : "Using: Controller %d", cur + 1);
        card.Section(use);

        card.Section("ACTIONS");
        card.Button("Bring to me", [&world, i] { world.ReuniteOne(i); });
        card.Button("Remove this player", [&fsm, i] { fsm.RemovePlayer(i); });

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

        char padname[24];
        if (cur < 0) std::snprintf(padname, sizeof(padname), "no pad");
        else std::snprintf(padname, sizeof(padname), "Controller %d", cur + 1);
        char row[64];
        std::snprintf(row, sizeof(row), "Player %d  (%s)", i + 2, padname);
        root.Submenu(row, card);
    }


'@

$da = @'
    root.Button("Remove last player", [&fsm] {
        for (int i = 2; i >= 0; --i) if (fsm.RemovePlayer(i)) break;
    });

'@

$dn = @'

'@


Patch-File 'plugin\src\players.hpp' '5373ef30928752e0107888dc407e7cc81b33544ab34fe78962d21feee99ea7a4' @( ,@($ha,$hn) ) 'ccce0d7ac877e1f11fe8646caac459d9cdddc81077eff41d1281ccbbfd850307'
Patch-File 'plugin\src\players.cpp' 'b83a94b7bc04bcaa5275900e599c2f3c9f977a5aa1c0470f898c83b0d6ac165d' @( ,@($pa,$pn) ) 'f697859e0b26308f98ba8fe683ffa070b4178f7f0bc4321af351855bd63f45e7'
Patch-File 'plugin\src\menu.cpp'    '83c2f239d926ba023a327ce4c08efb07f3601ca94fdf34747e01a53a5901a9a0' @( @($ma,$mn), @($da,$dn) ) '0a49ba149a17592c2e7366ea6a533cfa3d01d52c8625e35e081419cdee8445b7'
Add-Content -LiteralPath (Join-Path $Project 'docs\KNOWN-ISSUES.md') -Encoding UTF8 -Value @"

## STEP 3d - per-player cards (menu architecture)
Each live clone owns a submenu page (Health / Using / Bring to me / Remove THIS
player / Device). Removing one specific player while the others stay is now
possible; the engine layer was already per-index. Future per-player features
(inventory, outfit, character swap incl. story characters AND ambient NPCs) are
rows inside the same card, so the menu shape does not change again.
Still missing for full independence: per-clone lifecycle substate (a clone that
dies is untracked by the global REUNITING path) - planned as step 3e.
"@
Write-Host "Backup: $bk"
Write-Host 'NEXT: powershell -NoProfile -ExecutionPolicy Bypass -File "C:\Arshia\GTA VI Co-oP\scripts\build-plugin.ps1"'
