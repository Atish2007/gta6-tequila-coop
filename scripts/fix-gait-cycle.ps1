# fix-gait-cycle.ps1 v2 -- discrete walk/run/sprint on L3, jump removed.
# EXACT full-block replacements (no regex regions). Verifies the current file
# hash first, backs up, and refuses if any anchor is not unique. The previous
# version's regex-region helper mis-handled the jump block; this one replaces the
# exact text so nothing is left behind.
$ErrorActionPreference = 'Stop'
$Project = 'C:\Arshia\GTA VI Co-oP'
$path = Join-Path $Project 'plugin\src\players.cpp'
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$bk = Join-Path $Project "backup\gait-cycle-$stamp"
New-Item -ItemType Directory -Force -Path $bk | Out-Null
function Sha([string]$s) {
  [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($s))).Replace('-','').ToLowerInvariant()
}
$raw = [IO.File]::ReadAllText($path)
$eol = if ($raw.Contains("`r`n")) { "`r`n" } else { "`n" }
$t = $raw -replace "`r`n", "`n"
if ((Sha $t) -ne 'd6215aab976622ac027bdb46a2dbb9d4f396912b1775f33f05450d6600e95980') {
  throw 'players.cpp is not the expected revision - nothing changed'
}

$b0 = @'
        bool prevJump = false;
'@

$n0 = @'
        bool prevL3 = false;   // L3 rising edge advances the gait
        int gaitMode = 1;      // 1 walk, 2 run, 3 sprint
'@

$b1 = @'
        const coop::input::Pad& pad = snap.pads[c.pad];
        // Match the game's muscle memory AND the prior art (story_probe.cpp:1766
        // maps sprint to A or L3): A held = sprint, X = jump. LB = slow walk.
        const bool jump = pad.Down(coop::input::btn::X);
        if (jump && !c.prevJump && shvi::native_exists("TASK_JUMP")) A::TASK_JUMP(actor, true);
        c.prevJump = jump;
'@

$n1 = @'
        const coop::input::Pad& pad = snap.pads[c.pad];
        // The game's own model: stick magnitude gives DIRECTION only. Each L3
        // press advances walk -> run -> sprint. No jump: spamming the jump task
        // on a ped running a move task crashed the game (removed this step).
        const bool l3 = pad.Down(coop::input::btn::LeftThumb);
        const bool l3Edge = l3 && !c.prevL3;
        c.prevL3 = l3;
'@

$b2 = @'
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

$n2 = @'
            // Discrete gait, exactly like the game: 1 walk, 2 run, 3 sprint.
            // Stick magnitude never changes the pace; L3 cycles the gait.
            if (l3Edge) c.gaitMode = c.gaitMode >= 3 ? 1 : c.gaitMode + 1;
            const int gait = c.gaitMode;
            const float target = Clampf(static_cast<float>(gait), 1.0f, 3.0f);
            if (gait != c.lastGait) {
                c.lastGait = gait;
                char g[128];
                std::snprintf(g, sizeof(g), "coop: P%d gait=%s pace=%.2f (L3 cycles walk/run/sprint)", i + 2,
                              gait == 3 ? "sprint" : gait == 2 ? "run" : "walk",
                              static_cast<double>(target));
                Log(g);
                // A ped's own cap can refuse a sprint; raise it to the gait asked.
                if (shvi::native_exists("SET_PED_MAX_MOVE_BLEND_RATIO"))
                    shvi::invoke<void>(shvi_engine_hash("SET_PED_MAX_MOVE_BLEND_RATIO"), actor.lo, actor.hi,
                                       static_cast<float>(gait));
            }

'@

$b3 = @'
            c.smoothedPace = 0.0f;
            c.lastGait = 0;
'@

$n3 = @'
            c.smoothedPace = 0.0f;
            c.lastGait = 0;
            c.gaitMode = 1;  // standing still returns to walk, like the game
'@


foreach ($e in @(@($b0,$n0),@($b1,$n1),@($b2,$n2),@($b3,$n3))) {
  $a = ($e[0] -replace "`r`n","`n"); $r = ($e[1] -replace "`r`n","`n")
  $cnt = ([regex]::Matches($t, [regex]::Escape($a))).Count
  if ($cnt -ne 1) { throw "anchor matched $cnt times - nothing changed" }
  $t = $t.Replace($a, $r)
}
if ($t -match 'A::TASK_JUMP' -or $t -match 'prevJump' -or $t -match 'btn::X') { throw 'jump code still present - nothing changed' }
if ($t -notmatch 'gaitMode') { throw 'new gait code missing - nothing changed' }
if ((Sha $t) -ne 'b421d53dfbc1b7859a90776930c4bc679b535584863640d1328b9ea751906303') { throw "result hash mismatch - nothing changed" }
Copy-Item -LiteralPath $path -Destination (Join-Path $bk 'players.cpp') -Force
[IO.File]::WriteAllText($path, ($t -replace "`n",$eol), (New-Object Text.UTF8Encoding($false)))
Write-Host ("[OK] players.cpp  sha256=" + (Sha $t))
Write-Host "Backup: $bk"
Write-Host 'NEXT: powershell -NoProfile -ExecutionPolicy Bypass -File "C:\Arshia\GTA VI Co-oP\scripts\build-plugin.ps1"'
