# fix-verify-reunion.ps1 -- honest correction: reunion was NOT retested on the
# final build. The M3 evidence session exercised spawn/remove only; trigger B was
# verified on an earlier build. Narrow the VERIFY claim until the reunion protocol
# runs on build C1A7C18C. Exact-anchor edit, hash-checked, commit+push.
$ErrorActionPreference = 'Stop'
$Project = 'C:\Arshia\GTA VI Co-oP'
$path    = Join-Path $Project 'docs\VERIFY.md'
$stamp   = Get-Date -Format 'yyyyMMdd-HHmmss'
$bk      = Join-Path $Project "backup\verify-fix-$stamp"
New-Item -ItemType Directory -Force -Path $bk | Out-Null
$raw = [IO.File]::ReadAllText($path)
$eol = if ($raw.Contains("`r`n")) { "`r`n" } else { "`n" }
$norm = $raw -replace "`r`n", "`n"
$a1 = @'
## M3-LIFECYCLE VERIFIED - 2026-12-31 (own plugin: spawn/remove/reunion all clean)
'@
$n1 = @'
## M3-LIFECYCLE VERIFIED - 2026-12-31 (own plugin: spawn/remove clean; reunion retest pending)
'@
$a2 = @'
- Trigger B (P1 death/respawn): fixed - FSM SUSPEND->REUNITE->ACTIVE, no crash.
- Trigger C (clone removal): fixed - context+ownership gates (poll_removal parity);
  no force-delete burst, no ambient wander, confirmed removal indoors and outdoors.
'@
$n2 = @'
- Trigger B (P1 death/respawn): FSM SUSPEND->REUNITE->ACTIVE verified in an earlier
  build (12:36 session). NOT retested on the final build C1A7C18C (removal rework).
  Status: retest pending - see M3 addendum after the reunion protocol runs.
- Trigger C (clone removal): fixed - context+ownership gates (poll_removal parity);
  no force-delete burst, no ambient wander, confirmed removal indoors and outdoors.
  Evidence session 09:36-09:45 covered spawn/remove only; reunion not exercised.
'@
foreach ($e in @(@($a1,$n1), @($a2,$n2))) {
    $a = ($e[0] -replace "`r`n","`n"); $n = ($e[1] -replace "`r`n","`n")
    $cnt = ([regex]::Matches($norm, [regex]::Escape($a))).Count
    if ($cnt -ne 1) { throw "anchor found $cnt time(s) - stopping (expected 1)" }
    $norm = $norm.Replace($a, $n)
}
$sha = [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($norm))).Replace('-','').ToLowerInvariant()
if ($sha -ne 'd4191f20b4bdca5d14318ccea7a3d2ef8ac94f4d65b031d13f6cb0abb538efb6') { throw "result hash mismatch expected d4191f20b4bdca5d14318ccea7a3d2ef8ac94f4d65b031d13f6cb0abb538efb6 got $sha" }
Copy-Item -LiteralPath $path -Destination (Join-Path $bk 'VERIFY.md') -Force
[IO.File]::WriteAllText($path, ($norm -replace "`n",$eol), (New-Object Text.UTF8Encoding($false)))
Write-Host "[OK] VERIFY.md  sha256=$sha"
Push-Location $Project
try {
    $prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    git add docs/VERIFY.md 2>&1 | Out-Null
    git commit -m "VERIFY: narrow M3 claim - reunion not retested on final build (retest pending)" 2>&1 | Out-Null
    if ($LASTEXITCODE) { throw 'git commit failed' }
    Write-Host ('[OK] commit ' + (git rev-parse --short HEAD))
    git push 2>&1 | ForEach-Object { Write-Host ('  ' + $_) }
    if ($LASTEXITCODE) { throw 'git push failed' }
    $ErrorActionPreference = $prev
} finally { Pop-Location }
Write-Host 'NEXT: run the reunion protocol in-game (see chat), then send the report zip.'
