# push-to-github.ps1 -- audit, add LICENSE/README, push scripts/patches/docs to an EMPTY repo.
# Usage: ... -File push-to-github.ps1 -RepoUrl 'https://github.com/Atish2007/gta6-tequila-coop'
# Safe: no force, no reset, no clean. Stops if the remote is not empty or the audit fails.
param([Parameter(Mandatory=$true)][string]$RepoUrl)
$ErrorActionPreference = 'Stop'
$Project = 'C:\Arshia\GTA VI Co-oP'

if ($RepoUrl -notmatch '^https://github\.com/[\w.-]+/[\w.-]+/?$') {
    throw "RepoUrl must look like https://github.com/<owner>/<repo> (got: $RepoUrl)"
}
$RepoUrl = $RepoUrl.TrimEnd('/')
if (-not (Test-Path -LiteralPath (Join-Path $Project '.git'))) { throw "no git repo at $Project" }

Push-Location $Project
try {
    $prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'

    Write-Host '=== 1) current history ==='
    git log --oneline -3
    if ($LASTEXITCODE) { throw 'git log failed' }
    $branch = (git branch --show-current).Trim()
    if ($branch -ne 'main') {
        Write-Host "[info] renaming branch '$branch' -> 'main' (rename only, nothing lost)"
        git branch -M main
        if ($LASTEXITCODE) { throw 'branch rename failed' }
    }

    Write-Host ''
    Write-Host '=== 2) add LICENSE (GPL-3.0) + README if missing ==='
    $lic = Join-Path $Project 'LICENSE'
    if (-not (Test-Path -LiteralPath $lic -PathType Leaf)) {
        $src = Join-Path $Project 'upstream\tequila\LICENSE'
        if (-not (Test-Path -LiteralPath $src -PathType Leaf)) { throw "GPL text not found: $src" }
        $txt = Get-Content -LiteralPath $src -Raw
        if ($txt -notmatch 'GNU GENERAL PUBLIC LICENSE' -or $txt -notmatch 'Version 3') {
            throw 'upstream LICENSE is not GPL-3.0 - stopping'
        }
        Copy-Item -LiteralPath $src -Destination $lic -Force
        Write-Host '  [OK] LICENSE copied from upstream Tequila (GPL-3.0)'
    } else { Write-Host '  (LICENSE already present)' }

    $readme = Join-Path $Project 'README.md'
    if (-not (Test-Path -LiteralPath $readme -PathType Leaf)) {
        @'
# GTA VI Tequila Co-op

Local **2–4 player story-mode co-op** mod for the GTA VI PC port running on the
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

- `upstream/` — pinned original sources (not tracked here)
- `work/` — isolated development workspace (not tracked here)
- `run/` — isolated runtime with its own data/cache (not tracked here)

## Status

Host loader, core overlay (vtable fix), native table, clone spawn, shared camera
and the co-op input bridge (per-player device assignment + isolation) are verified
in-game. The product plugin is being written with an explicit state machine;
see `docs/KNOWN-ISSUES.md` for the probe-phase findings that drive its design.
'@ | Set-Content -LiteralPath $readme -Encoding UTF8
        Write-Host '  [OK] README.md written'
    } else { Write-Host '  (README already present)' }

    $gi = Join-Path $Project '.gitignore'
    $g = [System.IO.File]::ReadAllText($gi)
    if ($g -notmatch '(?m)^!/LICENSE\s*$') {
        $eol = if ($g.Contains("`r`n")) { "`r`n" } else { "`n" }
        $anchor = '!/docs/'
        if (([regex]::Matches($g, [regex]::Escape($anchor))).Count -ne 1) { throw '.gitignore anchor not found once' }
        $g = $g.Replace($anchor, $anchor + $eol + '!/LICENSE' + $eol + '!/README.md')
        [System.IO.File]::WriteAllText($gi, $g, (New-Object System.Text.UTF8Encoding($false)))
        Write-Host '  [OK] .gitignore whitelists LICENSE + README.md'
    }

    git add .gitignore LICENSE README.md scripts patches docs 2>&1 | Out-Null
    if (git status --porcelain) {
        git commit -m "Add GPL-3.0 LICENSE and README; publish engineering artifacts" 2>&1 | Out-Null
        if ($LASTEXITCODE) { throw 'commit failed' }
        Write-Host ('  [OK] commit ' + (git rev-parse --short HEAD))
    } else { Write-Host '  (nothing new to commit)' }

    Write-Host ''
    Write-Host '=== 3) AUDIT: exactly what becomes public ==='
    $files = @(git ls-files)
    if ($LASTEXITCODE) { throw 'git ls-files failed' }
    $bad = @()
    foreach ($f in $files) {
        if ($f -notmatch '^(\.gitignore|LICENSE|README\.md|scripts/|patches/|docs/)') { $bad += "outside allowed paths: $f" }
        if ($f -match '\.(exe|dll|asi|zip|dmp|pdb|lib|obj|json)$') { $bad += "binary/large artifact: $f" }
        if ($f -match 'saves|game_scarlett|Grand Theft Auto VI') { $bad += "game-related path: $f" }
        $p = Join-Path $Project $f
        if (Test-Path -LiteralPath $p -PathType Leaf) {
            $len = (Get-Item -LiteralPath $p).Length
            if ($len -gt 2MB) { $bad += "file too large ($len bytes): $f" }
        }
    }
    Write-Host ("  tracked files: " + $files.Count)
    $files | ForEach-Object { Write-Host ('    ' + $_) }
    if ($bad.Count -gt 0) {
        $bad | ForEach-Object { Write-Host ('  [BLOCK] ' + $_) }
        throw 'audit failed - NOT pushing. Send this output.'
    }
    Write-Host '  [PASS] audit clean (no binaries, no game files, no oversized files)'

    Write-Host ''
    Write-Host '=== 4) credential helper ==='
    $helper = (git config --get credential.helper)
    if (-not $helper) {
        $gcm = Get-Command 'git-credential-manager' -ErrorAction SilentlyContinue
        if (-not $gcm) { $gcm = Get-Command 'git-credential-manager-core' -ErrorAction SilentlyContinue }
        if ($gcm) {
            git config --global credential.helper manager
            Write-Host '  [OK] credential.helper set to manager (browser login on first push)'
        } else {
            Write-Host '  [WARN] no credential manager found. If push asks for a password,'
            Write-Host '         install Git for Windows (includes Git Credential Manager) and rerun.'
        }
    } else { Write-Host ("  helper: " + $helper) }

    Write-Host ''
    Write-Host '=== 5) remote must be EMPTY ==='
    $ls = @(git ls-remote "$RepoUrl.git" 2>&1)
    if ($LASTEXITCODE) {
        $ls | ForEach-Object { Write-Host ('  ' + $_) }
        throw "cannot reach $RepoUrl - create the repo first (empty, no README/license/gitignore)"
    }
    if ($ls.Count -gt 0) {
        $ls | Select-Object -First 5 | ForEach-Object { Write-Host ('  ' + $_) }
        throw 'remote is NOT empty. Do NOT force. Recreate an empty repo (README/gitignore/license all off).'
    }
    Write-Host '  [PASS] remote is empty'

    $existing = (git remote)
    if ($existing -contains 'origin') {
        $cur = (git remote get-url origin).Trim()
        if ($cur -ne "$RepoUrl.git" -and $cur -ne $RepoUrl) { throw "origin already points elsewhere: $cur" }
        Write-Host '  (origin already set correctly)'
    } else {
        git remote add origin "$RepoUrl.git"
        if ($LASTEXITCODE) { throw 'remote add failed' }
        Write-Host '  [OK] origin added'
    }

    Write-Host ''
    Write-Host '=== 6) push (a browser window may open for GitHub login) ==='
    git push -u origin main
    if ($LASTEXITCODE) { throw 'push failed - send the messages above (do NOT use --force)' }

    $ErrorActionPreference = $prev
    Write-Host ''
    Write-Host ('PUSHED: ' + $RepoUrl)
    Write-Host ('commit: ' + (git rev-parse --short HEAD))
} finally {
    if ($prev) { $ErrorActionPreference = $prev }
    Pop-Location
}