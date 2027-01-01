# fix-gait.ps1 -- give clones a real WALK / RUN / SPRINT and the game's buttons.
# Evidence: story_probe.cpp:1766 maps sprint to A OR L3, and :7386 normalises the
# ped move rate. We had A = jump and sprint on L3 only, and a flat pace curve
# (0.25 + mag*1.75) that reached "run" at 43% stick - so every push was a run and
# A did nothing for speed. Now: A held = sprint, X = jump, LB = slow walk, and the
# lower 55% of the stick is a genuine analog walk band. A gait line is logged on
# every change so the next report is evidence, not a guess.
# Also removes the last C4244 warning (explicit int64 -> double).
$ErrorActionPreference = 'Stop'
$Project = 'C:\Arshia\GTA VI Co-oP'
$stamp   = Get-Date -Format 'yyyyMMdd-HHmmss'
$bk      = Join-Path $Project "backup\fix-gait-$stamp"
New-Item -ItemType Directory -Force -Path $bk | Out-Null
function Sha([string]$s) {
    [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($s))).Replace('-','').ToLowerInvariant()
}
function Patch-File([string]$rel, [string]$curSha, [object[]]$edits, [string]$newSha) {
    $path = Join-Path $Project $rel
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "missing: $path" }
    $raw = [IO.File]::ReadAllText($path)
    $eol = if ($raw.Contains("`r`n")) { "`r`n" } else { "`n" }
    $norm = $raw -replace "`r`n", "`n"
    if ((Sha $norm) -ne $curSha) { throw "$rel is not the expected revision - stopping" }
    foreach ($e in $edits) {
        $a = ($e[0] -replace "`r`n","`n"); $n = ($e[1] -replace "`r`n","`n")
        $cnt = ([regex]::Matches($norm, [regex]::Escape($a))).Count
        if ($cnt -ne 1) { throw "anchor found $cnt time(s) in $rel - stopping (expected 1)" }
        $norm = $norm.Replace($a, $n)
    }
    if ((Sha $norm) -ne $newSha) { throw "result hash mismatch for $rel" }
    Copy-Item -LiteralPath $path -Destination (Join-Path $bk (Split-Path $path -Leaf)) -Force
    [IO.File]::WriteAllText($path, ($norm -replace "`n",$eol), (New-Object Text.UTF8Encoding($false)))
    Write-Host "[OK] $rel  sha256=$newSha"
}

$a0 = @'
        std::uint64_t lastTaskMs = 0;
    };
'@

$n0 = @'
        std::uint64_t lastTaskMs = 0;
        int lastGait = 0;  // 1 walk, 2 run, 3 sprint (logged on change)
    };
'@

$a1 = @'
        const coop::input::Pad& pad = snap.pads[c.pad];
        const bool jump = pad.Down(coop::input::btn::A);
'@

$n1 = @'
        const coop::input::Pad& pad = snap.pads[c.pad];
        // Match the game's muscle memory AND the prior art (story_probe.cpp:1766
        // maps sprint to A or L3): A held = sprint, X = jump. LB = slow walk.
        const bool jump = pad.Down(coop::input::btn::X);
'@

$a2 = @'
            const bool sprint = pad.Down(coop::input::btn::LeftThumb);
            const bool walk = pad.Down(coop::input::btn::LeftShoulder);
            const float target = sprint ? 3.0f : (walk ? 1.0f : Clampf(0.25f + Clampf(mag, 0.0f, 1.0f) * 1.75f, 0.25f, 2.0f));
'@

$n2 = @'
            const bool sprint = pad.Down(coop::input::btn::A) || pad.Down(coop::input::btn::LeftThumb);
            const bool walk = pad.Down(coop::input::btn::LeftShoulder);
            // Move-blend ratio: 0..1 walks, 1..2 runs, 3 sprints. The old flat
            // 0.25 + mag*1.75 hit 1.0 at only 43% stick, so every normal push was
            // a run and there was no usable walk band. Walk now owns the lower
            // 55% of the stick, run the rest; A/L3 asks for a real sprint.
            const float mm = Clampf(mag, 0.0f, 1.0f);
            float target;
            int gait;
            if (sprint) { target = 3.0f; gait = 3; }
            else if (walk) { target = Clampf(0.35f + mm * 0.65f, 0.35f, 1.0f); gait = 1; }
            else if (mm <= 0.55f) { target = 0.30f + (mm / 0.55f) * 0.70f; gait = 1; }
            else { target = 1.0f + ((mm - 0.55f) / 0.45f) * 1.0f; gait = 2; }
            if (gait != c.lastGait) {
                c.lastGait = gait;
                char g[128];
                std::snprintf(g, sizeof(g), "coop: P%d gait=%s pace=%.2f stick=%.2f", i + 2,
                              gait == 3 ? "sprint" : gait == 2 ? "run" : "walk",
                              static_cast<double>(target), static_cast<double>(mm));
                Log(g);
                // A ped's own cap can refuse a sprint. Raise it only while asked.
                if (shvi::native_exists("SET_PED_MAX_MOVE_BLEND_RATIO"))
                    shvi::invoke<void>(shvi_engine_hash("SET_PED_MAX_MOVE_BLEND_RATIO"), actor.lo, actor.hi,
                                       sprint ? 3.0f : 2.0f);
            }
'@

$a3 = @'
            if (shvi::native_exists("SET_PED_KEEP_TASK")) A::SET_PED_KEEP_TASK(p_->live[i], true);
        }
    }
'@

$n3 = @'
            if (shvi::native_exists("SET_PED_KEEP_TASK")) A::SET_PED_KEEP_TASK(p_->live[i], true);
            // The prior art normalises the ped's move rate (story_probe.cpp:7386);
            // without it a clone can stay capped below the pace we ask for.
            if (shvi::native_exists("SET_PED_MOVE_RATE_OVERRIDE")) A::SET_PED_MOVE_RATE_OVERRIDE(p_->live[i], 1.0f);
        }
    }
'@

$a4 = @'
            c.lastHdg = -10.0f;
            c.smoothedPace = 0.0f;
'@

$n4 = @'
            c.lastHdg = -10.0f;
            c.smoothedPace = 0.0f;
            c.lastGait = 0;
'@

$ma = @'
        if (us > peakUs) peakUs = us;
'@

$mn = @'
        if (us > peakUs) peakUs = static_cast<double>(us);  // explicit: no C4244
'@


Patch-File 'plugin\src\players.cpp' '4c580c614fbb3ca0ae53fe70348263a359f0b15947f7592b883c58a1e835ef47' @( @($a0,$n0), @($a1,$n1), @($a2,$n2), @($a3,$n3), @($a4,$n4) ) 'd6215aab976622ac027bdb46a2dbb9d4f396912b1775f33f05450d6600e95980'
Patch-File 'plugin\src\main.cpp'    '749ce6a742915ce1c944262cc8ef9cf3c4333103dd923e20b83b7629b77a7287' @( ,@($ma,$mn) ) '1df85a193ab2d353388b83f9ab4e6bc6ef6f256eb063642a66ae5575ac60059e'
Add-Content -LiteralPath (Join-Path $Project 'docs\KNOWN-ISSUES.md') -Encoding UTF8 -Value @"

## Gait (walk / run / sprint) - fixed mapping and analog band
Prior art maps sprint to A or L3 (story_probe.cpp:1766) and normalises the ped
move rate (:7386). Our first cut had A = jump, sprint on L3 only, and a flat pace
curve that reached run at 43% stick, so clones only ever ran. Now A held = sprint,
X = jump, LB = slow walk, lower 55% of the stick = analog walk, upper = run.
Move-blend cap is raised to 3.0 only while sprint is held (guarded by
native_exists). A "coop: P<n> gait=... pace=... stick=..." line is logged on every
gait change for evidence. Camera-relative movement is BY DESIGN until the shared
camera lands in step 4.
"@
Write-Host ''
Write-Host "Backups: $bk"
Write-Host 'NEXT: powershell -NoProfile -ExecutionPolicy Bypass -File "C:\Arshia\GTA VI Co-oP\scripts\build-plugin.ps1"'
