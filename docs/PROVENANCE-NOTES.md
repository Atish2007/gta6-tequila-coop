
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

## gta6_coop.asi step 2 (20261230-132318)
- Our plugin (GPL-3.0): FSM + GameWorld via SDK trainer sample. x64 toolchain self-imported and verified.
- gta6_coop.asi sha256: 57D73D5D57407D711A38EE7A374EFB926D69CAC258B6014BCB022DEF5AB54150
- story_probe.asi disabled so only our plugin runs.

## gta6_coop.asi step 2 (20261230-141932)
- Our plugin (GPL-3.0): FSM + GameWorld via SDK trainer sample. x64 toolchain self-imported and verified.
- gta6_coop.asi sha256: 1813E7394851E34E178757D5DBE59EB7E5B2B8D8942A3859F42A8BFE65962365
- story_probe.asi disabled so only our plugin runs.

## gta6_coop.asi step 2 (20261230-144125)
- Our plugin (GPL-3.0): FSM + GameWorld via SDK trainer sample. x64 toolchain self-imported and verified.
- gta6_coop.asi sha256: 87AB208B0E1F019000688E0F15C920BBABD3343D8EEE222B950D97C81585F938
- story_probe.asi disabled so only our plugin runs.

## gta6_coop.asi step 2 (20261231-074805)
- Our plugin (GPL-3.0): FSM + GameWorld via SDK trainer sample. x64 toolchain self-imported and verified.
- gta6_coop.asi sha256: 0E0AA9620A2E83F3CD82132595DE7E94747D6F4310F5E932CB757B20565C5B66
- story_probe.asi disabled so only our plugin runs.

## gta6_coop.asi step 2 (20261231-083028)
- Our plugin (GPL-3.0): FSM + GameWorld via SDK trainer sample. x64 toolchain self-imported and verified.
- gta6_coop.asi sha256: 9ABF0407199381326D244EBE42D43205FCA116D158F25110F624DB866BCFF487
- story_probe.asi disabled so only our plugin runs.

## gta6_coop.asi step 2 (20261231-092753)
- Our plugin (GPL-3.0): FSM + GameWorld via SDK trainer sample. x64 toolchain self-imported and verified.
- gta6_coop.asi sha256: C1A7C18CC3E135721F853D0EAFF71FDE4AC64C5F8D6217A4DFBDA71D5F716A30
- story_probe.asi disabled so only our plugin runs.
