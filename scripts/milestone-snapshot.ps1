# milestone-snapshot.ps1 -- record the M1-infra milestone, then take a two-layer backup.
# [1] append evidence to docs/VERIFY.md (idempotent)
# [2] fix the probe's verdict logic (guarded)
# [3] stage scripts+patches+docs+binaries+evidence, hash-manifest, zip
# [4] git snapshot of scripts/patches/docs (init if needed)
# Never touches the game folder, upstream clones, or the run folder.
$ErrorActionPreference = 'Stop'
$Project  = 'C:\Arshia\GTA VI Co-oP'
$Run      = Join-Path $Project 'run\tequila-coop'
$Shvi     = Join-Path $Run 'coop-runtime\shvi'
$stamp    = Get-Date -Format 'yyyyMMdd-HHmmss'
$HostHash = '8E69ED1CC2F35C409E9BECAA1D4C2C2AE307BC431C8F5D67DE2FD00FFC6C95DF'
$CoreHash = '2CA2B33326795F7266D4F0DF539D3C00C977C483A1B3D1A6B95EB7ADAE3A4C2A'

function Ensure-Dir([string]$p) {
    if (Test-Path -LiteralPath $p -PathType Leaf) { Remove-Item -LiteralPath $p -Force }
    if (-not (Test-Path -LiteralPath $p -PathType Container)) { New-Item -ItemType Directory -Force -Path $p | Out-Null }
}

# ---- verify the two key binaries before anything else ----
$hostExe = Join-Path $Run 'tequila-coop.exe'
$coreDll = Join-Path $Shvi 'shvi_core.dll'
foreach ($pair in @(@($hostExe,$HostHash), @($coreDll,$CoreHash))) {
    $h = (Get-FileHash -LiteralPath $pair[0] -Algorithm SHA256).Hash
    if ($h -ne $pair[1]) { throw "hash mismatch for $($pair[0]): $h" }
}
Write-Host '[PASS] host + core hashes match the milestone build'

# ---- [1/4] VERIFY.md evidence ----
Write-Host '[1/4] recording evidence in docs/VERIFY.md...'
Ensure-Dir (Join-Path $Project 'docs')
$verify = Join-Path $Project 'docs\VERIFY.md'
$marker = 'M1-INFRA VERIFIED'
$already = $false
if (Test-Path -LiteralPath $verify -PathType Leaf) {
    $already = @(Select-String -LiteralPath $verify -SimpleMatch $marker -ErrorAction SilentlyContinue).Count -gt 0
}
if ($already) { Write-Host '  (entry already present - skipped)' }
else {
    $crashLog = Join-Path $Run 'data\7952987A\crashes.log'
    $crashBytes = if (Test-Path -LiteralPath $crashLog -PathType Leaf) { (Get-Item -LiteralPath $crashLog).Length } else { 'n/a' }
    $perfLine = ''
    $coreLog = Join-Path $Shvi 'shvi.log'
    if (Test-Path -LiteralPath $coreLog -PathType Leaf) {
        $p = @(Get-Content -LiteralPath $coreLog | Where-Object { $_ -match 'coop perf' })
        if ($p.Count -gt 0) { $perfLine = $p[-1] }
    }
    Add-Content -LiteralPath $verify -Encoding UTF8 -Value @"

## M1-INFRA VERIFIED - 2026-12-29 (co-op menu rendered in-game under Tequila)
- Host: tequila-coop.exe sha256 $HostHash (patches/tequila-0.8.2-coop.patch, 4 hunks; stock path unchanged when TEQUILA_COOP unset).
- Core: shvi_core.dll sha256 $CoreHash - built by us from 4PlayersCoop-v2.1.0-Corresponding-Source.zip
  (sha256 4bd66043...cf31) + patches/shvi-overlay-vtable-*.patch (vtable hook on the created chain).
- Gate: pristine upstream overlay WARP tests on this PC 0/11; patched 9/11; NO new failures.
  Pre-existing limitations (also fail on pristine): overlay_warp_late (chain created before Install;
  not on our hosted-start path), overlay_warp_recreate (chain takeover on display-mode change;
  MUST be fixed before any public release; avoid Alt+Enter/display toggles in probes).
- Runtime proof (reports/probe-20261229-133118): "overlay: vtable ... patched (Present, Present1,
  ResizeBuffers1)"; submitted ~1300 per ~10s window, idle=0, mean ~118us/present, script ~480us/tick;
  exit 0; crashes.log bytes: $crashBytes; menu opened on screen via LB+DpadLeft (user report).
- Last perf line: $perfLine
- Environment notes: TrueKeys disabled via .bak renames (reversible); frame_generation=off in the
  isolated run profile; LARP_SHOWN_TIMES unset in this run (watcher-off verdict line is expected).
"@
    Write-Host '  [OK] evidence appended'
}

# ---- [2/4] probe verdict fix ----
Write-Host '[2/4] fixing probe verdict logic...'
$probe = Join-Path $Project 'scripts\Play-Coop-Probe.ps1'
$ps = [System.IO.File]::ReadAllText($probe)
if ($ps.Contains('vtable fix CONFIRMED')) { Write-Host '  (already fixed - skipped)' }
else {
    $eol = if ($ps.Contains("`r`n")) { "`r`n" } else { "`n" }
    $old = '} else {' + $eol + "    Say '  Watcher saw nothing - send the pre-flight call-site lines above; next step is deeper source reading.'" + $eol + '}'
    $new = '} elseif ($sub -gt 0 -or $idle -gt 0) {' + $eol + "    Say '  Core hook fires (submitted/idle > 0): vtable fix CONFIRMED. Watcher off is expected without -PresentTrace.'" + $eol + '} else {' + $eol + "    Say '  Watcher saw nothing - send the pre-flight call-site lines above; next step is deeper source reading.'" + $eol + '}'
    $n = ([regex]::Matches($ps, [regex]::Escape($old))).Count
    if ($n -ne 1) { Write-Host "  [WARN] verdict anchor found $n time(s) - leaving probe unchanged" }
    else {
        [System.IO.File]::WriteAllText($probe, $ps.Replace($old, $new), [System.Text.UTF8Encoding]::new($false))
        Write-Host '  [OK] verdict now recognizes submitted>0 as success'
    }
}

# ---- [3/4] staged zip ----
Write-Host '[3/4] building milestone zip...'
$stage = Join-Path $env:TEMP "coop-milestone-$stamp"
$zip   = Join-Path $Project "coop-milestone-$stamp.zip"
try {
    Ensure-Dir $stage
    foreach ($d in @('scripts','patches','docs')) {
        $src = Join-Path $Project $d
        if (Test-Path -LiteralPath $src -PathType Container) {
            Copy-Item -LiteralPath $src -Destination (Join-Path $stage $d) -Recurse -Force
        }
    }
    $bin = Join-Path $stage 'binaries'; Ensure-Dir $bin
    Copy-Item -LiteralPath $hostExe -Destination $bin -Force
    Copy-Item -LiteralPath $coreDll -Destination $bin -Force
    foreach ($rel in @('coop.ini','natives\1794606036.json','plugins\story_probe.asi')) {
        $from = Join-Path $Shvi $rel
        if (Test-Path -LiteralPath $from -PathType Leaf) {
            $to = Join-Path $bin ($rel -replace '\\','__')
            Copy-Item -LiteralPath $from -Destination $to -Force
        }
    }
    foreach ($pair in @(
        @('work\core-build\shvi\shvi_overlay_warp.exe','shvi_overlay_warp_PATCHED.exe'),
        @('work\core-baseline\shvi\shvi_overlay_warp.exe','shvi_overlay_warp_BASELINE.exe'))) {
        $from = Join-Path $Project $pair[0]
        if (Test-Path -LiteralPath $from -PathType Leaf) { Copy-Item -LiteralPath $from -Destination (Join-Path $bin $pair[1]) -Force }
    }
    $psrc = Join-Path $stage 'src-patched'; Ensure-Dir $psrc
    $ov = Join-Path $Project 'work\core-src\scripthook-vi\src\core\overlay_d3d12.cpp'
    if (Test-Path -LiteralPath $ov -PathType Leaf) { Copy-Item -LiteralPath $ov -Destination $psrc -Force }
    $ev = Join-Path $stage 'evidence'; Ensure-Dir $ev
    $latestProbe = Get-ChildItem -LiteralPath (Join-Path $Project 'reports') -Directory -Filter 'probe-*' -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($latestProbe) { Copy-Item -LiteralPath $latestProbe.FullName -Destination (Join-Path $ev $latestProbe.Name) -Recurse -Force }
    foreach ($f in @('baseline-tests.log','core-configure.log','core-build.log')) {
        $from = Join-Path $Project $f
        if (Test-Path -LiteralPath $from -PathType Leaf) { Copy-Item -LiteralPath $from -Destination $ev -Force }
    }
    $latestGate = Get-ChildItem -LiteralPath $Project -File -Filter 'core-tests-*.log' -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($latestGate) { Copy-Item -LiteralPath $latestGate.FullName -Destination $ev -Force }
    if (Test-Path -LiteralPath $coreLog -PathType Leaf) { Copy-Item -LiteralPath $coreLog -Destination (Join-Path $ev 'shvi.log') -Force }

    $manifest = @(Get-ChildItem -LiteralPath $stage -Recurse -File | ForEach-Object {
        '{0}  {1,10}  {2}' -f (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash, $_.Length, $_.FullName.Substring($stage.Length + 1)
    })
    Set-Content -LiteralPath (Join-Path $stage 'MANIFEST.txt') -Value $manifest -Encoding UTF8
    Set-Content -LiteralPath (Join-Path $stage 'RESTORE.txt') -Encoding UTF8 -Value @"
Milestone: co-op menu rendered under Tequila (2026-12-29).
Restore: 1) run scripts/setup-run-folder.ps1  2) scripts/fix-coop-runtime.ps1
3) copy binaries/tequila-coop.exe over run/tequila-coop/tequila-coop.exe
4) copy binaries/shvi_core.dll over run/tequila-coop/coop-runtime/shvi/shvi_core.dll
5) verify against MANIFEST.txt, then scripts/Play-Coop-Probe.ps1 -WithPlugin
Rebuild from source: upstream pins + patches/ (see docs/PROVENANCE-NOTES.md).
"@
    Compress-Archive -Path (Join-Path $stage '*') -DestinationPath $zip -Force
} finally {
    if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
}
$zipInfo = Get-Item -LiteralPath $zip
Write-Host ("  [OK] {0}  ({1:N1} MB)" -f $zip, ($zipInfo.Length / 1MB))
Write-Host ("  ZIP SHA256: " + (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash)

# ---- [4/4] git snapshot ----
Write-Host '[4/4] git snapshot of scripts/patches/docs...'
Push-Location $Project
try {
    $prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    if (-not (Test-Path (Join-Path $Project '.git'))) { git init 2>&1 | Out-Null; if ($LASTEXITCODE) { throw 'git init failed' } }
    Set-Content -LiteralPath (Join-Path $Project '.gitignore') -Encoding UTF8 -Value @"
/*
!/.gitignore
!/scripts/
!/patches/
!/docs/
"@
    $name = (git config user.name)
    if (-not $name) { git config user.name 'Arshia'; git config user.email 'arshia@local' }
    git add .gitignore scripts patches docs 2>&1 | Out-Null
    $st = (git status --porcelain)
    if ($st) {
        git commit -m "M1-infra: Tequila host patch + SHVI vtable overlay fix; co-op menu verified in-game" 2>&1 | Out-Null
        if ($LASTEXITCODE) { throw 'git commit failed' }
        Write-Host ("  [OK] commit " + (git rev-parse --short HEAD))
    } else { Write-Host '  (nothing new to commit)' }
    $ErrorActionPreference = $prev
} finally { Pop-Location }

Write-Host ''
Write-Host 'MILESTONE SECURED. Next: P2 spawn test, then our own plugin skeleton.'