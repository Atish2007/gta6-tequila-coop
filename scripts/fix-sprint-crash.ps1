# fix-sprint-crash.ps1 -- remove the -1 teleport read + throttle task churn.
# Crash evidence (reports/own-20270101-105714): NEW signature, read 0xFFFFFFFFFFFFFFFF
# (== -1) on the game TASK thread (+0x2215eca at the stack base), during frantic
# sprint + sharp turns + rapid L3. Our straight-walk task passed timeBeforeTeleport=-1;
# that -1 is the strongest match for the -1 read. Fix:
#  1) Always use the navmesh task TASK_GO_TO_COORD_ANY_MEANS; remove TASK_GO_STRAIGHT_TO_COORD
#     (the -1 teleport path). Continuous steering stays with SET_PED_DESIRED_HEADING.
#  2) Hard 110 ms floor between movement-task re-issues (start immediate, 340 ms keep-alive),
#     capping task allocations on the game task thread under stress.
# Keeps the pace-scaled reach (sprint fix) and stick-hold. Honest: new signature, this
# targets the -1 read + churn; needs a sprint stress re-test.
$ErrorActionPreference = 'Stop'
$path = 'C:\Arshia\GTA VI Co-oP\plugin\src\players.cpp'
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$bk = "C:\Arshia\GTA VI Co-oP\backup\sprint-crash-$stamp"
New-Item -ItemType Directory -Force -Path $bk | Out-Null
function Sha([string]$s){[BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($s))).Replace('-','').ToLowerInvariant()}
$raw=[IO.File]::ReadAllText($path); $eol= if($raw.Contains("`r`n")){"`r`n"}else{"`n"}
$t=$raw -replace "`r`n","`n"

if ((Sha $t) -ne 'ab77657cc1159032d1ea431a35b0441c8170527c04332841f03cf64c765e6eee') { throw 'players.cpp not the expected revision - nothing changed' }

$a0 = @'
            const bool gaitChanged = gait != c.taskGait;
            const bool refresh = !c.wasMoving || c.lastHdg < 0.0f || turn > 0.22f || gaitChanged ||
                                 (elapsed >= 35 && (turn > 0.10f || std::fabs(target - c.lastPace) > 0.25f)) ||
                                 elapsed >= 340;
            if (refresh) {
                // Reach scales with pace: at sprint (3.0) the ped covers ~6 m/s,
                // so a fixed 4.5 m goal is reached between refreshes -> arrive/brake
                // loop (the sprint stutter). Keep the goal ahead of the ped.
                const float reach = 4.5f + target * 2.0f;  // 6.5 / 8.5 / 10.5 m
                const Vec3 dest{cpos.x + dx * reach, cpos.y + dy * reach, cpos.z, 0.0f};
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
'@

$n0 = @'
            const bool gaitChanged = gait != c.taskGait;
            // Hard floor: never re-issue a movement task faster than ~9 Hz. Start is
            // immediate; turns/gait/pace changes wait for the floor; a 340 ms keep-alive
            // refreshes a long goal. This caps task allocations on the game's task thread
            // during frantic sprint + sharp turns (the crash conditions).
            const bool startNow = !c.wasMoving || c.lastHdg < 0.0f;
            const bool refresh = startNow ||
                                 (elapsed >= 110 && (turn > 0.22f || gaitChanged || std::fabs(target - c.lastPace) > 0.25f)) ||
                                 elapsed >= 340;
            if (refresh && shvi::native_exists("TASK_GO_TO_COORD_ANY_MEANS")) {
                // Reach scales with pace so a sprinter never catches its own goal
                // between refreshes (the arrive/brake stutter).
                const float reach = 4.5f + target * 2.0f;  // 6.5 / 8.5 / 10.5 m
                const Vec3 dest{cpos.x + dx * reach, cpos.y + dy * reach, cpos.z, 0.0f};
                // Always the navmesh task. The straight-walk task took a teleport-time
                // of -1; the crash read address 0xFFFFFFFFFFFFFFFF (== -1) on the game
                // task thread, so that path is removed. Continuous steering is handled
                // by SET_PED_DESIRED_HEADING below, which does not re-issue a task.
                A::TASK_GO_TO_COORD_ANY_MEANS(actor, dest, target, Ref{}, false, 0, 0.0f);
                c.lastTaskMs = now;
                c.lastHdg = heading;
                c.lastPace = target;
                c.taskGait = gait;
            }
'@


$a=($a0 -replace "`r`n","`n"); $r=($n0 -replace "`r`n","`n")
if (([regex]::Matches($t,[regex]::Escape($a))).Count -ne 1) { throw 'anchor not unique - nothing changed' }
$t=$t.Replace($a,$r)
if ($t -match 'TASK_GO_STRAIGHT_TO_COORD') { throw 'straight task still present - nothing changed' }
if ($t -notmatch 'elapsed >= 110') { throw 'throttle missing - nothing changed' }
if ((Sha $t) -ne '8d12c391421ba6c75f97ed309294cbf6ec2bd337a7338a806c350e725cce1fd9') { throw 'result hash mismatch - nothing changed' }
Copy-Item -LiteralPath $path -Destination (Join-Path $bk 'players.cpp') -Force
[IO.File]::WriteAllText($path,($t -replace "`n",$eol),(New-Object Text.UTF8Encoding($false)))
Write-Host ('[OK] players.cpp  sha256=' + (Sha $t))
Add-Content -LiteralPath 'C:\Arshia\GTA VI Co-oP\docs\KNOWN-ISSUES.md' -Encoding UTF8 -Value @"

## Trigger D - sprint crash, read 0xFFFFFFFFFFFFFFFF on the game task thread
New signature at larp-image+0x1391a83 (read -1), stack base +0x2215eca (task thread),
during frantic sprint + sharp turns + rapid L3. Strongest match: the straight-walk
task's timeBeforeTeleport=-1. Removed TASK_GO_STRAIGHT_TO_COORD entirely (always the
navmesh task) and added a 110 ms hard floor on movement-task re-issue. Steering stays
with SET_PED_DESIRED_HEADING. Needs a sprint stress re-test to confirm.
"@
Write-Host ('Backup: ' + $bk)
Write-Host 'NEXT: powershell -NoProfile -ExecutionPolicy Bypass -File "C:\Arshia\GTA VI Co-oP\scriptsuild-plugin.ps1"'
