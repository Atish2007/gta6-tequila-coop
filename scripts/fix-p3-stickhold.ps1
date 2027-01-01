# fix-p3-stickhold.ps1 -- bridge a dropped PS4 HID sample so P3 stops stuttering.
# Evidence: device assignments logged once (no connection flapping). The remaining
# cause is a transient zero stick sample on the DualShock/HID path (XInput P2 is
# unaffected): one missed report reads mag~0 -> stop branch -> gait reset -> stutter.
# Fix: hold the last good stick for 150 ms so a single dropped sample cannot
# interrupt motion. Device-agnostic. Logs "stick hold" so the next report proves it.
$ErrorActionPreference = 'Stop'
$path = 'C:\Arshia\GTA VI Co-oP\plugin\src\players.cpp'
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$bk = "C:\Arshia\GTA VI Co-oP\backup\p3-stickhold-$stamp"
New-Item -ItemType Directory -Force -Path $bk | Out-Null
function Sha([string]$s){[BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($s))).Replace('-','').ToLowerInvariant()}
$raw=[IO.File]::ReadAllText($path); $eol= if($raw.Contains("`r`n")){"`r`n"}else{"`n"}
$t=$raw -replace "`r`n","`n"

if ((Sha $t) -ne 'fdd3bae361f45a86f091d8c79f232ec5cf02cdd0dca1e1dbe7d755d0d096009f') { throw 'players.cpp not the expected revision - nothing changed' }

$a0 = @'
        float diagX = 0.0f, diagY = 0.0f;
'@

$n0 = @'
        float diagX = 0.0f, diagY = 0.0f;
        float holdLx = 0.0f, holdLy = 0.0f;
        std::uint64_t lastGoodStickMs = 0;
        std::uint64_t lastHoldLogMs = 0;
'@

$a1 = @'
        const float mag = std::hypot(pad.lx, pad.ly);
        if (mag > 0.05f) {
            c.stopSinceMs = 0;
'@

$n1 = @'
        // Stick hold: a single dropped HID report (seen on the PS4/DualShock path,
        // not on XInput) reads as a zero stick and would stop the ped + reset the
        // gait, producing the walk/stop/run stutter on P3. Reuse the last good
        // stick for a short window so one missed sample cannot interrupt motion.
        float elx = pad.lx, ely = pad.ly;
        float mag = std::hypot(elx, ely);
        if (mag > 0.05f) {
            c.holdLx = elx; c.holdLy = ely; c.lastGoodStickMs = now;
        } else if (c.wasMoving && c.lastGoodStickMs != 0 && now - c.lastGoodStickMs < 150) {
            elx = c.holdLx; ely = c.holdLy; mag = std::hypot(elx, ely);
            if (now - c.lastHoldLogMs >= 1000) {
                c.lastHoldLogMs = now;
                char hl[96];
                std::snprintf(hl, sizeof(hl), "coop: P%d stick hold (dropped pad sample bridged)", i + 2);
                Log(hl);
            }
        }
        if (mag > 0.05f) {
            c.stopSinceMs = 0;
'@

$a2 = @'
            float dx = fx * pad.ly + rx * pad.lx;
            float dy = fy * pad.ly + ry * pad.lx;
'@

$n2 = @'
            float dx = fx * ely + rx * elx;
            float dy = fy * ely + ry * elx;
'@

$a3 = @'
            c.lastMoveLogMs = 0;
            c.gaitMode = 1;  // standing still returns to walk, like the game
'@

$n3 = @'
            c.lastMoveLogMs = 0;
            c.lastGoodStickMs = 0;
            c.gaitMode = 1;  // standing still returns to walk, like the game
'@


foreach ($e in @( @($a0,$n0), @($a1,$n1), @($a2,$n2), @($a3,$n3) )) {
  $a=($e[0] -replace "`r`n","`n"); $r=($e[1] -replace "`r`n","`n")
  if (([regex]::Matches($t,[regex]::Escape($a))).Count -ne 1) { throw 'anchor not unique - nothing changed' }
  $t=$t.Replace($a,$r)
}
if ($t -notmatch 'stick hold') { throw 'fix missing - nothing changed' }
if ((Sha $t) -ne '1f134f7d6c65444b461de23770098c1bea6a862c5f0b7ca7f11becf38a5a3f3b') { throw 'result hash mismatch - nothing changed' }
Copy-Item -LiteralPath $path -Destination (Join-Path $bk 'players.cpp') -Force
[IO.File]::WriteAllText($path,($t -replace "`n",$eol),(New-Object Text.UTF8Encoding($false)))
Write-Host ('[OK] players.cpp  sha256=' + (Sha $t))
Write-Host ('Backup: ' + $bk)
Write-Host 'NEXT: powershell -NoProfile -ExecutionPolicy Bypass -File "C:\Arshia\GTA VI Co-oP\scripts\build-plugin.ps1"'
