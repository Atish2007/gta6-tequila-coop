\# M1 patch plan — minimal Tequila host patch + core/plugin build

Status: planning (M0 -> M1). Evidence: VERIFY.md 1.a-1.f; scripthook-vi-coop.patch;

shvi-idle-overlay.patch; vodka-continued-coop.patch.



\## Verified mechanism (from the prior art's own patches)

\- Native dispatch: SHVI hooks the game's script VM (script\_function\_call); native = invoker->Call();

&#x20; ABI 1.8 adds native\_call\_succeeded() (dispatched != accepted). Plugin ticks run on a gated script

&#x20; thread (TickAfterScriptCall); main-story tick = joaat 0x5B5EEFFE.

\- Native table bound per build 1794606036 (BindNativeTable).

\- Shared camera: MinHook on GAME-image RVAs for build 1794606036 (BuildFrame 0xA81940,

&#x20; PrepareScene 0x11C68F0, BuildFrustum 0x11C6CA0, ApplyView 0x874E80, PublishSceneCamera 0xF51CB0,

&#x20; UpdatePlayerControlCam 0xA81FA0, + call-site RVAs + globals). Each hook verifies prologue bytes AND

&#x20; caller return address; on mismatch installs nothing. Exposes VI\_COOP\_SCENE\_CAMERA.

\- Overlay: command ring decoupled from swap-chain BufferCount (ringSize=max(BufferCount,6),

&#x20; frameSlot++%size); empty frames skip GPU work but keep the menu ready; perf counters added.

\- Spawn: pinned-task result confirmation (terminal status==5, result Ref) + bounded retry.



\## Key consequence for Tequila (de-risking finding, still to runtime-verify)

The core hooks the GAME IMAGE at build-1794606036 RVAs, not the host. Tequila maps the same image

faithfully (native\_actions.rs calls game functions at base+RVA). So core+plugin are largely

host-agnostic: port = (a) hosted startup giving the core the mapped image, (b) host-side input/camera

cooperation. TO VERIFY at runtime: prologue match under Tequila's mapping; no conflict with Tequila's

own hooks (native\_actions INPUT\_UPDATE, first\_person camera selector).



\## Minimal host patch (patches/tequila-0.8.2-coop.patch)

Hunk 1 — hosted core startup: new apps/larp/src/scripthook\_host.rs + mod decl in main.rs + call in

&#x20; run.rs after map+bind, before spawn\_main. Gated by an env flag AND timestamp==1794606036; loads

&#x20; shvi\_core.dll and calls its hosted entry with TitleInfo{base,size,path}. Env off = byte-identical.

Hunk 2 — per-device input: new crates/larp-hle/src/modules/gameinput/coop\_input.rs + integration in

&#x20; gameinput.rs: CoopSlots device->slot before merge; shared routing page (address safe for Classic AND

&#x20; Native); pause isolation; driver camera route; boarding-press consumption; passenger trigger

&#x20; suppression; KBM mute on request.

Hunk 3 — camera yield: apps/larp/src/hooks.rs::first\_person skips the FOV override while co-op is

&#x20; active. NOTE: Tequila keeps first\_person in hooks.rs, NOT a separate first\_person\_fov.rs.

Each hunk carries a header comment: why it cannot live in the mod.



\## Core + plugin build (SHVI source, GPL, with notices)

\- Source: 4PlayersCoop v2.1.0 Corresponding-Source zip (SHA256 4bd66043054d1ea26b29b0b51188882f9733733757c92af1c1efeb05bbabcf31)

&#x20; -> scripthook-vi, minhook, imgui, zycore, zydis; apply scripthook-vi-coop.patch + shvi-idle-overlay.patch.

\- Toolchain pins (BUILD.md): MSVC v143 (VS2022)+MASM, Windows SDK 10.0.22621.0, CMake>=3.24,

&#x20; standalone DXC 1.10.2611.19 (dxc\_2026\_11\_26.zip, dxil.dll beside dxc.exe). We have VS18/SDK26100/

&#x20; DXC1.8 -> must add v143 + SDK22621 + newer DXC, or consciously deviate and record in BUILD.md.

\- Outputs: shvi\_core.dll + our plugin .asi. NativeDB 1794606036.json reused (CC-BY-4.0 attribution).



\## To verify before/while writing the patch

\- Exact bytes of Tequila main.rs / run.rs / hooks.rs / gameinput.rs (author against the pinned checkout).

\- The core's actual hosted export name + TitleInfo layout (from core source); match our loader to it.

\- Prologue match of the core's camera RVAs under Tequila's mapping (runtime gate).

\- Shared-page address safe for Classic + Native (release #115 low-address reservation).

\- No hook conflict: native\_actions (INPUT\_UPDATE) vs core camera hooks; first\_person yield.

