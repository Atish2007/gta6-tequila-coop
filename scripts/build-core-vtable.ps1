# build-core-vtable.ps1 -- patch the core overlay to hook the REAL chain's vtable,
# build it, gate on the WARP overlay regression tests, then deploy.
# Run inside Developer PowerShell for VS 2026. Upstream sources stay pristine.
$ErrorActionPreference = 'Stop'
$Project = 'C:\Arshia\GTA VI Co-oP'
$Pristine = Join-Path $Project 'upstream\source\scripthook-vi'
$WorkSrc  = Join-Path $Project 'work\core-src\scripthook-vi'
$Build    = Join-Path $Project 'work\core-build'
$Probe    = Join-Path $Project 'upstream\4PlayersCoop\probe'
$Deps     = Join-Path $Project 'upstream\source'
$Run      = Join-Path $Project 'run\tequila-coop'
$Shvi     = Join-Path $Run 'coop-runtime\shvi'
$OldHash  = 'A3273DCC27D53917258827504ABDA4209BE53EFD50105D71EEE34273A5BE5151'
$stamp    = Get-Date -Format 'yyyyMMdd-HHmmss'

if (-not (Get-Command cl.exe -ErrorAction SilentlyContinue)) {
    throw 'cl.exe not on PATH - open "Developer PowerShell for VS 2026" and run this script there.'
}
if (-not (Test-Path -LiteralPath $Pristine -PathType Container)) { throw "missing: $Pristine" }

# ---- 1) fresh work copy ----
Write-Host '[1/7] copying core source to work dir...'
$workRoot = Split-Path $WorkSrc
if (Test-Path -LiteralPath $workRoot) { Remove-Item -LiteralPath $workRoot -Recurse -Force }
New-Item -ItemType Directory -Force -Path $workRoot | Out-Null
Copy-Item -LiteralPath $Pristine -Destination $WorkSrc -Recurse -Force

# ---- 2) exact-match edits ----
Write-Host '[2/7] applying vtable patch (exact anchors, fail on drift)...'
$ov = Join-Path $WorkSrc 'src\core\overlay_d3d12.cpp'
$raw = [System.IO.File]::ReadAllText($ov)
$eol = if ($raw.Contains("`r`n")) { "`r`n" } else { "`n" }
function Norm([string]$t) { ($t -replace "`r`n", "`n") -replace "`n", $eol }
function Replace-Once([string]$text, [string]$old, [string]$new, [string]$what) {
    $n = ([regex]::Matches($text, [regex]::Escape($old))).Count
    if ($n -ne 1) { throw "anchor '$what' found $n time(s), expected 1 - stopping" }
    $text.Replace($old, $new)
}

# 2a) Global: per-vtable originals + mutex
$a1 = Norm @'
    std::mutex mapMu;  // swap chain -> queue, from the creation hooks (AddRef'd queues)
    std::unordered_map<void*, ID3D12CommandQueue*> queues;
'@
$i1 = Norm @'

    // Vtable path: a translation-layer host may present through the chain's own
    // method table without entering the probed dxgi code (a different swap-chain
    // class than the WARP probe's). Originals are kept per vtable; entries live
    // for the process (vtables are module memory).
    struct VtOriginals {
        PresentPfn present = nullptr;
        Present1Pfn present1 = nullptr;
        ResizeBuffersPfn resize = nullptr;
        ResizeBuffers1Pfn resize1 = nullptr;
    };
    std::mutex vtMu;
    std::unordered_map<void*, VtOriginals> vtOriginals;
'@
$raw = Replace-Once $raw $a1 ($a1 + $i1) 'Global members'

# 2b) detours + PatchChainVtable, inserted right before Created()
$a2 = Norm '// A new swap chain: remember its queue if it is a D3D12 one.'
$i2 = Norm @'
// ------------------------------------------------------------------ vtable path
// The creation hooks swap the four entries on each new D3D12 chain's vtable, so
// a host presenting via its own COM call path is seen too. t_depth keeps this
// path and the code hooks from drawing twice when both cover the same class.
void* Slot(void* obj, int slot);  // defined in the install section below

HRESULT STDMETHODCALLTYPE VtPresent(IDXGISwapChain* sc, UINT sync, UINT flags) {
    PresentPfn orig = nullptr;
    {
        std::lock_guard<std::mutex> lock(G->vtMu);
        const auto it = G->vtOriginals.find(*reinterpret_cast<void**>(sc));
        if (it != G->vtOriginals.end()) orig = it->second.present;
    }
    if (!orig) return DXGI_ERROR_INVALID_CALL;
    ID3D12CommandQueue* lastDirect = std::exchange(t_lastDirect, nullptr);
    if (t_depth == 0 && !(flags & DXGI_PRESENT_TEST)) OnPresent(sc, lastDirect);
    ++t_depth;
    const HRESULT hr = orig(sc, sync, flags);
    --t_depth;
    return hr;
}

HRESULT STDMETHODCALLTYPE VtPresent1(IDXGISwapChain1* sc, UINT sync, UINT flags,
                                     const DXGI_PRESENT_PARAMETERS* params) {
    Present1Pfn orig = nullptr;
    {
        std::lock_guard<std::mutex> lock(G->vtMu);
        const auto it = G->vtOriginals.find(*reinterpret_cast<void**>(sc));
        if (it != G->vtOriginals.end()) orig = it->second.present1;
    }
    if (!orig) return DXGI_ERROR_INVALID_CALL;
    ID3D12CommandQueue* lastDirect = std::exchange(t_lastDirect, nullptr);
    if (t_depth == 0 && !(flags & DXGI_PRESENT_TEST)) OnPresent(sc, lastDirect);
    ++t_depth;
    const HRESULT hr = orig(sc, sync, flags, params);
    --t_depth;
    return hr;
}

HRESULT STDMETHODCALLTYPE VtResize(IDXGISwapChain* sc, UINT count, UINT w, UINT h, DXGI_FORMAT f, UINT flags) {
    ResizeBuffersPfn orig = nullptr;
    {
        std::lock_guard<std::mutex> lock(G->vtMu);
        const auto it = G->vtOriginals.find(*reinterpret_cast<void**>(sc));
        if (it != G->vtOriginals.end()) orig = it->second.resize;
    }
    if (!orig) return DXGI_ERROR_INVALID_CALL;
    if (t_depth == 0) OnResize(sc);
    ++t_depth;
    const HRESULT hr = orig(sc, count, w, h, f, flags);
    --t_depth;
    return hr;
}

HRESULT STDMETHODCALLTYPE VtResize1(IDXGISwapChain3* sc, UINT count, UINT w, UINT h, DXGI_FORMAT f, UINT flags,
                                    const UINT* nodeMasks, IUnknown* const* queues) {
    ResizeBuffers1Pfn orig = nullptr;
    {
        std::lock_guard<std::mutex> lock(G->vtMu);
        const auto it = G->vtOriginals.find(*reinterpret_cast<void**>(sc));
        if (it != G->vtOriginals.end()) orig = it->second.resize1;
    }
    if (!orig) return DXGI_ERROR_INVALID_CALL;
    if (t_depth == 0) OnResize(sc);
    ++t_depth;
    const HRESULT hr = orig(sc, count, w, h, f, flags, nodeMasks, queues);
    --t_depth;
    return hr;
}

// Swap the entries on this chain's class vtable (once per distinct vtable).
// Originals are published before any entry is swapped, so a present racing the
// swap always finds a forward target. Entries are never removed.
void PatchChainVtable(IDXGISwapChain* sc) {
    if (!G || !sc) return;
    void* vt = *reinterpret_cast<void**>(sc);
    {
        std::lock_guard<std::mutex> lock(G->vtMu);
        if (G->vtOriginals.count(vt)) return;
    }
    IDXGISwapChain1* sc1 = nullptr;
    IDXGISwapChain3* sc3 = nullptr;
    const bool has1 = SUCCEEDED(sc->QueryInterface(IID_PPV_ARGS(&sc1)));
    const bool has3 = has1 && SUCCEEDED(sc->QueryInterface(IID_PPV_ARGS(&sc3)));
    SafeRelease(sc1);
    SafeRelease(sc3);
    const Slots s = VtableSlots();
    Global::VtOriginals o;
    o.present = reinterpret_cast<PresentPfn>(Slot(sc, s.scPresent));
    o.resize = reinterpret_cast<ResizeBuffersPfn>(Slot(sc, s.scResizeBuffers));
    if (has1) o.present1 = reinterpret_cast<Present1Pfn>(Slot(sc, s.scPresent1));
    if (has3) o.resize1 = reinterpret_cast<ResizeBuffers1Pfn>(Slot(sc, s.scResizeBuffers1));
    int lo = s.scPresent, hi = s.scPresent;
    if (s.scResizeBuffers < lo) lo = s.scResizeBuffers;
    if (s.scResizeBuffers > hi) hi = s.scResizeBuffers;
    if (has1) {
        if (s.scPresent1 < lo) lo = s.scPresent1;
        if (s.scPresent1 > hi) hi = s.scPresent1;
    }
    if (has3) {
        if (s.scResizeBuffers1 < lo) lo = s.scResizeBuffers1;
        if (s.scResizeBuffers1 > hi) hi = s.scResizeBuffers1;
    }
    void** base = static_cast<void**>(vt);
    const SIZE_T bytes = SIZE_T(hi - lo + 1) * sizeof(void*);
    DWORD was = 0;
    if (!VirtualProtect(base + lo, bytes, PAGE_READWRITE, &was)) {
        SHVI_LOG("overlay: vtable %p not writable (err %lu); code hooks only", vt, GetLastError());
        return;
    }
    {
        std::lock_guard<std::mutex> lock(G->vtMu);
        if (G->vtOriginals.count(vt)) {  // another thread patched it while we queried
            VirtualProtect(base + lo, bytes, was, &was);
            return;
        }
        G->vtOriginals.emplace(vt, o);
        base[s.scPresent] = reinterpret_cast<void*>(&VtPresent);
        base[s.scResizeBuffers] = reinterpret_cast<void*>(&VtResize);
        if (has1) base[s.scPresent1] = reinterpret_cast<void*>(&VtPresent1);
        if (has3) base[s.scResizeBuffers1] = reinterpret_cast<void*>(&VtResize1);
    }
    VirtualProtect(base + lo, bytes, was, &was);
    SHVI_LOG("overlay: vtable %p patched (Present %s%s)", vt, ModuleRva(o.present).c_str(),
             has3 ? ", Present1, ResizeBuffers1" : (has1 ? ", Present1" : ""));
}

'@
$raw = Replace-Once $raw $a2 ($i2 + $a2) 'vtable block insertion point'

# 2c) call it from Created(), after the queue map update
$a3 = Norm @'
        auto& slot = G->queues[sc];
        if (slot) slot->Release();
        slot = q;
    }
'@
$raw = Replace-Once $raw $a3 ($a3 + (Norm "    PatchChainVtable(sc);  // vtable path: hosts presenting via their own COM call`n")) 'Created call site'
[System.IO.File]::WriteAllText($ov, $raw, [System.Text.UTF8Encoding]::new($false))
Write-Host '  [OK] 3 edits applied'

# ---- 3) provenance patch ----
Write-Host '[3/7] generating provenance diff...'
$patchFile = Join-Path $Project "patches\shvi-overlay-vtable-$stamp.patch"
New-Item -ItemType Directory -Force -Path (Split-Path $patchFile) | Out-Null
$prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
git diff --no-index --output="$patchFile" -- "$Pristine\src\core\overlay_d3d12.cpp" "$WorkSrc\src\core\overlay_d3d12.cpp"
$rc = $LASTEXITCODE; $ErrorActionPreference = $prev
if ($rc -gt 1 -or -not (Test-Path -LiteralPath $patchFile)) { throw "git diff failed ($rc)" }
Write-Host ("  patch: {0} bytes" -f (Get-Item -LiteralPath $patchFile).Length)

# ---- 4) configure ----
Write-Host '[4/7] configuring (NMake, Release, offline deps)...'
$cfgArgs = @(
    '-S', $Probe, '-B', $Build, '-G', 'NMake Makefiles',
    '-DCMAKE_BUILD_TYPE=Release',
    "-DSHVI_SOURCE_DIR=$WorkSrc",
    '-DLARP_BUILD_SHVI_CAMERA_CORE=ON',
    "-DFETCHCONTENT_SOURCE_DIR_MINHOOK=$(Join-Path $Deps 'minhook')",
    "-DFETCHCONTENT_SOURCE_DIR_IMGUI=$(Join-Path $Deps 'imgui')",
    "-DFETCHCONTENT_SOURCE_DIR_ZYCORE=$(Join-Path $Deps 'zycore')",
    "-DFETCHCONTENT_SOURCE_DIR_ZYDIS=$(Join-Path $Deps 'zydis')",
    '-DFETCHCONTENT_FULLY_DISCONNECTED=ON'
)
$prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
& cmake @cfgArgs 2>&1 | Tee-Object -FilePath (Join-Path $Project 'core-configure.log')
$rc = $LASTEXITCODE; $ErrorActionPreference = $prev
if ($rc) { throw "configure failed ($rc) - send core-configure.log tail" }

# ---- 5) build ----
Write-Host '[5/7] building core + WARP test (few minutes)...'
$prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
& cmake --build $Build --target larp_camera_core 2>&1 | Tee-Object -FilePath (Join-Path $Project 'core-build.log')
$rc1 = $LASTEXITCODE
& cmake --build $Build --target shvi_overlay_warp 2>&1 | Tee-Object -FilePath (Join-Path $Project 'core-build.log') -Append
$rc2 = $LASTEXITCODE
$ErrorActionPreference = $prev
if ($rc1 -or $rc2) { throw "build failed ($rc1/$rc2) - send core-build.log tail" }

# ---- 6) WARP regression gate (no game needed) ----
Write-Host '[6/7] running overlay WARP regression tests...'
$prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
& ctest --test-dir $Build -R overlay_warp --output-on-failure 2>&1 | Tee-Object -FilePath (Join-Path $Project 'core-tests.log')
$rc = $LASTEXITCODE; $ErrorActionPreference = $prev
if ($rc) { throw "WARP tests FAILED ($rc) - NOT deploying. Send core-tests.log" }
Write-Host '  [PASS] all overlay WARP tests'

# ---- 7) deploy ----
Write-Host '[7/7] deploying...'
$newDll = Join-Path $Build 'shvi\shvi_core.dll'
if (-not (Test-Path -LiteralPath $newDll -PathType Leaf)) {
    $newDll = Join-Path $Build 'shvi\Release\shvi_core.dll'
    if (-not (Test-Path -LiteralPath $newDll -PathType Leaf)) { throw "built dll not found under $Build\shvi" }
}
$newHash = (Get-FileHash -LiteralPath $newDll -Algorithm SHA256).Hash
$bk = Join-Path $Project "backup\core-$stamp"
New-Item -ItemType Directory -Force -Path $bk | Out-Null
Copy-Item -LiteralPath (Join-Path $Shvi 'shvi_core.dll') -Destination $bk -Force
Copy-Item -LiteralPath $newDll -Destination (Join-Path $Shvi 'shvi_core.dll') -Force
$stage = Join-Path $Project 'work\tequila-coop\target\release\coop-runtime\shvi\shvi_core.dll'
if (Test-Path -LiteralPath (Split-Path $stage) -PathType Container) { Copy-Item -LiteralPath $newDll -Destination $stage -Force }

# update the probe's expected hash (guarded exact replace)
$probeScript = Join-Path $Project 'scripts\Play-Coop-Probe.ps1'
$ps = [System.IO.File]::ReadAllText($probeScript)
$n = ([regex]::Matches($ps, [regex]::Escape($OldHash))).Count
if ($n -eq 1) {
    [System.IO.File]::WriteAllText($probeScript, $ps.Replace($OldHash, $newHash), [System.Text.UTF8Encoding]::new($false))
    Write-Host '  [OK] probe expected hash updated'
} else { Write-Host "  [WARN] old hash found $n time(s) in probe - update it manually to: $newHash" }

# provenance note
$note = Join-Path $Project 'docs\PROVENANCE-NOTES.md'
New-Item -ItemType Directory -Force -Path (Split-Path $note) | Out-Null
Add-Content -LiteralPath $note -Encoding UTF8 -Value @"

## shvi_core.dll rebuild - vtable overlay fix ($stamp)
- Base: 4PlayersCoop-v2.1.0-Corresponding-Source.zip (sha256 4bd66043054d1ea26b29b0b51188882f9733733757c92af1c1efeb05bbabcf31), tree source/scripthook-vi (GPL-3.0, ScriptHook VI).
- Change: patches/shvi-overlay-vtable-$stamp.patch - hook the created D3D12 chain's vtable (Present/Present1/ResizeBuffers/ResizeBuffers1) in addition to the WARP-probed code hooks; fixes overlay starvation under Tequila (host presents via COM vtable; proof: probe-20261229-1255, host watcher 52.3 present/s vs core submitted=0).
- Built with: MSVC (cl on PATH), CMake NMake Makefiles, Release; deps minhook/imgui/zycore/zydis from the same archive; WARP overlay regression tests passed before deploy.
- New shvi_core.dll sha256: $newHash
- Previous dll backed up at backup/core-$stamp; plugin story_probe.asi unchanged (8D8DB114...).
"@
Write-Host ''
Write-Host "NEW CORE SHA256: $newHash"
Write-Host 'Done. Next: run the probe with -WithPlugin and press LB + D-pad Left in Story Mode.'