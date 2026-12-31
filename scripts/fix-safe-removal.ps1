# fix-safe-removal.ps1 -- stop force-deleting clones; release ownership instead.
# The interior task-clear fix did NOT stop the crash (identical null-write signature
# at larp-image+0x2215c35). Root cause: DELETE_PED on a clone another script instance
# (the trainer's pinned spawn task) still references makes the game's script thread
# write through a freed entity. This switches to the prior art's SAFE release path:
# arm the removal script-context, clear tasks, then SET_ENTITY_AS_NO_LONGER_NEEDED
# (never claim as mission, never force-delete). The game removes the ped itself.
$ErrorActionPreference = 'Stop'
$Project = 'C:\Arshia\GTA VI Co-oP'
$stamp   = Get-Date -Format 'yyyyMMdd-HHmmss'
$path    = Join-Path $Project 'plugin\src\players.cpp'
$bk      = Join-Path $Project "backup\fix-safe-removal-$stamp"
New-Item -ItemType Directory -Force -Path $bk | Out-Null
if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "missing: $path" }
$raw = [IO.File]::ReadAllText($path)
$eol = if ($raw.Contains("`r`n")) { "`r`n" } else { "`n" }
$norm = $raw -replace "`r`n", "`n"

$oldfn = @'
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
        // Clear the clone's tasks BEFORE deleting it. A clone spawned inside an
        // interior (the house) holds interior/ambient tasks; deleting the ped while
        // those tasks still reference it leaves the game's task thread writing
        // through a freed entity (the null-write crash). Mirrors poll_removal.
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
        if (r.attempts > 1 && !r.claimed && shvi::native_exists("SET_ENTITY_AS_MISSION_ENTITY")) {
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

$newfn = @'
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


$a = ($oldfn -replace "`r`n","`n"); $n = ($newfn -replace "`r`n","`n")
$cnt = ([regex]::Matches($norm, [regex]::Escape($a))).Count
if ($cnt -ne 1) { throw "TickCleanup anchor found $cnt time(s) - stopping (expected 1)" }
$norm = $norm.Replace($a, $n)
$sha = [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($norm))).Replace('-','').ToLowerInvariant()
if ($sha -ne 'ccaf294d668d18190ff205a8c8aaf21400ea99d7da25d6386f7a9f343dc66119') { throw "result hash mismatch expected ccaf294d668d18190ff205a8c8aaf21400ea99d7da25d6386f7a9f343dc66119 got $sha" }
Copy-Item -LiteralPath $path -Destination (Join-Path $bk 'players.cpp') -Force
[IO.File]::WriteAllText($path, ($norm -replace "`n",$eol), (New-Object Text.UTF8Encoding($false)))
Write-Host "[OK] players.cpp  sha256=$sha"
Add-Content -LiteralPath (Join-Path $Project 'docs\KNOWN-ISSUES.md') -Encoding UTF8 -Value @"

## Trigger C (final) - force DELETE_PED on a referenced clone
Task-clearing alone did NOT stop the indoor removal crash (same null-write at
larp-image+0x2215c35). The clone is created by the trainer's pinned spawn task;
force-deleting it while that script instance still references it corrupts the
game's entity teardown. Fix: safe ownership release (removal script-context +
clear tasks + SET_ENTITY_AS_NO_LONGER_NEEDED), no mission claim, no force delete.
Limitation: an indoor clone may linger briefly as an ambient ped until the game
streams it out; it is no longer a co-op player. Hard deletion deferred to a later
hardening step with the full ownership/context machinery.
"@
Write-Host ''
Write-Host "Backup: $bk"
Write-Host 'NEXT: powershell -NoProfile -ExecutionPolicy Bypass -File "C:\Arshia\GTA VI Co-oP\scripts\build-plugin.ps1"'
