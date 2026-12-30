# GTA VI Tequila Co-op

Local **2â€“4 player story-mode co-op** mod for the GTA VI PC port running on the
**Tequila 0.8.2** runtime. License: **GPL-3.0-or-later**.

## What this repository contains

Engineering artifacts only:

| Path | Contents |
|---|---|
| `scripts/` | PowerShell build / deploy / probe / snapshot tooling |
| `patches/` | Unified diffs against pinned upstream sources (host + core) |
| `docs/` | Verification evidence, provenance notes, known issues, probe protocol |

**No game files, no saves, and no third-party binaries are distributed here.**
Binaries are rebuilt locally from the pinned GPL sources; see
`docs/PROVENANCE-NOTES.md`.

## Architecture

- `upstream/` â€” pinned original sources (not tracked here)
- `work/` â€” isolated development workspace (not tracked here)
- `run/` â€” isolated runtime with its own data/cache (not tracked here)

## Status

Host loader, core overlay (vtable fix), native table, clone spawn, shared camera
and the co-op input bridge (per-player device assignment + isolation) are verified
in-game. The product plugin is being written with an explicit state machine;
see `docs/KNOWN-ISSUES.md` for the probe-phase findings that drive its design.
