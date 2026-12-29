# ADR-0002 — Native-call path (how the plugin reaches game natives)



Status: Accepted (M0 -> M1 bridge) · Date: 2026-12-29

Related: VERIFY.md 1.e/1.f; ADR-0001 (host boundary).



\## Context (evidence)

\- Tequila ships NO ScriptHook ABI. The host calls game functions via verified, image-relative

&#x20; RVAs gated by the image blake3 (native\_actions.rs; BUILD b99f876b... = build 1.0.2.1).

\- The native table for build 1.0.2.1 is large: 4PlayersCoop runtime/shvi/natives/1794606036.json

&#x20; (1250459 bytes; NativeDB CC-BY-4.0). Thousands of natives go through the game's script VM.

\- Prior art (4PlayersCoop, same host family) reaches natives through a ScriptHook VI core

&#x20; (shvi\_core.dll, ABI 1.8). The host patch adds a "hosted startup":

&#x20;   apps/larp/src/scripthook\_host.rs::start(title\_dir, base, size, timestamp)

&#x20; called from run.rs AFTER image map+bind, BEFORE the title runs; gated by an env flag and

&#x20; timestamp == 1794606036. It LoadLibraryExW's the core, GetProcAddress("victory\_on\_title\_mapped"),

&#x20; and calls it with TitleInfo{ struct\_size, version=1, image\_base, image\_size, exe\_path }.

&#x20; The core then hooks the script VM and serves native calls to the .asi plugin.

\- Host <-> plugin control channel in the prior art: a shared memory page carrying per-slot

&#x20; routing (Route::{Controller(i),Keyboard,Muted}), a camera route, and flags (passenger combat,

&#x20; pad/mute). Input boundary: CoopSlots tracks physical device -> logical slot before the merge.



\## Decision

Port the ScriptHook VI core (GPL-3.0-or-later, same family) to Tequila, plus a minimal hosted

startup in Tequila's run.rs + a new scripthook\_host.rs. The plugin (.asi) calls natives through

the core's hosted ABI. Reuse only with full notices (THIRD\_PARTY\_NOTICES.md, PROVENANCE-NOTES.md)

and corresponding source. Gate everything on build 1.0.2.1 (PE 1794606036 / blake3 b99f876b);

fail loudly otherwise. Host<->plugin routing uses a shared page whose address must NOT collide

with Tequila's reserved low addresses (Native path; release #115).



\## Alternatives considered

A. Direct RVA native bridge in the plugin, no core — REJECTED for v1. Reimplementing the

&#x20;  script-VM dispatcher hook + cross-context calling + thousands of natives is huge and

&#x20;  error-prone; the core already does it and is proven on this host family.

B. Reuse Tequila native\_actions as the native path — REJECTED. It is a host-internal surgical

&#x20;  bridge for a few PC actions, not a general mod-facing native API.

C. Pure ASI without a hosted core — REJECTED. ADR-0001 already requires host cooperation

&#x20;  (Classic load order + single merged PAD); native calling still needs the script-VM hook.



\## Consequences

\- We inherit a proven native-call mechanism, but MUST re-verify every hook point against

&#x20; Tequila's mapped image (prologue checks). No compatibility claim until verified in game.

\- GPL: ship corresponding source + notices for the reused core; pin its inputs/hashes.

\- The core is built from ScriptHook VI source (4PC patches/scripthook-vi-coop.patch + the

&#x20; v2.1.0 Corresponding-Source core trees: scripthook-vi, minhook, imgui, zycore, zydis).



\## Minimal host patch plan (patches/tequila-0.8.2-coop.patch), adapted to Tequila's files

1\. apps/larp/src/scripthook\_host.rs (new) + run.rs call — hosted core startup (env + timestamp gated).

2\. crates/larp-hle/src/modules/gameinput.rs + gameinput/coop\_input.rs (new) — CoopSlots per-device

&#x20;  tracking before merge; routing shared page; pause isolation; driver camera route; boarding-press

&#x20;  consumption; passenger trigger suppression; keyboard/mouse mute on request.

3\. apps/larp/src/hooks.rs::first\_person — reserve the scene publisher / yield the FOV override while

&#x20;  co-op is active. NOTE: Tequila keeps first\_person in hooks.rs, NOT a separate first\_person\_fov.rs

&#x20;  (the prior art's file). Adapt to Tequila's real layout; do not assume names match.

Each hunk gets a header comment explaining why it cannot live in the mod.



\## Open verification (immediate next, BEFORE writing the patch)

\- Read 4PC patches/scripthook-vi-coop.patch + the SHVI core source: identify the script-VM

&#x20; native-dispatcher hook point(s) and cross-context call mechanism; confirm they are image-relative

&#x20; RVAs valid under Tequila's faithful mapping.

\- Confirm Tequila's exact symbols/signatures for the three hunk areas (hooks.rs::first\_person;

&#x20; gameinput Hub::poll / State::poll; the run.rs startup point).

\- Choose a shared-page address strategy safe for BOTH Classic and Native.

\- Verify the hosted ABI (TitleInfo layout, victory\_on\_title\_mapped) we port matches the core.



\# ADR-0002 — Native-call path for co-op plugin



Status: Accepted (M1 bridge) · Date: 2026-12-29

Related: VERIFY.md 1.e, 1.f; ADR-0001 (host boundary).



\## Context

The co-op plugin (.asi) must call thousands of game natives. Options:



1\. \*\*Direct RVA bridge in plugin\*\* — reimplement the script VM dispatcher hook,

&#x20;  cross-context calling, and the entire native dispatch layer from scratch.

&#x20;  Massive risk, error-prone, duplicates proven work.



2\. \*\*Hosted ScriptHook VI core\*\* (prior art's path) — a patched SHVI core

&#x20;  (shvi\_core.dll, ABI 1.8) that the host loads before the title runs. The core

&#x20;  hooks the script VM and native dispatcher itself; the plugin calls natives

&#x20;  through the core's hosted ABI.



\## Decision

Use \*\*hosted ScriptHook VI core\*\* (option 2). Evidence:



\- The prior art's `patches/scripthook-vi-coop.patch` shows this works on the

&#x20; same host family (VODKA/Vodka-Continued). The core exports

&#x20; `victory\_on\_title\_mapped(TitleInfo)` where `TitleInfo = { struct\_size, version=1,

&#x20; image\_base, image\_size, exe\_path }`.

\- The core installs its own hooks (script VM + native dispatcher) and exposes

&#x20; ABI 1.8 with `native\_call\_succeeded()` for dispatch-vs-accepted semantics.

\- The native table `runtime/shvi/natives/1794606036.json` (1.25MB) is already

&#x20; compatible with this ABI.

\- `apps/larp/Cargo.toml` already has `windows-sys` with

&#x20; `Win32\_System\_LibraryLoader` (LoadLibraryExW, GetProcAddress, FreeLibrary),

&#x20; so no dependency changes are needed.



\## Implementation

New module `apps/larp/src/scripthook\_host.rs` with a `start()` function:



1\. Gated by `TEQUILA\_COOP=1` env var AND `image.info().timestamp == 1794606036`.

2\. Loads `shvi\_core.dll` from the game folder (beside `game\_scarlett\_master.exe`).

3\. Resolves `victory\_on\_title\_mapped` export.

4\. Calls it with `TitleInfo { image\_base, size\_of\_image, exe\_path }`.

5\. If any step fails, logs and continues (core is optional).



Call site in `run.rs`: between the last hook (`spin\_fixes`, line 537) and

`deferred\_mods.load()` (line 556), after all host hooks are installed but

before the title's main thread starts.



\## Consequences

\- The core DLL must be shipped alongside the plugin (in `runtime/shvi/`).

\- The core's license (ScriptHook VI, GPL-compatible) requires attribution in

&#x20; `THIRD\_PARTY\_NOTICES.md`.

\- With `TEQUILA\_COOP` unset, stock Tequila is byte-identical (no core loaded).

\- The plugin calls natives through the core's ABI, not direct RVAs.



\## Open verification (runtime, not code)

\- Confirm the core's `victory\_on\_title\_mapped` export name and `TitleInfo` layout

&#x20; match what the core DLL actually exports (load and inspect at runtime).

\- Confirm the core's script VM hook installs cleanly under Tequila's mapped

&#x20; image (no prologue conflict with Tequila's own hooks).

\- Measure the core's overhead in a 4-player session (M5 soak test).

