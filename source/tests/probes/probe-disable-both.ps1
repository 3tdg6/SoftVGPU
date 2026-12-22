[CmdletBinding()]
param([Parameter(Mandatory = $true)][string]$OutputDir)

# Diagnostic only: with VMware SVGA 3D disabled, also disable the CpuGraphics
# device briefly and see whether Windows activates the Basic Display Driver.
$ErrorActionPreference = 'Continue'
if (-not (Test-Path -LiteralPath $OutputDir)) { New-Item -ItemType Directory -Force -Path $OutputDir | Out-Null }
$log = Join-Path $OutputDir 'disable-both.log'
function Log([string]$Text) { Add-Content -LiteralPath $log -Value ('{0:HH:mm:ss.fff} {1}' -f (Get-Date),$Text) -Encoding UTF8; Write-Host $Text }
if (-not ('CpuGraphicsProbeDisplayEnum' -as [type])) {
    Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices; using System.Collections.Generic;
public class CpuGraphicsProbeDisplayEnum {
 [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)] public struct DD { public int cb; [MarshalAs(UnmanagedType.ByValTStr,SizeConst=32)] public string DeviceName; [MarshalAs(UnmanagedType.ByValTStr,SizeConst=128)] public string DeviceString; public int StateFlags; [MarshalAs(UnmanagedType.ByValTStr,SizeConst=128)] public string DeviceID; [MarshalAs(UnmanagedType.ByValTStr,SizeConst=128)] public string DeviceKey; }
 [DllImport("user32.dll",CharSet=CharSet.Unicode)] public static extern bool EnumDisplayDevices(string d,uint i,ref DD x,uint f);
 public static string[] List() { var r=new List<string>(); for(uint i=0;;i++){ DD x=new DD();x.cb=Marshal.SizeOf(typeof(DD)); if(!EnumDisplayDevices(null,i,ref x,0))break; r.Add(string.Format("{0}:{1}:flags=0x{2:X}:{3}",x.DeviceName,x.DeviceString,x.StateFlags,x.DeviceID)); } return r.ToArray(); }
}
'@
}
function Snap([string]$Tag) {
    $adapters = [CpuGraphicsProbeDisplayEnum]::List() -join '; '
    $pnps = (Get-PnpDevice -Class Display -ErrorAction SilentlyContinue | ForEach-Object { "$($_.Status):$($_.FriendlyName)" }) -join '; '
    $mon = (Get-PnpDevice -Class Monitor -ErrorAction SilentlyContinue | ForEach-Object { "$($_.Status):$($_.InstanceId)" }) -join '; '
    Log "SNAP $Tag adapters=[$adapters] displayPnP=[$pnps] monitors=[$mon]"
}
if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { Log 'Not elevated'; exit 2 }
$cg = 'ROOT\DISPLAY\0000'
$vm = 'PCI\VEN_15AD&DEV_0405&SUBSYS_040515AD&REV_00\3&61AAA01&0&78'
try {
    Snap 'start'
    & pnputil.exe /disable-device $vm 2>&1 | ForEach-Object { Log "  $_" }
    Start-Sleep -Seconds 6
    Snap 'vm-disabled'
    & pnputil.exe /disable-device $cg 2>&1 | ForEach-Object { Log "  $_" }
    Start-Sleep -Seconds 8
    Snap 'vm-and-cpu-disabled'
    # Also probe whether an explicit rescan selects the basic display path.
    & pnputil.exe /scan-devices 2>&1 | ForEach-Object { Log "  $_" }
    Start-Sleep -Seconds 6
    Snap 'after-scan'
} catch { Log "ERROR: $($_.Exception.Message)" } finally {
    Log 'ACTION enable CpuGraphics'
    & pnputil.exe /enable-device $cg 2>&1 | ForEach-Object { Log "  $_" }
    Start-Sleep -Seconds 6
    Snap 'cpu-enabled'
    Log 'ACTION enable VMware'
    & pnputil.exe /enable-device $vm 2>&1 | ForEach-Object { Log "  $_" }
    Start-Sleep -Seconds 8
    Snap 'both-enabled'
}
Log 'DONE'
exit 0
