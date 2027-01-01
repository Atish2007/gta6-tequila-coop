# fix-reunite-crash.ps1 -- cancel a clone's walk task BEFORE teleporting it.
# Crash (reports/own-20270101-134935): "Reunite all" from the menu while P2/P3/P4
# were walking -> null write on the game TASK thread (+0x2215c35, base +0x2215eca).
# Root cause: ReuniteAll/ReuniteOne teleport a ped that still has an active walk
# task; the task thread writes through the moved entity. The staged auto-reunion
# after P1 death never hit this because the clones had already stopped. Fix: clear
# the task (SET_PED_KEEP_TASK false + CLEAR_PED_TASKS) and reset the control state
# before SET_ENTITY_COORDS, in BOTH reunite paths. Matches brief §4.6 (cancel
# pending tasks on any state change). Exact-anchor edits; backup; build gate.
$ErrorActionPreference = 'Stop'
$path = 'C:\Arshia\GTA VI Co-oP\plugin\src\players.cpp'
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$bk = "C:\Arshia\GTA VI Co-oP\backup\reunite-crash-$stamp"
New-Item -ItemType Directory -Force -Path $bk | Out-Null
$raw=[IO.File]::ReadAllText($path); $eol= if($raw.Contains("`r`n")){"`r`n"}else{"`n"}
$t=$raw -replace "`r`n","`n"
if ($t -notmatch 'c\.smoothedPace = target;') { throw 'not the expected revision (lockstep missing) - nothing changed' }
if ($t -notmatch 'walk task not accepted') { throw 'not the expected revision (stall fix missing) - nothing changed' }
if ($t -notmatch 'GameWorld::ReuniteOne') { throw 'not the expected revision (3d missing) - nothing changed' }

$ra = @'
        const Vec3 spot = SpotNearPlayer(player, i);
        if (!Finite(spot)) { all = false; continue; }
        A::SET_ENTITY_COORDS(p_->live[i], spot, false, false, false, false, 0.0f);
'@

$rn = @'
        const Vec3 spot = SpotNearPlayer(player, i);
        if (!Finite(spot)) { all = false; continue; }
        // Cancel the clone's movement task BEFORE teleporting. Teleporting a ped
        // that is mid walk-task corrupts the game's task thread (null write at
        // +0x2215c35) - the crash when "Reunite all" is pressed while clones walk.
        if (shvi::native_exists("SET_PED_KEEP_TASK")) A::SET_PED_KEEP_TASK(p_->live[i], false);
        if (shvi::native_exists("CLEAR_PED_TASKS")) A::CLEAR_PED_TASKS(p_->live[i], false, false);
        p_->ctrl[i].wasMoving = false;
        p_->ctrl[i].lastHdg = -10.0f;
        p_->ctrl[i].taskGait = 0;
        p_->ctrl[i].lastTaskMs = 0;
        A::SET_ENTITY_COORDS(p_->live[i], spot, false, false, false, false, 0.0f);
'@

$oa = @'
    const Vec3 spot = SpotNearPlayer(player, cloneIndex);
    if (!Finite(spot)) return false;
    A::SET_ENTITY_COORDS(actor, spot, false, false, false, false, 0.0f);
'@

$on = @'
    const Vec3 spot = SpotNearPlayer(player, cloneIndex);
    if (!Finite(spot)) return false;
    // Cancel the movement task before teleporting (same task-thread crash guard).
    if (shvi::native_exists("SET_PED_KEEP_TASK")) A::SET_PED_KEEP_TASK(actor, false);
    if (shvi::native_exists("CLEAR_PED_TASKS")) A::CLEAR_PED_TASKS(actor, false, false);
    p_->ctrl[cloneIndex].wasMoving = false;
    p_->ctrl[cloneIndex].lastHdg = -10.0f;
    p_->ctrl[cloneIndex].taskGait = 0;
    p_->ctrl[cloneIndex].lastTaskMs = 0;
    A::SET_ENTITY_COORDS(actor, spot, false, false, false, false, 0.0f);
'@


foreach ($e in @( @($ra,$rn), @($oa,$on) )) {
  $a=($e[0] -replace "`r`n","`n"); $r=($e[1] -replace "`r`n","`n")
  if (([regex]::Matches($t,[regex]::Escape($a))).Count -ne 1) { throw 'reunite anchor not unique - nothing changed' }
  $t=$t.Replace($a,$r)
}
if (([regex]::Matches($t,[regex]::Escape('A::SET_ENTITY_COORDS(p_->live[i], spot'))).Count -ne 1) { throw 'ReuniteAll teleport count wrong - nothing changed' }
if ($t -notmatch 'CLEAR_PED_TASKS\(p_->live\[i\], false, false\)') { throw 'ReuniteAll guard missing - nothing changed' }
if ($t -notmatch 'CLEAR_PED_TASKS\(actor, false, false\)') { throw 'ReuniteOne guard missing - nothing changed' }
Copy-Item -LiteralPath $path -Destination (Join-Path $bk 'players.cpp') -Force
[IO.File]::WriteAllText($path,($t -replace "`n",$eol),(New-Object Text.UTF8Encoding($false)))
Write-Host '[OK] players.cpp patched (reunite clears walk task before teleport)'
Write-Host ('Backup: ' + $bk)
Write-Host 'NEXT: powershell -NoProfile -ExecutionPolicy Bypass -File "C:\Arshia\GTA VI Co-oP\scripts\build-plugin.ps1"'
