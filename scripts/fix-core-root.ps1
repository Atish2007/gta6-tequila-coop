# fix-core-root.ps1 -- correct the core's data-root derivation, rebuild, deploy.
# Root cause: the core computes its data root as parent(exe_path)\shvi. We passed
# coop-runtime\shvi\game_scarlett_master.exe, so it looked in shvi\shvi and found
# neither the native table nor plugins. Fix: point the fake title path at the
# folder that CONTAINS shvi (derived from where shvi_core.dll was actually found).
$ErrorActionPreference = 'Stop'
$Project = 'C:\Arshia\GTA VI Co-oP'
$Gen     = Join-Path $Project 'scripts\make-m1-patch.ps1'
$Work    = Join-Path $Project 'work\tequila-coop'
$Run     = Join-Path $Project 'run\tequila-coop'

# ---- 1) patch the generator (source of truth) ----
$c = [System.IO.File]::ReadAllText($Gen)
$old = '    let exe_path = base_dir.join("game_scarlett_master.exe");'
$n = ([regex]::Matches($c, [regex]::Escape($old))).Count
if ($n -ne 1) { throw "anchor found $n time(s), expected 1 - stopping, will not guess" }
$eol = if ($c.Contains("`r`n")) { "`r`n" } else { "`n" }
$new = @(
  '    // The core derives its data root as parent(exe_path)\shvi, so the fake',
  '    // title path must sit one level ABOVE the folder holding shvi_core.dll.',
  '    // Otherwise the core looks in shvi\shvi\ and finds no natives or plugins.',
  '    let fake_root = dll.parent().and_then(|p| p.parent()).unwrap_or(title_dir);',
  '    let exe_path = fake_root.join("game_scarlett_master.exe");'
) -join $eol
[System.IO.File]::WriteAllText($Gen, $c.Replace($old, $new), [System.Text.UTF8Encoding]::new($false))
Write-Host '[OK ] generator corrected (core data root)'

# ---- 2) regenerate patch + fresh worktree ----
Write-Host '[info] regenerating patch...'
& powershell -NoProfile -ExecutionPolicy Bypass -File $Gen
if ($LASTEXITCODE) { throw 'patch regeneration failed' }

# ---- 3) rebuild ----
Write-Host '[info] rebuilding (about 7 minutes)...'
Push-Location $Work
try {
    $env:TEQUILA_BUILD_ID = '0.8.2-coop'
    $env:RUSTFLAGS = '-C target-cpu=x86-64-v3'
    $env:CARGO_PROFILE_RELEASE_LTO = 'fat'
    $env:CARGO_PROFILE_RELEASE_CODEGEN_UNITS = '1'
    $prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    cargo build --release --locked -p larp --bin tequila 2>&1 |
        Tee-Object -FilePath (Join-Path $Project 'build-m1b.log')
    $rc = $LASTEXITCODE
    $ErrorActionPreference = $prev
    if ($rc) { throw "build failed ($rc) - see build-m1b.log" }
} finally { Pop-Location }

# ---- 4) restore coop-runtime in the fresh target, then deploy the exe ----
& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Project 'scripts\fix-coop-runtime.ps1')
$built = Join-Path $Work 'target\release\tequila.exe'
Copy-Item -LiteralPath $built -Destination (Join-Path $Run 'tequila-coop.exe') -Force
$h = (Get-FileHash -LiteralPath (Join-Path $Run 'tequila-coop.exe') -Algorithm SHA256).Hash
Write-Host ''
Write-Host "NEW HOST SHA256: $h"

# ---- 5) confirm the camera bridge from the previous run's log ----
Write-Host ''
Write-Host '--- camera bridge evidence from the previous run ---'
$old = @(Get-ChildItem -LiteralPath $Run -Recurse -File -Force -ErrorAction SilentlyContinue |
         Where-Object { $_.Name -eq 'shvi.log' })
foreach ($f in $old) {
    $hit = @(Get-Content -LiteralPath $f.FullName -ErrorAction SilentlyContinue |
             Where-Object { $_ -match 'coop camera' })
    if ($hit.Count -eq 0) { Write-Host '  (no "coop camera" line yet)' }
    else { $hit | Select-Object -First 8 | ForEach-Object { Write-Host ('  ' + $_) } }
}
Write-Host ''
Write-Host 'Done. Send me the NEW HOST SHA256 line and the camera evidence.'