# build-plugin.ps1 v3 -- SELF-CONTAINED x64 toolchain. Works from ANY PowerShell.
# If cl.exe is missing or x86, it imports the VS x64 dev environment itself
# (vswhere -> Launch-VsDevShell -Arch amd64), pins PATH to Hostx64\x64, verifies
# the compiler banner, clears stale x86 build caches, then: FSM test gate ->
# build gta6_coop.asi -> deploy (probe disabled). Real compiler errors printed.
$ErrorActionPreference = 'Stop'
$Project = 'C:\Arshia\GTA VI Co-oP'
$Plugin  = Join-Path $Project 'plugin'
$ShviSrc = Join-Path $Project 'upstream\source\scripthook-vi'
$Run     = Join-Path $Project 'run\tequila-coop'
$Plugins = Join-Path $Run 'coop-runtime\shvi\plugins'
$stamp   = Get-Date -Format 'yyyyMMdd-HHmmss'

# ---- 0) ensure the x64 toolchain (no special window needed) ----
$clCmd = Get-Command cl.exe -ErrorAction SilentlyContinue
$is64 = $clCmd -and ($clCmd.Source -match 'Host[xX]64\\x64')
if (-not $is64) {
    Write-Host '[0/4] cl.exe missing or x86 - importing the VS x64 environment...'
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
    $vsPath = $null
    if (Test-Path -LiteralPath $vswhere) {
        $prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
        $vsPath = (& $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath | Select-Object -First 1)
        $ErrorActionPreference = $prev
    }
    if (-not $vsPath) { $vsPath = 'C:\Program Files (x86)\Microsoft Visual Studio\18\BuildTools' }
    if (-not (Test-Path -LiteralPath $vsPath)) { throw "VS install not found (tried vswhere and $vsPath)" }
    Write-Host "  VS install: $vsPath"
    $dll = Join-Path $vsPath 'Common7\Tools\Microsoft.VisualStudio.DevShell.dll'
    if (-not (Test-Path -LiteralPath $dll)) { throw "DevShell module not found: $dll" }
    Import-Module $dll
    Enter-VsDevShell -VsInstallPath $vsPath -SkipAutomaticLocation -DevCmdArguments '-arch=x64 -host_arch=x64'
    Set-Location $Project  # dev shell may change the location
}
if (-not $env:VCToolsInstallDir) { throw 'VCToolsInstallDir not set - x64 environment import failed' }
$cl64 = Join-Path $env:VCToolsInstallDir 'bin\Hostx64\x64\cl.exe'
if (-not (Test-Path -LiteralPath $cl64)) { throw "x64 cl.exe not found: $cl64" }
# Pin PATH so cmake/nmake resolve the x64 compiler regardless of session caches.
$env:PATH = (Join-Path $env:VCToolsInstallDir 'bin\Hostx64\x64') + ';' + $env:PATH
$prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
$banner = (& $cl64 2>&1 | Select-Object -First 1)
$ErrorActionPreference = $prev
Write-Host "compiler: $banner"
if ("$banner" -notmatch 'x64') { throw "compiler banner is not x64: $banner" }
if (-not (Test-Path -LiteralPath (Join-Path $ShviSrc 'sdk\include\shvi\shvi.h'))) { throw "SDK missing: $ShviSrc" }
Write-Host '  [PASS] x64 toolchain ready'

function Show-Errors([string]$log, [string]$what) {
    Write-Host ''
    Write-Host "===== $what : actual compiler output ====="
    if (Test-Path -LiteralPath $log) {
        $l = @(Get-Content -LiteralPath $log)
        $err = @($l | Where-Object { $_ -match 'error C\d|error LNK|fatal error|: error|undefined|cannot open' })
        if ($err.Count) { $err | Select-Object -First 30 | ForEach-Object { Write-Host $_ } }
        Write-Host '----- last 25 lines -----'
        $l | Select-Object -Last 25 | ForEach-Object { Write-Host $_ }
    } else { Write-Host "(no log at $log)" }
}
function Clear-StaleX86([string]$dir) {
    $cache = Join-Path $dir 'CMakeCache.txt'
    if (Test-Path -LiteralPath $cache) {
        $c = Get-Content -LiteralPath $cache -Raw
        if ($c -match 'Host[xX]86') {
            Remove-Item -LiteralPath $dir -Recurse -Force
            Write-Host "  (cleared stale x86 build: $dir)"
        }
    }
}

# ---- 1) FSM unit-test gate (no SDK) ----
Write-Host '[1/4] FSM unit-test gate...'
$fb = Join-Path $Project 'work\plugin-fsm-build'
Clear-StaleX86 $fb
$prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
cmake -S $Plugin -B $fb -G 'NMake Makefiles' -DCMAKE_BUILD_TYPE=Release 2>&1 | Tee-Object (Join-Path $Project 'plugin-fsm-configure.log')
if ($LASTEXITCODE) { $ErrorActionPreference=$prev; Show-Errors (Join-Path $Project 'plugin-fsm-configure.log') 'FSM configure'; throw 'FSM configure failed' }
cmake --build $fb 2>&1 | Tee-Object (Join-Path $Project 'plugin-fsm-build.log')
if ($LASTEXITCODE) { $ErrorActionPreference=$prev; Show-Errors (Join-Path $Project 'plugin-fsm-build.log') 'FSM build'; throw 'FSM build failed' }
ctest --test-dir $fb --output-on-failure 2>&1 | Tee-Object (Join-Path $Project 'plugin-fsm-test.log')
$rc = $LASTEXITCODE; $ErrorActionPreference = $prev
if ($rc) { throw 'FSM tests FAILED' }
Write-Host '  [PASS] FSM tests'

# ---- 2) build the .asi against the SDK (x64) ----
Write-Host '[2/4] building gta6_coop.asi (x64)...'
$pb = Join-Path $Project 'work\plugin-build'
Clear-StaleX86 $pb
$prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
cmake -S $Plugin -B $pb -G 'NMake Makefiles' -DCMAKE_BUILD_TYPE=Release `
    -DCOOP_BUILD_PLUGIN=ON "-DSHVI_SOURCE_DIR=$ShviSrc" 2>&1 | Tee-Object (Join-Path $Project 'plugin-configure.log')
if ($LASTEXITCODE) { $ErrorActionPreference=$prev; Show-Errors (Join-Path $Project 'plugin-configure.log') 'plugin configure'; throw 'plugin configure failed' }
cmake --build $pb --target gta6_coop 2>&1 | Tee-Object (Join-Path $Project 'plugin-build.log')
$rc = $LASTEXITCODE; $ErrorActionPreference = $prev
if ($rc) { Show-Errors (Join-Path $Project 'plugin-build.log') 'plugin build'; throw 'plugin build FAILED (real error above)' }

$asi = Join-Path $pb 'gta6_coop.asi'
if (-not (Test-Path -LiteralPath $asi -PathType Leaf)) { throw "built .asi not found: $asi" }
$hash = (Get-FileHash -LiteralPath $asi -Algorithm SHA256).Hash
Write-Host "  [OK] gta6_coop.asi sha256: $hash"

# ---- 3) deploy (probe disabled) ----
Write-Host '[3/4] deploying (probe disabled)...'
if (-not (Test-Path -LiteralPath $Plugins -PathType Container)) { New-Item -ItemType Directory -Force -Path $Plugins | Out-Null }
$probe = Join-Path $Plugins 'story_probe.asi'
$off   = Join-Path $Run 'coop-runtime\shvi\plugins-disabled\story_probe.asi'
if (Test-Path -LiteralPath $probe -PathType Leaf) {
    New-Item -ItemType Directory -Force -Path (Split-Path $off) | Out-Null
    Move-Item -LiteralPath $probe -Destination $off -Force
    Write-Host '  [OK] story_probe.asi -> plugins-disabled'
}
$dst = Join-Path $Plugins 'gta6_coop.asi'
if (Test-Path -LiteralPath $dst -PathType Leaf) {
    $bk = Join-Path $Project "backup\plugin-$stamp"
    New-Item -ItemType Directory -Force -Path $bk | Out-Null
    Copy-Item -LiteralPath $dst -Destination $bk -Force
}
Copy-Item -LiteralPath $asi -Destination $dst -Force
Write-Host "  [OK] deployed: $dst"

Write-Host '[4/4] provenance...'
Add-Content -LiteralPath (Join-Path $Project 'docs\PROVENANCE-NOTES.md') -Encoding UTF8 -Value @"

## gta6_coop.asi step 2 ($stamp)
- Our plugin (GPL-3.0): FSM + GameWorld via SDK trainer sample. x64 toolchain self-imported and verified.
- gta6_coop.asi sha256: $hash
- story_probe.asi disabled so only our plugin runs.
"@
Write-Host ''
Write-Host 'NEXT (normal PowerShell): powershell -NoProfile -ExecutionPolicy Bypass -File scripts\play-own-plugin.ps1'
