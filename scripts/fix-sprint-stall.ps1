$ErrorActionPreference = 'Stop'
$path = 'C:\Arshia\GTA VI Co-oP\plugin\src\players.cpp'
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$bk = "C:\Arshia\GTA VI Co-oP\backup\sprint-stall-$stamp"
New-Item -ItemType Directory -Force -Path $bk | Out-Null
$raw=[IO.File]::ReadAllText($path); $eol= if($raw.Contains("`r`n")){"`r`n"}else{"`n"}
$t=$raw -replace "`r`n","`n"
if ($t -notmatch 'c\.smoothedPace = target;') { throw 'lockstep not applied - run fix-gait-lockstep first' }
if ($t -notmatch '\(void\)dt;') { throw 'lockstep not applied - run fix-gait-lockstep first' }
if ($t -match '4\.5f \+ target \* 2\.0f') { } else { throw 'unexpected reach revision - nothing changed' }
$a0 = @'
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
$n0 = @'
            const bool startNow = !c.wasMoving || c.lastHdg < 0.0f;
            const std::uint64_t keepAlive = (gait >= 3) ? 250 : 340;
            const bool refresh = startNow ||
                                 (elapsed >= 110 && (turn > 0.22f || gaitChanged || std::fabs(target - c.lastPace) > 0.25f)) ||
                                 elapsed >= keepAlive;
            if (refresh && shvi::native_exists("TASK_GO_TO_COORD_ANY_MEANS")) {
                // Reach scales with pace so a sprinter never catches its own goal
                // between refreshes (the arrive/brake stutter).
                const float reach = 4.5f + target * 3.0f;  // 7.5 / 10.5 / 13.5 m
                const Vec3 dest{cpos.x + dx * reach, cpos.y + dy * reach, cpos.z, 0.0f};
                A::TASK_GO_TO_COORD_ANY_MEANS(actor, dest, target, Ref{}, false, 0, 0.0f);
                if (Dispatched()) {
                    c.lastTaskMs = now;
                    c.lastHdg = heading;
                    c.lastPace = target;
                    c.taskGait = gait;
                } else {
                    // Dispatched != accepted. If the engine did not take the task the
                    // ped keeps its OLD goal and brakes into it ~1.6 s later (the
                    // periodic sprint stall). Force an immediate re-issue next tick.
                    c.lastTaskMs = 0;
                    c.lastHdg = -10.0f;
                    if (now - c.lastTaskLogMs >= 1000) {
                        c.lastTaskLogMs = now;
                        Log("coop: walk task not accepted; retrying");
                    }
                }
            }
'@
$a1 = @'
                char mv[176];
                std::snprintf(mv, sizeof(mv),
                              "coop: P%d move want=(%.2f,%.2f) did=(%.2f,%.2f) hdg=%.2f pace=%.2f", i + 2,
                              static_cast<double>(dx), static_cast<double>(dy),
                              static_cast<double>(cpos.x - c.diagX), static_cast<double>(cpos.y - c.diagY),
                              static_cast<double>(heading), static_cast<double>(target));
                Log(mv);
'@
$n1 = @'
                const float spd = shvi::native_exists("GET_ENTITY_SPEED") ? A::GET_ENTITY_SPEED(actor) : -1.0f;
                char mv[192];
                std::snprintf(mv, sizeof(mv),
                              "coop: P%d move want=(%.2f,%.2f) did=(%.2f,%.2f) hdg=%.2f pace=%.2f spd=%.2f", i + 2,
                              static_cast<double>(dx), static_cast<double>(dy),
                              static_cast<double>(cpos.x - c.diagX), static_cast<double>(cpos.y - c.diagY),
                              static_cast<double>(heading), static_cast<double>(target),
                              static_cast<double>(spd));
                Log(mv);
'@
foreach ($e in @( @($a0,$n0), @($a1,$n1) )) {
  $a=($e[0] -replace "`r`n","`n"); $r=($e[1] -replace "`r`n","`n")
  if (([regex]::Matches($t,[regex]::Escape($a))).Count -ne 1) { throw 'anchor not unique - nothing changed' }
  $t=$t.Replace($a,$r)
}
if ($t -notmatch 'walk task not accepted') { throw 'fix missing - nothing changed' }
if ($t -notmatch 'spd=%.2f') { throw 'speed log missing - nothing changed' }
Copy-Item -LiteralPath $path -Destination (Join-Path $bk 'players.cpp') -Force
[IO.File]::WriteAllText($path,($t -replace "`n",$eol),(New-Object Text.UTF8Encoding($false)))
Write-Host '[OK] players.cpp patched (sprint stall)'
Write-Host ('Backup: ' + $bk)