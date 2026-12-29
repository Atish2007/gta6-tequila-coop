# Play-Coop-Probe.ps1 v4 -- staged probe + optional present-path trace.
#   -WithPlugin    : core + plugin
#   -PresentTrace  : enables LARP_SHOWN_TIMES=1 (Tequila's own vtable watcher)
#                    to prove WHERE presents flow while the core's export hook starves.
# v4 fixes: Say() no longer aborts on a transient file lock; deterministic env;
# automatic verdict comparing the host's vtable watcher vs the core's export hook.
param([switch]$WithPlugin, [switch]$PresentTrace)
$ErrorActionPreference = 'Stop'

$Project = 'C:\Arshia\GTA VI Co-oP'
$Run     = Join-Path $Project 'run\tequila-coop'
$Exe     = Join-Path $Run 'tequila-coop.exe'
$GameDir = 'C:\Games\GTA VI\Grand Theft Auto VI'
$GameExe = Join-Path $GameDir 'game_scarlett_master.exe'
$Shvi    = Join-Path $Run 'coop-runtime\shvi'
$Src     = Join-Path $Project 'upstream\tequila'
$stamp   = Get-Date -Format 'yyyyMMdd-HHmmss'
$LogDir  = Join-Path $Project "reports\probe-$stamp"

$Expected = @{
    'tequila-coop.exe'                          = '8E69ED1CC2F35C409E9BECAA1D4C2C2AE307BC431C8F5D67DE2FD00FFC6C95DF'
    'coop-runtime\shvi\shvi_core.dll'           = '2CA2B33326795F7266D4F0DF539D3C00C977C483A1B3D1A6B95EB7ADAE3A4C2A'
    'coop-runtime\shvi\coop.ini'                = '18D20419AFC8C38F717F102EC8DFE7EFB71DC3E42D4F10C6088114DD36C1E4FE'
    'coop-runtime\shvi\natives\1794606036.json' = '4CF36D398780C4BC669EB61CEBBCDF2D92EB7C75423119FA1D4561264198F4F7'
}
$PluginHash = '8D8DB114DC83EFA0BA3C807DB5E883771F07FFFCA5AC9697F0DDD56750F9C34B'

function Ensure-Dir([string]$p) {
    if (Test-Path -LiteralPath $p -PathType Leaf) { Remove-Item -LiteralPath $p -Force }
    if (-not (Test-Path -LiteralPath $p -PathType Container)) { New-Item -ItemType Directory -Force -Path $p | Out-Null }
}
Ensure-Dir $LogDir
$transcript = Join-Path $LogDir 'probe-setup.log'
function Say([string]$m) {
    Write-Host $m
    try { Add-Content -LiteralPath $transcript -Value $m -Encoding UTF8 -ErrorAction Stop } catch { }
}

Say "=== CO-OP PROBE $stamp ==="
Say ("stage: " + $(if ($WithPlugin) { 'CORE + PLUGIN' } else { 'CORE ONLY' }) + $(if ($PresentTrace) { ' + PRESENT TRACE' } else { '' }))

Say ''; Say '--- PRE-FLIGHT: where is shown::watch called? ---'
if (Test-Path -LiteralPath $Src -PathType Container) {
    $calls = @(Get-ChildItem -LiteralPath $Src -Recurse -Filter *.rs -ErrorAction SilentlyContinue |
        Select-String -Pattern 'shown::watch' | Select-Object -First 8)
    if ($calls.Count -eq 0) { Say '  (no call sites found - trace may not activate)' }
    else { $calls | ForEach-Object { Say ('  ' + $_.Path.Substring($Src.Length) + ':' + $_.LineNumber + ': ' + $_.Line.Trim()) } }
} else { Say "  (source not found: $Src)" }

Say ''; Say '--- CHECK: file hashes ---'
$fail = 0
foreach ($k in $Expected.Keys) {
    $p = Join-Path $Run $k
    if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { Say "[FAIL] missing: $k"; $fail++; continue }
    $h = (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash
    if ($h -eq $Expected[$k]) { Say "[PASS] $k" } else { Say "[FAIL] hash mismatch: $k -> $h"; $fail++ }
}
if (-not (Test-Path -LiteralPath $GameExe -PathType Leaf)) { Say '[FAIL] game exe not found'; $fail++ } else { Say '[PASS] game exe present' }
if ($fail -gt 0) { throw "$fail check(s) failed - not launching" }

Say ''; Say '--- CHECK: no other host running ---'
$names = @('tequila','tequila-launcher','tequila-coop','game_scarlett_master','vodka-continued','vodka-coop')
$busy = @(Get-Process -Name $names -ErrorAction SilentlyContinue)
if ($busy.Count -gt 0) {
    foreach ($b in $busy) { Say ('[BLOCKED] ' + $b.ProcessName + ' (pid ' + $b.Id + ')') }
    throw 'Close the other host / launcher / game first.'
}
Say '[PASS] no other host running'

Say ''; Say '--- STAGE: plugin ---'
$plugOn  = Join-Path $Shvi 'plugins\story_probe.asi'
$plugOff = Join-Path $Shvi 'plugins-disabled\story_probe.asi'
if ($WithPlugin) {
    if (Test-Path -LiteralPath $plugOff -PathType Leaf) { Ensure-Dir (Split-Path $plugOn); Move-Item -LiteralPath $plugOff -Destination $plugOn -Force }
    if (-not (Test-Path -LiteralPath $plugOn -PathType Leaf)) { throw 'plugin not found' }
    $h = (Get-FileHash -LiteralPath $plugOn -Algorithm SHA256).Hash
    if ($h -ne $PluginHash) { throw "plugin hash mismatch: $h" }
    Say '[PASS] plugin ENABLED'
} else {
    if (Test-Path -LiteralPath $plugOn -PathType Leaf) { Ensure-Dir (Split-Path $plugOff); Move-Item -LiteralPath $plugOn -Destination $plugOff -Force }
    Say '[PASS] plugin DISABLED'
}

$env:TEQUILA_COOP   = '1'
$env:LARP_GAME_DIR  = $GameDir
$env:LARP_CACHE_DIR = Join-Path $Run 'cache'
$env:LARP_DATA_DIR  = Join-Path $Run 'data'
if ($PresentTrace) { $env:LARP_SHOWN_TIMES = '1' }
elseif (Test-Path Env:LARP_SHOWN_TIMES) { Remove-Item Env:LARP_SHOWN_TIMES }
Say ''; Say ('--- ENV --- LARP_SHOWN_TIMES=' + $(if ($PresentTrace) { '1' } else { '(unset)' }))

Say ''
Say 'Game starts FULL SCREEN. Enter Story Mode, wait ~60s, try LB+DpadLeft / Ctrl+6 / F8, then close.'
$ans = Read-Host 'Type YES to launch (anything else aborts)'
if ($ans -ne 'YES') { Say 'Aborted.'; return }

$outLog = Join-Path $LogDir 'host.out.log'
$errLog = Join-Path $LogDir 'host.err.log'
Say ''; Say "--- LAUNCH $stamp ---"
$sw = [System.Diagnostics.Stopwatch]::StartNew()
$prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
$p = Start-Process -FilePath $Exe -ArgumentList @('run', "`"$GameExe`"", '--execute') `
        -WorkingDirectory $Run -NoNewWindow -Wait -PassThru `
        -RedirectStandardOutput $outLog -RedirectStandardError $errLog
$sw.Stop()
$ErrorActionPreference = $prev
Say ("--- EXIT code={0} after {1:N1}s ---" -f $p.ExitCode, $sw.Elapsed.TotalSeconds)

$all = @()
foreach ($l in @($outLog,$errLog)) { if (Test-Path -LiteralPath $l) { $all += Get-Content -LiteralPath $l -ErrorAction SilentlyContinue } }

Say ''; Say '--- HOST: vtable watcher (LARP_SHOWN_TIMES) ---'
$shown = @($all | Where-Object { $_ -match 'pictures given to the screen|LARP_SHOWN_TIMES' })
if ($shown.Count -eq 0) { Say '  (none - watcher did not activate or did not see presents)' }
else { $shown | Select-Object -Last 6 | ForEach-Object { Say ('  ' + $_) } }

Say ''; Say '--- CORE: overlay perf (export hook) ---'
$coreLog = Join-Path $Shvi 'shvi.log'
$perf = @()
if (Test-Path -LiteralPath $coreLog -PathType Leaf) {
    $cl = @(Get-Content -LiteralPath $coreLog -ErrorAction SilentlyContinue)
    $perf = @($cl | Where-Object { $_ -match 'coop perf' })
    if ($perf.Count -eq 0) { Say '  (no perf lines)' } else { $perf | Select-Object -Last 6 | ForEach-Object { Say ('  ' + $_) } }
    Say '  menu/input events:'
    $ev = @($cl | Where-Object { $_ -match 'menu|Ctrl|shortcut|toggle|F8' })
    if ($ev.Count -eq 0) { Say '    (none)' } else { $ev | Select-Object -Last 10 | ForEach-Object { Say ('    ' + $_) } }
} else { Say "  [!] core log not found: $coreLog" }

Say ''; Say '--- VERDICT ---'
$rate = 0.0
if ($shown.Count -gt 0) {
    $m = [regex]::Match($shown[-1], 'since the last line:\s*(\d+),\s*([\d.]+) a second')
    if ($m.Success) { $rate = [double]$m.Groups[2].Value }
}
$sub = -1; $idle = -1
if ($perf.Count -gt 0) {
    $m2 = [regex]::Match($perf[-1], 'submitted=(\d+) idle=(\d+)')
    if ($m2.Success) { $sub = [int]$m2.Groups[1].Value; $idle = [int]$m2.Groups[2].Value }
}
Say ("  host vtable watcher: {0:N1} presents/sec | core export hook: submitted={1} idle={2}" -f $rate, $sub, $idle)
if ($rate -gt 1 -and $sub -eq 0 -and $idle -eq 0) {
    Say '  PROVEN: presents flow through the vtable; the core''s export hook is starved.'
    Say '  Fix: hook the swapchain vtable (Present + Present1) in our own core build.'
} elseif ($rate -gt 1) {
    Say '  Host presents AND the core hook now fires (submitted/idle > 0): the vtable fix is working. Check the menu in-game.'
} elseif ($sub -gt 0 -or $idle -gt 0) {
    Say '  Core hook fires (submitted/idle > 0): vtable fix CONFIRMED. Watcher off is expected without -PresentTrace.'
} else {
    Say '  Watcher saw nothing - send the pre-flight call-site lines above; next step is deeper source reading.'
}

@{ stamp=$stamp; stage=$(if($WithPlugin){'core+plugin'}else{'core-only'}); trace=[bool]$PresentTrace
   exit_code=$p.ExitCode; seconds=[math]::Round($sw.Elapsed.TotalSeconds,1)
   vtable_rate=$rate; core_submitted=$sub; core_idle=$idle; log_dir=$LogDir } |
    ConvertTo-Json -Depth 5 | Out-File (Join-Path $LogDir 'summary.json') -Encoding utf8

Say ''; Say "LOG FOLDER: $LogDir"