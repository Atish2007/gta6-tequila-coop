# Development Workflow (v1)

Roles: assistant = architect/reviewer/debugger. Arshia = executor on Windows.
GitHub Actions (windows runner) = build & test robot. This repo = durable record.

Channels
1. Bulk code, assistant -> machine: assistant uploads a generated file to a paste host and
   gives URL + SHA256. scripts/fetch-file.ps1 downloads, verifies the hash, writes the file.
   No manual copying of thousands of lines.
2. Code, machine -> assistant: git push. Assistant reads the public repo via the GitHub API.
3. Logs: short console paste, or a committed text report. Never commit game files or binaries.

Loop
1. Spec first (module contract + acceptance tests) in docs/.
2. Bulk delivery once per module; afterwards only small exact-anchor patches.
3. Commit + push after every green step.
4. CI builds and tests; red CI blocks new features (stability first).
5. In-game probe only for what CI cannot cover.

Gates (unchanged)
- Exact-match anchors, fail on drift. Pristine git apply --check before building.
- Unit/WARP tests before deploy; regression measured against the pristine baseline.
- Backup before replacing binaries; hashes in docs/PROVENANCE-NOTES.md.
- Never write to the game folder; never distribute third-party binaries.
- No reset/clean/--force; no push without the user's action.

Why no local agent: quota limits, and small local models are too weak for systems C++
hooking. The bottleneck was moving large code out of chat, not typing speed.
