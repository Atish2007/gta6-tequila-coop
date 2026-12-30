# KNOWN ISSUES â€” probe phase (2026-12-30)
Crashes live in GAME code (larp-image), triggered by the PRIOR-ART probe plugin's
clone lifecycle, NOT by our host/core/input bridge (R0: 10 min clean, no clones).

## Trigger A â€” early spawn
Spawn <60s after gameplay visible (observed 36â€“39s in both original crashes)
â†’ latent corruption â†’ crash within minutes. Mitigation: wait â‰¥60s + walk/drive
before creating clones. NOT a fix.

## Trigger B â€” protagonist transition race
R1: P1 killed while P2 far; plugin logged "waiting for gameplay after protagonist
transition"; crash ~23s later (write 0x0 @ larp-image+0x2215c35, shallow thread
stack) BEFORE auto-reunite ran. R2: auto-reunite completed twice â†’ no crash,
camera on/off both fine. â‡’ clone tasks/state not suspended across respawn.

## Design requirements for OUR plugin (eliminates both by construction)
- Explicit state machine: WAIT_WORLD_STABLE â†’ SPAWN â†’ ACTIVE â†’
  SUSPEND_ON_TRANSITION â†’ REUNITE â†’ ACTIVE.
- Gate spawn on world stability (time + player actions), not a bare timer.
- On P1 death/teleport: suspend clone tasks + camera + ammo assist immediately;
  reunite only after gameplay is visible again; resume atomically.
- Never hold pinned tasks across a protagonist transition.
