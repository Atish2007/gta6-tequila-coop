# read-input-bridge-contract.ps1 -- READ-ONLY. Finds the exact host<->plugin input
# bridge contract so hunk 3 can be written against evidence, not guesses.
# Prints: the plugin's bridge header, the capability-check site, the prior art's
# host patch file list + input hunks, and Tequila's gameinput module layout.
$ErrorActionPreference = 'Continue'
$Project = 'C:\Arshia\GTA VI Co-oP'
$Repo    = Join-Path $Project 'upstream\4PlayersCoop'
$Tq      = Join-Path $Project 'upstream\tequila'
$stamp   = Get-Date -Format 'yyyyMMdd-HHmmss'
$RepDir  = Join-Path $Project 'reports'
if (-not (Test-Path -LiteralPath $RepDir -PathType Container)) { New-Item -ItemType Directory -Force -Path $RepDir | Out-Null }
$report = Join-Path $RepDir "input-contract-$stamp.txt"
$buf = New-Object System.Collections.Generic.List[string]
function Emit([string]$m) { $script:buf.Add($m); Write-Host $m }
function Dump([string]$path, [int]$cap) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { Emit "  (missing: $path)"; return }
    $lines = @(Get-Content -LiteralPath $path -ErrorAction SilentlyContinue)
    Emit ("--- {0}  ({1} lines) ---" -f $path, $lines.Count)
    $n = 0
    foreach ($l in $lines) { $n++; if ($n -le $cap) { Emit ('{0,4}: {1}' -f $n, $l) } }
    if ($lines.Count -gt $cap) { Emit ("  ... [{0} more lines truncated]" -f ($lines.Count - $cap)) }
}

Emit '=== 1) plugin input bridge HEADER (the contract) ==='
Dump (Join-Path $Repo 'probe\coop_input_bridge.h') 220

Emit ''
Emit '=== 2) where the plugin says the bridge is required ==='
$srcFiles = @(Get-ChildItem -LiteralPath (Join-Path $Repo 'probe') -File -Include *.cpp,*.h,*.inl -Recurse -ErrorAction SilentlyContinue)
$hits = @($srcFiles | Select-String -Pattern 'input bridge|InputBridge|input_bridge|device assignment' -ErrorAction SilentlyContinue)
$hits | Select-Object -First 40 | ForEach-Object {
    Emit ('{0}:{1}: {2}' -f $_.Filename, $_.LineNumber, $_.Line.Trim())
}

Emit ''
Emit '=== 3) prior art host patch: which files it touches ==='
$patch = Join-Path $Repo 'patches\vodka-continued-coop.patch'
if (Test-Path -LiteralPath $patch -PathType Leaf) {
    $pl = @(Get-Content -LiteralPath $patch -ErrorAction SilentlyContinue)
    Emit ("  patch lines: " + $pl.Count)
    $pl | Where-Object { $_ -match '^(diff --git|\+\+\+ |--- )' } | ForEach-Object { Emit ('  ' + $_) }
    Emit ''
    Emit '  --- input-related lines in the patch (cap 90) ---'
    $key = @($pl | Where-Object { $_ -match 'input|Input|pad|Pad|device|Device|silence|Silence|shared|Shared|mapping|Mapping|bridge|Bridge' })
    $key | Select-Object -First 90 | ForEach-Object { Emit ('  ' + $_) }
} else { Emit "  (missing: $patch)" }

Emit ''
Emit '=== 4) Tequila gameinput module layout (our hook target) ==='
$gi = Join-Path $Tq 'crates\larp-hle\src\modules\gameinput'
if (Test-Path -LiteralPath $gi -PathType Container) {
    Get-ChildItem -LiteralPath $gi -Recurse -File | ForEach-Object {
        Emit ('  {0,8}  {1}' -f $_.Length, $_.FullName.Substring($gi.Length + 1))
    }
    Emit ''
    Emit '  --- where host devices are merged into the title pad (cap 45) ---'
    $rs = @(Get-ChildItem -LiteralPath $gi -Recurse -Filter *.rs)
    $m = @($rs | Select-String -Pattern 'fn .*state|merge|combine|XInputGetState|slot|Slot|pub fn' -ErrorAction SilentlyContinue)
    $m | Select-Object -First 45 | ForEach-Object { Emit ('  {0}:{1}: {2}' -f $_.Filename, $_.LineNumber, $_.Line.Trim()) }
} else { Emit "  (not found: $gi)" }

Set-Content -LiteralPath $report -Value $buf -Encoding UTF8
Write-Host ''
Write-Host "REPORT: $report"