
## shvi_core.dll deploy - vtable overlay fix (20261229-133112)
- Gate: baseline-relative. PRISTINE upstream on this PC: 0/11 overlay WARP tests pass
  (inline code hooks starved on this Windows/DXGI build - also explains why the stock
  VODKA release never showed its menu on this PC). Patched: 9/11 pass.
- Pre-existing failures (fail on baseline too, documented limitations of this PROBE build):
  overlay_warp_late (chain created before Install - not on the hosted-start path),
  overlay_warp_recreate (new-address chain takeover - must be fixed before any public release).
- New shvi_core.dll sha256: 2CA2B33326795F7266D4F0DF539D3C00C977C483A1B3D1A6B95EB7ADAE3A4C2A
- Previous dll backed up at backup/core-20261229-133112. Plugin story_probe.asi unchanged.

## Host hunk 3 - co-op input bridge (20261229-152026)
- patches/tequila-0.8.2-coop.patch now 7 files: +gameinput/coop_input.rs (96-byte shared page,
  TEQUILA_COOP gate), gameinput.rs (CoopSlots, routing, post-filter, tests), mnk.rs (mouse-look
  gate, native-actions gate, F8 released for the co-op menu).
- Unit tests: cargo test -p larp-hle --lib coop passed before deploy.
- New tequila-coop.exe sha256: D77353A1696B09574F27E55BE8382C7A6BEA79A355A5555CE7D20BC08B66C5F0 (previous backed up at backup/host-20261229-152026).

## gta6_coop.asi step 2 (20261230-115255)
- Our plugin (GPL-3.0): FSM + GameWorld via SDK trainer sample. x64 toolchain self-imported and verified.
- gta6_coop.asi sha256: CF4F21C2E83D1587DB94EEC4A1292C01B95D22890B7AD8AFC292867788055262
- story_probe.asi disabled so only our plugin runs.
