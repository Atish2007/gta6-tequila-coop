# diagnose-warp-failures.ps1 -- isolate the 2 WARP failures.
# (1) read logs the failed tests left behind, (2) print the test source,
# (3) A/B: build the PRISTINE overlay and run the same tests.
# Regression = patched failures MINUS baseline failures. No deploy, no game.
$ErrorActionPreference = 'Stop'
$Project  = 'C:\Arshia\GTA VI Co-oP'
$Pristine = Join-Path $Project 'upstream\source\scripthook-vi'
$WorkSrc  = Join-Path $Project 'work\core-src\scripthook-vi'
$Build    = Join-Path $Project 'work\core-build'
$Base     = Join-Path $Project 'work\core-baseline'
$Deps     = Join-Path $Project 'upstream\source'

if (-not (Get-Command cl.exe -ErrorAction SilentlyContinue)) {
    throw 'cl.exe not on PATH - run this in "Developer PowerShell for VS 2026".'
}

Write-Host '=== 1) logs from the failed patched run ==='
$logs = @(Get-ChildItem -LiteralPath $Build -Recurse -File -Force -ErrorAction SilentlyContinue |
    Where-Object { $_.Extension -eq '.log' })
if ($logs.Count -eq 0) { Write-Host '  (none)' }
foreach ($f in $logs) {
    Write-Host ('--- ' + $f.FullName.Substring($Build.Length) + ' (' + $f.Length + ' bytes) ---')
    $lines = @(Get-Content -LiteralPath $f.FullName -ErrorAction SilentlyContinue)
    $key = @($lines | Where-Object { $_ -match 'overlay|vtable|fault|FAIL|Failed|disabled' })
    if ($key.Count -gt 0) { $key | Select-Object -First 60 | ForEach-Object { Write-Host ('  ' + $_) } }
    Write-Host '  last 10:'
    $lines | Select-Object -Last 10 | ForEach-Object { Write-Host ('  ' + $_) }
}

Write-Host ''
Write-Host '=== 2) test source: warp_test.cpp (cap 500 lines) ==='
$wt = Join-Path $WorkSrc 'tests\overlay\warp_test.cpp'
if (Test-Path -LiteralPath $wt -PathType Leaf) {
    $n = 0
    Get-Content -LiteralPath $wt | ForEach-Object { $n++; if ($n -le 500) { Write-Host ('{0,4}: {1}' -f $n, $_) } }
} else { Write-Host "  (missing: $wt)" }

Write-Host ''
Write-Host '=== 3) A/B baseline: PRISTINE source, same tests ==='
if (Test-Path -LiteralPath $Base) { Remove-Item -LiteralPath $Base -Recurse -Force }
$cfg = @('-S', $Pristine, '-B', $Base, '-G', 'NMake Makefiles',
    '-DCMAKE_BUILD_TYPE=Release',
    "-DFETCHCONTENT_SOURCE_DIR_MINHOOK=$(Join-Path $Deps 'minhook')",
    "-DFETCHCONTENT_SOURCE_DIR_IMGUI=$(Join-Path $Deps 'imgui')",
    "-DFETCHCONTENT_SOURCE_DIR_ZYCORE=$(Join-Path $Deps 'zycore')",
    "-DFETCHCONTENT_SOURCE_DIR_ZYDIS=$(Join-Path $Deps 'zydis')",
    '-DFETCHCONTENT_FULLY_DISCONNECTED=ON')
$prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
& cmake @cfg 2>&1 | Tee-Object -FilePath (Join-Path $Project 'baseline-configure.log') | Out-Null
$rc = $LASTEXITCODE
Write-Host ("  configure exit: $rc")
if ($rc -eq 0) {
    Write-Host '  building baseline WARP test (about a minute)...'
    & cmake --build $Base --target shvi_overlay_warp 2>&1 |
        Tee-Object -FilePath (Join-Path $Project 'baseline-build.log') | Out-Null
    $rc = $LASTEXITCODE
    Write-Host ("  build exit: $rc")
}
$testRc = -1
if ($rc -eq 0) {
    & ctest --test-dir $Base -R overlay_warp --output-on-failure 2>&1 |
        Tee-Object -FilePath (Join-Path $Project 'baseline-tests.log')
    $testRc = $LASTEXITCODE
}
$ErrorActionPreference = $prev

Write-Host ''
Write-Host '=== VERDICT ==='
if ($testRc -eq -1) {
    Write-Host '  baseline build failed - send the tails of baseline-configure.log / baseline-build.log'
} else {
    $bl = @(Get-Content -LiteralPath (Join-Path $Project 'baseline-tests.log') -ErrorAction SilentlyContinue)
    $bl | Where-Object { $_ -match 'tests passed|tests failed out of' } | ForEach-Object { Write-Host ('  baseline: ' + $_.Trim()) }
    $failed = @($bl | Where-Object { $_ -match '\*\*\*Failed' })
    $failed | ForEach-Object { Write-Host ('  ' + $_.Trim()) }
    $lateFail = @($failed | Where-Object { $_ -match 'late' }).Count -gt 0
    $recFail  = @($failed | Where-Object { $_ -match 'recreate' }).Count -gt 0
    if ($lateFail -or $recFail) {
        Write-Host '  SAME test(s) fail on PRISTINE source -> environmental, NOT our patch.'
        Write-Host '  Decision next: deploy gated on "no NEW failures vs baseline", documented.'
    } else {
        Write-Host '  Baseline PASSES -> our vtable patch regressed these paths.'
        Write-Host '  Send section 2 (test source); the fix will be written against it, not guessed.'
    }
}
Write-Host ''
Write-Host 'Done. Nothing deployed, no game launched.'