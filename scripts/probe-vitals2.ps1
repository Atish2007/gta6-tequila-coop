$ErrorActionPreference = 'Stop'
$db = 'C:\Arshia\GTA VI Co-oP\upstream\source\scripthook-vi\sdk\include\shvi\natives_full.hpp'
$lines = @(Get-Content -LiteralPath $db)
Write-Host ("DB lines: " + $lines.Count)
$pats = @('STAMINA','SPRINT','SPECIAL_ABILITY','FOCUS','ABILITY','ENDURANCE','BREATH','MAX_HEALTH','_HEALTH')
foreach ($pat in $pats) {
    Write-Host ''
    Write-Host ("=== " + $pat + " ===")
    $found = 0
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match '^\s*inline\s' -and $lines[$i] -match $pat -and $lines[$i] -match '\(') {
            Write-Host ("  " + $lines[$i].Trim())
            $found++
            if ($found -ge 16) { Write-Host '  ...'; break }
        }
    }
    if ($found -eq 0) { Write-Host '  (none)' }
}