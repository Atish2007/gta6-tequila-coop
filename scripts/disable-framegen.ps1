# disable-framegen.ps1 -- disable frame generation in settings for overlay test
$ErrorActionPreference = 'Stop'
$settings = 'C:\Arshia\GTA VI Co-oP\run\tequila-coop\data\7952987A\settings.ini'

if (-not (Test-Path -LiteralPath $settings)) {
    Write-Host "[!] settings.ini not found: $settings"
    Write-Host "    Creating with frame_generation=off"
    New-Item -ItemType Directory -Force -Path (Split-Path $settings) | Out-Null
    Set-Content -LiteralPath $settings -Value "frame_generation=off`r`n" -Encoding UTF8
} else {
    $content = Get-Content -LiteralPath $settings -Raw
    Write-Host "=== BEFORE ==="
    Write-Host $content
    
    if ($content -match 'frame_generation\s*=\s*(.+)') {
        $old = $Matches[1]
        Write-Host "Current frame_generation: $old"
    }
    
    $content = $content -replace '(?m)^frame_generation\s*=.*$', 'frame_generation=off'
    if ($content -notmatch '(?m)^frame_generation\s*=') {
        $content += "`r`nframe_generation=off"
    }
    Set-Content -LiteralPath $settings -Value $content -Encoding UTF8
    
    Write-Host ""
    Write-Host "=== AFTER ==="
    Write-Host (Get-Content -LiteralPath $settings -Raw)
    Write-Host ""
    Write-Host "[OK] Frame generation disabled. Run the probe again to test overlay."
}