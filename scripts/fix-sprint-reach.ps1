# fix-sprint-reach.ps1 -- stop the sprint arrive/brake loop.
# Evidence: walk & run are smooth; the stutter starts exactly at sprint (pace 3).
# At ~6 m/s the ped reaches the fixed 4.5 m navmesh goal between task refreshes,
# arrives, brakes, then gets a new goal -> run/stop loop. The prior art scales the
# goal with input (dist = max(4.5, mag*2+2)); we scale with pace so the goal stays
# ahead of a sprinter. reach = 4.5 + pace*2 -> 6.5/8.5/10.5 m for walk/run/sprint.
$ErrorActionPreference = 'Stop'
$path = 'C:\Arshia\GTA VI Co-oP\plugin\src\players.cpp'
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$bk = "C:\Arshia\GTA VI Co-oP\backup\sprint-reach-$stamp"
New-Item -ItemType Directory -Force -Path $bk | Out-Null
function Sha([string]$s){[BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($s))).Replace('-','').ToLowerInvariant()}
$raw=[IO.File]::ReadAllText($path); $eol= if($raw.Contains("`r`n")){"`r`n"}else{"`n"}
$t=$raw -replace "`r`n","`n"

if ((Sha $t) -ne '1f134f7d6c65444b461de23770098c1bea6a862c5f0b7ca7f11becf38a5a3f3b') { throw 'players.cpp not the expected revision - nothing changed' }

$a0 = @'
                const Vec3 dest{cpos.x + dx * 4.5f, cpos.y + dy * 4.5f, cpos.z, 0.0f};
'@

$n0 = @'
                // Reach scales with pace: at sprint (3.0) the ped covers ~6 m/s,
                // so a fixed 4.5 m goal is reached between refreshes -> arrive/brake
                // loop (the sprint stutter). Keep the goal ahead of the ped.
                const float reach = 4.5f + target * 2.0f;  // 6.5 / 8.5 / 10.5 m
                const Vec3 dest{cpos.x + dx * reach, cpos.y + dy * reach, cpos.z, 0.0f};
'@


$a=($a0 -replace "`r`n","`n"); $r=($n0 -replace "`r`n","`n")
if (([regex]::Matches($t,[regex]::Escape($a))).Count -ne 1) { throw 'anchor not unique - nothing changed' }
$t=$t.Replace($a,$r)
if ($t -notmatch 'const float reach = 4\.5f \+ target \* 2\.0f') { throw 'fix missing - nothing changed' }
if ((Sha $t) -ne 'ab77657cc1159032d1ea431a35b0441c8170527c04332841f03cf64c765e6eee') { throw 'result hash mismatch - nothing changed' }
Copy-Item -LiteralPath $path -Destination (Join-Path $bk 'players.cpp') -Force
[IO.File]::WriteAllText($path,($t -replace "`n",$eol),(New-Object Text.UTF8Encoding($false)))
Write-Host ('[OK] players.cpp  sha256=' + (Sha $t))
Write-Host ('Backup: ' + $bk)
Write-Host 'NEXT: powershell -NoProfile -ExecutionPolicy Bypass -File "C:\Arshia\GTA VI Co-oP\scripts\build-plugin.ps1"'
