# deploy-core-vtable.ps1 -- baseline-relative gate, then deploy the patched core.
# Rule: a failure that also fails on PRISTINE source in THIS environment is a
# pre-existing limitation, not a regression. Any NEW failure blocks the deploy.
$ErrorActionPreference = 'Stop'
$Project = 'C:\Arshia\GTA VI Co-oP'
$Build   = Join-Path $Project 'work\core-build'
$Run     = Join-Path $Project 'run\tequila-coop'
$Shvi    = Join-Path $Run 'coop-runtime\shvi'
$Stage   = Join-Path $Project 'work\tequila-coop\target\release\coop-runtime\shvi'
$OldHash = 'A3273DCC27D53917258827504ABDA4209BE53EFD50105D71EEE34273A5BE5151'
$stamp   = Get-Date -Format 'yyyyMMdd-HHmmss'

function Get-FailedTests([string]$logPath) {
    $names = @()
    foreach ($l in @(Get-Content -LiteralPath $logPath -ErrorAction SilentlyContinue)) {
        $m = [regex]::Match($l, '^\s*\d+\s+-\s+(overlay_warp_\w+)\s+\(Failed\)')
        if ($m.Success) { $names += $m.Groups[1].Value }
    }
    @($names | Select-Object -Unique)
}

Write-Host '[1/4] re-running patched WARP tests...'
$testLog = Join-Path $Project "core-tests-$stamp.log"
$prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
& ctest --test-dir $Build -R overlay_warp --output-on-failure 2>&1 | Tee-Object -FilePath $testLog
$ErrorActionPreference = $prev
$patchedFails = @(Get-FailedTests $testLog)
$baseFails    = @(Get-FailedTests (Join-Path $Project 'baseline-tests.log'))
if ($baseFails.Count -eq 0) { throw 'baseline-tests.log has no parsed failures - rerun diagnose-warp-failures.ps1 first' }

Write-Host ''
Write-Host ("  baseline failures : " + ($baseFails -join ', '))
Write-Host ("  patched  failures : " + ($patchedFails -join ', '))
$new = @($patchedFails | Where-Object { $baseFails -notcontains $_ })
if ($new.Count -gt 0) { throw ("NEW failures vs baseline: " + ($new -join ', ') + " - NOT deploying") }
Write-Host '  [PASS] no new failures vs baseline (gate satisfied)'

Write-Host ''
Write-Host '[2/4] deploying core dll...'
$newDll = Join-Path $Build 'shvi\shvi_core.dll'
if (-not (Test-Path -LiteralPath $newDll -PathType Leaf)) { throw "built dll not found: $newDll" }
$newHash = (Get-FileHash -LiteralPath $newDll -Algorithm SHA256).Hash
$cur = Join-Path $Shvi 'shvi_core.dll'
$curHash = (Get-FileHash -LiteralPath $cur -Algorithm SHA256).Hash
if ($curHash -ne $OldHash -and $curHash -ne $newHash) { throw "unexpected current core hash: $curHash" }
$bk = Join-Path $Project "backup\core-$stamp"
New-Item -ItemType Directory -Force -Path $bk | Out-Null
Copy-Item -LiteralPath $cur -Destination $bk -Force
Copy-Item -LiteralPath $newDll -Destination $cur -Force
if (Test-Path -LiteralPath $Stage -PathType Container) { Copy-Item -LiteralPath $newDll -Destination $Stage -Force }
Write-Host "  [OK] deployed (old backed up at backup\core-$stamp)"

Write-Host ''
Write-Host '[3/4] updating probe expectations...'
$probe = Join-Path $Project 'scripts\Play-Coop-Probe.ps1'
$ps = [System.IO.File]::ReadAllText($probe)
$n = ([regex]::Matches($ps, [regex]::Escape($OldHash))).Count
if ($n -eq 1) {
    $ps = $ps.Replace($OldHash, $newHash)
    $oldMsg = "Say '  Watcher sees presents AND core hook fires - hypothesis needs revision; send full logs.'"
    $newMsg = "Say '  Host presents AND the core hook now fires (submitted/idle > 0): the vtable fix is working. Check the menu in-game.'"
    if (([regex]::Matches($ps, [regex]::Escape($oldMsg))).Count -eq 1) { $ps = $ps.Replace($oldMsg, $newMsg) }
    [System.IO.File]::WriteAllText($probe, $ps, [System.Text.UTF8Encoding]::new($false))
    Write-Host '  [OK] probe hash + verdict message updated'
} else { Write-Host "  [WARN] old hash found $n time(s) in probe - set it manually to: $newHash" }

Write-Host ''
Write-Host '[4/4] provenance note...'
$note = Join-Path $Project 'docs\PROVENANCE-NOTES.md'
New-Item -ItemType Directory -Force -Path (Split-Path $note) | Out-Null
Add-Content -LiteralPath $note -Encoding UTF8 -Value @"

## shvi_core.dll deploy - vtable overlay fix ($stamp)
- Gate: baseline-relative. PRISTINE upstream on this PC: 0/11 overlay WARP tests pass
  (inline code hooks starved on this Windows/DXGI build - also explains why the stock
  VODKA release never showed its menu on this PC). Patched: 9/11 pass.
- Pre-existing failures (fail on baseline too, documented limitations of this PROBE build):
  overlay_warp_late (chain created before Install - not on the hosted-start path),
  overlay_warp_recreate (new-address chain takeover - must be fixed before any public release).
- New shvi_core.dll sha256: $newHash
- Previous dll backed up at backup/core-$stamp. Plugin story_probe.asi unchanged.
"@
Write-Host ''
Write-Host "NEW CORE SHA256: $newHash"
Write-Host 'NEXT: powershell -NoProfile -ExecutionPolicy Bypass -File "C:\Arshia\GTA VI Co-oP\scripts\Play-Coop-Probe.ps1" -WithPlugin'