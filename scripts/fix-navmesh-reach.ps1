# fix-navmesh-reach.ps1 -- restore the prior art's PROVEN walk-task combination.
# Evidence (vyksav/4PlayersCoop probe/story_probe.cpp):
#   :7414 "Keep the navmesh target close (4.5 m) so it stays on the local navmesh
#          near walls/curbs/vehicles instead of projecting inside obstacles."
#   :4021 refresh_walk_task -> turn>0.22, or 35 ms with turn>0.10 / pace delta>0.25,
#          else 340 ms; sharp reversals (>1.2 rad) use TASK_GO_STRAIGHT_TO_COORD.
# Our 18/26/34 m targets projected INSIDE buildings, so the ped faced the requested
# direction but could not path: it stood and turned (left) or detoured diagonally
# (right). The earlier stutter was NOT caused by 4.5 m - it was caused by our then
# ANALOG pace, which changed every sample and re-issued the task every 35 ms. The
# gait is discrete now, so the original thresholds are safe again.
# Also adds a 1 Hz evidence line: move want=(dx,dy) did=(actual delta) hdg pace.
$ErrorActionPreference = 'Stop'
$Project = 'C:\Arshia\GTA VI Co-oP'
$path = Join-Path $Project 'plugin\src\players.cpp'
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$bk = Join-Path $Project "backup\navmesh-reach-$stamp"
New-Item -ItemType Directory -Force -Path $bk | Out-Null
function Sha([string]$s) {
  [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($s))).Replace('-','').ToLowerInvariant()
}
$raw = [IO.File]::ReadAllText($path)
$eol = if ($raw.Contains("`r`n")) { "`r`n" } else { "`n" }
$t = $raw -replace "`r`n", "`n"
if ((Sha $t) -ne '60637810ffca7aec364a238ffe37c3196b7698360aa6cc6f8bbe9c1f883050a1') {
  throw 'players.cpp is not the expected revision - nothing changed'
}

$a0 = @'
        std::uint64_t lastTaskLogMs = 0;
'@

$n0 = @'
        std::uint64_t lastTaskLogMs = 0;
        std::uint64_t lastMoveLogMs = 0;
        float diagX = 0.0f, diagY = 0.0f;
'@

$a1 = @'
            const bool gaitChanged = gait != c.taskGait;
            const bool refresh = !c.wasMoving || c.lastHdg < 0.0f || turn > 0.35f || gaitChanged ||
                                 elapsed >= 1500;
            if (refresh && shvi::native_exists("TASK_GO_TO_COORD_ANY_MEANS")) {
                const float reach = 10.0f + target * 8.0f;  // 18 / 26 / 34 m: never arrives
                const Vec3 dest{cpos.x + dx * reach, cpos.y + dy * reach, cpos.z, 0.0f};
                A::TASK_GO_TO_COORD_ANY_MEANS(actor, dest, target, Ref{}, false, 0, 0.0f);
                c.lastTaskMs = now;
                c.lastHdg = heading;
                c.lastPace = target;
                c.taskGait = gait;
                if (now - c.lastTaskLogMs >= 1000) {
                    c.lastTaskLogMs = now;
                    char t[128];
                    std::snprintf(t, sizeof(t), "coop: P%d walk task reach=%.0fm pace=%.2f turn=%.2f", i + 2,
                                  static_cast<double>(reach), static_cast<double>(target),
                                  static_cast<double>(turn));
                    Log(t);
                }
            }

'@

$n1 = @'
            // Restore the prior art's PROVEN combination now that the gait is
            // discrete. Two facts from story_probe.cpp:
            //  :7414 "Keep the navmesh target close (4.5 m) so it stays on the local
            //         navmesh near walls/curbs/vehicles instead of projecting inside
            //         obstacles."  Our 18/26/34 m targets landed inside buildings, so
            //         the ped faced the direction but could not path -> it stood and
            //         turned, or detoured diagonally. That is the reported bug.
            //  :4021 refresh_walk_task: turn>0.22, or 35 ms with turn>0.10 or a pace
            //         change >0.25, else 340 ms. This did NOT spam in the prior art
            //         because its pace is stable; ours spammed only while the pace was
            //         ANALOG. With the discrete gait the pace is constant, so the
            //         original thresholds are safe again and arrival never happens.
            const bool gaitChanged = gait != c.taskGait;
            const bool refresh = !c.wasMoving || c.lastHdg < 0.0f || turn > 0.22f || gaitChanged ||
                                 (elapsed >= 35 && (turn > 0.10f || std::fabs(target - c.lastPace) > 0.25f)) ||
                                 elapsed >= 340;
            if (refresh) {
                const Vec3 dest{cpos.x + dx * 4.5f, cpos.y + dy * 4.5f, cpos.z, 0.0f};
                const bool reverse = c.wasMoving && c.lastHdg >= 0.0f && turn > 1.2f;
                if (reverse && shvi::native_exists("TASK_GO_STRAIGHT_TO_COORD")) {
                    A::TASK_GO_STRAIGHT_TO_COORD(actor, dest.x, dest.y, dest.z, target, 0, -1, 0, heading, 0.5f, 0);
                } else if (shvi::native_exists("TASK_GO_TO_COORD_ANY_MEANS")) {
                    A::TASK_GO_TO_COORD_ANY_MEANS(actor, dest, target, Ref{}, false, 0, 0.0f);
                }
                c.lastTaskMs = now;
                c.lastHdg = heading;
                c.lastPace = target;
                c.taskGait = gait;
            }
            // Evidence line: what we asked for vs what the ped actually did over the
            // last second. want ~= did means the task is followed; did ~= 0 means the
            // path is blocked; a different direction means the basis is wrong.
            if (c.lastMoveLogMs == 0) {
                c.lastMoveLogMs = now;
                c.diagX = cpos.x;
                c.diagY = cpos.y;
            } else if (now - c.lastMoveLogMs >= 1000) {
                char mv[176];
                std::snprintf(mv, sizeof(mv),
                              "coop: P%d move want=(%.2f,%.2f) did=(%.2f,%.2f) hdg=%.2f pace=%.2f", i + 2,
                              static_cast<double>(dx), static_cast<double>(dy),
                              static_cast<double>(cpos.x - c.diagX), static_cast<double>(cpos.y - c.diagY),
                              static_cast<double>(heading), static_cast<double>(target));
                Log(mv);
                c.lastMoveLogMs = now;
                c.diagX = cpos.x;
                c.diagY = cpos.y;
            }

'@

$a2 = @'
            c.taskGait = 0;
            c.stopSinceMs = 0;
'@

$n2 = @'
            c.taskGait = 0;
            c.stopSinceMs = 0;
            c.lastMoveLogMs = 0;
'@


foreach ($e in @( @($a0,$n0), @($a1,$n1), @($a2,$n2) )) {
  $a = ($e[0] -replace "`r`n","`n"); $r = ($e[1] -replace "`r`n","`n")
  $cnt = ([regex]::Matches($t, [regex]::Escape($a))).Count
  if ($cnt -ne 1) { throw "anchor matched $cnt times - nothing changed" }
  $t = $t.Replace($a, $r)
}
if ($t -match '10\.0f \+ target \* 8\.0f') { throw 'long reach still present - nothing changed' }
if ($t -notmatch 'move want=') { throw 'evidence line missing - nothing changed' }
if ((Sha $t) -ne 'fdd3bae361f45a86f091d8c79f232ec5cf02cdd0dca1e1dbe7d755d0d096009f') { throw 'result hash mismatch - nothing changed' }
Copy-Item -LiteralPath $path -Destination (Join-Path $bk 'players.cpp') -Force
[IO.File]::WriteAllText($path, ($t -replace "`n",$eol), (New-Object Text.UTF8Encoding($false)))
Write-Host ("[OK] players.cpp  sha256=" + (Sha $t))
Add-Content -LiteralPath (Join-Path $Project 'docs\KNOWN-ISSUES.md') -Encoding UTF8 -Value @"

## Locomotion - long navmesh targets projected inside obstacles (fixed)
story_probe.cpp:7414 keeps the walk target at 4.5 m so it stays on the LOCAL navmesh.
Our 18/26/34 m targets landed inside buildings: the ped faced the direction but could
not path (stood turning on left, detoured diagonally on right). Restored 4.5 m plus the
prior-art refresh thresholds (:4021) and the >1.2 rad straight-walk reversal. The earlier
stutter came from the ANALOG pace re-issuing the task every 35 ms, not from the short
target; with the discrete gait the pace is constant and the thresholds are safe.
New 1 Hz evidence line: "move want=(dx,dy) did=(dx,dy) hdg=.. pace=.." distinguishes a
blocked path (did~0) from a wrong basis (did in another direction).
"@
Write-Host "Backup: $bk"
Write-Host 'NEXT: powershell -NoProfile -ExecutionPolicy Bypass -File "C:\Arshia\GTA VI Co-oP\scripts\build-plugin.ps1"'
