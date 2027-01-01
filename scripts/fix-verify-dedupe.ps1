$ErrorActionPreference = 'Stop'
$path = 'C:\Arshia\GTA VI Co-oP\docs\VERIFY.md'
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$bk = "C:\Arshia\GTA VI Co-oP\backup\verify-dedupe-$stamp"
New-Item -ItemType Directory -Force -Path $bk | Out-Null
function Sha([string]$s){[BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($s))).Replace('-','').ToLowerInvariant()}
$raw=[IO.File]::ReadAllText($path); $eol= if($raw.Contains("`r`n")){"`r`n"}else{"`n"}
$t=$raw -replace "`r`n","`n"
$m='## STEP3C VERIFIED'
$first=$t.IndexOf($m)
if ($first -lt 0) { Write-Host '(no STEP3C block - nothing to do)'; return }
$second=$t.IndexOf($m,$first+10)
if ($second -lt 0) { Write-Host '(already deduped - nothing to do)'; return }
$nxt=$t.IndexOf("`n## ",$second+10)
$end= if ($nxt -ge 0) { $nxt+1 } else { $t.Length }
$t=$t.Substring(0,$second)+$t.Substring($end)
if (([regex]::Matches($t,[regex]::Escape($m))).Count -ne 1) { throw 'dedupe failed - nothing changed' }
if ((Sha $t) -ne '1ac17e2ffd550ccb07cc4833cecdcf62db539df9dfb69339a367b8157733206b') { throw 'result hash mismatch - nothing changed' }
Copy-Item -LiteralPath $path -Destination (Join-Path $bk 'VERIFY.md') -Force
[IO.File]::WriteAllText($path,($t -replace "`n",$eol),(New-Object Text.UTF8Encoding($false)))
Write-Host ('[OK] VERIFY.md deduped  sha256=' + (Sha $t))
git -C 'C:\Arshia\GTA VI Co-oP' add docs/VERIFY.md
git -C 'C:\Arshia\GTA VI Co-oP' commit -m "VERIFY: remove duplicated step3c evidence block"
git -C 'C:\Arshia\GTA VI Co-oP' push