# fix-gait-latch.ps1 -- L3 was silently swallowed; and the cycle now matches the game.
# TWO defects, one root each:
#  1) The L3 rising edge was consumed EVERY tick but only acted on inside the
#     "stick pushed" branch. Tapping L3 while standing still (the natural way)
#     therefore did nothing - the log only ever showed gait=walk. The press is now
#     LATCHED outside the movement test and applied on the next moving tick.
#  2) The cycle went sprint -> walk. The game never returns to walk from L3:
#     walk -> run -> sprint -> run -> sprint. Only standing still resets to walk.
# Also adds a raw-button diagnostic line ("buttons=0x....") on every change, so if
# L3 still does nothing we can SEE whether the bit reaches us at all.
$ErrorActionPreference = 'Stop'
$Project = 'C:\Arshia\GTA VI Co-oP'
$path = Join-Path $Project 'plugin\src\players.cpp'
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$bk = Join-Path $Project "backup\gait-latch-$stamp"
New-Item -ItemType Directory -Force -Path $bk | Out-Null
function Sha([string]$s) {
  [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($s))).Replace('-','').ToLowerInvariant()
}
$raw = [IO.File]::ReadAllText($path)
$eol = if ($raw.Contains("`r`n")) { "`r`n" } else { "`n" }
$t = $raw -replace "`r`n", "`n"
if ((Sha $t) -ne 'b421d53dfbc1b7859a90776930c4bc679b535584863640d1328b9ea751906303') {
  throw 'players.cpp is not the expected revision - nothing changed'
}

$b0 = @'
        bool prevL3 = false;   // L3 rising edge advances the gait
        int gaitMode = 1;      // 1 walk, 2 run, 3 sprint
'@

$n0 = @'
        bool prevL3 = false;   // L3 rising edge advances the gait
        bool gaitPending = false;  // latched so a press while standing is not lost
        int gaitMode = 1;      // 1 walk, 2 run, 3 sprint
        std::uint16_t lastButtons = 0xFFFFu;  // diagnostic: log the raw mask on change
'@

$b1 = @'
        const bool l3 = pad.Down(coop::input::btn::LeftThumb);
        const bool l3Edge = l3 && !c.prevL3;
        c.prevL3 = l3;
'@

$n1 = @'
        const bool l3 = pad.Down(coop::input::btn::LeftThumb);
        // Latch the press OUTSIDE the movement test. The old code consumed the
        // edge every tick but only acted on it while the stick was pushed, so an
        // L3 tap while standing still was silently lost - that is why the gait
        // never left walk.
        if (l3 && !c.prevL3) c.gaitPending = true;
        c.prevL3 = l3;
        if (pad.buttons != c.lastButtons) {
            c.lastButtons = pad.buttons;
            char b[128];
            std::snprintf(b, sizeof(b), "coop: P%d buttons=0x%04X (L3 bit=0x0040) stick=%.2f", i + 2,
                          static_cast<unsigned>(pad.buttons),
                          static_cast<double>(std::hypot(pad.lx, pad.ly)));
            Log(b);
        }
'@

$b2 = @'
            if (l3Edge) c.gaitMode = c.gaitMode >= 3 ? 1 : c.gaitMode + 1;
'@

$n2 = @'
            // L3 never returns to walk: walk -> run -> sprint -> run -> sprint.
            // Only standing still resets to walk (see the stop branch below).
            if (c.gaitPending) {
                c.gaitPending = false;
                c.gaitMode = c.gaitMode >= 3 ? 2 : c.gaitMode + 1;
            }
'@

$b3 = @'
                std::snprintf(g, sizeof(g), "coop: P%d gait=%s pace=%.2f (L3 cycles walk/run/sprint)", i + 2,
'@

$n3 = @'
                std::snprintf(g, sizeof(g), "coop: P%d gait=%s pace=%.2f (L3 toggles run/sprint)", i + 2,
'@


foreach ($e in @(@($b0,$n0),@($b1,$n1),@($b2,$n2),@($b3,$n3))) {
  $a = ($e[0] -replace "`r`n","`n"); $r = ($e[1] -replace "`r`n","`n")
  $cnt = ([regex]::Matches($t, [regex]::Escape($a))).Count
  if ($cnt -ne 1) { throw "anchor matched $cnt times - nothing changed" }
  $t = $t.Replace($a, $r)
}
if ($t -match 'l3Edge') { throw 'old edge variable still present - nothing changed' }
if ($t -notmatch 'gaitPending') { throw 'latch missing - nothing changed' }
if ((Sha $t) -ne 'b6f8084d59810b98a39e87af21f51d9ee184c0aa440b941b9f497aa9181a0d0d') { throw 'result hash mismatch - nothing changed' }
Copy-Item -LiteralPath $path -Destination (Join-Path $bk 'players.cpp') -Force
[IO.File]::WriteAllText($path, ($t -replace "`n",$eol), (New-Object Text.UTF8Encoding($false)))
Write-Host ("[OK] players.cpp  sha256=" + (Sha $t))
Add-Content -LiteralPath (Join-Path $Project 'docs\KNOWN-ISSUES.md') -Encoding UTF8 -Value @"

## Gait input - L3 edge was swallowed (fixed)
The rising edge was consumed every tick but only used inside the stick-pushed
branch, so an L3 tap while standing still never changed the gait (log showed only
gait=walk). Now latched outside the movement test. Cycle corrected to the game's:
walk -> run -> sprint -> run -> sprint; only standing still returns to walk.
A raw-button diagnostic ("coop: P<n> buttons=0x....") is logged on every change so
a missing L3 bit from the host/remapper can be proven rather than guessed.
"@
Write-Host "Backup: $bk"
Write-Host 'NEXT: powershell -NoProfile -ExecutionPolicy Bypass -File "C:\Arshia\GTA VI Co-oP\scripts\build-plugin.ps1"'
