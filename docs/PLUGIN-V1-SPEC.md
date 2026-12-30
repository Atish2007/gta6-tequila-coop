# PLUGIN V1 SPEC — our own co-op plugin (product, not probe)
Status: APPROVED FOR IMPLEMENTATION (2026-12-30). Owner: Arshia. Architect: assistant.
Supersedes the prior-art story_probe for product purposes. The probe remains only
as a compatibility reference. License: GPL-3.0-or-later (matches SDK + upstream).

## 0) Why this exists (evidence-driven)
docs/KNOWN-ISSUES.md proved two crash triggers in the prior-art probe:
  A) clone spawn <60s after gameplay visible -> latent corruption -> crash in minutes
  B) P1 death/respawn while clones far and NOT yet reunited -> race -> write-0 crash
Both are lifecycle bugs, not rendering/input bugs. V1 removes them BY CONSTRUCTION
with an explicit state machine. Everything else (host, core, overlay, input bridge)
is already verified in-game (docs/VERIFY.md M1/M2).

## 1) Scope
V1 GOALS (and nothing else):
- 2..4 local players in story mode: P1 = protagonist, P2..P4 = clones.
- Explicit FSM gating every clone/camera/task action (section 3).
- Minimal menu (F8): create/remove P2..P4, per-player device assignment
  (via the existing host input bridge), dynamic camera toggle, reunite now.
- Health bars + player tags via the shared draw list (already in core).
- Logging sufficient to replay any crash from the log alone.
V1 NON-GOALS (explicitly deferred): weapons/ammo assist, phone overlay, NPC
appearance, vehicles boarding logic beyond native behavior, PvP, save integration,
split-screen. Do not add code paths for these; leave clean seams instead.

## 2) Platform contract (already built, do not re-implement)
- SDK: ScriptHook VI ABI 1.8 (sdk/include/shvi/shvi.h). Entry: shvi_plugin_load.
  Script fiber via script_register + shvi wait; natives via native_init/push/call.
- Engine calls provided by OUR core build (probe cmake integration):
  VI_COOP_SCENE_CAMERA(view*, rendered*) -> int (kCoopViewApplied=1)
  VI_COOP_SCENE_CAMERA_MOVING(view*) -> int
  VI_COOP_REQUEST_PED_OWNER (spawn path), phone/spawn bridges exist but are
  OUT OF SCOPE for V1 except the spawn path we already verified.
- Camera view struct: CoopCameraView { float pose[4][4]; float fov; float vel[3]; }
  rows = right, forward, up, position (world space). Publish(nullptr) releases.
- Input bridge: 96-byte page @ 0x5A52434F0000, magic 0x504F4F43, version 1,
  seqlock; routes 0=legacy 1=Keyboard 2=Muted 3..6=Controller1..4. The HOST owns
  isolation; the plugin only reads raw pads and writes route/cameraRoute.
  Reuse probe/coop_input_bridge.{h,cpp} VERBATIM (GPL, attribute in PROVENANCE).
- Menu shortcut: F8 (host already yields it when TEQUILA_COOP=1).
  Controller shortcut LB+DpadLeft also acceptable via raw pad reads.

## 3) The FSM (heart of V1)
States: BOOT -> WAIT_WORLD_STABLE -> IDLE -> SPAWNING -> ACTIVE
        ACTIVE -> SUSPENDED (on transition) -> REUNITING -> ACTIVE
        any -> SHUTDOWN (guard latched / plugin unload)
Rules (each is an acceptance test in section 6):
R1 WAIT_WORLD_STABLE: enter when game-ready gate open AND gameplay visible.
    Stability = visible continuously >= 60s AND >= 2 "world actions" observed
    (on-foot movement > 20m OR entered/exited a vehicle OR drove > 100m).
    Spawn requests before stability are QUEUED with a visible countdown, never
    silently dropped, never executed early. (Kills trigger A.)
R2 SPAWNING: one clone at a time; request -> pinned task confirm -> READY.
    Timeout 10s -> clean retry (max 3) -> report failure in menu; no partial state.
    Never spawn while a transition is detected (R4) even if stable.
R3 ACTIVE: per-tick work budget <= 0.5ms with 4 players (measure, log every 300
    ticks like core does). Walk/task refresh only for clones that need it.
R4 Transition detection (any of): player ped handle changed; IS_PLAYER_DEAD or
    fatal injury; screen fading (GET_SCREEN_FADED_OUT etc.); gameplay visibility
    lost; teleport detected (position delta > 250m in one tick).
    On detection: IMMEDIATELY (same tick): stop issuing clone tasks, release
    camera (Publish(nullptr)), freeze menu actions, mark SUSPENDED.
    (Kills trigger B: nothing of ours touches the world during transition.)
R5 REUNITING: only after gameplay visible again AND new ped stable >= 3s:
    teleport each clone near P1 (formation offsets), re-verify pinned tasks,
    re-publish camera if it was on, resume ACTIVE. Auto-reunite is DEFAULT ON.
    Manual "Reunite now" menu action allowed only in ACTIVE/SUSPENDED-visible.
R6 SHUTDOWN: on guard latch or unload: stop tasks, Publish(nullptr), route=Legacy,
    remove draws. Idempotent, safe from any state.
Invariant I1: NO engine call that mutates clones/camera may execute outside
    {SPAWNING, ACTIVE, REUNITING}. Enforce with a single Gate() helper — every
    mutating call site goes through it. This is the architectural fix.
Invariant I2: all FSM transitions logged with reason + tick + state names.

## 4) Module layout (new directory: plugin/ in OUR repo)
  plugin/CMakeLists.txt        — builds gta6_coop.asi against SHVI_SOURCE_DIR
  plugin/src/main.cpp          — entry, API table, fiber, tick wiring, shutdown
  plugin/src/fsm.hpp/.cpp      — states, Gate(), transition detector, stability
  plugin/src/players.hpp/.cpp  — clone registry, spawn/remove, reunion, tasks
  plugin/src/camera.hpp/.cpp   — shared pose computation + publish (dynamic cam)
  plugin/src/menu.hpp/.cpp     — F8 menu on shared draw list, input via raw pads
  plugin/src/input.hpp/.cpp    — wraps coop_input_bridge (verbatim files vendored
                                 under plugin/src/bridge/ with attribution)
  plugin/src/log.hpp           — SHVI_LOG wrappers, rate limits, perf counters
  plugin/tests/fsm_tests.cpp   — host-side unit tests of FSM logic (no game):
                                 fake clock + fake world interface; ALL R1..R6
                                 covered as deterministic tests.
Design constraint: fsm.cpp must NOT include game headers directly; it talks to
an IWorld interface (implemented in players.cpp/main.cpp). This makes the crash-
critical logic unit-testable in CI without the game. THIS IS NON-NEGOTIABLE.

## 5) Logging & safety
- Every native call failure path logged once per condition (no per-frame spam).
- Perf line every 300 ticks: fsm state, players, tick_us mean/peak.
- All strings ASCII; log file = core's shvi.log via api->log.
- No allocations in the per-tick hot path beyond fixed-capacity arrays (4 players).
- SEH is the core's job; plugin must still validate every handle before use.

## 6) Acceptance tests (CI + in-game)
CI (no game): fsm_tests covering R1..R6 + I1 (Gate refuses calls in wrong states),
  stability counters, transition detector edge cases (fade without death,
  teleport without fade, rapid double transitions).
In-game probe protocol v2 (extends docs/PROBE-PROTOCOL.md):
  T1 = old R0: no clones, 10 min -> clean exit.
  T2 = old trigger A: request spawn at t+20s -> menu shows countdown, spawn
       happens only after stability; 10 min play -> clean.
  T3 = old trigger B: kill P1 with clones far, 5 times in a row -> auto-suspend,
       auto-reunite, zero crashes; log shows SUSPENDED->REUNITING->ACTIVE x5.
  T4 = device assignment: P1=Controller1 then Keyboard; other pads never move P1.
  T5 = 4 players, 15 min mixed walk/drive/shoot -> exit 0, crashes.log unchanged.
Perf gate: tick mean <= 500us with 4 players on Arshia's PC (i9-14900K).

## 7) Delivery order (one module per step, bulk via verified transfer)
  Step 1: CMakeLists + log.hpp + fsm (with tests) — CI green before anything else.
  Step 2: main.cpp + players (spawn/remove/reunion) — in-game T2.
  Step 3: input + menu — in-game T4.
  Step 4: camera — in-game T3/T5.
After each step: commit+push; CI must be green; probe evidence appended to VERIFY.
