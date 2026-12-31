# upload-sdk-surface2.ps1 -- READ-ONLY on disk. Round 2 of the SDK surface:
# the draw-list API, the native wrapper declarations we still need, the trainer
# sample header (chunked if large), and a file listing. Uploads to dpaste and
# prints URL(s)+SHA256. v2 fixes the hash mismatch: the payload is normalized to
# LF BEFORE hashing, because dpaste stores LF (round 1 hashed CRLF -> mismatch).
$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$Root = 'C:\Arshia\GTA VI Co-oP\upstream\source\scripthook-vi'
$Sdk  = Join-Path $Root 'sdk\include\shvi'
$Src  = Join-Path $Root 'src'

function Sha256Of([string]$s) {
    [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($s))).Replace('-','').ToLowerInvariant()
}
function Upload([string]$payload, [string]$title) {
    $payload = $payload -replace "`r`n", "`n"   # normalize BEFORE hashing (dpaste stores LF)
    $sha = Sha256Of $payload
    $url = $null
    for ($i = 1; $i -le 3 -and -not $url; $i++) {
        try {
            $resp = Invoke-RestMethod -Uri 'https://dpaste.com/api/' -Method Post -TimeoutSec 90 -Body @{
                content = $payload; syntax = 'text'; expiry_days = 7; title = $title
            }
            $url = ("$resp").Trim()
        } catch {
            Write-Host ("  upload try $i failed: " + $_.Exception.Message)
            if ($i -lt 3) { Start-Sleep -Seconds (4 * $i) }
        }
    }
    if (-not $url) { throw "upload failed for $title (VPN if filtered)" }
    Write-Host ("URL:    " + $url)
    Write-Host ("SHA256: " + $sha)
    Write-Host ("TITLE:  " + $title + "  (" + $payload.Length + " chars)")
    Write-Host ''
}

$buf = New-Object System.Text.StringBuilder
function Add-File([string]$path, [int]$cap) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { [void]$buf.AppendLine("=== MISSING: $path ==="); return }
    $t = [IO.File]::ReadAllText($path)
    [void]$buf.AppendLine("=== FILE: $path ($($t.Length) chars) ===")
    if ($t.Length -gt $cap) { $t = $t.Substring(0, $cap) + "`n... [TRUNCATED]" }
    [void]$buf.AppendLine($t); [void]$buf.AppendLine()
}

[void]$buf.AppendLine('=== LISTING: sdk/include/shvi ===')
Get-ChildItem -LiteralPath $Sdk -File | ForEach-Object { [void]$buf.AppendLine(('{0,10}  {1}' -f $_.Length, $_.Name)) }
[void]$buf.AppendLine()
[void]$buf.AppendLine('=== LISTING: samples/trainer ===')
Get-ChildItem -LiteralPath (Join-Path $Root 'samples\trainer') -File -ErrorAction SilentlyContinue |
    ForEach-Object { [void]$buf.AppendLine(('{0,10}  {1}' -f $_.Length, $_.Name)) }
[void]$buf.AppendLine()

Add-File (Join-Path $Src 'engine\draw.h') 30000

# natives_vi.hpp: the detail namespace (Vec3, ret<>, p(), pack_xy) + every wrapper
# declaration line, so we know exactly which natives exist and their signatures.
$nv = Join-Path $Sdk 'natives_vi.hpp'
if (Test-Path -LiteralPath $nv -PathType Leaf) {
    $lines = @(Get-Content -LiteralPath $nv)
    [void]$buf.AppendLine("=== natives_vi.hpp: first 140 lines (detail namespace) ===")
    for ($i = 0; $i -lt [Math]::Min(140, $lines.Count); $i++) { [void]$buf.AppendLine(('{0,5}: {1}' -f ($i+1), $lines[$i])) }
    [void]$buf.AppendLine()
    [void]$buf.AppendLine('=== natives_vi.hpp: ALL inline wrapper signatures ===')
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match '^\s*inline\s') { [void]$buf.AppendLine(('{0,5}: {1}' -f ($i+1), $lines[$i])) }
    }
    [void]$buf.AppendLine()
} else { [void]$buf.AppendLine("=== MISSING: $nv ===") }

# If a generated full wrapper header exists, list its signatures too (names only).
foreach ($cand in @('natives_full.hpp','natives_vi_full.hpp')) {
    $p = Join-Path $Sdk $cand
    if (Test-Path -LiteralPath $p -PathType Leaf) {
        $lines = @(Get-Content -LiteralPath $p)
        [void]$buf.AppendLine("=== $cand ($($lines.Count) lines): ALL inline signatures ===")
        for ($i = 0; $i -lt $lines.Count; $i++) {
            if ($lines[$i] -match '^\s*inline\s') { [void]$buf.AppendLine(('{0,6}: {1}' -f ($i+1), $lines[$i])) }
        }
        [void]$buf.AppendLine()
    }
}
Upload $buf.ToString() 'coop-sdk-surface-2'

# trainer.hpp: the SDK sample the probe reuses for spawn.clone. Chunk if large.
$th = Join-Path $Root 'samples\trainer\trainer.hpp'
if (Test-Path -LiteralPath $th -PathType Leaf) {
    $t = ([IO.File]::ReadAllText($th)) -replace "`r`n", "`n"
    Write-Host ("trainer.hpp chars: " + $t.Length)
    $chunk = 90000
    if ($t.Length -le $chunk) {
        Upload ("=== FILE: samples/trainer/trainer.hpp ($($t.Length) chars) ===`n" + $t) 'coop-trainer-hpp'
    } else {
        $n = [Math]::Ceiling($t.Length / $chunk)
        for ($k = 0; $k -lt $n; $k++) {
            $part = $t.Substring($k * $chunk, [Math]::Min($chunk, $t.Length - $k * $chunk))
            Upload ("=== trainer.hpp PART $($k+1)/$n (chars $($k*$chunk)..$($k*$chunk+$part.Length)) ===`n" + $part) ("coop-trainer-hpp-part$($k+1)")
        }
    }
} else { Write-Host "MISSING: $th" }
Write-Host 'Send ALL URL/SHA256/TITLE lines to the assistant.'
