# upload-step3-surface.ps1 -- READ-ONLY. Collects exactly what step 3 (menu +
# per-player input) must compile against, uploads ONE report, prints URL+SHA256.
# Nothing in the project is modified. Hash is computed on LF-normalised text
# (dpaste stores LF), so the hash will match on the assistant side.
$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$Root = 'C:\Arshia\GTA VI Co-oP\upstream\source\scripthook-vi'
$Sdk  = Join-Path $Root 'sdk\include\shvi'
if (-not (Test-Path -LiteralPath $Sdk -PathType Container)) { throw "SDK not found: $Sdk" }

$buf = New-Object System.Text.StringBuilder
function Add-Line([string]$s) { [void]$buf.AppendLine($s) }

# ---- 1) which headers exist ----
Add-Line '=== LISTING sdk\include\shvi ==='
Get-ChildItem -LiteralPath $Sdk -File | ForEach-Object { Add-Line ('{0,10}  {1}' -f $_.Length, $_.Name) }
Add-Line ''

# ---- 2) ui.hpp tail: InputQueue and anything after Layout ----
$uiPath = Join-Path $Sdk 'ui.hpp'
if (Test-Path -LiteralPath $uiPath -PathType Leaf) {
    $ui = @(Get-Content -LiteralPath $uiPath)
    Add-Line ("=== ui.hpp total lines: {0} ===" -f $ui.Count)
    $start = -1
    for ($i = 0; $i -lt $ui.Count; $i++) { if ($ui[$i] -match 'class InputQueue') { $start = $i; break } }
    if ($start -lt 0) { $start = [Math]::Max(0, $ui.Count - 160) }
    Add-Line ("--- ui.hpp from line {0} to end ---" -f ($start + 1))
    for ($i = $start; $i -lt $ui.Count; $i++) { Add-Line ('{0,5}: {1}' -f ($i + 1), $ui[$i]) }
    Add-Line ''
} else { Add-Line "=== MISSING: $uiPath ===" }

# ---- 3) exact native declarations step 3 needs ----
$want = @(
 'TASK_GO_TO_COORD_ANY_MEANS','TASK_GO_STRAIGHT_TO_COORD','TASK_STAND_STILL',
 'SET_PED_DESIRED_HEADING','SET_PED_DESIRED_MOVE_BLEND_RATIO','SET_ENTITY_HEADING',
 'GET_ENTITY_HEADING','GET_GAMEPLAY_CAM_ROT','GET_GAMEPLAY_CAM_COORD',
 'IS_PED_IN_ANY_VEHICLE','CLEAR_PED_TASKS','SET_PED_KEEP_TASK',
 'GET_ENTITY_FORWARD_VECTOR','IS_ENTITY_DEAD','SET_PED_CAN_BE_TARGETTED',
 'SET_BLOCKING_OF_NON_TEMPORARY_EVENTS','TASK_JUMP','GET_ENTITY_SPEED'
)
$nat = $null
foreach ($cand in @('natives_full.hpp','natives_vi.hpp')) {
    $p = Join-Path $Sdk $cand
    if (Test-Path -LiteralPath $p -PathType Leaf) { $nat = $p; break }
}
if ($nat) {
    $nl = @(Get-Content -LiteralPath $nat)
    Add-Line ("=== NATIVE HEADER: {0} ({1} lines) ===" -f (Split-Path $nat -Leaf), $nl.Count)
    Add-Line '--- first 90 lines (detail helpers: Vec3 / ret<> / p / pack_xy) ---'
    for ($i = 0; $i -lt [Math]::Min(90, $nl.Count); $i++) { Add-Line ('{0,5}: {1}' -f ($i + 1), $nl[$i]) }
    Add-Line ''
    Add-Line '--- requested native declarations (with 2 lines of context) ---'
    foreach ($name in $want) {
        $found = $false
        for ($i = 0; $i -lt $nl.Count; $i++) {
            if ($nl[$i] -match ('^\s*inline\s.*\b' + [regex]::Escape($name) + '\s*\(')) {
                $lo = [Math]::Max(0, $i - 2); $hi = [Math]::Min($nl.Count - 1, $i + 12)
                for ($j = $lo; $j -le $hi; $j++) { Add-Line ('{0,6}: {1}' -f ($j + 1), $nl[$j]) }
                Add-Line '  ---'
                $found = $true
                break
            }
        }
        if (-not $found) { Add-Line ("  NOT FOUND: " + $name) }
    }
    Add-Line ''
} else { Add-Line '=== MISSING: natives_full.hpp / natives_vi.hpp ===' }

$payload = $buf.ToString() -replace "`r`n", "`n"
if ($payload.Length -gt 200000) { $payload = $payload.Substring(0, 200000) + "`n... [TRUNCATED]`n" }
$sha = [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($payload))).Replace('-','').ToLowerInvariant()
Write-Host ("report chars: " + $payload.Length)

$url = $null
for ($i = 1; $i -le 4 -and -not $url; $i++) {
    try {
        $resp = Invoke-RestMethod -Uri 'https://dpaste.com/api/' -Method Post -TimeoutSec 90 -Body @{
            content = $payload; syntax = 'text'; expiry_days = 7; title = 'coop-step3-surface'
        }
        $url = ("$resp").Trim()
    } catch {
        Write-Host ("  upload try $i failed: " + $_.Exception.Message)
        if ($i -lt 4) { Start-Sleep -Seconds (4 * $i) }
    }
}
if (-not $url) { throw 'upload failed (use a VPN and rerun)' }
Write-Host ''
Write-Host ("URL:    " + $url)
Write-Host ("SHA256: " + $sha)
Write-Host 'Send BOTH lines to the assistant.'
