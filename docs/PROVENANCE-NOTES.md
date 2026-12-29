
## shvi_core.dll deploy - vtable overlay fix (20261229-133112)
- Gate: baseline-relative. PRISTINE upstream on this PC: 0/11 overlay WARP tests pass
  (inline code hooks starved on this Windows/DXGI build - also explains why the stock
  VODKA release never showed its menu on this PC). Patched: 9/11 pass.
- Pre-existing failures (fail on baseline too, documented limitations of this PROBE build):
  overlay_warp_late (chain created before Install - not on the hosted-start path),
  overlay_warp_recreate (new-address chain takeover - must be fixed before any public release).
- New shvi_core.dll sha256: 2CA2B33326795F7266D4F0DF539D3C00C977C483A1B3D1A6B95EB7ADAE3A4C2A
- Previous dll backed up at backup/core-20261229-133112. Plugin story_probe.asi unchanged.
