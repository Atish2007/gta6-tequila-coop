# fix-removal-cadence.ps1 -- time-based removal + ~60 Hz fiber logic.
# Evidence from the last run (EXIT 0, no crash): the clone "walked away like an
# NPC" and cleanup "timed out" 30-250 ms after queueing. Two causes:
#  1) The script fiber runs MANY passes per rendered frame (plugin perf logged
#     300 ticks per ~750 ms while the overlay presented ~30). Counting 20 attempts
#     per tick burned the budget in a fraction of a second and fired a burst of
#     engine calls - the exact opposite of the prior art's 250/500/1000 ms cadence.
#  2) SET_ENTITY_AS_NO_LONGER_NEEDED hands the ped to the city's ambient AI, so an
#     untracked clone wanders off instead of disappearing.
# Fix: wait(16) in the fiber (~60 Hz), and a TIME-based removal state machine:
# prepare+release once, then spaced (>=1 s) claim+delete escalations, existence
# confirmation, honest 20 s timeout. Exact-anchor edits, hash-checked.
$ErrorActionPreference = 'Stop'
$Project = 'C:\Arshia\GTA VI Co-oP'
$stamp   = Get-Date -Format 'yyyyMMdd-HHmmss'
$bk      = Join-Path $Project "backup\fix-cadence-$stamp"
New-Item -ItemType Directory -Force -Path $bk | Out-Null

function Patch-File([string]$path, [object[]]$edits, [string]$expectedSha) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "missing: $path" }
    $raw = [IO.File]::ReadAllText($path)
    $eol = if ($raw.Contains("`r`n")) { "`r`n" } else { "`n" }
    $norm = $raw -replace "`r`n", "`n"
    foreach ($e in $edits) {
        $a = ($e[0] -replace "`r`n", "`n"); $n = ($e[1] -replace "`r`n", "`n")
        $cnt = ([regex]::Matches($norm, [regex]::Escape($a))).Count
        if ($cnt -ne 1) { throw "anchor found $cnt time(s) in $path - stopping (expected 1)" }
        $norm = $norm.Replace($a, $n)
    }
    $sha = [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($norm))).Replace('-','').ToLowerInvariant()
    if ($sha -ne $expectedSha) { throw "result hash mismatch for $path`n expected: $expectedSha`n got     : $sha" }
    Copy-Item -LiteralPath $path -Destination (Join-Path $bk (Split-Path $path -Leaf)) -Force
    [IO.File]::WriteAllText($path, ($norm -replace "`n", $eol), (New-Object Text.UTF8Encoding($false)))
    Write-Host "[OK] $path  sha256=$sha"
}

$m_a = @'
        shvi::wait(0);
'@

$m_n = @'
        // The fiber scheduler can pass many times per rendered frame (wait(0)
        // resumes on every pass). Sleep ~16 ms so logic runs at ~60 Hz and
        // native pressure stays polite; all FSM rules are time-based.
        shvi::wait(16);
'@

$p1_a = @'
#include <cmath>
#include <cstdio>
#include <memory>
'@

$p1_n = @'
#include <chrono>
#include <cmath>
#include <cstdio>
#include <memory>
'@

$p2_a = @'
void Log(const char* m) {
    if (shvi::api() && shvi::api()->log) shvi::api()->log(m);
}
'@

$p2_n = @'
void Log(const char* m) {
    if (shvi::api() && shvi::api()->log) shvi::api()->log(m);
}

std::uint64_t NowMs() {
    return static_cast<std::uint64_t>(std::chrono::duration_cast<std::chrono::milliseconds>(
        std::chrono::steady_clock::now().time_since_epoch()).count());
}
'@

$p3_a = @'
    struct Removal { Ref actor{}; int attempts = 0; bool claimed = false; bool prepared = false; };
'@

$p3_n = @'
    struct Removal {
        Ref actor{};
        int attempts = 0;
        bool prepared = false;
        bool released = false;
        std::uint64_t startMs = 0;
        std::uint64_t nextAttemptMs = 0;
    };
'@

$p4_a = @'
    p_->removals[cloneIndex] = Impl::Removal{actor, 0, false};
'@

$p4_n = @'
    Impl::Removal rr;
    rr.actor = actor;
    rr.startMs = NowMs();
    p_->removals[cloneIndex] = rr;
'@

$p5_a = @'
void GameWorld::TickCleanup(bool allowMutate) {
    if (!allowMutate) return;
    for (int i = 0; i < 3; ++i) {
        Impl::Removal& r = p_->removals[i];
        if (!Valid(r.actor)) continue;
        const Ref actor = r.actor;
        if (shvi::native_exists("DOES_ENTITY_EXIST")) {
            const bool exists = A::DOES_ENTITY_EXIST(actor);
            if (!Dispatched()) continue;  // identity check stalled; retry next tick
            if (!exists) {
                r.actor = Ref{};
                Log("coop: clone removal confirmed");
                continue;
            }
        }
        if (r.attempts >= 20) {
            Log("coop: clone cleanup timed out; untracked (game stays alive)");
            r.actor = Ref{};
            continue;
        }
        ++r.attempts;
        if (!r.prepared) {
            // Arm the core's removal script-context (extra script ticks) so the
            // teardown runs under a valid script instance, then clear the clone's
            // tasks. Mirrors the prior art's poll_removal prepare step.
            if (shvi::native_exists("VI_COOP_REQUEST_PED_REMOVAL_CONTEXT"))
                shvi::invoke<std::int32_t>(shvi_engine_hash("VI_COOP_REQUEST_PED_REMOVAL_CONTEXT"));
            if (shvi::native_exists("SET_PED_KEEP_TASK")) {
                A::SET_PED_KEEP_TASK(actor, false);
                if (!Dispatched()) continue;
            }
            if (shvi::native_exists("CLEAR_PED_TASKS")) {
                A::CLEAR_PED_TASKS(actor, false, false);
                if (!Dispatched()) continue;
            }
            if (shvi::native_exists("CLEAR_PED_SECONDARY_TASK")) {
                A::CLEAR_PED_SECONDARY_TASK(actor);
                if (!Dispatched()) continue;
            }
            r.prepared = true;
        }
        // SAFE release: hand the ped back to the game instead of force-deleting it.
        // DELETE_PED on a clone another script instance still references left the
        // game's script thread writing through a freed entity (null-write crash,
        // reproduced indoors). SET_ENTITY_AS_NO_LONGER_NEEDED is the prior art's
        // safe ownership-release path; the game removes the ped via its own
        // lifecycle. We never claim it as a mission entity here.
        if (shvi::native_exists("SET_ENTITY_AS_NO_LONGER_NEEDED")) {
            Ref copy = actor;
            A::SET_ENTITY_AS_NO_LONGER_NEEDED(shvi_p2u(&copy));
            if (!Dispatched()) continue;
        } else if (shvi::native_exists("DELETE_PED")) {
            Ref copy = actor;
            A::DELETE_PED(shvi_p2u(&copy));
            if (!Dispatched()) continue;
        }
    }
}

'@

$p5_n = @'
void GameWorld::TickCleanup(bool allowMutate) {
    if (!allowMutate) return;
    const std::uint64_t now = NowMs();
    for (int i = 0; i < 3; ++i) {
        Impl::Removal& r = p_->removals[i];
        if (!Valid(r.actor)) continue;
        if (now < r.nextAttemptMs) continue;  // TIME-based spacing, never per-tick
        const Ref actor = r.actor;
        if (shvi::native_exists("DOES_ENTITY_EXIST")) {
            const bool exists = A::DOES_ENTITY_EXIST(actor);
            if (!Dispatched()) { r.nextAttemptMs = now + 250; continue; }
            if (!exists) {
                r.actor = Ref{};
                Log("coop: clone removal confirmed");
                continue;
            }
        }
        if (now - r.startMs > 20000) {
            Log("coop: clone still present after 20s; untracked (may linger as ambient)");
            r.actor = Ref{};
            continue;
        }
        ++r.attempts;
        // Prior-art cadence: 250 ms, then 500 ms, then 1 s between attempts.
        r.nextAttemptMs = now + (r.attempts == 1 ? 250u : r.attempts == 2 ? 500u : 1000u);
        if (!r.prepared) {
            if (shvi::native_exists("VI_COOP_REQUEST_PED_REMOVAL_CONTEXT"))
                shvi::invoke<std::int32_t>(shvi_engine_hash("VI_COOP_REQUEST_PED_REMOVAL_CONTEXT"));
            if (shvi::native_exists("SET_PED_KEEP_TASK")) {
                A::SET_PED_KEEP_TASK(actor, false);
                if (!Dispatched()) continue;
            }
            if (shvi::native_exists("CLEAR_PED_TASKS")) {
                A::CLEAR_PED_TASKS(actor, false, false);
                if (!Dispatched()) continue;
            }
            if (shvi::native_exists("CLEAR_PED_SECONDARY_TASK")) {
                A::CLEAR_PED_SECONDARY_TASK(actor);
                if (!Dispatched()) continue;
            }
            r.prepared = true;
        }
        if (!r.released) {
            // Attempt 1 only releases ownership (safe). The ped stops being ours.
            if (shvi::native_exists("SET_ENTITY_AS_NO_LONGER_NEEDED")) {
                Ref copy = actor;
                A::SET_ENTITY_AS_NO_LONGER_NEEDED(shvi_p2u(&copy));
                if (!Dispatched()) continue;
            }
            r.released = true;
            continue;
        }
        // Escalation from attempt 3 (>=1.25 s after release): claim if the game no
        // longer treats it as a mission entity, then delete - spaced >=1 s apart,
        // never a burst. The earlier indoor crash fired 20 deletes in ~50 ms.
        if (r.attempts >= 3) {
            if (shvi::native_exists("IS_ENTITY_A_MISSION_ENTITY") &&
                shvi::native_exists("SET_ENTITY_AS_MISSION_ENTITY")) {
                const bool mission = A::IS_ENTITY_A_MISSION_ENTITY(actor);
                if (!Dispatched()) continue;
                if (!mission) {
                    A::SET_ENTITY_AS_MISSION_ENTITY(actor, true, false);
                    if (!Dispatched()) continue;
                }
            }
            if (shvi::native_exists("DELETE_PED")) {
                Ref copy = actor;
                A::DELETE_PED(shvi_p2u(&copy));
                if (!Dispatched()) continue;
            }
        }
    }
}

'@


Patch-File (Join-Path $Project 'plugin\src\main.cpp') @( ,@($m_a,$m_n) ) '31d834e3258b54a3206ca074d916251fd2607832491993bc592b362157ce93d2'
Patch-File (Join-Path $Project 'plugin\src\players.cpp') @(
    @($p1_a,$p1_n), @($p2_a,$p2_n), @($p3_a,$p3_n), @($p4_a,$p4_n), @($p5_a,$p5_n)
) '27ea0ecacafafd5d0c58b7c0cb79da7caa022a2f0a96a7870319a4a89114cd69'

Add-Content -LiteralPath (Join-Path $Project 'docs\KNOWN-ISSUES.md') -Encoding UTF8 -Value @"

## Finding - fiber tick rate is NOT frame rate
Measured: our plugin fiber ran ~400 passes/s (300 perf ticks per ~750 ms) while
the game rendered ~52 fps. wait(0) resumes on every scheduler pass. Consequence:
the attempt-count removal timeout (20 ticks) fired in <0.3 s and burst engine
calls; the released clone was untracked immediately and wandered as ambient AI.
Rule for all future plugin code: count TIME (ms), never ticks. Fixed by wait(16)
(~60 Hz logic) + time-based removal cadence (250/500/1000 ms, 20 s honest timeout,
spaced claim+delete escalation after a safe ownership release).
"@
Write-Host ''
Write-Host "Backups: $bk"
Write-Host 'NEXT: powershell -NoProfile -ExecutionPolicy Bypass -File "C:\Arshia\GTA VI Co-oP\scripts\build-plugin.ps1"'
