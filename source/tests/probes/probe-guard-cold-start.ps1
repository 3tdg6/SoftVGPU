[CmdletBinding()]
param([Parameter(Mandatory = $true)][string]$OutputDir)

# Diagnostic: simulate the state after a reboot where VMware SVGA is disabled
# but CpuGraphics was left enabled before the Display Guard task starts.
# Also validates that starting the guard in that unsafe state parks CpuGraphics.
$ErrorActionPreference = 'Continue'
if (-not (Test-Path -LiteralPath $OutputDir)) { New-Item -ItemType Directory -Force -Path $OutputDir | Out-Null }
$log = Join-Path $OutputDir 'guard-cold-start.log'
function Log([string]$Text) { Add-Content -LiteralPath $log -Value ('{0:HH:mm:ss.fff} {1}' -f (Get-Date),$Text) -Encoding UTF8; Write-Host $Text }
if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { Log 'Not elevated'; exit 2 }
. "$env:ProgramData\CpuGraphics\common.ps1"
if (-not ('CpuGraphicsProbeDisplayEnum' -as [type])) {
    Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices; using System.Collections.Generic;
public class CpuGraphicsProbeDisplayEnum {
 [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)] public struct DD { public int cb; [MarshalAs(UnmanagedType.ByValTStr,SizeConst=32)] public string DeviceName; [MarshalAs(UnmanagedType.ByValTStr,SizeConst=128)] public string DeviceString; public int StateFlags; [MarshalAs(UnmanagedType.ByValTStr,SizeConst=128)] public string DeviceID; [MarshalAs(UnmanagedType.ByValTStr,SizeConst=128)] public string DeviceKey; }
 [DllImport("user32.dll",CharSet=CharSet.Unicode)] public static extern bool EnumDisplayDevices(string d,uint i,ref DD x,uint f);
 public static string[] Active() { var r=new List<string>(); for(uint i=0;;i++){ DD x=new DD();x.cb=Marshal.SizeOf(typeof(DD)); if(!EnumDisplayDevices(null,i,ref x,0))break; if((x.StateFlags&1)!=0)r.Add(x.DeviceString); } return r.ToArray(); }
}
'@
}
$vm = 'PCI\VEN_15AD&DEV_0405&SUBSYS_040515AD&REV_00\3&61AAA01&0&78'
function Snap([string]$Tag) {
    $pnps = (Get-PnpDevice -Class Display -ErrorAction SilentlyContinue | ForEach-Object { "$($_.Status):$($_.FriendlyName)" }) -join '; '
    Log "SNAP $Tag displayPnP=[$pnps] activeAdapters=[$([CpuGraphicsProbeDisplayEnum]::Active() -join '; ')] pinned=$((Get-Process CpuGraphicsDisplayGuard -ErrorAction SilentlyContinue | Measure-Object).Count)"
}
try {
    Snap 'start'
    Log 'ACTION stop scheduled guard task while both devices are healthy'
    Stop-ScheduledTask -TaskPath $script:CpuGraphicsGuardTaskPath -TaskName $script:CpuGraphicsGuardTaskName
    for ($i = 0; $i -lt 20 -and (Get-Process CpuGraphicsDisplayGuard -ErrorAction SilentlyContinue); $i++) { Start-Sleep -Milliseconds 300 }
    Snap 'guard-stopped'
    Log 'ACTION disable VMware SVGA 3D with guard stopped (CpuGraphics becomes sole display; unsafe)'
    & pnputil.exe /disable-device $vm 2>&1 | ForEach-Object { Log "  $_" }
    Start-Sleep -Seconds 5
    Snap 'vm-disabled-guard-stopped'
    Log 'ACTION start scheduled guard task (simulates its AtStartup trigger with unsafe state)'
    Start-ScheduledTask -TaskPath $script:CpuGraphicsGuardTaskPath -TaskName $script:CpuGraphicsGuardTaskName
    Start-Sleep -Seconds 6
    Snap 'guard-started-in-unsafe-state'
    Log 'ACTION re-enable VMware SVGA 3D'
    & pnputil.exe /enable-device $vm 2>&1 | ForEach-Object { Log "  $_" }
    Start-Sleep -Seconds 15
    Snap 'final-after-vmware-return'
} catch { Log "ERROR: $($_.Exception.Message)" }
finally {
    # Last-resort recovery if an action failed before the guard was restarted.
    $task = Get-CpuGraphicsGuardTask
    if ($task -and $task.State -ne 'Running') {
        try { Start-ScheduledTask -TaskPath $script:CpuGraphicsGuardTaskPath -TaskName $script:CpuGraphicsGuardTaskName } catch {}
    }
    $vmDev = Get-PnpDevice -InstanceId $vm -ErrorAction SilentlyContinue
    if ($vmDev -and $vmDev.Status -ne 'OK') {
        try { & pnputil.exe /enable-device $vm 2>&1 | ForEach-Object { Log "  recovery $_" } } catch {}
    }
}
Log 'DONE'
exit 0
