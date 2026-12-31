# milestone-3-lifecycle.ps1 -- LOCK IN the first fully-clean clone lifecycle.
# Evidence (reports/own-20261231-093600): EXIT 0; crashes.log gained NO new block
# (last crash is 2026-12-30 14:24, before this session); 3/3 removals confirmed in
# ~1 s each with diag context=1 mission=1 owner=1; early spawn queued then auto-built.
# This records the milestone, marks triggers A/B/C resolved, commits+pushes the
# source, and takes a restore-grade backup zip. No source edits, no rebuild.
$ErrorActionPreference = 'Stop'
$Project  = 'C:\Arshia\GTA VI Co-oP'
$Run      = Join-Path $Project 'run\tequila-coop'
$Shvi     = Join-Path $Run 'coop-runtime\shvi'
$stamp    = Get-Date -Format 'yyyyMMdd-HHmmss'
$HostHash = 'D77353A1696B09574F27E55BE8382C7A6BEA79A355A5555CE7D20BC08B66C5F0'
$CoreHash = '2CA2B33326795F7266D4F0DF539D3C00C977C483A1B3D1A6B95EB7ADAE3A4C2A'
$AsiHash  = 'C1A7C18CC3E135721F853D0EAFF71FDE4AC64C5F8D6217A4DFBDA71D5F716A30'

function Ensure-Dir([string]$p) {
    if (Test-Path -LiteralPath $p -PathType Leaf) { Remove-Item -LiteralPath $p -Force }
    if (-not (Test-Path -LiteralPath $p -PathType Container)) { New-Item -ItemType Directory -Force -Path $p | Out-Null }
}

# ---- gate: the three deployed binaries must match the verified milestone ----
$hostExe = Join-Path $Run 'tequila-coop.exe'
$coreDll = Join-Path $Shvi 'shvi_core.dll'
$asi     = Join-Path $Shvi 'plugins\gta6_coop.asi'
foreach ($pair in @(@($hostExe,$HostHash),@($coreDll,$CoreHash),@($asi,$AsiHash))) {
    if (-not (Test-Path -LiteralPath $pair[0] -PathType Leaf)) { throw "missing: $($pair[0])" }
    $h = (Get-FileHash -LiteralPath $pair[0] -Algorithm SHA256).Hash
    if ($h -ne $pair[1]) { throw "hash mismatch for $($pair[0]):`n expected $($pair[1])`n got      $h" }
}
Write-Host '[PASS] host + core + gta6_coop.asi match the verified lifecycle build'

# ---- record milestone in VERIFY.md (idempotent) ----
$verify = Join-Path $Project 'docs\VERIFY.md'
$marker = 'M3-LIFECYCLE VERIFIED'
if (-not (Test-Path -LiteralPath $verify) -or -not (Select-String -LiteralPath $verify -SimpleMatch $marker -Quiet)) {
    Add-Content -LiteralPath $verify -Encoding UTF8 -Value @"

## M3-LIFECYCLE VERIFIED - 2026-12-31 (own plugin: spawn/remove/reunion all clean)
- gta6_coop.asi sha256 $AsiHash (host $HostHash, core $CoreHash unchanged).
- reports/own-20261231-093600: EXIT 0 after 597 s; crashes.log gained NO new block
  (last crash 2026-12-30 14:24, pre-session). Three removal cycles, each confirmed
  in ~1 s: diag context=1 mission=1 owner=1 -> the core's removal script-context
  arms a tick under the owning instance, so DELETE_PED is accepted.
- Trigger A (early spawn): fixed - monotonic stability clock; queued request auto-built.
- Trigger B (P1 death/respawn): fixed - FSM SUSPEND->REUNITE->ACTIVE, no crash.
- Trigger C (clone removal): fixed - context+ownership gates (poll_removal parity);
  no force-delete burst, no ambient wander, confirmed removal indoors and outdoors.
- Perf: plugin tick mean ~10-18 us; overlay idle ~2 us. Logic ~60 Hz (wait 16).
- Next: step 3 (menu + per-player independent input via the host bridge), step 4 (camera).
"@
    Write-Host '[OK] VERIFY.md milestone appended'
} else { Write-Host '(VERIFY milestone already present)' }

# ---- mark triggers resolved in KNOWN-ISSUES.md (idempotent) ----
$ki = Join-Path $Project 'docs\KNOWN-ISSUES.md'
$resMarker = 'RESOLUTION STATUS (2026-12-31)'
if (-not (Test-Path -LiteralPath $ki) -or -not (Select-String -LiteralPath $ki -SimpleMatch $resMarker -Quiet)) {
    Add-Content -LiteralPath $ki -Encoding UTF8 -Value @"

## RESOLUTION STATUS (2026-12-31) - own plugin (gta6_coop)
- Trigger A (early spawn <60 s): RESOLVED. Monotonic stability clock from first
  visible frame; brief fades no longer reset it; queued requests auto-build.
- Trigger B (P1 death/respawn race): RESOLVED. Explicit FSM suspend/reunite.
- Trigger C (clone removal crash / wander / timeout): RESOLVED. Removal now mirrors
  story_probe poll_removal: gate on VI_COOP_REQUEST_PED_REMOVAL_CONTEXT, read
  mission+owner, wait while mission-owned-elsewhere, else prepare tasks + claim
  (non-mission/non-owned only) + DELETE_PED, time-spaced (250/500/1000 ms).
  Verified indoors + outdoors, near + far: 3/3 confirmed, EXIT 0, no new crash.
- Remaining (non-blocking, deferred to hardening): overlay_warp_late / recreate
  (display-mode change) still pre-existing; avoid Alt+Enter in probes.
"@
    Write-Host '[OK] KNOWN-ISSUES.md resolution appended'
} else { Write-Host '(resolution already present)' }

# ---- commit + push the source (no binaries tracked) ----
Push-Location $Project
try {
    $prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    git add .gitignore .github LICENSE README.md scripts patches docs plugin 2>&1 | Out-Null
    if (git status --porcelain) {
        git commit -m "M3: clone lifecycle verified clean (spawn/remove/reunion); triggers A/B/C resolved" 2>&1 | Out-Null
        if ($LASTEXITCODE) { throw 'git commit failed' }
        Write-Host ('[OK] commit ' + (git rev-parse --short HEAD))
        git push 2>&1 | ForEach-Object { Write-Host ('  ' + $_) }
        if ($LASTEXITCODE) { throw 'git push failed (send the messages above; do NOT force)' }
        Write-Host '[OK] pushed to GitHub'
    } else { Write-Host '(nothing new to commit)' }
    $ErrorActionPreference = $prev
} finally { Pop-Location }

# ---- restore-grade backup zip ----
$stage = Join-Path $env:TEMP "coop-milestone3-$stamp"
$zip   = Join-Path $Project "coop-milestone3-$stamp.zip"
try {
    Ensure-Dir $stage
    foreach ($d in @('scripts','patches','docs','plugin','.github')) {
        $src = Join-Path $Project $d
        if (Test-Path -LiteralPath $src -PathType Container) { Copy-Item -LiteralPath $src -Destination (Join-Path $stage $d) -Recurse -Force }
    }
    $bin = Join-Path $stage 'binaries'; Ensure-Dir $bin
    Copy-Item -LiteralPath $hostExe -Destination $bin -Force
    Copy-Item -LiteralPath $coreDll -Destination $bin -Force
    Copy-Item -LiteralPath $asi -Destination $bin -Force
    foreach ($rel in @('coop.ini','natives\1794606036.json')) {
        $from = Join-Path $Shvi $rel
        if (Test-Path -LiteralPath $from -PathType Leaf) { Copy-Item -LiteralPath $from -Destination (Join-Path $bin ($rel -replace '\\','__')) -Force }
    }
    $ev = Join-Path $stage 'evidence'; Ensure-Dir $ev
    $latest = Get-ChildItem -LiteralPath (Join-Path $Project 'reports') -Directory -Filter 'own-*' -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($latest) { Copy-Item -LiteralPath $latest.FullName -Destination (Join-Path $ev $latest.Name) -Recurse -Force }
    $manifest = @(Get-ChildItem -LiteralPath $stage -Recurse -File | ForEach-Object {
        '{0}  {1,10}  {2}' -f (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash, $_.Length, $_.FullName.Substring($stage.Length + 1)
    })
    Set-Content -LiteralPath (Join-Path $stage 'MANIFEST.txt') -Value $manifest -Encoding UTF8
    Set-Content -LiteralPath (Join-Path $stage 'RESTORE.txt') -Encoding UTF8 -Value @"
Milestone 3: own-plugin clone lifecycle verified clean (2026-12-31).
Restore: setup-run-folder.ps1 -> fix-coop-runtime.ps1 -> copy binaries/tequila-coop.exe,
shvi_core.dll, gta6_coop.asi into run/tequila-coop (asi -> coop-runtime/shvi/plugins/)
-> verify MANIFEST.txt -> play-own-plugin.ps1. Rebuild: build-plugin.ps1 (x64).
"@
    Compress-Archive -Path (Join-Path $stage '*') -DestinationPath $zip -Force
} finally {
    if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
}
Write-Host ("[OK] {0}  ({1:N1} MB)" -f $zip, ((Get-Item -LiteralPath $zip).Length / 1MB))
Write-Host ("ZIP SHA256: " + (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash)
Write-Host ''
Write-Host 'MILESTONE 3 LOCKED. Copy the zip to another drive. Next: step 3 (menu + input).'
