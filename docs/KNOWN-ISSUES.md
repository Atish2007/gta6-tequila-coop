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

## Trigger C - clone removal while streamed out (own plugin, step 2)
Crash right after Ctrl+8 when P1 had driven far from the clone. Step-2 RemoveSlot
claimed the ped as a mission entity and deleted it in the same tick with no
existence check / confirmation. Fixed by a deferred, confirmed removal queue
(TickCleanup): direct delete first, claim once on retry, DOES_ENTITY_EXIST
confirmation, bounded attempts, paused while SUSPENDED. Mirrors prior-art poll_removal.

## Trigger C (refined) - clone removal INSIDE AN INTERIOR
Controlled test: street+near delete = OK; house+near delete = CRASH (reproduced).
Differentiator is the interior, NOT distance. DELETE_PED without clearing the
clone's interior/ambient tasks leaves the game task thread writing through a freed
entity (null-write +0x2215c35, same game function as the transition crash). Fix:
clear tasks before delete, once per removal, guarded by native_exists.

## Trigger C (final) - force DELETE_PED on a referenced clone
Task-clearing alone did NOT stop the indoor removal crash (same null-write at
larp-image+0x2215c35). The clone is created by the trainer's pinned spawn task;
force-deleting it while that script instance still references it corrupts the
game's entity teardown. Fix: safe ownership release (removal script-context +
clear tasks + SET_ENTITY_AS_NO_LONGER_NEEDED), no mission claim, no force delete.
Limitation: an indoor clone may linger briefly as an ambient ped until the game
streams it out; it is no longer a co-op player. Hard deletion deferred to a later
hardening step with the full ownership/context machinery.

## Finding - fiber tick rate is NOT frame rate
Measured: our plugin fiber ran ~400 passes/s (300 perf ticks per ~750 ms) while
the game rendered ~52 fps. wait(0) resumes on every scheduler pass. Consequence:
the attempt-count removal timeout (20 ticks) fired in <0.3 s and burst engine
calls; the released clone was untracked immediately and wandered as ambient AI.
Rule for all future plugin code: count TIME (ms), never ticks. Fixed by wait(16)
(~60 Hz logic) + time-based removal cadence (250/500/1000 ms, 20 s honest timeout,
spaced claim+delete escalation after a safe ownership release).

## Issue 2 - early spawn never completed (FIXED)
The stability gate required 60 s of CONTINUOUS gameplay visibility and reset on
every brief fade. Normal play fades (interiors/missions/camera) kept restarting
the clock, so an early Ctrl+7 request never reached 60 s. Fix: monotonic clock
from the first visible frame; brief fades no longer reset it (fsm.cpp + test).
Late requests worked because the world was already IDLE/stable.

## Issue 1 - clone removal never confirmed (root cause + fix)
shvi.log shows the clone is created by game script instance 7 (reg 5B5EEFFE, the
story script): a MISSION ped owned by another script. DELETE_PED from our fiber is
ignored for it, so removal timed out. Fix mirrors story_probe poll_removal: gate on
VI_COOP_REQUEST_PED_REMOVAL_CONTEXT (armed), read IS_ENTITY_A_MISSION_ENTITY +
DOES_ENTITY_BELONG_TO_THIS_SCRIPT, wait while mission-owned-elsewhere, else prepare
tasks + claim (non-mission/non-owned only) + DELETE_PED, time-spaced. Diagnostic line
'coop: removal diag context=.. mission=.. owner=..' added for evidence. If context=0
the core lacks the removal bridge and a core patch is the next step.

## RESOLUTION STATUS (2026-12-31) - own plugin (gta6_coop)
- Trigger A (early spawn <60 s): RESOLVED. Monotonic stability clock from first
  visible frame; brief fades no longer reset it; queued requests auto-build.
- Trigger B (P1 death/respawn race): RESOLVED. Explicit FSM suspend/reunite.
- Trigger C (clone removal crash / wander / timeout): RESOLVED. Removal now mirrors
  story_probe poll_removal: gate on VI_COOP_REQUEST_PED_REMOVAL_CONTEXT, read
  mission+owner, wait while mission-owned-elsewhere, else prepare tasks + claim
  (non-mission/non-owned only) + DELETE_PED, time-spaced (250/500/1000 ms).
  Verified indoors + outdoors, near + far: 3/3 confirmed, EXIT 0, no new crash.
- Remaining (non-blocking, deferred to hardening): overlay_warp_late / recreate
  (display-mode change) still pre-existing; avoid Alt+Enter in probes.
