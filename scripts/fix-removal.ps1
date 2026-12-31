# fix-removal.ps1 -- harden clone deletion (crash after Ctrl+8 while far away).
# Root cause: step-2 RemoveSlot claimed the ped as a mission entity and deleted it
# in the same tick, with no existence check and no confirmation - unsafe when the
# clone is streamed out or still referenced by the creating script. This mirrors
# the prior art's poll_removal: direct delete first, claim once on retry, confirm
# via DOES_ENTITY_EXIST, bounded attempts, paused while the FSM is suspended.
$ErrorActionPreference = 'Stop'
$Project = 'C:\Arshia\GTA VI Co-oP'
$stamp   = Get-Date -Format 'yyyyMMdd-HHmmss'
$bk      = Join-Path $Project "backup\fix-removal-$stamp"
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

$h_a = @'
    bool ReadPlayer(std::uint64_t& handle, float& x, float& y, float& z, bool& inVehicle,
                    bool& dead, bool& faded);
    int liveClones() const;
'@

$h_n = @'
    bool ReadPlayer(std::uint64_t& handle, float& x, float& y, float& z, bool& inVehicle,
                    bool& dead, bool& faded);
    int liveClones() const;

    // Deferred, confirmed clone deletion. allowMutate=false pauses all world
    // writes (used while the FSM is SUSPENDED across a transition).
    void TickCleanup(bool allowMutate);
'@

$m_a = @'
        g_fsm->Tick(s);
        DrainIntents();
'@

$m_n = @'
        g_fsm->Tick(s);
        DrainIntents();
        const coop::State st = g_fsm->state();
        g_world->TickCleanup(st == coop::State::Active || st == coop::State::Idle);
'@

$i_a = @'
struct GameWorld::Impl {
    std::unique_ptr<trainer::Trainer> inflight[3];
    Ref live[3] = {};
    int spawnIdx = -1;
    void ResetInflight(int i) { if (i >= 0 && i < 3) inflight[i].reset(); }
};
'@

$i_n = @'
struct GameWorld::Impl {
    std::unique_ptr<trainer::Trainer> inflight[3];
    Ref live[3] = {};
    int spawnIdx = -1;
    struct Removal { Ref actor{}; int attempts = 0; bool claimed = false; };
    Removal removals[3];
    void ResetInflight(int i) { if (i >= 0 && i < 3) inflight[i].reset(); }
};
'@

$r_a = @'
void GameWorld::RemoveSlot(int cloneIndex) {
    if (cloneIndex < 0 || cloneIndex > 2) return;
    Ref copy = p_->live[cloneIndex];
    if (!Valid(copy)) return;
    if (shvi::native_exists("SET_ENTITY_AS_MISSION_ENTITY"))
        A::SET_ENTITY_AS_MISSION_ENTITY(copy, true, false);
    if (shvi::native_exists("DELETE_PED")) A::DELETE_PED(shvi_p2u(&copy));
    p_->live[cloneIndex] = Ref{};
    Log("coop: clone removal requested");
}
'@

$r_n = @'
void GameWorld::RemoveSlot(int cloneIndex) {
    if (cloneIndex < 0 || cloneIndex > 2) return;
    const Ref actor = p_->live[cloneIndex];
    p_->live[cloneIndex] = Ref{};
    if (!Valid(actor)) return;
    // Streamed-out or already gone: nothing to delete, slot is simply freed.
    if (shvi::native_exists("DOES_ENTITY_EXIST") && !A::DOES_ENTITY_EXIST(actor)) {
        Log("coop: clone already gone; slot freed");
        return;
    }
    p_->removals[cloneIndex] = Impl::Removal{actor, 0, false};
    Log("coop: clone removal queued");
}

// Hardened deletion, mirroring the prior art's poll_removal: direct delete first,
// claim-as-mission only once on a retry, confirm via DOES_ENTITY_EXIST, bounded
// attempts, and never touch the world while the FSM is suspended.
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


Patch-File (Join-Path $Project 'plugin\src\players.hpp') @( ,@($h_a,$h_n) ) 'f199510bb5dcb0c2a7061a1dff6f18bd908a307d9b556ecb3663e35146248d01'
Patch-File (Join-Path $Project 'plugin\src\main.cpp')    @( ,@($m_a,$m_n) ) '5b5bee753b2f0f19af13e431b1ab4195ea1960e8687d57e71af8b629046248a2'
Patch-File (Join-Path $Project 'plugin\src\players.cpp') @( @($i_a,$i_n), @($r_a,$r_n) ) '9aecc30d06111777aed1e4d69695b2a041bf4a0f99f67ae396ccc9659eca4918'

Add-Content -LiteralPath (Join-Path $Project 'docs\KNOWN-ISSUES.md') -Encoding UTF8 -Value @"

## Trigger C - clone removal while streamed out (own plugin, step 2)
Crash right after Ctrl+8 when P1 had driven far from the clone. Step-2 RemoveSlot
claimed the ped as a mission entity and deleted it in the same tick with no
existence check / confirmation. Fixed by a deferred, confirmed removal queue
(TickCleanup): direct delete first, claim once on retry, DOES_ENTITY_EXIST
confirmation, bounded attempts, paused while SUSPENDED. Mirrors prior-art poll_removal.
"@
Write-Host ''
Write-Host "Backups: $bk"
Write-Host 'NEXT: powershell -NoProfile -ExecutionPolicy Bypass -File scripts\build-plugin.ps1'
