# write-coop-patch.ps1 -- generate patches/tequila-0.8.2-coop.patch with exact bytes.
# Stage 1 only: camera-yield hunk in hooks.rs::first_person.
$ErrorActionPreference = 'Stop'
$Project = 'C:\Arshia\GTA VI Co-oP'
$Patch   = Join-Path $Project 'patches\tequila-0.8.2-coop.patch'
$null    = New-Item -ItemType Directory -Force -Path (Split-Path $Patch)

$content = @"
diff --git a/apps/larp/src/hooks.rs b/apps/larp/src/hooks.rs
--- a/apps/larp/src/hooks.rs
+++ b/apps/larp/src/hooks.rs
@@ -3396,8 +3396,16 @@
     } {
         Ok(()) => {
             tracing::debug!("hook: the camera selector at title+{:#x} (first-person view, F7 or the menu)", f.rva);
-            // SAFETY: same idle, hash-identified image as the selector above.
-            unsafe { crate::first_person_fov::install(blake3_hex, base) };
+            // COOP (TEQUILA_COOP=1): reserve the scene-camera publication for the co-op
+            // core by NOT installing the host's first-person FOV/lens override. The
+            // selector hook above stays; only the lens override that would redirect the
+            // publisher is skipped. With the flag unset this is byte-identical to stock.
+            if std::env::var_os("TEQUILA_COOP").as_deref() == Some(std::ffi::OsStr::new("1")) {
+                tracing::info!("COOP camera: scene publisher reserved for the co-op core; first-person FOV override inactive");
+            } else {
+                // SAFETY: same idle, hash-identified image as the selector above.
+                unsafe { crate::first_person_fov::install(blake3_hex, base) };
+            }
         }
         Err(e) => tracing::warn!("hook: the camera selector at title+{:#x} not placed: {e}; the first-person option does nothing", f.rva),
     }
"@

[System.IO.File]::WriteAllText($Patch, $content, [System.Text.Encoding]::UTF8)
$bytes = [System.IO.File]::ReadAllBytes($Patch)
$hash  = (Get-FileHash -LiteralPath $Patch -Algorithm SHA256).Hash
Write-Host "Wrote: $Patch"
Write-Host ("Size: {0} bytes | SHA256: {1}" -f $bytes.Length, $hash)
if ($bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
    Write-Host '[WARN] UTF-8 BOM detected - git apply may reject. Re-save without BOM.'
} else {
    Write-Host '[OK ] No BOM.'
}