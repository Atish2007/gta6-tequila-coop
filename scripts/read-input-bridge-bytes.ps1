# read-input-bridge-bytes.ps1 -- READ-ONLY. Extracts the exact shared-page contract
# and the current Tequila sampling code so hunk 3 can be written against real bytes.
$ErrorActionPreference = 'Continue'
$Project = 'C:\Arshia\GTA VI Co-oP'
$Repo    = Join-Path $Project 'upstream\4PlayersCoop'
$Tq      = Join-Path $Project 'upstream\tequila'
$OutDir  = Join-Path $Project 'work\input-contract'
if (-not (Test-Path -LiteralPath $OutDir -PathType Container)) { New-Item -ItemType Directory -Force -Path $OutDir | Out-Null }

function Dump([string]$path, [int]$cap) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { Write-Host "  (missing: $path)"; return }
    $lines = @(Get-Content -LiteralPath $path -ErrorAction SilentlyContinue)
    Write-Host ("--- {0}  ({1} lines) ---" -f $path, $lines.Count)
    $n = 0
    foreach ($l in $lines) { $n++; if ($n -le $cap) { Write-Host ('{0,4}: {1}' -f $n, $l) } }
    if ($lines.Count -gt $cap) { Write-Host ("  ... [{0} more lines saved to file]" -f ($lines.Count - $cap)) }
}

Write-Host '=== A) plugin bridge implementation (page name + layout) ==='
Dump (Join-Path $Repo 'probe\coop_input_bridge.cpp') 400

Write-Host ''
Write-Host '=== B) extract prior-art input hunks from the patch ==='
$patch = Join-Path $Repo 'patches\vodka-continued-coop.patch'
$pl = @(Get-Content -LiteralPath $patch -ErrorAction SilentlyContinue)
$sections = @{}; $cur = $null
foreach ($l in $pl) {
    if ($l -match '^diff --git a/(.+) b/') { $cur = $Matches[1]; $sections[$cur] = New-Object System.Collections.Generic.List[string] }
    if ($cur) { $sections[$cur].Add($l) }
}
foreach ($key in @('crates/larp-hle/src/modules/gameinput.rs',
                   'crates/larp-hle/src/modules/gameinput/coop_input.rs',
                   'crates/larp-hle/src/modules/gameinput/mnk.rs')) {
    if ($sections.ContainsKey($key)) {
        $name = ($key -replace '[/\\]','__') + '.patchpart'
        $dest = Join-Path $OutDir $name
        Set-Content -LiteralPath $dest -Value $sections[$key] -Encoding UTF8
        Write-Host ("  saved {0}  ({1} lines)" -f $name, $sections[$key].Count)
    } else { Write-Host "  (section not found: $key)" }
}

Write-Host ''
Write-Host '=== C) prior-art coop_input.rs (the exchange protocol) ==='
$ci = Join-Path $OutDir 'crates__larp-hle__src__modules__gameinput__coop_input.rs.patchpart'
Dump $ci 400

Write-Host ''
Write-Host '=== D) prior-art gameinput.rs hunk (first 260 lines) ==='
$gi = Join-Path $OutDir 'crates__larp-hle__src__modules__gameinput.rs.patchpart'
Dump $gi 260

Write-Host ''
Write-Host '=== E) prior-art mnk.rs hunk ==='
$mk = Join-Path $OutDir 'crates__larp-hle__src__modules__gameinput__mnk.rs.patchpart'
Dump $mk 200

Write-Host ''
Write-Host '=== F) Tequila gameinput.rs: sampling + join anchors ==='
$tgi = Join-Path $Tq 'crates\larp-hle\src\modules\gameinput.rs'
if (Test-Path -LiteralPath $tgi -PathType Leaf) {
    $tl = @(Get-Content -LiteralPath $tgi -ErrorAction SilentlyContinue)
    Write-Host ("  total lines: " + $tl.Count)
    $anchors = @('fn joined_input','sample_into','let (mut pads','HOST_OTHER_PAD','fn read(')
    foreach ($a in $anchors) {
        $idx = @()
        for ($i=0; $i -lt $tl.Count; $i++) { if ($tl[$i] -match [regex]::Escape($a)) { $idx += $i } }
        if ($idx.Count -eq 0) { Write-Host ("  anchor NOT FOUND: " + $a); continue }
        $first = $idx[0]
        $lo = [Math]::Max(0, $first - 10); $hi = [Math]::Min($tl.Count - 1, $first + 70)
        Write-Host ("  --- window around '{0}' (line {1}) ---" -f $a, ($first+1))
        for ($i=$lo; $i -le $hi; $i++) { Write-Host ('{0,5}: {1}' -f ($i+1), $tl[$i]) }
    }
    Copy-Item -LiteralPath $tgi -Destination (Join-Path $OutDir 'tequila_gameinput.rs') -Force
    Write-Host '  (full file saved to work/input-contract/tequila_gameinput.rs)'
} else { Write-Host "  (missing: $tgi)" }

Write-Host ''
Write-Host "EXTRACTS DIR: $OutDir"