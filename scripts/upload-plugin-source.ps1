$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$Project = 'C:\Arshia\GTA VI Co-oP'
$files = @('plugin\src\players.cpp','plugin\src\players.hpp','plugin\src\menu.cpp','plugin\src\main.cpp','plugin\src\input.hpp','plugin\src\input.cpp')
$buf = New-Object System.Text.StringBuilder
foreach ($rel in $files) {
    $p = Join-Path $Project $rel
    if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { [void]$buf.AppendLine("=== MISSING $rel ==="); continue }
    $t = ([IO.File]::ReadAllText($p)) -replace "`r`n","`n"
    [void]$buf.AppendLine("=== FILE $rel (" + $t.Length + " chars) ===")
    [void]$buf.AppendLine($t); [void]$buf.AppendLine()
}
$payload = $buf.ToString()
$sha = [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($payload))).Replace('-','').ToLowerInvariant()
Write-Host ("report chars: " + $payload.Length)
$url = $null
for ($i=1; $i -le 4 -and -not $url; $i++) {
    try { $r = Invoke-RestMethod -Uri 'https://dpaste.com/api/' -Method Post -TimeoutSec 90 -Body @{ content=$payload; syntax='text'; expiry_days=7; title='coop-plugin-source' }; $url = ("$r").Trim() }
    catch { Write-Host ("  try $i failed: " + $_.Exception.Message); if ($i -lt 4) { Start-Sleep -Seconds (4*$i) } }
}
if (-not $url) { throw 'upload failed (VPN if filtered)' }
Write-Host ("URL:    " + $url); Write-Host ("SHA256: " + $sha)