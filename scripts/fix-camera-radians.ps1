# fix-camera-radians.ps1 -- ROOT CAUSE of wrong stick directions, proven from prior art.
# GET_GAMEPLAY_CAM_ROT returns RADIANS in this build. The prior art names the value
# gameplayRotRad / rotRad and feeds it straight to sin/cos (story_probe.cpp:984
# wrap_rad(gameplayRotRad.z), :1088 float yaw = rotRad.z). We multiplied by pi/180 a
# second time, collapsing yaw to ~0, so "forward" was pinned to world +Y regardless
# of where P1's camera looked - exactly the reported symptom. Use rot.z directly.
# The (player - camera) sign check stays: it also covers look-behind without guessing.
# Adds a 1 Hz basis log ("cam yaw=..rad fwd=(..)") so the mapping is observable.
$ErrorActionPreference = 'Stop'
$Project = 'C:\Arshia\GTA VI Co-oP'
$path = Join-Path $Project 'plugin\src\players.cpp'
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$bk = Join-Path $Project "backup\camera-radians-$stamp"
New-Item -ItemType Directory -Force -Path $bk | Out-Null
function Sha([string]$s) {
  [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($s))).Replace('-','').ToLowerInvariant()
}
$raw = [IO.File]::ReadAllText($path)
$eol = if ($raw.Contains("`r`n")) { "`r`n" } else { "`n" }
$t = $raw -replace "`r`n", "`n"
if ((Sha $t) -ne '587746ba82be66bf8520cffaab0401107c9330efafb324692cc9aff4d172a533') {
  throw 'players.cpp is not the expected revision - nothing changed'
}

$a0 = @'
    std::uint64_t lastAiLockMs = 0;
'@

$n0 = @'
    std::uint64_t lastAiLockMs = 0;
    std::uint64_t lastBasisLogMs = 0;
'@

$a1 = @'
    float fx = 0.0f, fy = 1.0f;
    bool haveBasis = false;
    if (shvi::native_exists("GET_GAMEPLAY_CAM_ROT")) {
        const Vec3 rot = A::GET_GAMEPLAY_CAM_ROT(2);
        if (Dispatched() && Finite(rot)) {
            const float yaw = rot.z * 0.01745329252f;
            fx = -std::sin(yaw);
            fy = std::cos(yaw);
            haveBasis = true;
            if (shvi::native_exists("GET_GAMEPLAY_CAM_COORD")) {
                const Vec3 cp = A::GET_GAMEPLAY_CAM_COORD();
                if (Dispatched() && Finite(cp)) {
                    const float vx = ppos.x - cp.x, vy = ppos.y - cp.y;
                    if (std::hypot(vx, vy) > 0.5f && (fx * vx + fy * vy) < 0.0f) { fx = -fx; fy = -fy; }
                }
            }
        }
    }
    if (!haveBasis) {
        const Vec3 f = A::GET_ENTITY_FORWARD_VECTOR(player);
        if (Dispatched() && Finite(f)) {
            const float len = std::hypot(f.x, f.y);
            if (len > 0.001f) { fx = f.x / len; fy = f.y / len; haveBasis = true; }
        }
    }

'@

$n1 = @'
    float fx = 0.0f, fy = 1.0f;
    bool haveBasis = false;
    if (shvi::native_exists("GET_GAMEPLAY_CAM_ROT")) {
        const Vec3 rot = A::GET_GAMEPLAY_CAM_ROT(2);
        if (Dispatched() && Finite(rot)) {
            // THIS BUILD RETURNS RADIANS. Verified in the prior art, which names the
            // value gameplayRotRad / rotRad and feeds it straight to sin/cos
            // (story_probe.cpp:984 wrap_rad(gameplayRotRad.z) and :1088 float yaw =
            // rotRad.z). We were multiplying by pi/180 again, which collapsed yaw to
            // ~0 and pinned "forward" to world +Y no matter where the camera looked -
            // exactly the wrong-direction symptom reported.
            const float yaw = rot.z;
            fx = -std::sin(yaw);
            fy = std::cos(yaw);
            haveBasis = true;
            // The camera looks AT the player, so forward must point along
            // (player - camera). This also covers look-behind without guessing.
            if (shvi::native_exists("GET_GAMEPLAY_CAM_COORD")) {
                const Vec3 cp = A::GET_GAMEPLAY_CAM_COORD();
                if (Dispatched() && Finite(cp)) {
                    const float vx = ppos.x - cp.x, vy = ppos.y - cp.y;
                    if (std::hypot(vx, vy) > 0.5f && (fx * vx + fy * vy) < 0.0f) { fx = -fx; fy = -fy; }
                }
            }
            if (now - p_->lastBasisLogMs >= 1000) {
                p_->lastBasisLogMs = now;
                char bl[144];
                std::snprintf(bl, sizeof(bl), "coop: cam yaw=%.2frad fwd=(%.2f,%.2f) right=(%.2f,%.2f)",
                              static_cast<double>(yaw), static_cast<double>(fx), static_cast<double>(fy),
                              static_cast<double>(fy), static_cast<double>(-fx));
                Log(bl);
            }
        }
    }
    if (!haveBasis) {
        const Vec3 f = A::GET_ENTITY_FORWARD_VECTOR(player);
        if (Dispatched() && Finite(f)) {
            const float len = std::hypot(f.x, f.y);
            if (len > 0.001f) { fx = f.x / len; fy = f.y / len; haveBasis = true; }
        }
    }

'@


foreach ($e in @( @($a0,$n0), @($a1,$n1) )) {
  $a = ($e[0] -replace "`r`n","`n"); $r = ($e[1] -replace "`r`n","`n")
  $cnt = ([regex]::Matches($t, [regex]::Escape($a))).Count
  if ($cnt -ne 1) { throw "anchor matched $cnt times - nothing changed" }
  $t = $t.Replace($a, $r)
}
if ($t -match '0\.01745329252f') { throw 'degree conversion still present - nothing changed' }
if ((Sha $t) -ne '60637810ffca7aec364a238ffe37c3196b7698360aa6cc6f8bbe9c1f883050a1') { throw 'result hash mismatch - nothing changed' }
Copy-Item -LiteralPath $path -Destination (Join-Path $bk 'players.cpp') -Force
[IO.File]::WriteAllText($path, ($t -replace "`n",$eol), (New-Object Text.UTF8Encoding($false)))
Write-Host ("[OK] players.cpp  sha256=" + (Sha $t))
Add-Content -LiteralPath (Join-Path $Project 'docs\KNOWN-ISSUES.md') -Encoding UTF8 -Value @"

## ROOT CAUSE - camera rotation is RADIANS, we converted twice
GET_GAMEPLAY_CAM_ROT returns radians in build 1794606036 (prior art:
story_probe.cpp:984 wrap_rad(gameplayRotRad.z) and :1088 float yaw = rotRad.z, used
directly in sin/cos). Our basis multiplied by pi/180 again, so yaw collapsed to ~0
and forward was pinned to world +Y irrespective of the camera - wrong stick
directions. Fixed to use rot.z directly; the (player - camera) sign check remains
and also covers look-behind. A 1 Hz "cam yaw=..rad fwd=(..)" log makes it observable.
Rule: units are part of the contract - read them from proven code, never assume.
"@
Write-Host "Backup: $bk"
Write-Host 'NEXT: powershell -NoProfile -ExecutionPolicy Bypass -File "C:\Arshia\GTA VI Co-oP\scripts\build-plugin.ps1"'
