$ErrorActionPreference = 'Continue'
$src = @'
using System;
using System.Runtime.InteropServices;
public static class XI {
  [StructLayout(LayoutKind.Sequential)]
  public struct GAMEPAD { public ushort wButtons; public byte bLeftTrigger; public byte bRightTrigger; public short sThumbLX; public short sThumbLY; public short sThumbRX; public short sThumbRY; }
  [StructLayout(LayoutKind.Sequential)]
  public struct STATE { public uint dwPacketNumber; public GAMEPAD Gamepad; }
  [DllImport("xinput1_4.dll", EntryPoint="XInputGetState")]
  public static extern uint GetState(uint user, ref STATE state);
}
'@
Add-Type -TypeDefinition $src -Language CSharp
Write-Host '--- XInput slots (what the host reads) ---'
for ($i=0; $i -lt 4; $i++) {
  $s = New-Object XI+STATE
  $rc = [XI]::GetState([uint32]$i, [ref]$s)
  if ($rc -eq 0) { Write-Host ("  slot {0}: CONNECTED  buttons=0x{1:X4}" -f $i, $s.Gamepad.wButtons) }
  else { Write-Host ("  slot {0}: empty (rc={1})" -f $i, $rc) }
}
Write-Host '--- Windows game-controller devices present ---'
Get-PnpDevice -PresentOnly | Where-Object { $_.FriendlyName -match 'Xbox|Controller|game controller' } | Select-Object Status,Class,FriendlyName | Format-Table -AutoSize
Write-Host '--- remappers / hiders that can hide a pad ---'
Get-Process -Name 'DS4Windows','HidHideCLI','DS4Tool' -ErrorAction SilentlyContinue | Select-Object Name,Id | Format-Table -AutoSize
Get-Service -Name 'HidHide*','Ds4*' -ErrorAction SilentlyContinue | Select-Object Status,Name | Format-Table -AutoSize
Write-Host '--- done (read-only) ---'