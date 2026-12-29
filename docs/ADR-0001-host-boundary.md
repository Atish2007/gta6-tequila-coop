\# ADR-0001 — Host vs plugin boundary



Status: Accepted (M0) · Date: 2026-12-29 · Deciders: project owner + lead engineer

Supersedes: none · Related: VERIFY.md 1.a–1.f; ADR-0002 (native-call ABI, pending);

ADR-split-screen (M1 spike, pending).



\## Context

We need 2–4 player local co-op on Tequila 0.8.2 (Classic path; owner's install has Native=false).

The game is a single-player title hosted by a recompilation runtime. Verified facts:

\- Classic loads deferred mods AFTER all host hooks, before the title main thread (VERIFY 1.a).

\- The game reads ONE merged PAD; per-device samples exist only below the host merge (VERIFY 1.b).

\- The host owns the camera selector and several camera hooks (VERIFY 1.d).

\- The only sanctioned virtual-pad injection is a single-slot file harness, not a multi-device

&#x20; mod API (VERIFY 1.c).

\- Tequila calls game natives via verified RVAs gated by image blake3; no ScriptHook ABI (VERIFY 1.e).

Prior art (4PlayersCoop, same host family) proves native-call clone control + plugin-owned shared

camera work WHEN the host is patched (brief §1.5). It proves nothing about Tequila specifically.



\## Decision

Use a minimal, consolidated host patch (patches/tequila-0.8.2-coop.patch) plus a plugin loaded

through Tequila's mod loader. Boundary:



HOST (Rust fork) owns everything that decides which device reaches the single player controller

and everything that owns a shared engine resource:

\- independent per-device sampling BEFORE the merge; per-player routing; slot device assignment;

&#x20; reconnect retention;

\- pause isolation (only P1's assigned device + keyboard);

\- scene-camera ownership: reserve camera publication for the co-op camera and yield the host

&#x20; first\_person override while co-op is active;

\- vehicle camera + rumble routing to the driving device;

\- boarding-press consumption (held button cannot retrigger);

\- suppressing keyboard/mouse pad-emulation when the plugin asks for a pad/mute.



PLUGIN (ASI/DLL via mod loader) owns gameplay:

\- player entities + spawn/despawn lifecycle state machine;

\- combat, targeting, loadouts; HUD/overlay; menu; camera framing math; health/revive; settings.



Stock Tequila behaviour with the mod inactive MUST be byte-identical. One patch, one header comment

per hunk explaining why it cannot live in the mod; scripts/apply-coop-patch.ps1 applies it to the

pinned commit and fails on drift.



\## Alternatives considered

A. Pure ASI, no host patch — REJECTED. Classic load order (1.a) means the mod cannot precede host

&#x20;  hooks; the game sees one merged PAD (1.b), so a mod cannot split input by ordering alone.

B. Rely on the "virtual pad claims player slot" channel — REJECTED as insufficient. It is a

&#x20;  single-slot, file-driven harness (1.c), not a 2–4 device channel. May shrink the input patch

&#x20;  once the exact path is pinned, but cannot replace per-device routing.

C. Target only the Native path (mods before hooks) — REJECTED for v1. Native is experimental and

&#x20;  secondary; the owner runs Classic. We keep Native working but do not block v1 on it.



\## Consequences

\- Host patch surface is kept minimal and reviewable; each hunk justified.

\- Plugin never writes the game folder; no new graphics hooks where the existing overlay suffices.

\- Native path kept compatible but secondary; ordering difference documented.

\- The native-call ABI (SHVI-compatible core vs direct bridge) is decided separately in ADR-0002.



\## Open questions

\- Exact 0.8.1 mod-virtual-pad path (1.c) — may reduce the input patch.

\- ADR-0002: native-call ABI and per-build table binding.

\- 1.g split-screen feasibility (M1 spike) before any split-screen promise.

\- 1.h job-hook cost measured in the M5 soak.

