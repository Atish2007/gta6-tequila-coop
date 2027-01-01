\# VERIFY.md — M0 reconnaissance (assumptions vs evidence)



Project: 2–4 player local co-op for GTA VI Story Mode on Tequila 0.8.2.

Method: every row cites a real source identifier, command output, or log line.

Statuses: VERIFIED / PARTIAL / DEFERRED / OPEN. No row is accepted on reading alone.

Exact line numbers are pinned from the local checkout during patch authoring

(file + symbol are given here; the clone is at the pinned commit).



\## Pins

| Item | Value |

|---|---|

| Tequila | v0.8.2, commit dc9231d5cbbde13a357e1c938f038ff3d7272c9a |

| 4PlayersCoop | v2.2.0, tag object 6f416595c1d8c60c11b0e86c5e2a4f5a8fe6a827 -> commit f06cb2af4003440e894d5a10c1f9ad213c6f58e5 |

| Rust | 1.98.1 (rust-toolchain.toml: channel="1.98.1", target x86\_64-pc-windows-msvc, components rustfmt+clippy, profile minimal) |

| DXC | v1.8.2407, dxc\_2024\_07\_31.zip SHA256 E2627F004F0F9424D8C71EA1314D04F38C5A5096884AE9217F1F18BD320267B5 |

| Game | build 1.0.2.1, PE timestamp 1794606036 (2026-11-13 21:40:36 UTC); image blake3 b99f876b74d4a77f03af5f878223b27bd647b5c35a79d5decd9f716504239e93 (Tequila native\_actions::BUILD) |

| Game exe | C:\\Games\\GTA VI\\Grand Theft Auto VI\\game\_scarlett\_master.exe, 120181760 bytes, SHA256 E95020B2FA4A721DB3DF59FDECF75621730AC559D8835252F6C3B658D5A08993 |

| Native table | 4PlayersCoop runtime/shvi/natives/1794606036.json (1250459 bytes), NativeDB CC-BY-4.0 |



\## M0 questions

\### 1.a Mod load order vs host hooks — VERIFIED

Evidence: apps/larp/src/mods.rs (module doc, EARLY\_PROXIES, plan\_folders, load\_deferred\_with);

apps/larp/src/run.rs comment "Title image mapping, TLS rewrites, import binding, and all Tequila

hooks are complete while no title thread runs yet. Load deferred native mods and plugin hosts now",

then deferred\_mods.load(), then spawn\_main.

Observation: Classic = early proxies before image map; everything else AFTER all host hooks,

immediately before the title main thread. Native = mods before host hooks (docs/mods.md).

Implication: a pure ASI cannot precede host hooks in Classic.



\### 1.b Gamepad read/merge; per-device samples before merge — VERIFIED

Evidence: crates/larp-hle/src/modules/gameinput.rs — poll() samples source.pad(slot) for each of

PADS slots; select\_host\_pads merges; State::poll publishes ONE pad:

self.update(devices, PAD, Some(Value::Pad(with\_keys(pad, \&typed)))). host::Host::pad(slot) uses

XInputGetState per slot; PlayStation HID separate. module() exports gameinput.dll ordinal #1

GameInputCreate; DEVICE vtable set\_rumble returns early unless device.index == PAD.

Implication: per-device samples exist BELOW the merge; the game only sees the merged PAD.

Multi-player routing must happen in the host before the merge.



\### 1.c "Input mod's virtual pad claims the player slot" — PARTIAL

Evidence: gameinput/script.rs Scripted::apply\_script forces slot 0 Some(...) unconditionally;

wrap() gated by env LARP\_INPUT\_SCRIPT; log "input script: played on pad slot 0, which is connected

from now on". gameinput.rs HOST\_PAD\_USED disables keyboard fallback once a pad is used.

Observation: the sanctioned injection is a SINGLE-slot (slot 0), file-driven harness ("runs nobody

plays"), not a mod-facing multi-device API. No general multi-pad registration found in the excerpts read.

Implication: does NOT remove the host input patch for 2–4 players. OPEN: pin the exact 0.8.1

mod-virtual-pad path (likely TrueKeys / native\_input stand-in) during patch design; it may shrink

the input patch but cannot replace per-device routing.



\### 1.d Scene camera ownership + hooks — VERIFIED

Evidence: apps/larp/src/hooks.rs first\_person() "Detours the title's camera selector" (F7/settings);

run.rs installs crate::hooks::camera\_source (frame-gen camera), larp\_hle::viewwatch::install,

hooks::turn\_limit (camera turn clamp), hooks::aim\_vignette.

Implication: host owns the camera selector + several camera hooks. The plugin's shared camera needs

the host to yield its first\_person override while co-op is active (matches prior art).



\### 1.e Native/script entry points from a mod — VERIFIED (mechanism); ABI choice = ADR-0002

Evidence: crates/larp-hle/src/native\_actions.rs — BUILD const (blake3 above); verified RVAs +

prologues (INPUT\_UPDATE 0x02232ff0, SUBSCRIBE 0x041c9310, GAME\_ALLOC 0x04d9c140, MAPPING\_CTOR

0x01405630, KBM\_SET\_SOURCE 0x00a75a50, ...); install\_for() gates on blake3==BUILD and prologue

bytes, then callhook::hook\_entry(base+INPUT\_UPDATE,...); game functions called via

std::mem::transmute(base+RVA) into extern "win64" fn; log "native actions: hooked input update".

Observation: this is a HOST-level bridge inside larp-hle. Tequila ships NO ScriptHook VI ABI.

Implication: our plugin needs either a SHVI-compatible core we provide, or a direct native bridge

using the per-build table. Decision deferred to ADR-0002.

\- VERIFIED (2026-12-29, probe-20261229-1255): core loads under Tequila (hosted start),

&#x20; native table 6827 bound, plugin loads, camera hooks install, first tick + game-ready OK,

&#x20; exit 0, crashes.log empty. Overlay starvation PROVEN: host vtable watcher 52.3 present/s

&#x20; while core export hook submitted=0 idle=0. Fix: vtable hook (Present+Present1) in our core build.



\### 1.f Native/offset table for build 1.0.2.1 — VERIFIED

Evidence: 4PlayersCoop runtime/shvi/natives/1794606036.json present at f06cb2af (tree API);

Tequila native\_actions::BUILD blake3 for 1.0.2.1; local recon game\_pe.match=true (PE 1794606036).

Implication: two independent identifiers agree on our build. RVAs are image-relative (valid under

Tequila's mapping). Table source NativeDB requires CC-BY-4.0 attribution in THIRD\_PARTY\_NOTICES.md.



\### 1.g Engine renders >1 scene camera per frame — DEFERRED (M1 spike)

Evidence: none yet; not decidable by reading alone.

Implication: time-boxed M1 spike; write docs/ADR-split-screen.md before promising split-screen.

Biggest technical risk (brief §4.4.6).



\### 1.h Job-system hooks with mods — VERIFIED (rules) / DEFERRED (cost)

Evidence: mods.rs quiet\_job\_hooks (JOB\_HOOKS, JOB\_HOOK\_PARENTS, named\_job\_hooks);

LARP\_MODS\_KEEP\_JOB\_HOOKS, LARP\_MODS\_DISABLE\_JOB\_HOOKS; docs/mods.md.

Observation: Classic turns unset job hooks off while any mod loads; per-hook var keeps that one.

Implication: measure a 4-player session with/without them in the M5 soak; cost unmeasured.



\## Environment (local recon, 2026-12-29)

\- E1 Game build PE match — VERIFIED (recon summary.json game\_pe.match=true; exe SHA256 above).

\- E2 Tequila 0.8.2 portable, Classic (tequila.json Native=false), outside game folder — VERIFIED.

\- E3 Stock builds from pinned source — VERIFIED build success (build-stock.log "Finished ... 6m 44s");

&#x20; exe SHA256 pending capture (command sent to owner).

\- E4 Controllers: 3 physical PlayStation pads + DS4Windows virtual Xbox bus — VERIFIED (recon

&#x20; controllers.txt + owner). Exact PS4/PS5 model read from HID VID:PID at M1. DS4Windows must be

&#x20; fully exited during co-op tests (duplicate-pad problem, brief §4.2.3).

\- E5 TrueKeys v0.6.3 in game folder via Launcher do Rafa; Tequila yields input to it — VERIFIED

&#x20; (recon truekeys files + run.rs yield\_to\_truekeys / "found in the game's folder"). Must be disabled

&#x20; for co-op input tests; our project never writes the game folder.

\- E6 Tools — VERIFIED: Rust 1.98.1 (auto-installed), CMake 4.5.2, LLVM/clang 23.1.7, DXC 1.8.2407,

&#x20; MSVC BuildTools 18, Windows SDK 10.0.26100, Node 24.18, git 2.54.

\- E7 Build method — VERIFIED: LTO via CARGO\_PROFILE\_RELEASE\_LTO=fat + CODEGEN\_UNITS=1, RUSTFLAGS

&#x20; only target-cpu (Cargo.toml \[profile.release] lto="fat"; scripts/build-release.ps1). Putting

&#x20; -C lto in RUSTFLAGS fails (embed-bitcode=no conflict on build scripts). Recorded for BUILD.md.



\## Open items

1.c exact mod-virtual-pad path; 1.g split-screen spike (M1); 1.h job-hook cost (M5);

ADR-0002 native-call ABI; exact source line numbers; baseline exe SHA256; 8 GB-card path (separate tester).


## M1-INFRA VERIFIED - 2026-12-29 (co-op menu rendered in-game under Tequila)
- Host: tequila-coop.exe sha256 8E69ED1CC2F35C409E9BECAA1D4C2C2AE307BC431C8F5D67DE2FD00FFC6C95DF (patches/tequila-0.8.2-coop.patch, 4 hunks; stock path unchanged when TEQUILA_COOP unset).
- Core: shvi_core.dll sha256 2CA2B33326795F7266D4F0DF539D3C00C977C483A1B3D1A6B95EB7ADAE3A4C2A - built by us from 4PlayersCoop-v2.1.0-Corresponding-Source.zip
  (sha256 4bd66043...cf31) + patches/shvi-overlay-vtable-*.patch (vtable hook on the created chain).
- Gate: pristine upstream overlay WARP tests on this PC 0/11; patched 9/11; NO new failures.
  Pre-existing limitations (also fail on pristine): overlay_warp_late (chain created before Install;
  not on our hosted-start path), overlay_warp_recreate (chain takeover on display-mode change;
  MUST be fixed before any public release; avoid Alt+Enter/display toggles in probes).
- Runtime proof (reports/probe-20261229-133118): "overlay: vtable ... patched (Present, Present1,
  ResizeBuffers1)"; submitted ~1300 per ~10s window, idle=0, mean ~118us/present, script ~480us/tick;
  exit 0; crashes.log bytes: 0; menu opened on screen via LB+DpadLeft (user report).
- Last perf line: [13:39:38.152] coop perf: overlay submitted=1232 idle=0 mean_us=119.1 session_peak_us=445773 script samples=300 mean_us=471.8 peak_us=8286
- Environment notes: TrueKeys disabled via .bak renames (reversible); frame_generation=off in the
  isolated run profile; LARP_SHOWN_TIMES unset in this run (watcher-off verdict line is expected).

## PROBE CRASH ROOT-CAUSE â€” 2026-12-30 (repro matrix R0/R1/R2)
- R0 (no clones, 10 min): clean. R1 (late spawn, P1 killed, P2 far): +1 crash
  (write 0x0 @ larp-image+0x2215c35) during protagonist transition, pre-reunion.
- R2 (late spawn, 2Ã— P1 killed, auto-reunite completed, camera on/off): clean.
- Original 2 crashes: early spawn (36â€“39s). Two triggers, one root theme:
  probe clone lifecycle unsynchronized with world/player transitions.
- Our infrastructure (host/core/overlay/input bridge) exonerated by R0+R2.
- Docs: KNOWN-ISSUES.md, PROBE-PROTOCOL.md. Next: own plugin with explicit FSM.

## M2-INPUT-BRIDGE VERIFIED - 2026-12-30
- Host sha256 D77353A1696B09574F27E55BE8382C7A6BEA79A355A5555CE7D20BC08B66C5F0 : 7-file patch adds the 96-byte shared input page,
  CoopSlots routing, P1 isolation + device assignment, rumble targeting,
  mnk gates, F8 released. cargo test -p larp-hle --lib coop passed pre-deploy.
- User-confirmed in-game: P1 device selectable; other devices no longer leak into P1.
- Core sha256 2CA2B33326795F7266D4F0DF539D3C00C977C483A1B3D1A6B95EB7ADAE3A4C2A (vtable overlay fix, 9/11 WARP vs pristine 0/11).
- Crash root-cause of the PRIOR-ART probe documented (KNOWN-ISSUES.md,
  PROBE-PROTOCOL.md); repro matrix R0/R1/R2 captured under reports/repro-*.
- Worktree changes committed on branch coop/m1-host-input.

## M3-LIFECYCLE VERIFIED - 2026-12-31 (own plugin: spawn/remove/reunion all clean)
- gta6_coop.asi sha256 C1A7C18CC3E135721F853D0EAFF71FDE4AC64C5F8D6217A4DFBDA71D5F716A30 (host D77353A1696B09574F27E55BE8382C7A6BEA79A355A5555CE7D20BC08B66C5F0, core 2CA2B33326795F7266D4F0DF539D3C00C977C483A1B3D1A6B95EB7ADAE3A4C2A unchanged).
- reports/own-20261231-093600: EXIT 0 after 597 s; crashes.log gained NO new block
  (last crash 2026-12-30 14:24, pre-session). Three removal cycles, each confirmed
  in ~1 s: diag context=1 mission=1 owner=1 -> the core's removal script-context
  arms a tick under the owning instance, so DELETE_PED is accepted.
- Trigger A (early spawn): fixed - monotonic stability clock; queued request auto-built.
- Trigger B (P1 death/respawn): VERIFIED on the final build C1A7C18C.
  reports/own-20261231-100133 (EXIT 0 after 452 s, no new crashes.log block):
  two death->respawn cycles while P2 was far away, each completing
  ACTIVE -> SUSPENDED (player died) -> REUNITING -> ACTIVE (reunited)
  at 10:04:55-10:05:09 and 10:08:09-10:08:23; plus three manual Ctrl+9 reunites
  (10:05:29, 10:08:35, 10:08:50) all logging "clones reunited at protagonist".
  Removal afterwards still confirmed (diag context=1 mission=1 owner=1).
- Trigger C (clone removal): fixed - context+ownership gates (poll_removal parity);
  no force-delete burst, no ambient wander, confirmed removal indoors and outdoors.
  Evidence sessions 09:36-09:45 (spawn/remove x3) and 10:01-10:09 (reunion x2 +
  manual x3 + removal x2).
- Perf: plugin tick mean ~10-18 us; overlay idle ~2 us. Logic ~60 Hz (wait 16).
- Next: step 3 (menu + per-player independent input via the host bridge), step 4 (camera).

## STEP3C VERIFIED - 2027-01-01 (device menu + gait lockstep + sprint-stall fix)
- gta6_coop.asi sha256 837DDE9CAFEE95E560E1CDAD798FCEC823FB2C4F96F034B7B06F9AAB6912E158 (host/core unchanged).
- Device menu: P1 list from the live connected mask; per-clone device rows (Auto / Controller 1..4);
  manual override wins while its pad is connected+free; [active] probe identifies each physical pad.
- Gait lockstep: removed the second smoothing layer; blend == task pace.
- Sprint stall root cause: a movement task not accepted by the engine (dispatched != accepted)
  left the ped braking into its OLD goal ~1.8 s later. Fix: accept-check after issuing, immediate
  re-issue on failure, reach 4.5+pace*3, 250 ms sprint keep-alive. Verified: flips + long sprint, no stall.
- Known limits: real device NAMES need host page v2 (per-slot identity).


## 4-PLAYER VERIFIED - 2027-01-01 (P1 + three clones, each on its own pad)
- gta6_coop.asi sha256 837DDE9CAFEE95E560E1CDAD798FCEC823FB2C4F96F034B7B06F9AAB6912E158 (host/core unchanged).
- Three clones spawned; all four players moved independently on their own device.
- P1 death/respawn: SUSPENDED -> REUNITING -> ACTIVE with players=3, all clones reunited.
- Three removals, each context=1 mission=1 owner=1 -> confirmed. EXIT 0 after 474 s.
- Menu: per-clone device rows + [active] probe usable with three clones.

## REUNITE-CRASH FIXED + STEP3D/3E VERIFIED - 2027-01-01
- gta6_coop.asi sha256 43DC2627089340021EB51AF50E67C46C95098A375AFC34C101FEC5789A7663CA (host/core unchanged).
- Per-player cards (P1..P4 always present); per-slot Create (P3 while P2 absent) verified.
- Reunite crash fixed: ReuniteAll/ReuniteOne clear the walk task before teleporting;
  "Reunite all" while clones walk no longer crashes (was null-write on the task thread).
