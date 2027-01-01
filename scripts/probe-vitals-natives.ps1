$ErrorActionPreference = 'Stop'
$db = 'C:\Arshia\GTA VI Co-oP\upstream\source\scripthook-vi\sdk\include\shvi\natives_full.hpp'
if (-not (Test-Path -LiteralPath $db)) { throw "missing: $db" }
$lines = @(Get-Content -LiteralPath $db)
Write-Host ("DB lines: " + $lines.Count)
$pats = @('STAMINA','SPRINT','SPECIAL_ABILITY','FOCUS','ABILITY','ENDURANCE','BREATH','ENERGY','MAX_HEALTH','GET_ENTITY_HEALTH')
foreach ($pat in $pats) {
    Write-Host ''
    Write-Host ("=== " + $pat + " ===")
    $found = 0
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match ('^\s*inline\s.*\b' + $pat + '[A-Z_0-9]*\s*\(')) {
            Write-Host ("  " + $lines[$i].Trim())
            $found++
            if ($found -ge 14) { Write-Host '  ...'; break }
        }
    }
    if ($found -eq 0) { Write-Host '  (none)' }
}