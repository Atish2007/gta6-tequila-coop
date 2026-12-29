# setup-run-folder.ps1 -- build an ISOLATED run folder for the patched co-op host.
# - backs up the original saves first
# - copies the working Tequila install (runtime files) EXCEPT its exe and launcher
# - drops in our patched build as tequila-coop.exe
# - copies coop-runtime (core/natives/plugin) and creates an empty mods folder
# - prints the host's own CLI help (evidence for the launch syntax) and checks
#   the VC++ runtime DLLs the plugin imports. Never touches the game folder.
$ErrorActionPreference = 'Stop'
$Project = 'C:\Arshia\GTA VI Co-oP'
$Install = 'C:\Users\PC1\AppData\Local\tequila-n'
$Work    = Join-Path $Project 'work\tequila-coop'
$Built   = Join-Path $Work 'target\release\tequila.exe'
$ShviSrc = Join-Path $Work 'target\release\coop-runtime'
$Run     = Join-Path $Project 'run\tequila-coop'
$ExpHash = '530C7B57A9E140D01D17F07E9EBDBE0108E853174B946F18DD647CC82A15072E'
$stamp   = Get-Date -Format 'yyyyMMdd-HHmmss'

function Ensure-Dir([string]$p) {
    if (Test-Path -LiteralPath $p -PathType Leaf) { Remove-Item -LiteralPath $p -Force }
    if (-not (Test-Path -LiteralPath $p -PathType Container)) { New-Item -ItemType Directory -Force -Path $p | Out-Null }
}

# ---- guards ----
if (-not (Test-Path -LiteralPath $Built -PathType Leaf)) { throw "patched build missing: $Built" }
$h = (Get-FileHash -LiteralPath $Built -Algorithm SHA256).Hash
if ($h -ne $ExpHash) { throw "patched build hash mismatch: $h" }
Write-Host "[PASS] patched host hash matches M1 build"
if (-not (Test-Path -LiteralPath $Install -PathType Container)) { throw "install not found: $Install" }
if (-not (Test-Path -LiteralPath $ShviSrc -PathType Container)) { throw "coop-runtime missing: $ShviSrc" }

# ---- 1) backup original saves ----
$srcSaves = Join-Path $Install 'data\7952987A\saves'
if (Test-Path -LiteralPath $srcSaves -PathType Container) {
    $bk = Join-Path $Project "backup\saves-$stamp"
    Ensure-Dir (Split-Path $bk)
    Copy-Item -LiteralPath $srcSaves -Destination $bk -Recurse -Force
    $n = @(Get-ChildItem -LiteralPath $bk -Recurse -File -Force).Count
    Write-Host "[PASS] saves backed up: $bk  ($n file(s))"
} else { Write-Host '[warn] no saves folder found in the install (fresh profile?)' }

# ---- 2) fresh run folder ----
if (Test-Path -LiteralPath $Run) {
    Write-Host '[info] removing previous run folder'
    Remove-Item -LiteralPath $Run -Recurse -Force
}
Ensure-Dir $Run
Write-Host '[info] copying runtime files (about 1.8 GB, please wait)...'
$skip = @('tequila.exe','tequila-launcher.exe')
foreach ($item in Get-ChildItem -LiteralPath $Install -Force) {
    if ($skip -contains $item.Name) { Write-Host ("[skip] " + $item.Name); continue }
    Copy-Item -LiteralPath $item.FullName -Destination (Join-Path $Run $item.Name) -Recurse -Force
}
Copy-Item -LiteralPath $Built -Destination (Join-Path $Run 'tequila-coop.exe') -Force
Copy-Item -LiteralPath $ShviSrc -Destination (Join-Path $Run 'coop-runtime') -Recurse -Force
Ensure-Dir (Join-Path $Run 'mods')
Write-Host '[PASS] run folder assembled'

# ---- 3) verify layout ----
Write-Host ''
Write-Host '==== RUN FOLDER (top level) ===='
Get-ChildItem -LiteralPath $Run -Force | Select-Object Mode, Length, Name |
    Format-Table -AutoSize | Out-String -Width 120 | Write-Host

$must = @(
    'tequila-coop.exe','tequila-portable.txt','SDL3.dll','bindings.ini','tequila.json',
    'D3D12','shader-replace','coop-runtime\shvi\shvi_core.dll',
    'coop-runtime\shvi\natives\1794606036.json','coop-runtime\shvi\plugins\story_probe.asi'
)
$fail = 0
foreach ($m in $must) {
    $p = Join-Path $Run $m
    if (Test-Path -LiteralPath $p) { Write-Host "[PASS] $m" } else { Write-Host "[FAIL] missing: $m"; $fail++ }
}
if (Test-Path -LiteralPath (Join-Path $Run 'tequila-launcher.exe')) {
    Write-Host '[FAIL] launcher must NOT be in the run folder (it could replace our host)'; $fail++
} else { Write-Host '[PASS] launcher absent (cannot overwrite our patched host)' }

# ---- 4) VC++ runtime the plugin imports ----
Write-Host ''
Write-Host '==== VC++ / compiler DLLs in System32 ===='
foreach ($d in @('msvcp140.dll','vcruntime140.dll','vcruntime140_1.dll','d3dcompiler_47.dll')) {
    $p = Join-Path $env:SystemRoot "System32\$d"
    if (Test-Path -LiteralPath $p -PathType Leaf) { Write-Host "[PASS] $d" }
    else { Write-Host "[MISS] $d  (plugin may fail to load: Windows error 126)"; }
}

# ---- 5) ask the binary for its own CLI (no game launch) ----
Write-Host ''
Write-Host '==== HOST CLI HELP (from the built binary) ===='
$prev = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
$helpDir = Join-Path $Project 'reports'
Ensure-Dir $helpDir
$exe = Join-Path $Run 'tequila-coop.exe'
$top = & $exe --help
$top | Out-File (Join-Path $helpDir "cli-help-$stamp.txt") -Encoding utf8
$top | ForEach-Object { Write-Host $_ }
Write-Host ''
Write-Host '---- run subcommand ----'
$runHelp = & $exe run --help
$runHelp | Out-File (Join-Path $helpDir "cli-help-$stamp.txt") -Encoding utf8 -Append
$runHelp | ForEach-Object { Write-Host $_ }
$ErrorActionPreference = $prev

Write-Host ''
Write-Host "RUN FOLDER: $Run"
if ($fail -eq 0) { Write-Host 'RESULT: RUN FOLDER OK' } else { Write-Host "RESULT: $fail CHECK(S) FAILED - send this output" }