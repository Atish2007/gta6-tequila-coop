# fix-stability-clock.ps1 -- early spawn requests never completed (issue 2).
# Root cause: the stability clock required 60 s of CONTINUOUS gameplay visibility
# and reset on every brief fade. The game fades in/out during normal play
# (interiors, missions, camera cuts), so an early request kept restarting the
# clock and never reached 60 s. Fix: the clock starts at the FIRST visible frame
# and runs monotonically; a brief fade no longer resets it. Also captures shvi.log
# + crashes.log into the report folder so future zips include the plugin log.
# Exact-anchor edits; each result is hash-checked; FSM unit tests updated.
$ErrorActionPreference = 'Stop'
$Project = 'C:\Arshia\GTA VI Co-oP'
$stamp   = Get-Date -Format 'yyyyMMdd-HHmmss'
$bk      = Join-Path $Project "backup\fix-stability-$stamp"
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

$f_a = @'
        case State::Boot:
        case State::WaitWorldStable: {
            if (!s.readyGateOpen || !s.gameplayVisible) {
                ResetStability();
                Enter(State::Boot, "world not ready");
                break;
            }
            if (state_ == State::Boot) {
                Enter(State::WaitWorldStable, "gate open, gameplay visible");
                visibleSinceMs_ = s.nowMs;
                havePos_ = false;
                haveVehicle_ = false;
            }
            TrackMovement(s);
            if (s.nowMs - visibleSinceMs_ >= cfg_.stableVisibleMs && actions_ >= cfg_.requiredActions)
                Enter(State::Idle, "world stable");
            break;
        }
'@

$f_n = @'
        case State::Boot:
        case State::WaitWorldStable: {
            if (!s.readyGateOpen || !s.gameplayVisible) {
                // A brief fade or a closed gate must NOT restart the stability
                // clock: the game fades in/out during normal play (interiors,
                // missions, camera cuts). Only the FIRST visible frame starts the
                // clock; from then it runs monotonically. Resetting on every fade
                // starved early spawn requests (they never reached 60 s).
                if (state_ == State::WaitWorldStable) break;
                ResetStability();
                Enter(State::Boot, "world not ready");
                break;
            }
            if (state_ == State::Boot) {
                Enter(State::WaitWorldStable, "gate open, gameplay visible");
                visibleSinceMs_ = s.nowMs;
                havePos_ = false;
                haveVehicle_ = false;
            }
            TrackMovement(s);
            if (s.nowMs - visibleSinceMs_ >= cfg_.stableVisibleMs && actions_ >= cfg_.requiredActions)
                Enter(State::Idle, "world stable");
            break;
        }
'@

$t_a = @'
void TestVisibilityLossResetsStability() {
    std::printf("R1 visibility loss resets\n");
    Harness h;
    h.Step();
    h.s.x += 25.0f; h.Step();
    h.s.x += 25.0f; h.Step();
    while (h.s.nowMs < 50000) h.Step();
    h.s.gameplayVisible = false; h.Step();
    CHECK(h.fsm.state() == State::Boot);
    CHECK(h.fsm.actionsDone() == 0);
    h.s.gameplayVisible = true; h.Step();
    CHECK(h.fsm.state() == State::WaitWorldStable);
    CHECK(h.fsm.stableCountdownMs() == h.cfg.stableVisibleMs);
}
'@

$t_n = @'
void TestVisibilityLossResetsStability() {
    std::printf("R1 brief fade keeps stability clock\n");
    Harness h;
    h.Step();                              // enter WAIT_WORLD_STABLE
    h.s.x += 25.0f; h.Step();              // action 1
    h.s.x += 25.0f; h.Step();              // action 2
    while (h.s.nowMs < 50000) h.Step();
    const auto before = h.fsm.stableCountdownMs();
    h.s.gameplayVisible = false; h.Step();  // a brief fade must NOT reset the clock
    CHECK(h.fsm.state() == State::WaitWorldStable);
    CHECK(h.fsm.actionsDone() == 2);
    h.s.gameplayVisible = true; h.Step();
    CHECK(h.fsm.stableCountdownMs() <= before);   // clock kept running through the fade
    while (h.s.nowMs < 62000) h.Step();
    CHECK(h.fsm.state() == State::Idle);          // reached stable despite the fade
}
'@

$p_a = @'
$core = Join-Path $Shvi 'shvi.log'
if (Test-Path $core) {
    Write-Host '--- our plugin lines ---'
    Get-Content $core | Where-Object { $_ -match 'coop:|coop perf|fsm:' } | Select-Object -Last 40 | ForEach-Object { Write-Host $_ }
}
Write-Host "LOG FOLDER: $LogDir"
'@

$p_n = @'
$core = Join-Path $Shvi 'shvi.log'
if (Test-Path $core) {
    Copy-Item -LiteralPath $core -Destination (Join-Path $LogDir 'shvi.log') -Force
    Write-Host '--- our plugin lines ---'
    Get-Content $core | Where-Object { $_ -match 'coop:|coop perf|fsm:' } | Select-Object -Last 60 | ForEach-Object { Write-Host $_ }
}
$crash = Join-Path $Run 'data\7952987A\crashes.log'
if (Test-Path $crash) { Copy-Item -LiteralPath $crash -Destination (Join-Path $LogDir 'crashes.log') -Force }
Write-Host "LOG FOLDER: $LogDir"
'@


Patch-File (Join-Path $Project 'plugin\src\fsm.cpp')       @( ,@($f_a,$f_n) ) '564accac19e67bb866b8ee180d78a2034bfb0205e3125ed00d31a4b38057fe8b'
Patch-File (Join-Path $Project 'plugin\tests\fsm_tests.cpp') @( ,@($t_a,$t_n) ) '4df87e24f109a8374695082c807f70d6dc263f6f848473ac5573fbfdac956843'
Patch-File (Join-Path $Project 'scripts\play-own-plugin.ps1') @( ,@($p_a,$p_n) ) '55087f33e67cbdf8a90c7524505e1ecee845f127231042246c7ec75ed085c028'

Add-Content -LiteralPath (Join-Path $Project 'docs\KNOWN-ISSUES.md') -Encoding UTF8 -Value @"

## Issue 2 - early spawn never completed (FIXED)
The stability gate required 60 s of CONTINUOUS gameplay visibility and reset on
every brief fade. Normal play fades (interiors/missions/camera) kept restarting
the clock, so an early Ctrl+7 request never reached 60 s. Fix: monotonic clock
from the first visible frame; brief fades no longer reset it (fsm.cpp + test).
Late requests worked because the world was already IDLE/stable.
"@
Write-Host ''
Write-Host "Backups: $bk"
Write-Host 'NEXT: powershell -NoProfile -ExecutionPolicy Bypass -File "C:\Arshia\GTA VI Co-oP\scripts\build-plugin.ps1"'
