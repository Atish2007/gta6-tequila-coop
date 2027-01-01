# verify-reunion-passed.ps1 -- reunion NOW verified on the final build, with evidence.
# reports/own-20261231-100133: EXIT 0 after 452 s; crashes.log gained NO new block
# (last crash 2026-12-30 14:24). Two death->respawn cycles with P2 far away completed
# SUSPENDED->REUNITING->ACTIVE; three manual Ctrl+9 reunites also succeeded; removal
# afterwards still confirmed. Restores the full M3 claim on build C1A7C18C.
$ErrorActionPreference = 'Stop'
$Project = 'C:\Arshia\GTA VI Co-oP'
$path    = Join-Path $Project 'docs\VERIFY.md'
$stamp   = Get-Date -Format 'yyyyMMdd-HHmmss'
$bk      = Join-Path $Project "backup\verify-reunion-$stamp"
New-Item -ItemType Directory -Force -Path $bk | Out-Null
$raw = [IO.File]::ReadAllText($path)
$eol = if ($raw.Contains("`r`n")) { "`r`n" } else { "`n" }
$norm = $raw -replace "`r`n", "`n"
$b1 = @'
## M3-LIFECYCLE VERIFIED - 2026-12-31 (own plugin: spawn/remove clean; reunion retest pending)
'@
$c1 = @'
## M3-LIFECYCLE VERIFIED - 2026-12-31 (own plugin: spawn/remove/reunion all clean)
'@
$b2 = @'
- Trigger B (P1 death/respawn): FSM SUSPEND->REUNITE->ACTIVE verified in an earlier
  build (12:36 session). NOT retested on the final build C1A7C18C (removal rework).
  Status: retest pending - see M3 addendum after the reunion protocol runs.
- Trigger C (clone removal): fixed - context+ownership gates (poll_removal parity);
  no force-delete burst, no ambient wander, confirmed removal indoors and outdoors.
  Evidence session 09:36-09:45 covered spawn/remove only; reunion not exercised.
'@
$c2 = @'
- Trigger B (P1 death/respawn): VERIFIED on the final build C1A7C18C.
  reports/own-20261231-100133 (EXIT 0 after 452 s, no new crashes.log block):
  two death->respawn cycles while P2 was far away, each completing
  ACTIVE -> SUSPENDED (player died) -> REUNITING -> ACTIVE (reunited)
  at 10:04:55-10:05:09 and 10:08:09-10:08:23; plus three manual Ctrl+9 reunites
  (10:05:29, 10:08:35, 10:08:50) all logging "clones reunited at protagonist".
  Removal afterwards still confirmed (diag context=1 mission=1 owner=1).
- Trigger C (clone removal): fixed - context+ownership gates (poll_removal parity);
  no force-delete burst, no ambient wander, confirmed removal indoors and outdoors.
  Evidence sessions 09:36-09:45 (spawn/remove x3) and 10:01-10:09 (reunion x2 +
  manual x3 + removal x2).
'@
foreach ($e in @(@($b1,$c1), @($b2,$c2))) {
    $a = ($e[0] -replace "`r`n","`n"); $n = ($e[1] -replace "`r`n","`n")
    $cnt = ([regex]::Matches($norm, [regex]::Escape($a))).Count
    if ($cnt -ne 1) { throw "anchor found $cnt time(s) - stopping (expected 1)" }
    $norm = $norm.Replace($a, $n)
}
$sha = [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($norm))).Replace('-','').ToLowerInvariant()
if ($sha -ne '2fb53547d371e0c30a7adb0d8bb5be060e8b90988982ba340c7ba99b7a708897') { throw "result hash mismatch expected 2fb53547d371e0c30a7adb0d8bb5be060e8b90988982ba340c7ba99b7a708897 got $sha" }
Copy-Item -LiteralPath $path -Destination (Join-Path $bk 'VERIFY.md') -Force
[IO.File]::WriteAllText($path, ($norm -replace "`n",$eol), (New-Object Text.UTF8Encoding($false)))
Write-Host "[OK] VERIFY.md  sha256=$sha"
Push-Location $Project
try {
    $prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    git add docs/VERIFY.md 2>&1 | Out-Null
    git commit -m "M3 complete: reunion verified on final build (2 death cycles + 3 manual, EXIT 0)" 2>&1 | Out-Null
    if ($LASTEXITCODE) { throw 'git commit failed' }
    Write-Host ('[OK] commit ' + (git rev-parse --short HEAD))
    git push 2>&1 | ForEach-Object { Write-Host ('  ' + $_) }
    if ($LASTEXITCODE) { throw 'git push failed' }
    $ErrorActionPreference = $prev
} finally { Pop-Location }
Write-Host ''
Write-Host 'M3 IS NOW COMPLETE WITH EVIDENCE. Next: step 3 (menu + per-player input).'
