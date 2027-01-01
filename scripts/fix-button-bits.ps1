# fix-button-bits.ps1 -- ROOT CAUSE of "L3 does nothing", proven from host source.
# The host does NOT pack XInput bits. Tequila's PadState layout (recompdev/tequila
# v0.8.2, crates/larp-hle/src/modules/gameinput.rs) is:
#   MENU 0x1  VIEW 0x2  A 0x4  B 0x8  X 0x10  Y 0x20  UP 0x40  DOWN 0x80
#   LEFT 0x100  RIGHT 0x200  LB 0x400  RB 0x800  L3 0x1000  R3 0x2000  L2 0x4000  R2 0x8000
# Our reader assumed XInput, so "L3" was 0x0040 - which is really DPAD UP. Your log
# proves it: every L3 press arrived as buttons=0x1000, and 0x0040 never appeared.
# This corrects the whole button table and points the gait at LEFT_STICK (0x1000).
$ErrorActionPreference = 'Stop'
$Project = 'C:\Arshia\GTA VI Co-oP'
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$bk = Join-Path $Project "backup\button-bits-$stamp"
New-Item -ItemType Directory -Force -Path $bk | Out-Null
function Sha([string]$s) {
  [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($s))).Replace('-','').ToLowerInvariant()
}
function Patch-File([string]$rel, [string]$curSha, [object[]]$edits, [string]$newSha) {
  $path = Join-Path $Project $rel
  if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "missing: $path" }
  $raw = [IO.File]::ReadAllText($path)
  $eol = if ($raw.Contains("`r`n")) { "`r`n" } else { "`n" }
  $t = $raw -replace "`r`n", "`n"
  if ((Sha $t) -ne $curSha) { throw "$rel is not the expected revision - nothing changed" }
  foreach ($e in $edits) {
    $a = ($e[0] -replace "`r`n","`n"); $r = ($e[1] -replace "`r`n","`n")
    $cnt = ([regex]::Matches($t, [regex]::Escape($a))).Count
    if ($cnt -ne 1) { throw "anchor matched $cnt times in $rel - nothing changed" }
    $t = $t.Replace($a, $r)
  }
  if ((Sha $t) -ne $newSha) { throw "result hash mismatch for $rel - nothing changed" }
  Copy-Item -LiteralPath $path -Destination (Join-Path $bk (Split-Path $path -Leaf)) -Force
  [IO.File]::WriteAllText($path, ($t -replace "`n",$eol), (New-Object Text.UTF8Encoding($false)))
  Write-Host "[OK] $rel  sha256=$newSha"
}

$h_a = @'
// XInput button bits (the host packs PadState::buttons, which uses these).
namespace btn {
inline constexpr std::uint16_t DpadUp = 0x0001, DpadDown = 0x0002, DpadLeft = 0x0004, DpadRight = 0x0008;
inline constexpr std::uint16_t Start = 0x0010, Back = 0x0020, LeftThumb = 0x0040, RightThumb = 0x0080;
inline constexpr std::uint16_t LeftShoulder = 0x0100, RightShoulder = 0x0200;
inline constexpr std::uint16_t A = 0x1000, B = 0x2000, X = 0x4000, Y = 0x8000;
}  // namespace btn
'@

$h_n = @'
// Button bits as the HOST packs them: Tequila's PadState layout, NOT XInput.
// Source of truth: recompdev/tequila v0.8.2, crates/larp-hle/src/modules/gameinput.rs
//   MENU 0x1, VIEW 0x2, A 0x4, B 0x8, X 0x10, Y 0x20, UP 0x40, DOWN 0x80,
//   LEFT 0x100, RIGHT 0x200, LEFT_SHOULDER 0x400, RIGHT_SHOULDER 0x800,
//   LEFT_STICK 0x1000 (L3), RIGHT_STICK 0x2000 (R3), L2 0x4000, R2 0x8000.
namespace btn {
inline constexpr std::uint16_t Menu = 0x0001, View = 0x0002;
inline constexpr std::uint16_t A = 0x0004, B = 0x0008, X = 0x0010, Y = 0x0020;
inline constexpr std::uint16_t Up = 0x0040, Down = 0x0080, Left = 0x0100, Right = 0x0200;
inline constexpr std::uint16_t LeftShoulder = 0x0400, RightShoulder = 0x0800;
inline constexpr std::uint16_t LeftStick = 0x1000, RightStick = 0x2000;
inline constexpr std::uint16_t L2 = 0x4000, R2 = 0x8000;
}  // namespace btn
'@

$p_a = @'
        const bool l3 = pad.Down(coop::input::btn::LeftThumb);
'@

$p_n = @'
        const bool l3 = pad.Down(coop::input::btn::LeftStick);
'@

$d_a = @'
            std::snprintf(b, sizeof(b), "coop: P%d buttons=0x%04X (L3 bit=0x0040) stick=%.2f", i + 2,
'@

$d_n = @'
            std::snprintf(b, sizeof(b), "coop: P%d buttons=0x%04X (L3 bit=0x1000) stick=%.2f", i + 2,
'@


Patch-File 'plugin\src\input.hpp'   '85860f7586bf608cea5cb90c6b183eb7c603f4f24908884d95b0d8218810456d' @( ,@($h_a,$h_n) ) 'ea9d662ebb209be4e2ec35bee40dde2372f1f4c10c0609599b03906e982196ef'
Patch-File 'plugin\src\players.cpp' 'b6f8084d59810b98a39e87af21f51d9ee184c0aa440b941b9f497aa9181a0d0d' @( @($p_a,$p_n), @($d_a,$d_n) ) 'e92bfd950680a238331f21f2432452081362659551e9b0ef7b92d5080433a663'

Add-Content -LiteralPath (Join-Path $Project 'docs\KNOWN-ISSUES.md') -Encoding UTF8 -Value @"

## ROOT CAUSE - plugin read XInput button bits, host publishes Tequila bits
Verified in recompdev/tequila v0.8.2 gameinput.rs: MENU 0x1, VIEW 0x2, A 0x4, B 0x8,
X 0x10, Y 0x20, UP 0x40, DOWN 0x80, LEFT 0x100, RIGHT 0x200, LB 0x400, RB 0x800,
L3 0x1000, R3 0x2000, L2 0x4000, R2 0x8000. Our reader assumed XInput, so L3 was
0x0040 (= DPAD UP here) and never fired; the log showed every L3 press as 0x1000.
Fixed the whole table in input.hpp and pointed the gait at LEFT_STICK.
Rule for all future plugin input work: never assume a bit layout - read the host.
"@
Write-Host "Backup: $bk"
Write-Host 'NEXT: powershell -NoProfile -ExecutionPolicy Bypass -File "C:\Arshia\GTA VI Co-oP\scripts\build-plugin.ps1"'
