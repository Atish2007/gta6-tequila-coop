# read-input-integration.ps1 -- READ-ONLY. The last pieces before writing hunk 3:
# A) the prior art's poll integration (rest of the gameinput hunk)
# B) Tequila's keyboard path + poll callers + Hub fields
# C) mnk.rs anchor checks (the exact lines we will edit)
$ErrorActionPreference = 'Continue'
$Project = 'C:\Arshia\GTA VI Co-oP'
$Out = Join-Path $Project 'work\input-contract'
$Tq  = Join-Path $Project 'upstream\tequila'

Write-Host '=== A) prior-art gameinput hunk: lines 260..end ==='
$gi = Join-Path $Out 'crates__larp-hle__src__modules__gameinput.rs.patchpart'
$a = @(Get-Content -LiteralPath $gi -ErrorAction SilentlyContinue)
for ($i = 259; $i -lt $a.Count; $i++) { Write-Host ('{0,4}: {1}' -f ($i+1), $a[$i]) }

Write-Host ''
Write-Host '=== B) Tequila keyboard path and poll wiring ==='
$t = @(Get-Content -LiteralPath (Join-Path $Out 'tequila_gameinput.rs') -ErrorAction SilentlyContinue)
function Window([string]$pattern, [int]$before, [int]$after, [int]$maxHits) {
    $hits = @()
    for ($i=0; $i -lt $t.Count; $i++) { if ($t[$i] -match $pattern) { $hits += $i } }
    if ($hits.Count -eq 0) { Write-Host ("  NOT FOUND: " + $pattern); return }
    $hits | Select-Object -First $maxHits | ForEach-Object {
        $lo = [Math]::Max(0, $_ - $before); $hi = [Math]::Min($t.Count-1, $_ + $after)
        Write-Host ("  --- '{0}' at line {1} ---" -f $pattern, ($_+1))
        for ($j=$lo; $j -le $hi; $j++) { Write-Host ('{0,5}: {1}' -f ($j+1), $t[$j]) }
    }
}
Window 'fn hotkeys_and_menu' 2 80 1
Window 'fn merged\(' 0 22 1
Window 'fn with_keys' 0 22 1
Window 'mnk::sample' 6 10 3
Window '\.poll\(&mut' 8 6 4
Window 'struct Hub' 0 40 1

Write-Host ''
Write-Host '=== C) mnk.rs anchors (each must match exactly once) ==='
$mnk = Join-Path $Tq 'crates\larp-hle\src\modules\gameinput\mnk.rs'
$m = @(Get-Content -LiteralPath $mnk -ErrorAction SilentlyContinue)
foreach ($p in @(
  'fn native_actions_enabled',
  'load_bindings\(\)\.is_some_and\(\|b\| b\.native_actions\.enabled\)',
  'let native_eligible = crate::mouselook::installed\(\)',
  'let positional_stick = pos_mode != 0;',
  'm\.sample_cursor\(hwnd, unlocked, now, elapsed, b\.sensitivity\);',
  '0x75 /\* VK_F6 \*/',
  '0x77 /\* VK_F8 \*/ if crate::vehicle::auto_center_hook_active\(\)'
)) {
  $c = @($m | Select-String -Pattern $p).Count
  Write-Host ("  x{0}  {1}" -f $c, $p)
}
Write-Host ''
Write-Host 'Done. Nothing written or launched.'