# fix-interior-removal.ps1 -- clear a clone's tasks BEFORE deleting it.
# Controlled test proved the differentiator is INTERIOR (house) vs exterior
# (street), not distance. A clone spawned in an interior holds interior/ambient
# tasks; DELETE_PED without clearing them leaves the game task thread writing
# through a freed entity (null-write +0x2215c35). Adds the prior art's prepare
# step once per removal, each guarded by native_exists. Exact-anchor, hash-checked.
$ErrorActionPreference = 'Stop'
$Project = 'C:\Arshia\GTA VI Co-oP'
$stamp   = Get-Date -Format 'yyyyMMdd-HHmmss'
$path    = Join-Path $Project 'plugin\src\players.cpp'
$bk      = Join-Path $Project "backup\fix-interior-$stamp"
New-Item -ItemType Directory -Force -Path $bk | Out-Null
if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "missing: $path" }
$raw = [IO.File]::ReadAllText($path)
$eol = if ($raw.Contains("`r`n")) { "`r`n" } else { "`n" }
$norm = $raw -replace "`r`n", "`n"

$a1 = @'
    struct Removal { Ref actor{}; int attempts = 0; bool claimed = false; };
'@

$n1 = @'
    struct Removal { Ref actor{}; int attempts = 0; bool claimed = false; bool prepared = false; };
'@

$a2 = @'
        ++r.attempts;
        if (r.attempts > 1 && !r.claimed && shvi::native_exists("SET_ENTITY_AS_MISSION_ENTITY")) {
'@

$n2 = @'
        ++r.attempts;
        // Clear the clone's tasks BEFORE deleting it. A clone spawned inside an
        // interior (the house) holds interior/ambient tasks; deleting the ped while
        // those tasks still reference it leaves the game's task thread writing
        // through a freed entity (the null-write crash). Mirrors poll_removal.
        if (!r.prepared) {
            if (shvi::native_exists("SET_PED_KEEP_TASK")) {
                A::SET_PED_KEEP_TASK(actor, false);
                if (!Dispatched()) continue;
            }
            if (shvi::native_exists("CLEAR_PED_TASKS")) {
                A::CLEAR_PED_TASKS(actor, false, false);
                if (!Dispatched()) continue;
            }
            if (shvi::native_exists("CLEAR_PED_SECONDARY_TASK")) {
                A::CLEAR_PED_SECONDARY_TASK(actor);
                if (!Dispatched()) continue;
            }
            r.prepared = true;
        }
        if (r.attempts > 1 && !r.claimed && shvi::native_exists("SET_ENTITY_AS_MISSION_ENTITY")) {
'@


foreach ($e in @(@($a1,$n1), @($a2,$n2))) {
    $a = ($e[0] -replace "`r`n","`n"); $n = ($e[1] -replace "`r`n","`n")
    $cnt = ([regex]::Matches($norm, [regex]::Escape($a))).Count
    if ($cnt -ne 1) { throw "anchor found $cnt time(s) - stopping (expected 1)" }
    $norm = $norm.Replace($a, $n)
}
$sha = [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($norm))).Replace('-','').ToLowerInvariant()
if ($sha -ne '592e5d2cf2c46abca5f0bb88218e1966e7c7c5c318a0ba82dc1d8a710c7f5336') { throw "result hash mismatch expected 592e5d2cf2c46abca5f0bb88218e1966e7c7c5c318a0ba82dc1d8a710c7f5336 got $sha" }
Copy-Item -LiteralPath $path -Destination (Join-Path $bk 'players.cpp') -Force
[IO.File]::WriteAllText($path, ($norm -replace "`n",$eol), (New-Object Text.UTF8Encoding($false)))
Write-Host "[OK] players.cpp  sha256=$sha"
Add-Content -LiteralPath (Join-Path $Project 'docs\KNOWN-ISSUES.md') -Encoding UTF8 -Value @"

## Trigger C (refined) - clone removal INSIDE AN INTERIOR
Controlled test: street+near delete = OK; house+near delete = CRASH (reproduced).
Differentiator is the interior, NOT distance. DELETE_PED without clearing the
clone's interior/ambient tasks leaves the game task thread writing through a freed
entity (null-write +0x2215c35, same game function as the transition crash). Fix:
clear tasks before delete, once per removal, guarded by native_exists.
"@
Write-Host ''
Write-Host "Backup: $bk"
Write-Host 'NEXT: powershell -NoProfile -ExecutionPolicy Bypass -File scripts\build-plugin.ps1'
