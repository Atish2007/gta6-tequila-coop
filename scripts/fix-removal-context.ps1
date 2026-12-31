# fix-removal-context.ps1 -- complete clone removal using the prior art's
# context + ownership gates (story_probe poll_removal). Evidence from shvi.log:
# the clone is created by game script instance 7 (reg 5B5EEFFE, the story script),
# so it is a MISSION ped owned by ANOTHER script. DELETE_PED from our fiber is
# ignored for such peds -> the 20 s timeout. The proven path: request the core's
# removal script-context each attempt and proceed only when armed; read mission +
# owner; NEVER mutate a mission ped owned by another script (wait); otherwise
# prepare tasks, claim only a non-mission non-owned clone once, then DELETE_PED.
# Adds a one-line diagnostic (context/mission/owner) so the next log is evidence.
# Exact-anchor edits; result hash-checked.
$ErrorActionPreference = 'Stop'
$Project = 'C:\Arshia\GTA VI Co-oP'
$stamp   = Get-Date -Format 'yyyyMMdd-HHmmss'
$path    = Join-Path $Project 'plugin\src\players.cpp'
$bk      = Join-Path $Project "backup\fix-removal-context-$stamp"
New-Item -ItemType Directory -Force -Path $bk | Out-Null
if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "missing: $path" }
$raw = [IO.File]::ReadAllText($path)
$eol = if ($raw.Contains("`r`n")) { "`r`n" } else { "`n" }
$norm = $raw -replace "`r`n", "`n"

$s_a = @'
    struct Removal {
        Ref actor{};
        int attempts = 0;
        bool prepared = false;
        bool released = false;
        std::uint64_t startMs = 0;
        std::uint64_t nextAttemptMs = 0;
    };
'@

$s_n = @'
    struct Removal {
        Ref actor{};
        int attempts = 0;
        int contextMisses = 0;
        int ownerMisses = 0;
        bool prepared = false;
        bool claimed = false;
        bool diagLogged = false;
        std::uint64_t startMs = 0;
        std::uint64_t nextAttemptMs = 0;
    };
'@

$f_a = @'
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

$f_n = @'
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
        // Context gate (prior art poll_removal): the clone was created by a game
        // script instance; deleting it needs a tick under that instance. The core
        // bridge arms those extra ticks. Proceed only once it reports armed.
        const bool hasContext = shvi::native_exists("VI_COOP_REQUEST_PED_REMOVAL_CONTEXT");
        if (hasContext) {
            const std::int32_t armed =
                shvi::invoke<std::int32_t>(shvi_engine_hash("VI_COOP_REQUEST_PED_REMOVAL_CONTEXT"));
            if (!armed) {
                ++r.contextMisses;
                r.nextAttemptMs = now + 250;
                if (r.contextMisses == 1) Log("coop: removal waiting for script context");
                continue;
            }
        }
        // Mission / ownership reads. A mission ped owned by ANOTHER script must
        // never be mutated from here; wait until the owning context runs it.
        int mission = -1, owner = -1;
        if (shvi::native_exists("IS_ENTITY_A_MISSION_ENTITY")) {
            mission = A::IS_ENTITY_A_MISSION_ENTITY(actor) ? 1 : 0;
            if (!Dispatched()) { r.nextAttemptMs = now + 250; continue; }
        }
        if (shvi::native_exists("DOES_ENTITY_BELONG_TO_THIS_SCRIPT")) {
            owner = A::DOES_ENTITY_BELONG_TO_THIS_SCRIPT(actor) ? 1 : 0;
            if (!Dispatched()) { r.nextAttemptMs = now + 250; continue; }
        }
        if (!r.diagLogged) {
            r.diagLogged = true;
            char line[160];
            std::snprintf(line, sizeof(line), "coop: removal diag context=%d mission=%d owner=%d",
                          hasContext ? 1 : 0, mission, owner);
            Log(line);
        }
        if (mission == 1 && owner != 1) {
            ++r.ownerMisses;
            r.nextAttemptMs = now + 250;
            if (r.ownerMisses == 1) Log("coop: removal waiting for owning script (mission ped)");
            continue;
        }
        ++r.attempts;
        r.nextAttemptMs = now + (r.attempts == 1 ? 250u : r.attempts == 2 ? 500u : 1000u);
        if (!r.prepared) {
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
        // Claim only a known non-mission, non-owned clone, once, after a direct
        // attempt (prior art). Never transfer another script's mission entity.
        if (r.attempts > 1 && !r.claimed && mission == 0 && owner == 0 &&
            shvi::native_exists("SET_ENTITY_AS_MISSION_ENTITY")) {
            r.claimed = true;
            A::SET_ENTITY_AS_MISSION_ENTITY(actor, true, false);
            if (!Dispatched()) continue;
        }
        if (shvi::native_exists("DELETE_PED")) {
            Ref copy = actor;
            A::DELETE_PED(shvi_p2u(&copy));
            if (!Dispatched()) continue;
        }
    }
}

'@


foreach ($e in @(@($s_a,$s_n), @($f_a,$f_n))) {
    $a = ($e[0] -replace "`r`n","`n"); $n = ($e[1] -replace "`r`n","`n")
    $cnt = ([regex]::Matches($norm, [regex]::Escape($a))).Count
    if ($cnt -ne 1) { throw "anchor found $cnt time(s) - stopping (expected 1)" }
    $norm = $norm.Replace($a, $n)
}
$sha = [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($norm))).Replace('-','').ToLowerInvariant()
if ($sha -ne '65cad642b8e6fc8699402b863cc5c87c4219c6a26add8da16bef50774c0d6665') { throw "result hash mismatch expected 65cad642b8e6fc8699402b863cc5c87c4219c6a26add8da16bef50774c0d6665 got $sha" }
Copy-Item -LiteralPath $path -Destination (Join-Path $bk 'players.cpp') -Force
[IO.File]::WriteAllText($path, ($norm -replace "`n",$eol), (New-Object Text.UTF8Encoding($false)))
Write-Host "[OK] players.cpp  sha256=$sha"
Add-Content -LiteralPath (Join-Path $Project 'docs\KNOWN-ISSUES.md') -Encoding UTF8 -Value @"

## Issue 1 - clone removal never confirmed (root cause + fix)
shvi.log shows the clone is created by game script instance 7 (reg 5B5EEFFE, the
story script): a MISSION ped owned by another script. DELETE_PED from our fiber is
ignored for it, so removal timed out. Fix mirrors story_probe poll_removal: gate on
VI_COOP_REQUEST_PED_REMOVAL_CONTEXT (armed), read IS_ENTITY_A_MISSION_ENTITY +
DOES_ENTITY_BELONG_TO_THIS_SCRIPT, wait while mission-owned-elsewhere, else prepare
tasks + claim (non-mission/non-owned only) + DELETE_PED, time-spaced. Diagnostic line
'coop: removal diag context=.. mission=.. owner=..' added for evidence. If context=0
the core lacks the removal bridge and a core patch is the next step.
"@
Write-Host ''
Write-Host "Backup: $bk"
Write-Host 'NEXT: powershell -NoProfile -ExecutionPolicy Bypass -File "C:\Arshia\GTA VI Co-oP\scripts\build-plugin.ps1"'
