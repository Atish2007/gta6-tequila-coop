# fix-step2.ps1 -- surgical fixes for plugin step 2 (no full-file re-upload).
# 1) players.cpp: add the per-file `namespace A` alias (trainer.hpp keeps its own
#    alias INSIDE namespace trainer, so it is not visible in our .cpp).
# 2) players.cpp: this SDK binds IS_SCREEN_FADED_IN, not IS_SCREEN_FADED_OUT.
# 3) build-plugin.ps1: import the x64 env via the DevShell dll directly (the
#    Launch-VsDevShell.ps1 wrapper on VS2026 has no -VsInstallPath parameter).
# Each edit is an exact-anchor replacement (fails on drift), originals are backed
# up, and the final file must match the expected SHA256 byte-for-byte.
$ErrorActionPreference = 'Stop'
$Project = 'C:\Arshia\GTA VI Co-oP'
$stamp   = Get-Date -Format 'yyyyMMdd-HHmmss'
$bk      = Join-Path $Project "backup\fix-step2-$stamp"
New-Item -ItemType Directory -Force -Path $bk | Out-Null

function Patch-File([string]$path, [object[]]$edits, [string]$expectedSha) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "missing: $path" }
    $raw = [IO.File]::ReadAllText($path)
    $eol = if ($raw.Contains("`r`n")) { "`r`n" } else { "`n" }
    $norm = $raw -replace "`r`n", "`n"
    foreach ($e in $edits) {
        $a = $e[0]; $n = $e[1]
        $cnt = ([regex]::Matches($norm, [regex]::Escape($a))).Count
        if ($cnt -ne 1) { throw "anchor found $cnt time(s) in $path - stopping (expected 1)" }
        $norm = $norm.Replace($a, $n)
    }
    $sha = [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($norm))).Replace('-','').ToLowerInvariant()
    if ($sha -ne $expectedSha) { throw "result hash mismatch for $path`n expected: $expectedSha`n got     : $sha" }
    Copy-Item -LiteralPath $path -Destination (Join-Path $bk (Split-Path $path -Leaf)) -Force
    $out = $norm -replace "`n", $eol
    [IO.File]::WriteAllText($path, $out, (New-Object Text.UTF8Encoding($false)))
    Write-Host "[OK] $path  sha256=$sha"
}

$p_a1 = @'
using Vec3 = shvi::nativedb::Vec3;
'@

$p_n1 = @'
using Vec3 = shvi::nativedb::Vec3;
// Per-translation-unit alias: trainer.hpp scopes its own A inside namespace trainer,
// so each .cpp that calls natives must declare its own (story_probe.cpp does the same).
namespace A = shvi::nativedb::all;
'@

$p_a2 = @'
    if (shvi::native_exists("IS_SCREEN_FADED_OUT")) faded = A::IS_SCREEN_FADED_OUT();
'@

$p_n2 = @'
    // This SDK binds IS_SCREEN_FADED_IN (the probe uses it too); "not fully faded in"
    // covers fading-out / faded-out, which is what the FSM treats as a transition.
    if (shvi::native_exists("IS_SCREEN_FADED_IN")) faded = !A::IS_SCREEN_FADED_IN();
'@

$b_a = @'
    $launch = Join-Path $vsPath 'Common7\Tools\Launch-VsDevShell.ps1'
    $dll    = Join-Path $vsPath 'Common7\Tools\Microsoft.VisualStudio.DevShell.dll'
    $imported = $false
    if (Test-Path -LiteralPath $launch) {
        try {
            & $launch -Arch amd64 -HostArch amd64 -SkipAutomaticLocation -VsInstallPath $vsPath
            $imported = $true
        } catch { Write-Host ("  Launch-VsDevShell failed: " + $_.Exception.Message) }
    }
    if (-not $imported) {
        if (-not (Test-Path -LiteralPath $dll)) { throw "DevShell module not found: $dll" }
        Import-Module $dll
        Enter-VsDevShell -VsInstallPath $vsPath -SkipAutomaticLocation -DevCmdArguments '-arch=x64 -host_arch=x64'
    }
'@

$b_n = @'
    $dll = Join-Path $vsPath 'Common7\Tools\Microsoft.VisualStudio.DevShell.dll'
    if (-not (Test-Path -LiteralPath $dll)) { throw "DevShell module not found: $dll" }
    Import-Module $dll
    Enter-VsDevShell -VsInstallPath $vsPath -SkipAutomaticLocation -DevCmdArguments '-arch=x64 -host_arch=x64'
'@


Patch-File (Join-Path $Project 'plugin\src\players.cpp') @(
    @($p_a1, $p_n1),
    @($p_a2, $p_n2)
) '0111d8171d665e56c8285b4d24a9675536d418fd65dfd0dad47c5918a15d50f7'

Patch-File (Join-Path $Project 'scripts\build-plugin.ps1') @(
    ,@($b_a, $b_n)
) '3b2a051b698fbb63b0a243743c005021f22e25d602471763d8ce12f8c31b5845'

Write-Host ''
Write-Host "Backups: $bk"
Write-Host 'NEXT: powershell -NoProfile -ExecutionPolicy Bypass -File scripts\build-plugin.ps1'
