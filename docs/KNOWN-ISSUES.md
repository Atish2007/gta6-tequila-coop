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

## STEP 3a - per-player input (scope and limits)
Clones are driven from their own pad through the host bridge; P1 is isolated by
the HOST to the route we write (Ctrl+1 keyboard, Ctrl+2..5 controller 1..4,
Ctrl+6 host default). On-foot only: a clone in a vehicle is skipped (vehicle
control is a later step). Movement uses the prior art's task path (4.5 m navmesh
target, desired heading + move blend, refresh thresholds 0.22 rad / 35 ms / 340 ms).
The camera basis sign is CHECKED against (player - camera), not assumed.
All clone tasks are gated on FSM ACTIVE, so transitions issue nothing.

## Gait (walk / run / sprint) - fixed mapping and analog band
Prior art maps sprint to A or L3 (story_probe.cpp:1766) and normalises the ped
move rate (:7386). Our first cut had A = jump, sprint on L3 only, and a flat pace
curve that reached run at 43% stick, so clones only ever ran. Now A held = sprint,
X = jump, LB = slow walk, lower 55% of the stick = analog walk, upper = run.
Move-blend cap is raised to 3.0 only while sprint is held (guarded by
native_exists). A "coop: P<n> gait=... pace=... stick=..." line is logged on every
gait change for evidence. Camera-relative movement is BY DESIGN until the shared
camera lands in step 4.

## Gait input - L3 edge was swallowed (fixed)
The rising edge was consumed every tick but only used inside the stick-pushed
branch, so an L3 tap while standing still never changed the gait (log showed only
gait=walk). Now latched outside the movement test. Cycle corrected to the game's:
walk -> run -> sprint -> run -> sprint; only standing still returns to walk.
A raw-button diagnostic ("coop: P<n> buttons=0x....") is logged on every change so
a missing L3 bit from the host/remapper can be proven rather than guessed.

## ROOT CAUSE - plugin read XInput button bits, host publishes Tequila bits
Verified in recompdev/tequila v0.8.2 gameinput.rs: MENU 0x1, VIEW 0x2, A 0x4, B 0x8,
X 0x10, Y 0x20, UP 0x40, DOWN 0x80, LEFT 0x100, RIGHT 0x200, LB 0x400, RB 0x800,
L3 0x1000, R3 0x2000, L2 0x4000, R2 0x8000. Our reader assumed XInput, so L3 was
0x0040 (= DPAD UP here) and never fired; the log showed every L3 press as 0x1000.
Fixed the whole table in input.hpp and pointed the gait at LEFT_STICK.
Rule for all future plugin input work: never assume a bit layout - read the host.

## Locomotion - short target + task re-issue killed sprint and caused stutter
The gait logic was correct (log: gait=sprint pace=3.00) but the walk task used a
4.5 m navmesh target re-issued every <=340 ms. The ped arrived and braked repeatedly
and each re-issue restarted the sprint ramp, so sprint never built and movement
stuttered/stopped. TASK_GO_STRAIGHT_TO_COORD on sharp turns also ignored the navmesh
and snapped direction. Fixed: long reach (18/26/34 m by gait), re-issue only on a
>0.35 rad turn / gait change / 1.5 s keep-alive, continuous steering via
SET_PED_DESIRED_HEADING, straight-walk branch removed, 220 ms stop hysteresis.
Input page pointer is now retried; a transient seqlock miss is not "unavailable".

## ROOT CAUSE - camera rotation is RADIANS, we converted twice
GET_GAMEPLAY_CAM_ROT returns radians in build 1794606036 (prior art:
story_probe.cpp:984 wrap_rad(gameplayRotRad.z) and :1088 float yaw = rotRad.z, used
directly in sin/cos). Our basis multiplied by pi/180 again, so yaw collapsed to ~0
and forward was pinned to world +Y irrespective of the camera - wrong stick
directions. Fixed to use rot.z directly; the (player - camera) sign check remains
and also covers look-behind. A 1 Hz "cam yaw=..rad fwd=(..)" log makes it observable.
Rule: units are part of the contract - read them from proven code, never assume.

## Locomotion - long navmesh targets projected inside obstacles (fixed)
story_probe.cpp:7414 keeps the walk target at 4.5 m so it stays on the LOCAL navmesh.
Our 18/26/34 m targets landed inside buildings: the ped faced the direction but could
not path (stood turning on left, detoured diagonally on right). Restored 4.5 m plus the
prior-art refresh thresholds (:4021) and the >1.2 rad straight-walk reversal. The earlier
stutter came from the ANALOG pace re-issuing the task every 35 ms, not from the short
target; with the discrete gait the pace is constant and the thresholds are safe.
New 1 Hz evidence line: "move want=(dx,dy) did=(dx,dy) hdg=.. pace=.." distinguishes a
blocked path (did~0) from a wrong basis (did in another direction).

## Menu never appeared - rebuilt Menu starts closed (fixed)
Render() rebuilds shvi::ui::Menu each frame for live labels; the constructor starts
CLOSED, so the F8 frame drew nothing and the next tick saw IsOpen()==false. Fix:
SetOpen(true) after every rebuild. F8 is debounced 250 ms (key repeat = extra downs).
Evidence logs added: "coop menu: F8 received", "open"/"closed", draw-native binding.

## Trigger D - sprint crash, read 0xFFFFFFFFFFFFFFFF on the game task thread
New signature at larp-image+0x1391a83 (read -1), stack base +0x2215eca (task thread),
during frantic sprint + sharp turns + rapid L3. Strongest match: the straight-walk
task's timeBeforeTeleport=-1. Removed TASK_GO_STRAIGHT_TO_COORD entirely (always the
navmesh task) and added a 110 ms hard floor on movement-task re-issue. Steering stays
with SET_PED_DESIRED_HEADING. Needs a sprint stress re-test to confirm.

## STEP 3c - device management in the menu
P1 device list is built from the live connected mask (no phantom options). Each
live clone registers a menu row with Auto/fixed pad choice; the override wins while
its pad is connected and free. Identification: wiggling a stick marks its row
[active] for 1.5 s. Real device NAMES are deferred: the host assigns bridge slots
dynamically (verified in patches/tequila-0.8.2-coop.patch, CoopSlots::sample), so a
plugin-side name table would be a guess; names arrive with a host page v2 carrying
per-slot identity.

## RETRACTION 2027-01-01 - the "missing third pad" was not a bug
Earlier notes claimed only 2 of 3 physical pads reached the host. WRONG: the third
pad was simply not plugged in during those tests. Verified: XInput, Windows PnP and
the plugin mask all agreed. No host/enumeration defect exists. Lesson: rule out the
simplest explanation (ask the operator) before diagnosing a stack.

## STEP 3d - per-player cards (menu architecture)
Each live clone owns a submenu page (Health / Using / Bring to me / Remove THIS
player / Device). Removing one specific player while the others stay is now
possible; the engine layer was already per-index. Future per-player features
(inventory, outfit, character swap incl. story characters AND ambient NPCs) are
rows inside the same card, so the menu shape does not change again.
Still missing for full independence: per-clone lifecycle substate (a clone that
dies is untracked by the global REUNITING path) - planned as step 3e.

## STEP 3e - always-present player cards + per-slot create
Four player rows (P1..P4) exist permanently; each opens its own card with device
choice and actions. Create is per-slot via Fsm::RequestPlayer(int) (wantSlot_ hint,
StartSpawn prefers it), so P3 can be created while P2 is absent. Fsm::slotState(i)
exposes empty/creating/live for the card. Queued targeted requests are never lost:
the last hint spawns first, the rest fall back to the lowest free slot.
FSM tests: 170 checks (added targeted-slot create).
