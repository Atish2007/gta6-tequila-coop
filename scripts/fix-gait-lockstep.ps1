$ErrorActionPreference = 'Stop'
$path = 'C:\Arshia\GTA VI Co-oP\plugin\src\players.cpp'
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$bk = "C:\Arshia\GTA VI Co-oP\backup\gait-lockstep-$stamp"
New-Item -ItemType Directory -Force -Path $bk | Out-Null
function Sha([string]$s){[BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($s))).Replace('-','').ToLowerInvariant()}
$raw=[IO.File]::ReadAllText($path); $eol= if($raw.Contains("`r`n")){"`r`n"}else{"`n"}
$t=$raw -replace "`r`n","`n"
if ((Sha $t) -ne 'f843ef3552b3ad7bec32aef01e33830a67c9cb1fbfaad725566cde641925c2bc') { throw 'players.cpp not the expected (step3c) revision - nothing changed' }
$a0 = @'
            const float alpha = 1.0f - std::exp(-(target > c.smoothedPace ? 12.0f : 16.0f) * static_cast<float>(dt));
            c.smoothedPace = c.wasMoving ? c.smoothedPace + (target - c.smoothedPace) * alpha : target;
'@
$n0 = @'
            // Discrete gait: the ENGINE blends speed toward the move-blend target.
            // A second smoothing layer on top made blend and task speed disagree
            // during run<->sprint flips (the brief stop on the second sprint).
            c.smoothedPace = target;
'@
$a1 = @'
    if (dt <= 0.0) dt = 0.016;
    if (dt > 0.1) dt = 0.1;
'@
$n1 = @'
    (void)dt;  // discrete gait: the engine blends speed; no per-tick smoothing here
'@
$a2 = @'
    std::snprintf(line, sizeof(line), "coop: P%d device override = %s%d", cloneIndex + 2,
                  pad < 0 ? "auto" : "controller ", pad < 0 ? 0 : pad + 1);
'@
$n2 = @'
    if (pad < 0) std::snprintf(line, sizeof(line), "coop: P%d device override = auto", cloneIndex + 2);
    else std::snprintf(line, sizeof(line), "coop: P%d device override = controller %d", cloneIndex + 2, pad + 1);
'@
foreach ($e in @( @($a0,$n0), @($a1,$n1), @($a2,$n2) )) {
  $a=($e[0] -replace "`r`n","`n"); $r=($e[1] -replace "`r`n","`n")
  if (([regex]::Matches($t,[regex]::Escape($a))).Count -ne 1) { throw 'anchor not unique - nothing changed' }
  $t=$t.Replace($a,$r)
}
if ($t -match 'c\.smoothedPace \+ \(target') { throw 'old smoothing still present - nothing changed' }
if ($t -notmatch 'c\.smoothedPace = target;') { throw 'lockstep missing - nothing changed' }
if ($t -notmatch '\(void\)dt;') { throw 'dt guard missing - nothing changed' }
Copy-Item -LiteralPath $path -Destination (Join-Path $bk 'players.cpp') -Force
[IO.File]::WriteAllText($path,($t -replace "`n",$eol),(New-Object Text.UTF8Encoding($false)))
Write-Host ('[OK] players.cpp patched  sha256=' + (Sha $t))
Write-Host ('Backup: ' + $bk)