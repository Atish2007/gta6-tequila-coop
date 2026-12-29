$ErrorActionPreference = 'Stop'
$Project  = 'C:\Arshia\GTA VI Co-oP'
$Upstream = Join-Path $Project 'upstream\tequila'
$Work     = Join-Path $Project 'work\tequila-coop'
$PatchesDir = Join-Path $Project 'patches'
$Pin      = 'dc9231d5cbbde13a357e1c938f038ff3d7272c9a'

$head = (git -C $Upstream rev-parse HEAD).Trim()
if ($head -ne $Pin) { throw "upstream not at pinned commit: $head" }
if (git -C $Upstream status --porcelain) { throw 'upstream tree is modified; refusing (keep it pristine)' }

if (Test-Path -LiteralPath $Work) {
    Write-Host '[info] removing leftover work dir'
    Remove-Item -LiteralPath $Work -Recurse -Force
}
git -C $Upstream worktree prune
if ($LASTEXITCODE) { throw "worktree prune failed ($LASTEXITCODE)" }
New-Item -ItemType Directory -Force -Path (Split-Path $Work) | Out-Null
Write-Host '[info] adding worktree (red git progress is NORMAL)...'
git -C $Upstream worktree add --detach $Work $Pin
if ($LASTEXITCODE) { throw "worktree add failed ($LASTEXITCODE)" }

# Hunk 1: main.rs — add mod scripthook_host;
Write-Host '[info] Hunk 1: main.rs — adding mod declaration'
$mainPath = Join-Path $Work 'apps\larp\src\main.rs'
$mainContent = Get-Content -LiteralPath $mainPath -Raw -Encoding UTF8
$mainContent = $mainContent -replace '(?m)^(mod rain;)$', "`$1`nmod scripthook_host;"
[System.IO.File]::WriteAllText($mainPath, $mainContent, [System.Text.UTF8Encoding]::new($false))

# Hunk 2: scripthook_host.rs — new module
Write-Host '[info] Hunk 2: scripthook_host.rs — creating hosted core loader'
$hostPath = Join-Path $Work 'apps\larp\src\scripthook_host.rs'
$hostCode = @'
//! Hosted ScriptHook VI core startup for co-op.
//! Loads shvi_core.dll from the game folder and calls its hosted entry point
//! (victory_on_title_mapped) with the mapped image info. Gated by TEQUILA_COOP=1
//! and the expected game build timestamp (1.0.2.1 = 1794606036).
//! If the core is missing or fails to load, logs a warning and continues.

#[cfg(windows)]
use std::ffi::{c_void, OsStr};
#[cfg(windows)]
use std::path::Path;
#[cfg(windows)]
use std::ptr;

#[cfg(windows)]
use windows_sys::Win32::Foundation::HMODULE;
#[cfg(windows)]
use windows_sys::Win32::System::LibraryLoader::{FreeLibrary, GetProcAddress, LoadLibraryExW};
#[cfg(windows)]
const LOAD_LIBRARY_SEARCH_DEFAULT_DIRS: u32 = 0x00001000;

/// Title info passed to the core's hosted entry point. Matches ScriptHook VI ABI 1.8.
#[cfg(windows)]
#[repr(C)]
struct TitleInfo {
    struct_size: u32,
    version: u32,
    image_base: *mut c_void,
    image_size: u64,
    exe_path: *const u16,
}

#[cfg(windows)]
type HostedStart = unsafe extern "system" fn(*const TitleInfo) -> i32;

/// Start the locally installed trainer core once the supported image is mapped
/// and bound, before the title runs. When disabled or the core is missing,
/// performs no filesystem work beyond the path check.
#[cfg(windows)]
pub(crate) fn start(title_dir: &Path, base: usize, size: u64, timestamp: u32) {
    const SUPPORTED_TIMESTAMP: u32 = 1794606036; // GTA VI 1.0.2.1
    if std::env::var_os("TEQUILA_COOP").as_deref() != Some(OsStr::new("1")) {
        return;
    }
    if timestamp != SUPPORTED_TIMESTAMP {
        eprintln!("ScriptHook VI skipped: unsupported title timestamp {timestamp} (expected {SUPPORTED_TIMESTAMP}).");
        return;
    }

    let dll = title_dir.join("shvi_core.dll");
    if !dll.exists() {
        eprintln!("ScriptHook VI skipped: shvi_core.dll not found at {}.", dll.display());
        return;
    }

    // SAFETY: the path is valid and nul-terminated by OsStr encoding.
    let module: HMODULE = unsafe {
        let wide: Vec<u16> = dll.as_os_str().encode_wide().chain(std::iter::once(0)).collect();
        LoadLibraryExW(wide.as_ptr(), ptr::null_mut(), LOAD_LIBRARY_SEARCH_DEFAULT_DIRS)
    };
    if module.is_null() {
        eprintln!(
            "ScriptHook VI could not load the local core: {}.",
            std::io::Error::last_os_error()
        );
        return;
    }

    // SAFETY: the module is loaded and the export name is a C string.
    let entry = unsafe { GetProcAddress(module, b"victory_on_title_mapped\0".as_ptr().cast()) };
    if entry.is_null() {
        // SAFETY: no exported function has been called and this is our loader reference.
        unsafe { FreeLibrary(module) };
        eprintln!("ScriptHook VI skipped: the local core has no hosted startup export.");
        return;
    }

    // The fake title path selects the local shvi directory. Keep it for the
    // life of the process, including any deferred initialization by the core.
    let exe_path_fake = title_dir.join("game_scarlett_master.exe");
    let path_wide: Vec<u16> = exe_path_fake.as_os_str().encode_wide().chain(std::iter::once(0)).collect();
    let path = Box::leak(path_wide.into_boxed_slice());

    let info = TitleInfo {
        struct_size: std::mem::size_of::<TitleInfo>() as u32,
        version: 1,
        image_base: base as *mut c_void,
        image_size: size,
        exe_path: path.as_ptr(),
    };

    // SAFETY: the named export has the published hosted ABI. The caller keeps
    // the bound image mapped throughout execution. Keep the loaded DLL alive
    // because hosted startup may have started a worker or installed callbacks.
    let result: i32 = unsafe { std::mem::transmute::<*const c_void, HostedStart>(entry)(&info) };
    if result == 0 {
        eprintln!(
            "ScriptHook VI accepted hosted startup (image_base={:#x}, size={:#x}). See the local shvi.log for initialization.",
            base, size
        );
    } else {
        eprintln!(
            "ScriptHook VI rejected hosted startup with code {result}. Continuing the title without co-op core."
        );
    }
}

#[cfg(not(windows))]
pub(crate) fn start(_title_dir: &Path, _base: usize, _size: u64, _timestamp: u32) {
    // Co-op core is Windows-only (DirectX, ScriptHook VI).
}
'@
[System.IO.File]::WriteAllText($hostPath, $hostCode, [System.Text.UTF8Encoding]::new($false))

# Hunk 3: hooks.rs — camera-yield for co-op
Write-Host '[info] Hunk 3: hooks.rs — camera-yield for co-op'
$hooksPath = Join-Path $Work 'apps\larp\src\hooks.rs'
$hooksContent = Get-Content -LiteralPath $hooksPath -Raw -Encoding UTF8
$oldBlock = @"
            // SAFETY: same idle, hash-identified image as the selector above.
            unsafe { crate::first_person_fov::install(blake3_hex, base) };
"@
$newBlock = @"
            // COOP (TEQUILA_COOP=1): reserve the scene-camera publication for the co-op
            // core by NOT installing the host's first-person FOV/lens override. The
            // selector hook above stays; only the lens override that would redirect the
            // publisher is skipped. With the flag unset this is byte-identical to stock.
            if std::env::var_os("TEQUILA_COOP").as_deref() == Some(std::ffi::OsStr::new("1")) {
                tracing::info!("COOP camera: scene publisher reserved for the co-op core; first-person FOV override inactive");
            } else {
                unsafe { crate::first_person_fov::install(blake3_hex, base) };
            }
"@
$hooksContent = $hooksContent -replace [regex]::Escape($oldBlock), $newBlock
[System.IO.File]::WriteAllText($hooksPath, $hooksContent, [System.Text.UTF8Encoding]::new($false))

# Hunk 4: run.rs — call scripthook_host::start() before deferred_mods.load()
Write-Host '[info] Hunk 4: run.rs — calling hosted core startup'
$runPath = Join-Path $Work 'apps\larp\src\run.rs'
$runContent = Get-Content -LiteralPath $runPath -Raw -Encoding UTF8
$runContent = $runContent -replace '(?m)^(    deferred_mods\.load\(\);)$', "    crate::scripthook_host::start(title_dir, image.base(), image.info().size_of_image as u64, image.info().timestamp);`n`$1"
[System.IO.File]::WriteAllText($runPath, $runContent, [System.Text.UTF8Encoding]::new($false))

Write-Host '[info] Changes applied to worktree'
Write-Host 'Work tree: ' $Work
git -C $Work status --short

# Save the patch for documentation (optional)
if (-not (Test-Path -LiteralPath $PatchesDir)) {
    New-Item -ItemType Directory -Force -Path $PatchesDir | Out-Null
}
Write-Host '[info] Generating patch file for documentation...'
git -C $Work diff --output="$PatchesDir\tequila-0.8.2-coop.patch"
if ($LASTEXITCODE -or -not (Test-Path -LiteralPath "$PatchesDir\tequila-0.8.2-coop.patch")) {
    Write-Host '[warn] patch file generation failed; continuing anyway'
} else {
    Write-Host ("[info] patch written: " + (Get-Item "$PatchesDir\tequila-0.8.2-coop.patch").Length + " bytes")
}