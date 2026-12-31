# upload-sdk-surface.ps1 -- READ-ONLY on disk. Collects the exact SDK surface the
# plugin step 2 must compile against (API table, script/tick/native ABI, draw
# list, the natives we need), uploads ONE text report to dpaste, prints URL+SHA.
# Nothing in the project is modified. GPL source: redistribution is permitted.
$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$Sdk = 'C:\Arshia\GTA VI Co-oP\upstream\source\scripthook-vi\sdk\include\shvi'
$Core = 'C:\Arshia\GTA VI Co-oP\upstream\source\scripthook-vi\src'
if (-not (Test-Path -LiteralPath $Sdk -PathType Container)) { throw "SDK not found: $Sdk" }

$buf = New-Object System.Text.StringBuilder
function Add-File([string]$path, [int]$capChars) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { [void]$buf.AppendLine("=== MISSING: $path ==="); return }
    $t = [IO.File]::ReadAllText($path)
    [void]$buf.AppendLine("=== FILE: $path ($($t.Length) chars) ===")
    if ($t.Length -gt $capChars) { $t = $t.Substring(0, $capChars) + "`n... [TRUNCATED]" }
    [void]$buf.AppendLine($t)
    [void]$buf.AppendLine()
}

Add-File (Join-Path $Sdk 'shvi.h') 60000
Add-File (Join-Path $Sdk 'shvi.hpp') 30000
Add-File (Join-Path $Sdk 'ui.hpp') 20000
Add-File (Join-Path $Sdk 'vi_ui.hpp') 20000

# Only the native wrappers the FSM/players layer needs, with a few lines of context.
$nv = Join-Path $Sdk 'natives_vi.hpp'
if (Test-Path -LiteralPath $nv -PathType Leaf) {
    $names = @('PLAYER_PED_ID','GET_PLAYER_PED','IS_PLAYER_PLAYING','IS_PLAYER_DEAD','IS_PED_DEAD_OR_DYING',
        'IS_PED_DEAD','GET_ENTITY_COORDS','SET_ENTITY_COORDS','DOES_ENTITY_EXIST','IS_PED_IN_ANY_VEHICLE',
        'IS_SCREEN_FADED_OUT','IS_SCREEN_FADED_IN','IS_SCREEN_FADING_OUT','IS_SCREEN_FADING_IN',
        'GET_ENTITY_MODEL','IS_ENTITY_A_PED','DELETE_ENTITY','SET_ENTITY_AS_MISSION_ENTITY',
        'GET_ENTITY_HEALTH','IS_PED_SHOOTING','GET_CURRENT_GAMEPLAY_CAMERA','PLAYER_ID','NETWORK_IS_GAME_IN_PROGRESS')
    $lines = @(Get-Content -LiteralPath $nv)
    [void]$buf.AppendLine("=== NATIVES EXCERPT from natives_vi.hpp ($($lines.Count) lines total) ===")
    $taken = New-Object 'System.Collections.Generic.HashSet[int]'
    foreach ($n in $names) {
        for ($i = 0; $i -lt $lines.Count; $i++) {
            if ($lines[$i] -match ('\b' + $n + '\b')) {
                $lo = [Math]::Max(0, $i - 3); $hi = [Math]::Min($lines.Count - 1, $i + 6)
                for ($j = $lo; $j -le $hi; $j++) {
                    if ($taken.Add($j)) { [void]$buf.AppendLine(('{0,6}: {1}' -f ($j + 1), $lines[$j])) }
                }
                [void]$buf.AppendLine('  ---')
                break  # first declaration per name is enough
            }
        }
    }
} else { [void]$buf.AppendLine("=== MISSING: $nv ===") }

# How engine calls are declared/called from a plugin (hash helper + invoker path).
$eh = Join-Path $Core 'core\engine_call.h'
Add-File $eh 12000

$payload = $buf.ToString()
if ($payload.Length -gt 240000) { $payload = $payload.Substring(0, 240000) + "`n... [REPORT TRUNCATED AT 240k]" }
$sha = [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($payload))).Replace('-','').ToLowerInvariant()
Write-Host ("report chars: " + $payload.Length)

$url = $null
for ($i = 1; $i -le 3 -and -not $url; $i++) {
    try {
        $resp = Invoke-RestMethod -Uri 'https://dpaste.com/api/' -Method Post -TimeoutSec 60 -Body @{
            content = $payload; syntax = 'text'; expiry_days = 7; title = 'coop-sdk-surface'
        }
        $url = ("$resp").Trim()
    } catch {
        Write-Host ("  upload try $i failed: " + $_.Exception.Message)
        if ($i -lt 3) { Start-Sleep -Seconds (4 * $i) }
    }
}
if (-not $url) { throw 'upload failed after 3 attempts (VPN if filtered)' }
Write-Host ''
Write-Host ("URL:    " + $url)
Write-Host ("SHA256: " + $sha)
Write-Host 'Send BOTH lines to the assistant.'
