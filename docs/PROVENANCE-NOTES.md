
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

## gta6_coop.asi step 2 (20261231-135524)
- Our plugin (GPL-3.0): FSM + GameWorld via SDK trainer sample. x64 toolchain self-imported and verified.
- gta6_coop.asi sha256: AD3C7A5C57356F8ABDC59890FAD386275B5F530A296D62A9E2426E682C0BA98E
- story_probe.asi disabled so only our plugin runs.

## gta6_coop.asi step 2 (20261231-141950)
- Our plugin (GPL-3.0): FSM + GameWorld via SDK trainer sample. x64 toolchain self-imported and verified.
- gta6_coop.asi sha256: 9FE48A285B30F3372FDCCF99DCD8FB02E8299909923DC41BF2E13B61F61F7971
- story_probe.asi disabled so only our plugin runs.

## gta6_coop.asi step 2 (20261231-150657)
- Our plugin (GPL-3.0): FSM + GameWorld via SDK trainer sample. x64 toolchain self-imported and verified.
- gta6_coop.asi sha256: BB616EDA2B1B31D38F9FBEB9029158236007F05627C78D6ADDA0C6A142420192
- story_probe.asi disabled so only our plugin runs.

## gta6_coop.asi step 2 (20270101-075455)
- Our plugin (GPL-3.0): FSM + GameWorld via SDK trainer sample. x64 toolchain self-imported and verified.
- gta6_coop.asi sha256: 2482B5100282A59ABC25D0ABE6C80C973B14DF02EE18001DB3D7C042729A0EE6
- story_probe.asi disabled so only our plugin runs.

## gta6_coop.asi step 2 (20270101-080510)
- Our plugin (GPL-3.0): FSM + GameWorld via SDK trainer sample. x64 toolchain self-imported and verified.
- gta6_coop.asi sha256: 4A68F0CD1BBC865CED6163A5B701AF47EFA6645D56F18F8CB4AA30717C97EAAD
- story_probe.asi disabled so only our plugin runs.

## gta6_coop.asi step 2 (20270101-082041)
- Our plugin (GPL-3.0): FSM + GameWorld via SDK trainer sample. x64 toolchain self-imported and verified.
- gta6_coop.asi sha256: BBAE835D5DDEFE46252FA1352FA5BAC64DDC320EBCAB8CC347D1E1DF621B0742
- story_probe.asi disabled so only our plugin runs.

## gta6_coop.asi step 2 (20270101-083632)
- Our plugin (GPL-3.0): FSM + GameWorld via SDK trainer sample. x64 toolchain self-imported and verified.
- gta6_coop.asi sha256: 87AAD377F9F59043D7E82015AADB1FD300AFE1243D90CD2D68D7FF5CAE19F1B9
- story_probe.asi disabled so only our plugin runs.

## gta6_coop.asi step 2 (20270101-085231)
- Our plugin (GPL-3.0): FSM + GameWorld via SDK trainer sample. x64 toolchain self-imported and verified.
- gta6_coop.asi sha256: 50C0CFF5598CC194A8C99243B14AC53DC284991EA40FED10E72454D67DD5C358
- story_probe.asi disabled so only our plugin runs.

## gta6_coop.asi step 2 (20270101-090213)
- Our plugin (GPL-3.0): FSM + GameWorld via SDK trainer sample. x64 toolchain self-imported and verified.
- gta6_coop.asi sha256: E91C73DD42D2C7CB83AC5F01AB98C4DA5921BA147CF9297BBC77E121DD2324BD
- story_probe.asi disabled so only our plugin runs.

## gta6_coop.asi step 2 (20270101-091225)
- Our plugin (GPL-3.0): FSM + GameWorld via SDK trainer sample. x64 toolchain self-imported and verified.
- gta6_coop.asi sha256: 4663FA0DEE06CF451DB7C71C8F9AD38392FE0AF198E34F927F0C951C7B762692
- story_probe.asi disabled so only our plugin runs.

## gta6_coop.asi step 2 (20270101-093521)
- Our plugin (GPL-3.0): FSM + GameWorld via SDK trainer sample. x64 toolchain self-imported and verified.
- gta6_coop.asi sha256: BAF11D5DCEB8CBA131B7CD3EE2163B3A804E0C09DBE0503D546D6AAF86A9AD9C
- story_probe.asi disabled so only our plugin runs.

## gta6_coop.asi step 2 (20270101-103646)
- Our plugin (GPL-3.0): FSM + GameWorld via SDK trainer sample. x64 toolchain self-imported and verified.
- gta6_coop.asi sha256: A7050C7DEB336AFB614A53D585A3DF5F124E824332B26B80DFC715F7022E2A70
- story_probe.asi disabled so only our plugin runs.

## gta6_coop.asi step 2 (20270101-105357)
- Our plugin (GPL-3.0): FSM + GameWorld via SDK trainer sample. x64 toolchain self-imported and verified.
- gta6_coop.asi sha256: 65C088D692CF4D8AE34EF2743E674FA7E75FA6A9521006489AA15E8978E500E7
- story_probe.asi disabled so only our plugin runs.

## gta6_coop.asi step 2 (20270101-111637)
- Our plugin (GPL-3.0): FSM + GameWorld via SDK trainer sample. x64 toolchain self-imported and verified.
- gta6_coop.asi sha256: 502BC14AE90B501CAB862E39DDBF396CAE1A516097495F40F564858A0146549C
- story_probe.asi disabled so only our plugin runs.

## gta6_coop.asi step 2 (20270101-113534)
- Our plugin (GPL-3.0): FSM + GameWorld via SDK trainer sample. x64 toolchain self-imported and verified.
- gta6_coop.asi sha256: B6B752EA41B39D1EDCEB7FED870F2F6F3B222E5E06C94CE005573F8B02D620A0
- story_probe.asi disabled so only our plugin runs.

## gta6_coop.asi step 2 (20270101-115412)
- Our plugin (GPL-3.0): FSM + GameWorld via SDK trainer sample. x64 toolchain self-imported and verified.
- gta6_coop.asi sha256: B6B752EA41B39D1EDCEB7FED870F2F6F3B222E5E06C94CE005573F8B02D620A0
- story_probe.asi disabled so only our plugin runs.

## gta6_coop.asi step 2 (20270101-115830)
- Our plugin (GPL-3.0): FSM + GameWorld via SDK trainer sample. x64 toolchain self-imported and verified.
- gta6_coop.asi sha256: BE03B8B8D436C7A2C80CED49EEB70DFEA2292FCC6011C2857D3264EAA0C43969
- story_probe.asi disabled so only our plugin runs.

## gta6_coop.asi step 2 (20270101-121306)
- Our plugin (GPL-3.0): FSM + GameWorld via SDK trainer sample. x64 toolchain self-imported and verified.
- gta6_coop.asi sha256: 837DDE9CAFEE95E560E1CDAD798FCEC823FB2C4F96F034B7B06F9AAB6912E158
- story_probe.asi disabled so only our plugin runs.

## gta6_coop.asi step 2 (20270101-132605)
- Our plugin (GPL-3.0): FSM + GameWorld via SDK trainer sample. x64 toolchain self-imported and verified.
- gta6_coop.asi sha256: 64FE5A9E0D9899B88B0E59C168C18CF516505FD8D83A2DDC38F911FD89375BC7
- story_probe.asi disabled so only our plugin runs.

## gta6_coop.asi step 2 (20270101-134621)
- Our plugin (GPL-3.0): FSM + GameWorld via SDK trainer sample. x64 toolchain self-imported and verified.
- gta6_coop.asi sha256: CE0D44E4D42A392B6005CA393B1A98B8BCE697F602AC151CC95B93C2F8A53DE5
- story_probe.asi disabled so only our plugin runs.

## gta6_coop.asi step 2 (20270101-140830)
- Our plugin (GPL-3.0): FSM + GameWorld via SDK trainer sample. x64 toolchain self-imported and verified.
- gta6_coop.asi sha256: 43DC2627089340021EB51AF50E67C46C95098A375AFC34C101FEC5789A7663CA
- story_probe.asi disabled so only our plugin runs.
