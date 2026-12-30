# fetch-file.ps1 -- download a generated file, VERIFY its SHA256, then place it.
# Nothing is written to the target unless the hash matches. Existing file is backed up.
# Usage: ... -File fetch-file.ps1 -Url '<paste-url>' -Sha256 '<hash>' -Out 'docs\WORKFLOW.md'
param(
    [Parameter(Mandatory=$true)][string]$Url,
    [Parameter(Mandatory=$true)][string]$Sha256,
    [Parameter(Mandatory=$true)][string]$Out
)
$ErrorActionPreference = 'Stop'
$Project = 'C:\Arshia\GTA VI Co-oP'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

# dpaste serves raw text at <url>.txt
if ($Url -match '^https?://dpaste\.com/[A-Za-z0-9]+/?$') { $Url = $Url.TrimEnd('/') + '.txt' }

$target = if ([System.IO.Path]::IsPathRooted($Out)) { $Out } else { Join-Path $Project $Out }
$target = [System.IO.Path]::GetFullPath($target)
if ($target -like 'C:\Games\*') { throw 'refusing to write into the game folder' }
if ($target -notlike "$Project*") { throw "target must stay inside the project: $target" }

$tmp = Join-Path $env:TEMP ("coop-fetch-" + [guid]::NewGuid().ToString('N') + '.tmp')
$ok = $false
for ($i = 1; $i -le 3 -and -not $ok; $i++) {
    try {
        Write-Host "[try $i] $Url"
        Invoke-WebRequest -Uri $Url -OutFile $tmp -UseBasicParsing -TimeoutSec 40
        $ok = $true
    } catch {
        Write-Host ("  failed: " + $_.Exception.Message)
        if ($i -lt 3) { Start-Sleep -Seconds (3 * $i) }
    }
}
if (-not $ok) { throw 'download failed after 3 attempts (if filtered, use a VPN and rerun)' }

$got = (Get-FileHash -LiteralPath $tmp -Algorithm SHA256).Hash.ToLowerInvariant()
$want = $Sha256.Trim().ToLowerInvariant()
if ($got -ne $want) {
    Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
    throw "HASH MISMATCH - file discarded.`n expected: $want`n got     : $got"
}
Write-Host "[PASS] hash verified ($((Get-Item -LiteralPath $tmp).Length) bytes)"

$parent = Split-Path $target -Parent
if (-not (Test-Path -LiteralPath $parent -PathType Container)) {
    New-Item -ItemType Directory -Force -Path $parent | Out-Null
}
if (Test-Path -LiteralPath $target -PathType Leaf) {
    $bk = Join-Path $Project ("backup\fetch-" + (Get-Date -Format 'yyyyMMdd-HHmmss'))
    New-Item -ItemType Directory -Force -Path $bk | Out-Null
    Copy-Item -LiteralPath $target -Destination (Join-Path $bk (Split-Path $target -Leaf)) -Force
    Write-Host "[info] previous file backed up to $bk"
}
Move-Item -LiteralPath $tmp -Destination $target -Force
Write-Host "[OK] written: $target"