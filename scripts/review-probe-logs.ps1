# review-probe-logs.ps1 -- READ-ONLY. Extracts evidence from logs already on disk.
# No game launch, no writes except one text report. No saves, no game files.
$ErrorActionPreference = 'Continue'
$Project = 'C:\Arshia\GTA VI Co-oP'
$Run     = Join-Path $Project 'run\tequila-coop'
$stamp   = Get-Date -Format 'yyyyMMdd-HHmmss'
$report  = Join-Path $Project "reports\log-review-$stamp.txt"

function Emit([string]$m){ Add-Content -LiteralPath $report -Value $m -Encoding UTF8; Write-Host $m }

$logs = @()
$logs += @(Get-ChildItem -LiteralPath (Join-Path $Project 'reports') -Recurse -File -Force -ErrorAction SilentlyContinue |
           Where-Object { $_.Name -in @('host.out.log','host.err.log') } | ForEach-Object { $_.FullName })
$logs += @(Get-ChildItem -LiteralPath $Run -Recurse -File -Force -ErrorAction SilentlyContinue |
           Where-Object { $_.Name -match 'shvi\.log$|crashes\.log$' } | ForEach-Object { $_.FullName })
$logs = @($logs | Select-Object -Unique)

$pattern = 'scripthook|shvi|coop|co-op|tick|hook|overlay|camera|native|script|plugin|abi|error|fail|panic|warn|not found|missing|reject|accept|bind|present|draw|initializ|started|timestamp|image'

Emit ("=== LOG REVIEW $stamp ===")
Emit ("files found: " + $logs.Count)

foreach($p in $logs){
  Emit ''
  Emit ('================ ' + $p + ' ================')
  if(-not (Test-Path -LiteralPath $p -PathType Leaf)){ Emit '  (missing)'; continue }
  $fi = Get-Item -LiteralPath $p
  $lines = @(Get-Content -LiteralPath $p -ErrorAction SilentlyContinue)
  Emit ('size=' + $fi.Length + ' bytes  lines=' + $lines.Count)
  $isCore = ($fi.Name -match 'shvi\.log$')
  if($isCore){
    Emit '--- first 40 ---'
    $lines | Select-Object -First 40 | ForEach-Object { Emit ('  ' + $_) }
  }
  Emit '--- key lines ---'
  $key = @($lines | Where-Object { $_ -match $pattern })
  $cap = if($isCore){120}else{40}
  if($key.Count -eq 0){ Emit '  (none)' } else { $key | Select-Object -First $cap | ForEach-Object { Emit ('  ' + $_) } }
  Emit '--- last 15 ---'
  $lines | Select-Object -Last 15 | ForEach-Object { Emit ('  ' + $_) }
}
Emit ''
Emit ('REPORT: ' + $report)