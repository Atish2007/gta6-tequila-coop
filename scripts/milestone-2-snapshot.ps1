# milestone-2-snapshot.ps1 -- snapshot AFTER the input-bridge fix + crash docs.
# Verifies current hashes, records VERIFY entry, zips scripts/patches/docs +
# binaries + repro evidence with a manifest, commits the project repo.
$ErrorActionPreference = 'Stop'
$Project  = 'C:\Arshia\GTA VI Co-oP'
$Run      = Join-Path $Project 'run\tequila-coop'
$Shvi     = Join-Path $Run 'coop-runtime\shvi'
$stamp    = Get-Date -Format 'yyyyMMdd-HHmmss'
$HostHash = 'D77353A1696B09574F27E55BE8382C7A6BEA79A355A5555CE7D20BC08B66C5F0'
$CoreHash = '2CA2B33326795F7266D4F0DF539D3C00C977C483A1B3D1A6B95EB7ADAE3A4C2A'

function Ensure-Dir([string]$p) {
    if (Test-Path -LiteralPath $p -PathType Leaf) { Remove-Item -LiteralPath $p -Force }
    if (-not (Test-Path -LiteralPath $p -PathType Container)) { New-Item -ItemType Directory -Force -Path $p | Out-Null }
}

$hostExe = Join-Path $Run 'tequila-coop.exe'
$coreDll = Join-Path $Shvi 'shvi_core.dll'
foreach ($pair in @(@($hostExe,$HostHash), @($coreDll,$CoreHash))) {
    $h = (Get-FileHash -LiteralPath $pair[0] -Algorithm SHA256).Hash
    if ($h -ne $pair[1]) { throw "hash mismatch for $($pair[0]): $h" }
}
Write-Host '[PASS] host + core match the input-bridge milestone'

# ---- VERIFY entry (idempotent) ----
$verify = Join-Path $Project 'docs\VERIFY.md'
$marker = 'M2-INPUT-BRIDGE VERIFIED'
if (-not (Test-Path -LiteralPath $verify) -or -not (Select-String -LiteralPath $verify -SimpleMatch $marker -Quiet)) {
    Add-Content -LiteralPath $verify -Encoding UTF8 -Value @"

## M2-INPUT-BRIDGE VERIFIED - 2026-12-30
- Host sha256 $HostHash : 7-file patch adds the 96-byte shared input page,
  CoopSlots routing, P1 isolation + device assignment, rumble targeting,
  mnk gates, F8 released. cargo test -p larp-hle --lib coop passed pre-deploy.
- User-confirmed in-game: P1 device selectable; other devices no longer leak into P1.
- Core sha256 $CoreHash (vtable overlay fix, 9/11 WARP vs pristine 0/11).
- Crash root-cause of the PRIOR-ART probe documented (KNOWN-ISSUES.md,
  PROBE-PROTOCOL.md); repro matrix R0/R1/R2 captured under reports/repro-*.
- Worktree changes committed on branch coop/m1-host-input.
"@
    Write-Host '[OK] VERIFY.md updated'
} else { Write-Host '(VERIFY entry already present)' }

# ---- staged zip ----
$stage = Join-Path $env:TEMP "coop-milestone2-$stamp"
$zip   = Join-Path $Project "coop-milestone2-$stamp.zip"
try {
    Ensure-Dir $stage
    foreach ($d in @('scripts','patches','docs')) {
        $src = Join-Path $Project $d
        if (Test-Path -LiteralPath $src -PathType Container) { Copy-Item -LiteralPath $src -Destination (Join-Path $stage $d) -Recurse -Force }
    }
    $bin = Join-Path $stage 'binaries'; Ensure-Dir $bin
    Copy-Item -LiteralPath $hostExe -Destination $bin -Force
    Copy-Item -LiteralPath $coreDll -Destination $bin -Force
    foreach ($rel in @('coop.ini','natives\1794606036.json','plugins\story_probe.asi')) {
        $from = Join-Path $Shvi $rel
        if (Test-Path -LiteralPath $from -PathType Leaf) { Copy-Item -LiteralPath $from -Destination (Join-Path $bin ($rel -replace '\\','__')) -Force }
    }
    $ev = Join-Path $stage 'evidence'; Ensure-Dir $ev
    foreach ($r in @('repro-R0','repro-R1','repro-R2')) {
        $src = Join-Path $Project "reports\$r"
        if (Test-Path -LiteralPath $src -PathType Container) { Copy-Item -LiteralPath $src -Destination (Join-Path $ev $r) -Recurse -Force }
    }
    $latestProbe = Get-ChildItem -LiteralPath (Join-Path $Project 'reports') -Directory -Filter 'probe-*' -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($latestProbe) { Copy-Item -LiteralPath $latestProbe.FullName -Destination (Join-Path $ev $latestProbe.Name) -Recurse -Force }
    foreach ($pat in @('crash-evidence-*.txt','repro-analysis-*.txt','input-contract-*.txt','camera-bridge-*.txt')) {
        Get-ChildItem -LiteralPath (Join-Path $Project 'reports') -File -Filter $pat -ErrorAction SilentlyContinue |
            Sort-Object LastWriteTime -Descending | Select-Object -First 1 |
            ForEach-Object { Copy-Item -LiteralPath $_.FullName -Destination $ev -Force }
    }
    foreach ($f in @('baseline-tests.log','test-m1c.log','build-m1c.log')) {
        $from = Join-Path $Project $f
        if (Test-Path -LiteralPath $from -PathType Leaf) { Copy-Item -LiteralPath $from -Destination $ev -Force }
    }
    $manifest = @(Get-ChildItem -LiteralPath $stage -Recurse -File | ForEach-Object {
        '{0}  {1,10}  {2}' -f (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash, $_.Length, $_.FullName.Substring($stage.Length + 1)
    })
    Set-Content -LiteralPath (Join-Path $stage 'MANIFEST.txt') -Value $manifest -Encoding UTF8
    Set-Content -LiteralPath (Join-Path $stage 'RESTORE.txt') -Encoding UTF8 -Value @"
Milestone 2: input bridge verified + crash root-cause documented (2026-12-30).
Restore: setup-run-folder.ps1 -> fix-coop-runtime.ps1 -> copy binaries over run/
-> verify MANIFEST.txt -> Play-Coop-Probe.ps1 -WithPlugin.
Rebuild from source: upstream pins + patches/ (docs/PROVENANCE-NOTES.md).
"@
    Compress-Archive -Path (Join-Path $stage '*') -DestinationPath $zip -Force
} finally {
    if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
}
Write-Host ("[OK] {0}  ({1:N1} MB)" -f $zip, ((Get-Item -LiteralPath $zip).Length / 1MB))
Write-Host ("ZIP SHA256: " + (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash)

# ---- project git commit ----
Push-Location $Project
try {
    $prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    git add .gitignore scripts patches docs 2>&1 | Out-Null
    if (git status --porcelain) {
        git commit -m "M2: input bridge verified; crash root-cause + probe protocol docs; milestone2 snapshot" 2>&1 | Out-Null
        if ($LASTEXITCODE) { throw 'git commit failed' }
        Write-Host ("[OK] commit " + (git rev-parse --short HEAD))
    } else { Write-Host '(nothing new to commit)' }
    $ErrorActionPreference = $prev
} finally { Pop-Location }
Write-Host 'MILESTONE 2 SECURED.'