$ErrorActionPreference = 'Stop'
$path = 'C:\Arshia\GTA VI Co-oP\plugin\src\main.cpp'
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$bk = "C:\Arshia\GTA VI Co-oP\backup\menu-flicker-$stamp"
New-Item -ItemType Directory -Force -Path $bk | Out-Null
function Sha([string]$s){[BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($s))).Replace('-','').ToLowerInvariant()}
$raw=[IO.File]::ReadAllText($path)
$eol= if($raw.Contains("`r`n")){"`r`n"}else{"`n"}
$t=$raw -replace "`r`n","`n"
if((Sha $t) -ne '5e3293f2284fb0e3cdcd96cb8758007da4204c25247b46bc535720fdf1a2198d'){throw 'main.cpp not the expected revision - nothing changed'}
$old=@'
        // The fiber scheduler can pass many times per rendered frame (wait(0)
        // resumes on every pass). Sleep ~16 ms so logic runs at ~60 Hz and
        // native pressure stays polite; all FSM rules are time-based.
        shvi::wait(16);
'@
$new=@'
        // Draw cadence must cover EVERY present. The host renders up to 240 fps,
        // but a 16 ms fiber refills the shared draw list only ~60x/s, so ~3 of 4
        // presents saw an empty list and the menu flickered/faded. The prior art
        // yields 0 while the menu is open (story_probe.cpp main loop:
        // script_wait((... || menu.IsOpen()) ? 0 : 30)) so the fiber refills before
        // every present. Match it: 0 while the menu is open, 16 while playing.
        shvi::wait((g_menu && g_menu->IsOpen()) ? 0u : 16u);
'@
$old=$old -replace "`r`n","`n"; $new=$new -replace "`r`n","`n"
if(([regex]::Matches($t,[regex]::Escape($old))).Count -ne 1){throw 'anchor not found exactly once - nothing changed'}
$t=$t.Replace($old,$new)
if($t -match 'shvi::wait\(16\);'){throw 'old wait still present - nothing changed'}
if($t -notmatch 'IsOpen\(\)\) \? 0u : 16u'){throw 'new wait missing - nothing changed'}
Copy-Item -LiteralPath $path -Destination (Join-Path $bk 'main.cpp') -Force
[IO.File]::WriteAllText($path,($t -replace "`n",$eol),(New-Object Text.UTF8Encoding($false)))
Write-Host ('[OK] main.cpp patched  sha256=' + (Sha $t))
Write-Host ('Backup: ' + $bk)