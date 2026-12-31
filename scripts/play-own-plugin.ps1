# play-own-plugin.ps1 -- launch the isolated run with OUR plugin, collect evidence.
$ErrorActionPreference = 'Stop'
$Project = 'C:\Arshia\GTA VI Co-oP'
$Run     = Join-Path $Project 'run\tequila-coop'
$Exe     = Join-Path $Run 'tequila-coop.exe'
$GameDir = 'C:\Games\GTA VI\Grand Theft Auto VI'
$GameExe = Join-Path $GameDir 'game_scarlett_master.exe'
$Shvi    = Join-Path $Run 'coop-runtime\shvi'
$stamp   = Get-Date -Format 'yyyyMMdd-HHmmss'
$LogDir  = Join-Path $Project "reports\own-$stamp"
New-Item -ItemType Directory -Force -Path $LogDir | Out-Null

$Expected = @{
    'tequila-coop.exe'                = 'D77353A1696B09574F27E55BE8382C7A6BEA79A355A5555CE7D20BC08B66C5F0'
    'coop-runtime\shvi\shvi_core.dll' = '2CA2B33326795F7266D4F0DF539D3C00C977C483A1B3D1A6B95EB7ADAE3A4C2A'
}
foreach ($k in $Expected.Keys) {
    $p = Join-Path $Run $k
    if (-not (Test-Path -LiteralPath $p)) { throw "missing: $k" }
    $h = (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash
    if ($h -ne $Expected[$k]) { throw "hash mismatch: $k -> $h" }
}
$asi = Join-Path $Shvi 'plugins\gta6_coop.asi'
if (-not (Test-Path -LiteralPath $asi)) { throw 'gta6_coop.asi not deployed - run build-plugin.ps1 first' }
if (Test-Path (Join-Path $Shvi 'plugins\story_probe.asi')) { throw 'story_probe.asi still active - build-plugin.ps1 should have disabled it' }
Write-Host '[PASS] host + core hashes; our plugin present; probe disabled'

$busy = @(Get-Process -Name 'tequila','tequila-coop','game_scarlett_master' -ErrorAction SilentlyContinue)
if ($busy.Count) { throw 'close the other host/game first' }

$env:TEQUILA_COOP   = '1'
$env:LARP_GAME_DIR  = $GameDir
$env:LARP_CACHE_DIR = Join-Path $Run 'cache'
$env:LARP_DATA_DIR  = Join-Path $Run 'data'
if (Test-Path Env:LARP_SHOWN_TIMES) { Remove-Item Env:LARP_SHOWN_TIMES }

Write-Host 'Enter Story Mode. Walk/drive >=60s, then Ctrl+7 to add P2. Ctrl+9 reunite, Ctrl+0 status.'
$ans = Read-Host 'Type YES to launch'
if ($ans -ne 'YES') { Write-Host 'Aborted.'; return }

$out = Join-Path $LogDir 'host.out.log'; $err = Join-Path $LogDir 'host.err.log'
$sw = [System.Diagnostics.Stopwatch]::StartNew()
$prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
$p = Start-Process -FilePath $Exe -ArgumentList @('run', "`"$GameExe`"", '--execute') `
        -WorkingDirectory $Run -NoNewWindow -Wait -PassThru -RedirectStandardOutput $out -RedirectStandardError $err
$sw.Stop(); $ErrorActionPreference = $prev
Write-Host ("--- EXIT code={0} after {1:N1}s ---" -f $p.ExitCode, $sw.Elapsed.TotalSeconds)

$core = Join-Path $Shvi 'shvi.log'
if (Test-Path $core) {
    Copy-Item -LiteralPath $core -Destination (Join-Path $LogDir 'shvi.log') -Force
    Write-Host '--- our plugin lines ---'
    Get-Content $core | Where-Object { $_ -match 'coop:|coop perf|fsm:' } | Select-Object -Last 60 | ForEach-Object { Write-Host $_ }
}
$crash = Join-Path $Run 'data\7952987A\crashes.log'
if (Test-Path $crash) { Copy-Item -LiteralPath $crash -Destination (Join-Path $LogDir 'crashes.log') -Force }
Write-Host "LOG FOLDER: $LogDir"
