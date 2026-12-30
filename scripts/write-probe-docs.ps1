# write-probe-docs.ps1 -- persist the crash findings + probe operating protocol.
$ErrorActionPreference = 'Stop'
$Project = 'C:\Arshia\GTA VI Co-oP'
$docs = Join-Path $Project 'docs'
New-Item -ItemType Directory -Force -Path $docs | Out-Null

@'
# KNOWN ISSUES — probe phase (2026-12-30)
Crashes live in GAME code (larp-image), triggered by the PRIOR-ART probe plugin's
clone lifecycle, NOT by our host/core/input bridge (R0: 10 min clean, no clones).

## Trigger A — early spawn
Spawn <60s after gameplay visible (observed 36–39s in both original crashes)
→ latent corruption → crash within minutes. Mitigation: wait ≥60s + walk/drive
before creating clones. NOT a fix.

## Trigger B — protagonist transition race
R1: P1 killed while P2 far; plugin logged "waiting for gameplay after protagonist
transition"; crash ~23s later (write 0x0 @ larp-image+0x2215c35, shallow thread
stack) BEFORE auto-reunite ran. R2: auto-reunite completed twice → no crash,
camera on/off both fine. ⇒ clone tasks/state not suspended across respawn.

## Design requirements for OUR plugin (eliminates both by construction)
- Explicit state machine: WAIT_WORLD_STABLE → SPAWN → ACTIVE →
  SUSPEND_ON_TRANSITION → REUNITE → ACTIVE.
- Gate spawn on world stability (time + player actions), not a bare timer.
- On P1 death/teleport: suspend clone tasks + camera + ammo assist immediately;
  reunite only after gameplay is visible again; resume atomically.
- Never hold pinned tasks across a protagonist transition.
'@ | Set-Content -LiteralPath (Join-Path $docs 'KNOWN-ISSUES.md') -Encoding UTF8

@'
# PROBE OPERATING PROTOCOL (prior-art story_probe, isolated run only)
1. TrueKeys stays disabled (.bak). No Alt+Enter / display-mode changes (recreate limit).
2. Enter Story Mode; walk + drive ≥60s BEFORE creating any clone.
3. After P1 death/respawn: bring/reunite clones to P1 immediately; avoid walking
   far with clones unreunited.
4. Keep probe sessions short; capture logs after each (repro-capture.ps1).
5. These are WORKAROUNDS for probe limitations; the product plugin removes them
   via its state machine (see KNOWN-ISSUES.md).
'@ | Set-Content -LiteralPath (Join-Path $docs 'PROBE-PROTOCOL.md') -Encoding UTF8

$v = Join-Path $docs 'VERIFY.md'
$marker = 'PROBE CRASH ROOT-CAUSE'
if (-not (Test-Path $v) -or -not (Select-String -LiteralPath $v -SimpleMatch $marker -Quiet)) {
    Add-Content -LiteralPath $v -Encoding UTF8 -Value @"

## PROBE CRASH ROOT-CAUSE — 2026-12-30 (repro matrix R0/R1/R2)
- R0 (no clones, 10 min): clean. R1 (late spawn, P1 killed, P2 far): +1 crash
  (write 0x0 @ larp-image+0x2215c35) during protagonist transition, pre-reunion.
- R2 (late spawn, 2× P1 killed, auto-reunite completed, camera on/off): clean.
- Original 2 crashes: early spawn (36–39s). Two triggers, one root theme:
  probe clone lifecycle unsynchronized with world/player transitions.
- Our infrastructure (host/core/overlay/input bridge) exonerated by R0+R2.
- Docs: KNOWN-ISSUES.md, PROBE-PROTOCOL.md. Next: own plugin with explicit FSM.
"@
}
Write-Host '[OK] KNOWN-ISSUES.md + PROBE-PROTOCOL.md written; VERIFY.md updated.'