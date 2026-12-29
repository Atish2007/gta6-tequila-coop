# inspect-coop-binaries.ps1 -- READ-ONLY PE inspection. No execution, no writes.
# Reads the export/import tables of the co-op core and plugin to verify the
# hosted ABI entry point and the plugin->core binding before any game launch.
$ErrorActionPreference = 'Stop'
$Shvi = 'C:\Arshia\GTA VI Co-oP\work\tequila-coop\target\release\coop-runtime\shvi'

function Read-PE([string]$path) {
    $b = [System.IO.File]::ReadAllBytes($path)
    $e = [BitConverter]::ToInt32($b, 0x3C)
    if ([BitConverter]::ToUInt32($b, $e) -ne 0x00004550) { throw "not a PE image: $path" }
    $coff = $e + 4
    $optSize = [BitConverter]::ToUInt16($b, $coff + 16)
    $opt  = $coff + 20
    $magic = [BitConverter]::ToUInt16($b, $opt)
    $is64 = ($magic -eq 0x20B)
    $dd   = $opt + $(if ($is64) { 112 } else { 96 })
    $secs = @()
    $nsec = [BitConverter]::ToUInt16($b, $coff + 2)
    for ($i = 0; $i -lt $nsec; $i++) {
        $s = $opt + $optSize + $i * 40
        $secs += [pscustomobject]@{
            VA = [BitConverter]::ToUInt32($b, $s + 12); VSize = [BitConverter]::ToUInt32($b, $s + 8)
            Raw = [BitConverter]::ToUInt32($b, $s + 20); RSize = [BitConverter]::ToUInt32($b, $s + 16)
        }
    }
    [pscustomobject]@{
        Bytes = $b; Sections = $secs; Is64 = $is64
        Machine = [BitConverter]::ToUInt16($b, $coff)
        Timestamp = [BitConverter]::ToUInt32($b, $coff + 4)
        ExportRva = [BitConverter]::ToUInt32($b, $dd)
        ImportRva = [BitConverter]::ToUInt32($b, $dd + 8)
    }
}
function RvaToOff($pe, [uint32]$rva) {
    foreach ($s in $pe.Sections) {
        $span = [Math]::Max($s.VSize, $s.RSize)
        if ($rva -ge $s.VA -and $rva -lt ($s.VA + $span)) { return [int]($rva - $s.VA + $s.Raw) }
    }
    return -1
}
function CStr($b, [int]$off) {
    if ($off -lt 0) { return '' }
    $sb = New-Object System.Text.StringBuilder
    while ($off -lt $b.Length -and $b[$off] -ne 0) { [void]$sb.Append([char]$b[$off]); $off++ }
    $sb.ToString()
}
function Get-Exports($pe) {
    if ($pe.ExportRva -eq 0) { return @() }
    $o = RvaToOff $pe $pe.ExportRva
    if ($o -lt 0) { return @() }
    $n = [BitConverter]::ToUInt32($pe.Bytes, $o + 24)
    $no = RvaToOff $pe ([BitConverter]::ToUInt32($pe.Bytes, $o + 32))
    $out = @()
    for ($i = 0; $i -lt $n; $i++) {
        $nr = [BitConverter]::ToUInt32($pe.Bytes, $no + $i * 4)
        $out += CStr $pe.Bytes (RvaToOff $pe $nr)
    }
    $out
}
function Get-Imports($pe) {
    if ($pe.ImportRva -eq 0) { return @() }
    $o = RvaToOff $pe $pe.ImportRva
    $res = @()
    while ($o -ge 0 -and $o + 20 -le $pe.Bytes.Length) {
        $oft = [BitConverter]::ToUInt32($pe.Bytes, $o)
        $nameRva = [BitConverter]::ToUInt32($pe.Bytes, $o + 12)
        $ft = [BitConverter]::ToUInt32($pe.Bytes, $o + 16)
        if ($nameRva -eq 0) { break }
        $dll = CStr $pe.Bytes (RvaToOff $pe $nameRva)
        $funcs = @()
        $tr = if ($oft -ne 0) { $oft } else { $ft }
        $t = RvaToOff $pe $tr
        if ($t -ge 0) {
            $step = if ($pe.Is64) { 8 } else { 4 }
            while ($t + $step -le $pe.Bytes.Length -and $funcs.Count -lt 4000) {
                $lo = [BitConverter]::ToUInt32($pe.Bytes, $t)
                $hi = if ($pe.Is64) { [BitConverter]::ToUInt32($pe.Bytes, $t + 4) } else { 0 }
                if ($lo -eq 0 -and $hi -eq 0) { break }
                if ($hi -ge 2147483648 -or (-not $pe.Is64 -and $lo -ge 2147483648)) {
                    $funcs += ('ordinal#' + ($lo -band 0xFFFF))
                } else {
                    $fo = RvaToOff $pe $lo
                    if ($fo -ge 0) { $funcs += CStr $pe.Bytes ($fo + 2) }
                }
                $t += $step
            }
        }
        $res += [pscustomobject]@{ Dll = $dll; Functions = $funcs }
        $o += 20
    }
    $res
}

foreach ($rel in @('shvi_core.dll', 'plugins\story_probe.asi')) {
    $p = Join-Path $Shvi $rel
    Write-Host ''
    Write-Host "================ $rel ================"
    if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { Write-Host '[FAIL] missing'; continue }
    try {
        $pe = Read-PE $p
        Write-Host ("machine=0x{0:X4} (8664=x64)  pe32plus={1}  timestamp={2}" -f $pe.Machine, $pe.Is64, $pe.Timestamp)
        $ex = Get-Exports $pe
        Write-Host "EXPORTS ($($ex.Count)):"
        if ($ex.Count -eq 0) { Write-Host '  (none)' } else { $ex | ForEach-Object { Write-Host "  $_" } }
        $im = Get-Imports $pe
        Write-Host "IMPORTED DLLs ($($im.Count)):"
        $im | ForEach-Object { Write-Host ("  {0}  ({1} funcs)" -f $_.Dll, $_.Functions.Count) }
        foreach ($i in $im) {
            if ($i.Dll -match 'shvi|victory|script') {
                Write-Host "  -> functions from $($i.Dll):"
                $i.Functions | ForEach-Object { Write-Host "       $_" }
            }
        }
    } catch { Write-Host "[ERR ] $($_.Exception.Message)" }
}
Write-Host ''
Write-Host 'Done. Nothing was executed or modified.'