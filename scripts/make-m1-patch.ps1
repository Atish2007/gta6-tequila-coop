# make-m1-patch.ps1 -- full M1 host patch (4 hunks), generates a reviewable
# patch via git (includes the NEW file), and verifies it applies to a pristine tree.
$ErrorActionPreference = 'Stop'
$Project  = 'C:\Arshia\GTA VI Co-oP'
$Upstream = Join-Path $Project 'upstream\tequila'
$Work     = Join-Path $Project 'work\tequila-coop'
$Verify   = Join-Path $Project 'work\patch-verify'
$Patch    = Join-Path $Project 'patches\tequila-0.8.2-coop.patch'
$Pin      = 'dc9231d5cbbde13a357e1c938f038ff3d7272c9a'

$head = (git -C $Upstream rev-parse HEAD).Trim()
if ($head -ne $Pin) { throw "upstream not at pinned commit: $head" }
if (git -C $Upstream status --porcelain) { throw 'upstream tree is modified; refusing (keep it pristine)' }

foreach ($w in @($Work, $Verify)) { if (Test-Path -LiteralPath $w) { Remove-Item -LiteralPath $w -Recurse -Force } }
git -C $Upstream worktree prune
New-Item -ItemType Directory -Force -Path (Split-Path $Work) | Out-Null

Write-Host '[info] adding build worktree (red git progress is NORMAL)...'
git -C $Upstream worktree add --detach $Work $Pin
if ($LASTEXITCODE) { throw "worktree add failed ($LASTEXITCODE)" }

function Get-Eol([string]$t) { if ($t.Contains("`r`n")) { "`r`n" } else { "`n" } }
function Replace-Once([string]$path, [string]$old, [string]$new) {
    $raw = [System.IO.File]::ReadAllText($path)
    $n = ([regex]::Matches($raw, [regex]::Escape($old))).Count
    if ($n -ne 1) { throw "anchor found $n times (expected 1) in $path" }
    [System.IO.File]::WriteAllText($path, $raw.Replace($old, $new), (New-Object System.Text.UTF8Encoding($false)))
}

# Hunk 1: main.rs -- declare the module
Write-Host '[info] Hunk 1: main.rs'
$m = Join-Path $Work 'apps\larp\src\main.rs'
$eolM = Get-Eol ([System.IO.File]::ReadAllText($m))
Replace-Once $m "mod rain;" ("mod rain;" + $eolM + "mod scripthook_host;")

# Hunk 2: scripthook_host.rs -- hosted co-op core loader (inert until shvi_core.dll exists)
Write-Host '[info] Hunk 2: scripthook_host.rs'
$rust = @'
//! Hosted co-op core startup.
//!
//! Loads `shvi_core.dll` and invokes its hosted entry point with the mapped
//! image info. Gated by `TEQUILA_COOP=1` and the expected build timestamp
//! (GTA VI 1.0.2.1). If the core is missing or fails, logs and continues;
//! with the flag unset this module does nothing, so stock behavior is unchanged.

#[cfg(windows)]
use std::os::windows::ffi::OsStrExt;

#[cfg(windows)]
mod ffi {
    use std::ffi::c_void;
    pub type HMODULE = *mut c_void;
    pub type FARPROC = *mut c_void;
    #[link(name = "kernel32")]
    unsafe extern "system" {
        pub fn LoadLibraryExW(lpLibFileName: *const u16, hFile: *mut c_void, dwFlags: u32) -> HMODULE;
        pub fn GetProcAddress(hModule: HMODULE, lpProcName: *const u8) -> FARPROC;
        pub fn FreeLibrary(hLibModule: HMODULE) -> i32;
    }
    pub const LOAD_LIBRARY_SEARCH_DEFAULT_DIRS: u32 = 0x0000_1000;
}

/// Hosted startup payload passed to the co-op core. Layout is validated at
/// runtime once the real core is built (matches the SHVI hosted ABI).
#[cfg(windows)]
#[repr(C)]
struct TitleInfo {
    struct_size: u32,
    version: u32,
    image_base: *mut std::ffi::c_void,
    image_size: u64,
    exe_path: *const u16,
}

#[cfg(windows)]
type HostedStart = unsafe extern "system" fn(*const TitleInfo) -> i32;

#[cfg(windows)]
pub(crate) fn start(title_dir: &std::path::Path, base: usize, size: u64, timestamp: u32) {
    const SUPPORTED_TIMESTAMP: u32 = 1_794_606_036; // GTA VI build 1.0.2.1
    if std::env::var_os("TEQUILA_COOP").as_deref() != Some(std::ffi::OsStr::new("1")) {
        return;
    }
    if timestamp != SUPPORTED_TIMESTAMP {
        tracing::warn!("scripthook_host: unsupported title timestamp {timestamp} (expected {SUPPORTED_TIMESTAMP}); co-op core not loaded");
        return;
    }

    // Co-op runtime (core DLL, natives, plugins, coop.ini) lives in
    // `coop-runtime/shvi` beside the host when present; else the title dir.
    let host_dir = std::env::current_exe().ok().and_then(|p| p.parent().map(|d| d.to_path_buf()));
    let shvi_dir = host_dir.as_ref().map(|d| d.join("coop-runtime").join("shvi")).filter(|d| d.exists());
    let base_dir = shvi_dir.unwrap_or_else(|| title_dir.to_path_buf());

    let dll = [base_dir.join("shvi_core.dll"), title_dir.join("shvi_core.dll")]
        .into_iter()
        .find(|p| p.exists());
    let Some(dll) = dll else {
        tracing::warn!("scripthook_host: shvi_core.dll not found; co-op core not loaded");
        return;
    };

    let wide: Vec<u16> = dll.as_os_str().encode_wide().chain(std::iter::once(0)).collect();
    // SAFETY: `wide` is nul-terminated and the flags are valid.
    let module = unsafe { ffi::LoadLibraryExW(wide.as_ptr(), std::ptr::null_mut(), ffi::LOAD_LIBRARY_SEARCH_DEFAULT_DIRS) };
    if module.is_null() {
        tracing::warn!("scripthook_host: LoadLibraryExW failed for {}", dll.display());
        return;
    }

    // SAFETY: `module` is loaded and the export name is a nul-terminated C string.
    let entry = unsafe { ffi::GetProcAddress(module, b"victory_on_title_mapped\0".as_ptr()) };
    if entry.is_null() {
        // SAFETY: no exported function was called; this is our loader reference.
        unsafe { ffi::FreeLibrary(module) };
        tracing::warn!("scripthook_host: shvi_core.dll has no hosted startup export");
        return;
    }

    // Point the core at the co-op runtime directory so it finds natives/plugins.
    // The core derives its data root as parent(exe_path)\shvi, so the fake
    // title path must sit one level ABOVE the folder holding shvi_core.dll.
    // Otherwise the core looks in shvi\shvi\ and finds no natives or plugins.
    let fake_root = dll.parent().and_then(|p| p.parent()).unwrap_or(title_dir);
    let exe_path = fake_root.join("game_scarlett_master.exe");
    let path_wide: Vec<u16> = exe_path.as_os_str().encode_wide().chain(std::iter::once(0)).collect();
    let path_leak: &'static [u16] = Box::leak(path_wide.into_boxed_slice());

    let info = TitleInfo {
        struct_size: std::mem::size_of::<TitleInfo>() as u32,
        version: 1,
        image_base: base as *mut std::ffi::c_void,
        image_size: size,
        exe_path: path_leak.as_ptr(),
    };

    // SAFETY: the export implements the hosted ABI and the mapped image stays
    // alive for the lifetime of the process.
    let hosted: HostedStart = unsafe { std::mem::transmute(entry) };
    let result = unsafe { hosted(&info) };
    if result == 0 {
        tracing::info!("scripthook_host: co-op core accepted hosted startup (base={base:#x}, size={size:#x})");
    } else {
        tracing::warn!("scripthook_host: co-op core rejected hosted startup with code {result}");
    }
}

#[cfg(not(windows))]
pub(crate) fn start(_title_dir: &std::path::Path, _base: usize, _size: u64, _timestamp: u32) {
    // Co-op core is Windows-only.
}
'@
$rust = ($rust -replace "`r`n", "`n") -replace "`n", "`r`n"
[System.IO.File]::WriteAllText((Join-Path $Work 'apps\larp\src\scripthook_host.rs'), $rust, (New-Object System.Text.UTF8Encoding($false)))

# Hunk 3: hooks.rs -- camera-yield for co-op (same verified Stage-1 hunk)
Write-Host '[info] Hunk 3: hooks.rs'
$h = Join-Path $Work 'apps\larp\src\hooks.rs'
$eolH = Get-Eol ([System.IO.File]::ReadAllText($h))
$oldH = "            // SAFETY: same idle, hash-identified image as the selector above." + $eolH + "            unsafe { crate::first_person_fov::install(blake3_hex, base) };"
$newH = @(
    "            // COOP (TEQUILA_COOP=1): reserve the scene-camera publication for the co-op",
    "            // core by NOT installing the host's first-person FOV/lens override. The",
    "            // selector hook above stays; only the lens override that would redirect the",
    "            // publisher is skipped. With the flag unset this is byte-identical to stock.",
    '            if std::env::var_os("TEQUILA_COOP").as_deref() == Some(std::ffi::OsStr::new("1")) {',
    '                tracing::info!("COOP camera: scene publisher reserved for the co-op core; first-person FOV override inactive");',
    "            } else {",
    "                // SAFETY: same idle, hash-identified image as the selector above.",
    "                unsafe { crate::first_person_fov::install(blake3_hex, base) };",
    "            }"
) -join $eolH
Replace-Once $h $oldH $newH

# Hunk 4: run.rs -- call the loader right before deferred_mods.load()
Write-Host '[info] Hunk 4: run.rs'
$r = Join-Path $Work 'apps\larp\src\run.rs'
$eolR = Get-Eol ([System.IO.File]::ReadAllText($r))
$newR = "    // COOP: load the hosted co-op core before deferred mods (if TEQUILA_COOP=1 and build matches)." + $eolR + "    crate::scripthook_host::start(title_dir, image.base(), image.info().size_of_image as u64, image.info().timestamp);" + $eolR + "    deferred_mods.load();"
Replace-Once $r "    deferred_mods.load();" $newR

# Generate the patch from STAGED changes (git add -A includes the new file)
Write-Host '[info] generating patch from staged changes...'
git -C $Work add -A
git -C $Work diff --cached --output="$Patch"
if ($LASTEXITCODE -or -not (Test-Path -LiteralPath $Patch)) { throw 'git diff --cached did not write the patch' }
Write-Host ("[info] patch written: {0} bytes -> {1}" -f (Get-Item -LiteralPath $Patch).Length, $Patch)

# Verify the patch applies to a pristine tree
Write-Host '[info] verifying patch on a pristine worktree...'
git -C $Upstream worktree add --detach $Verify $Pin
if ($LASTEXITCODE) { throw 'verify worktree add failed' }
git -C $Verify apply --check --whitespace=error-all "$Patch"
if ($LASTEXITCODE) { throw 'patch failed --check on pristine tree (drift)' }
git -C $Verify apply --whitespace=error-all "$Patch"
if ($LASTEXITCODE) { throw 'patch failed to apply on pristine tree' }
git -C $Upstream worktree remove --force $Verify

Write-Host "Applied OK. Build work tree: $Work"
git -C $Work status --short
git -C $Work diff --cached --stat