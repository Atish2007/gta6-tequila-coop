# fix-locomotion.ps1 -- make clone movement behave like the game's own.
# Three defects, all in how we drove the walk task (the gait logic was already
# correct: the log shows gait=sprint pace=3.00 being requested):
#  1) The navmesh target was only 4.5 m ahead and the task was re-issued every
#     <=340 ms. The ped therefore ARRIVED and braked several times a second, and
#     every re-issue restarted the sprint ramp before it could build. That is the
#     stutter, the random stops, and "sprint never happens".
#     Now: a long "keep going that way" order (18/26/34 m by gait) re-issued only on
#     a real turn (>0.35 rad), a gait change, or a 1.5 s keep-alive. Continuous
#     steering stays with SET_PED_DESIRED_HEADING, which does not restart the task.
#  2) TASK_GO_STRAIGHT_TO_COORD on sharp turns ignored the navmesh and snapped the
#     direction - the "sudden direction change". Removed.
#  3) A single sub-threshold stick sample stopped the ped and reset the gait.
#     Now a 220 ms sustained release is required (hysteresis).
# Also: the input page pointer is retried instead of caching a nullptr forever, and
# a transient seqlock miss is no longer mis-reported as "bridge unavailable".
$ErrorActionPreference = 'Stop'
$Project = 'C:\Arshia\GTA VI Co-oP'
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$bk = Join-Path $Project "backup\locomotion-$stamp"
New-Item -ItemType Directory -Force -Path $bk | Out-Null
function Sha([string]$s) {
  [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($s))).Replace('-','').ToLowerInvariant()
}
function Patch-File([string]$rel, [string]$curSha, [object[]]$edits, [string]$newSha) {
  $path = Join-Path $Project $rel
  if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "missing: $path" }
  $raw = [IO.File]::ReadAllText($path)
  $eol = if ($raw.Contains("`r`n")) { "`r`n" } else { "`n" }
  $t = $raw -replace "`r`n", "`n"
  if ((Sha $t) -ne $curSha) { throw "$rel is not the expected revision - nothing changed" }
  foreach ($e in $edits) {
    $a = ($e[0] -replace "`r`n","`n"); $r = ($e[1] -replace "`r`n","`n")
    $cnt = ([regex]::Matches($t, [regex]::Escape($a))).Count
    if ($cnt -ne 1) { throw "anchor matched $cnt times in $rel - nothing changed" }
    $t = $t.Replace($a, $r)
  }
  if ((Sha $t) -ne $newSha) { throw "result hash mismatch for $rel - nothing changed" }
  Copy-Item -LiteralPath $path -Destination (Join-Path $bk (Split-Path $path -Leaf)) -Force
  [IO.File]::WriteAllText($path, ($t -replace "`n",$eol), (New-Object Text.UTF8Encoding($false)))
  Write-Host "[OK] $rel  sha256=$newSha"
}

$a0 = @'
        std::uint16_t lastButtons = 0xFFFFu;  // diagnostic: log the raw mask on change
'@

$n0 = @'
        std::uint16_t lastButtons = 0xFFFFu;  // diagnostic: log the raw mask on change
        std::uint64_t stopSinceMs = 0;  // stop hysteresis
        int taskGait = 0;               // gait the current walk task was issued for
        std::uint64_t lastTaskLogMs = 0;
'@

$a1 = @'
    coop::input::Snapshot snap;
    if (!coop::input::Read(snap)) {
        if (!p_->bridgeWarned) {
            p_->bridgeWarned = true;
            Log("coop: host input bridge unavailable (host must run with TEQUILA_COOP=1)");
        }
        return;
    }
'@

$n1 = @'
    coop::input::Snapshot snap;
    if (!coop::input::Read(snap)) {
        // Only a genuinely absent page is a configuration problem. A transient
        // seqlock miss is normal and must not be reported as "unavailable".
        if (!coop::input::Available() && !p_->bridgeWarned) {
            p_->bridgeWarned = true;
            Log("coop: host input page absent (host must run with TEQUILA_COOP=1)");
        }
        return;
    }
'@

$a2 = @'
        const float mag = std::hypot(pad.lx, pad.ly);
        if (mag > 0.05f) {
            const Vec3 cpos = A::GET_ENTITY_COORDS(actor, true);
            if (!Dispatched() || !Finite(cpos)) continue;
            float dx = fx * pad.ly + rx * pad.lx;
            float dy = fy * pad.ly + ry * pad.lx;
            const float len = std::hypot(dx, dy);
            if (len < 0.001f) continue;
            dx /= len;
            dy /= len;
            const float heading = WrapRad(std::atan2(-dx, dy));
            // Discrete gait, exactly like the game: 1 walk, 2 run, 3 sprint.
            // Stick magnitude never changes the pace; L3 cycles the gait.
            // L3 never returns to walk: walk -> run -> sprint -> run -> sprint.
            // Only standing still resets to walk (see the stop branch below).
            if (c.gaitPending) {
                c.gaitPending = false;
                c.gaitMode = c.gaitMode >= 3 ? 2 : c.gaitMode + 1;
            }
            const int gait = c.gaitMode;
            const float target = Clampf(static_cast<float>(gait), 1.0f, 3.0f);
            if (gait != c.lastGait) {
                c.lastGait = gait;
                char g[128];
                std::snprintf(g, sizeof(g), "coop: P%d gait=%s pace=%.2f (L3 toggles run/sprint)", i + 2,
                              gait == 3 ? "sprint" : gait == 2 ? "run" : "walk",
                              static_cast<double>(target));
                Log(g);
                // A ped's own cap can refuse a sprint; raise it to the gait asked.
                if (shvi::native_exists("SET_PED_MAX_MOVE_BLEND_RATIO"))
                    shvi::invoke<void>(shvi_engine_hash("SET_PED_MAX_MOVE_BLEND_RATIO"), actor.lo, actor.hi,
                                       static_cast<float>(gait));
            }
            const float alpha = 1.0f - std::exp(-(target > c.smoothedPace ? 12.0f : 16.0f) * static_cast<float>(dt));
            c.smoothedPace = c.wasMoving ? c.smoothedPace + (target - c.smoothedPace) * alpha : target;
            const float turn = c.lastHdg >= 0.0f ? AngleDiff(heading, c.lastHdg) : 3.2f;
            const std::uint64_t elapsed = now - c.lastTaskMs;
            const bool refresh = !c.wasMoving || c.lastHdg < 0.0f || turn > 0.22f ||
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
            }
            if (shvi::native_exists("SET_PED_DESIRED_HEADING")) A::SET_PED_DESIRED_HEADING(actor, heading);
            if (shvi::native_exists("SET_PED_DESIRED_MOVE_BLEND_RATIO"))
                A::SET_PED_DESIRED_MOVE_BLEND_RATIO(actor, c.smoothedPace);
            c.wasMoving = true;
        } else if (c.wasMoving) {
            c.wasMoving = false;
            c.lastHdg = -10.0f;
            c.smoothedPace = 0.0f;
            c.lastGait = 0;
            c.gaitMode = 1;  // standing still returns to walk, like the game
            if (shvi::native_exists("SET_PED_DESIRED_MOVE_BLEND_RATIO")) A::SET_PED_DESIRED_MOVE_BLEND_RATIO(actor, 0.0f);
            if (shvi::native_exists("TASK_STAND_STILL")) A::TASK_STAND_STILL(actor, -1);
            else if (shvi::native_exists("CLEAR_PED_TASKS")) A::CLEAR_PED_TASKS(actor, false, false);
        }
'@

$n2 = @'
        const float mag = std::hypot(pad.lx, pad.ly);
        if (mag > 0.05f) {
            c.stopSinceMs = 0;
            const Vec3 cpos = A::GET_ENTITY_COORDS(actor, true);
            if (!Dispatched() || !Finite(cpos)) continue;
            float dx = fx * pad.ly + rx * pad.lx;
            float dy = fy * pad.ly + ry * pad.lx;
            const float len = std::hypot(dx, dy);
            if (len < 0.001f) continue;
            dx /= len;
            dy /= len;
            const float heading = WrapRad(std::atan2(-dx, dy));
            // L3 never returns to walk: walk -> run -> sprint -> run -> sprint.
            // Only a sustained stop resets to walk (see the stop branch below).
            if (c.gaitPending) {
                c.gaitPending = false;
                c.gaitMode = c.gaitMode >= 3 ? 2 : c.gaitMode + 1;
            }
            const int gait = c.gaitMode;
            const float target = Clampf(static_cast<float>(gait), 1.0f, 3.0f);
            if (gait != c.lastGait) {
                c.lastGait = gait;
                char g[128];
                std::snprintf(g, sizeof(g), "coop: P%d gait=%s pace=%.2f (L3 toggles run/sprint)", i + 2,
                              gait == 3 ? "sprint" : gait == 2 ? "run" : "walk",
                              static_cast<double>(target));
                Log(g);
                // A ped's own cap can refuse a sprint; raise it to the gait asked.
                if (shvi::native_exists("SET_PED_MAX_MOVE_BLEND_RATIO"))
                    shvi::invoke<void>(shvi_engine_hash("SET_PED_MAX_MOVE_BLEND_RATIO"), actor.lo, actor.hi,
                                       static_cast<float>(gait));
            }
            const float alpha = 1.0f - std::exp(-(target > c.smoothedPace ? 12.0f : 16.0f) * static_cast<float>(dt));
            c.smoothedPace = c.wasMoving ? c.smoothedPace + (target - c.smoothedPace) * alpha : target;
            const float turn = c.lastHdg >= 0.0f ? AngleDiff(heading, c.lastHdg) : 3.2f;
            const std::uint64_t elapsed = now - c.lastTaskMs;
            // The task is a long "keep going that way" order, NOT a 4.5 m hop.
            // A short target made the ped arrive and brake several times a second,
            // and re-issuing it restarted the sprint ramp before it could build -
            // that is why sprint never happened and movement stuttered/stopped.
            // Continuous steering is SET_PED_DESIRED_HEADING below, so the task only
            // needs re-issuing on a real turn, a gait change, or a rare keep-alive.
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
            if (shvi::native_exists("SET_PED_DESIRED_HEADING")) A::SET_PED_DESIRED_HEADING(actor, heading);
            if (shvi::native_exists("SET_PED_DESIRED_MOVE_BLEND_RATIO"))
                A::SET_PED_DESIRED_MOVE_BLEND_RATIO(actor, c.smoothedPace);
            c.wasMoving = true;
        } else if (c.wasMoving) {
            // Hysteresis: one low sample (deadzone edge, a dropped pad read) must not
            // stop the ped and reset the gait. Require a sustained release.
            if (c.stopSinceMs == 0) c.stopSinceMs = now;
            if (now - c.stopSinceMs < 220) continue;
            c.wasMoving = false;
            c.lastHdg = -10.0f;
            c.smoothedPace = 0.0f;
            c.lastGait = 0;
            c.taskGait = 0;
            c.stopSinceMs = 0;
            c.gaitMode = 1;  // standing still returns to walk, like the game
            if (shvi::native_exists("SET_PED_DESIRED_MOVE_BLEND_RATIO")) A::SET_PED_DESIRED_MOVE_BLEND_RATIO(actor, 0.0f);
            if (shvi::native_exists("TASK_STAND_STILL")) A::TASK_STAND_STILL(actor, -1);
            else if (shvi::native_exists("CLEAR_PED_TASKS")) A::CLEAR_PED_TASKS(actor, false, false);
        }
'@

$ca = @'
Page* Cached() {
    static Page* page = FindPage();  // the host maps it before any plugin loads
    return page;
}
'@

$cn = @'
Page* Cached() {
    // Retry until found: a plugin tick can run before the host maps the page, and
    // caching a nullptr forever would disable input for the whole session.
    static Page* page = nullptr;
    if (!page) page = FindPage();
    return page;
}
'@


Patch-File 'plugin\src\players.cpp' 'e92bfd950680a238331f21f2432452081362659551e9b0ef7b92d5080433a663' @( @($a0,$n0), @($a1,$n1), @($a2,$n2) ) '587746ba82be66bf8520cffaab0401107c9330efafb324692cc9aff4d172a533'
Patch-File 'plugin\src\input.cpp'   '8d1903fc18cab6b79ae18dd4f8a7f4154e50e4708dadc678905691fe6c07dae9' @( ,@($ca,$cn) ) '1a2ca22751cb0aeea0d67e4d3e16615fa9c06f5252f45e11e04a6e663612918f'

Add-Content -LiteralPath (Join-Path $Project 'docs\KNOWN-ISSUES.md') -Encoding UTF8 -Value @"

## Locomotion - short target + task re-issue killed sprint and caused stutter
The gait logic was correct (log: gait=sprint pace=3.00) but the walk task used a
4.5 m navmesh target re-issued every <=340 ms. The ped arrived and braked repeatedly
and each re-issue restarted the sprint ramp, so sprint never built and movement
stuttered/stopped. TASK_GO_STRAIGHT_TO_COORD on sharp turns also ignored the navmesh
and snapped direction. Fixed: long reach (18/26/34 m by gait), re-issue only on a
>0.35 rad turn / gait change / 1.5 s keep-alive, continuous steering via
SET_PED_DESIRED_HEADING, straight-walk branch removed, 220 ms stop hysteresis.
Input page pointer is now retried; a transient seqlock miss is not "unavailable".
"@
Write-Host "Backup: $bk"
Write-Host 'NEXT: powershell -NoProfile -ExecutionPolicy Bypass -File "C:\Arshia\GTA VI Co-oP\scripts\build-plugin.ps1"'
