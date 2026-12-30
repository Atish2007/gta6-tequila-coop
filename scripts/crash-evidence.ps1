# crash-evidence.ps1 -- READ-ONLY. Compare crash signatures across sessions,
# find the faulting thread/context, and list which binary each session ran.
$ErrorActionPreference = 'Continue'
$Project = 'C:\Arshia\GTA VI Co-oP'
$Run     = Join-Path $Project 'run\tequila-coop'
$stamp   = Get-Date -Format 'yyyyMMdd-HHmmss'
$rep     = Join-Path $Project "reports\crash-evidence-$stamp.txt"
$buf = New-Object System.Collections.Generic.List[string]
function Emit([string]$m) { $buf.Add($m); Write-Host $m }

Emit '=== 1) all recorded crashes (full crashes.log) ==='
$cl = Join-Path $Run 'data\7952987A\crashes.log'
if (Test-Path -LiteralPath $cl -PathType Leaf) {
    Get-Content -LiteralPath $cl | ForEach-Object { Emit ('  ' + $_) }
} else { Emit '  (none)' }

Emit ''
Emit '=== 2) session history (which binary, how long, exit code) ==='
Emit ("deployed now: " + (Get-FileHash -LiteralPath (Join-Path $Run 'tequila-coop.exe') -Algorithm SHA256).Hash)
Get-ChildItem -LiteralPath (Join-Path $Project 'backup') -Directory -Filter 'host-*' -ErrorAction SilentlyContinue |
    ForEach-Object {
        $exe = Join-Path $_.FullName 'tequila-coop.exe'
        if (Test-Path -LiteralPath $exe -PathType Leaf) {
            Emit ("backup " + $_.Name + " : " + (Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash)
        }
    }
Get-ChildItem -LiteralPath (Join-Path $Project 'reports') -Directory -Filter 'probe-*' -ErrorAction SilentlyContinue |
    Sort-Object Name | ForEach-Object {
        $s = Join-Path $_.FullName 'summary.json'
        if (Test-Path -LiteralPath $s -PathType Leaf) {
            $j = Get-Content -LiteralPath $s -Raw | ConvertFrom-Json
            Emit ("  {0}  stage={1}  exit={2}  {3}s" -f $j.stamp, $j.stage, $j.exit_code, $j.seconds)
        }
    }

Emit ''
Emit '=== 3) latest crash session: title-side exception context ==='
$pd = Get-ChildItem -LiteralPath (Join-Path $Project 'reports') -Directory -Filter 'probe-*' -ErrorAction SilentlyContinue |
    Sort-Object LastWriteTime -Descending | Select-Object -First 1
if ($pd) {
    Emit ("folder: " + $pd.Name)
    $p = Join-Path $pd.FullName 'host.err.log'
    if (Test-Path -LiteralPath $p -PathType Leaf) {
        $l = @(Get-Content -LiteralPath $p -ErrorAction SilentlyContinue)
        $k = @($l | Where-Object { $_ -match 'unhandled|exception|crash|Crash|thread_id|tid|process_id|assert|Assert|FATAL|fatal' })
        Emit ("matched lines: " + $k.Count)
        $k | Select-Object -First 50 | ForEach-Object { Emit ('  ' + $_) }
        Emit '  --- last 25 lines ---'
        $l | Select-Object -Last 25 | ForEach-Object { Emit ('  ' + $_) }
    }
}

Emit ''
Emit '=== 4) core log tail at crash time ==='
$core = Join-Path $Run 'coop-runtime\shvi\shvi.log'
if (Test-Path -LiteralPath $core -PathType Leaf) {
    Get-Content -LiteralPath $core | Select-Object -Last 25 | ForEach-Object { Emit ('  ' + $_) }
}

Set-Content -LiteralPath $rep -Value $buf -Encoding UTF8
Write-Host ''
Write-Host "REPORT: $rep"