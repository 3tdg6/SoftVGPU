[CmdletBinding()]
param([Parameter(Mandatory = $true)][string]$OutputDir)

# Diagnostic: with VMware disabled and Display Guard stopped, keep BOTH
# CpuGraphics and Microsoft Basic Display Driver enabled. Try making Basic
# Display primary (so the physical console has a desktop) while leaving the
# CpuGraphics virtual display extended for CPU-rendered GL/VK windows.
$ErrorActionPreference = 'Continue'
if (-not (Test-Path -LiteralPath $OutputDir)) { New-Item -ItemType Directory -Force -Path $OutputDir | Out-Null }
$log = Join-Path $OutputDir 'basic-primary.log'
function Log([string]$Text) { Add-Content -LiteralPath $log -Value ('{0:HH:mm:ss.fff} {1}' -f (Get-Date),$Text) -Encoding UTF8; Write-Host $Text }
if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { Log 'Not elevated'; exit 2 }
. "$env:ProgramData\CpuGraphics\common.ps1"
if (-not ('CpuGraphicsTopologyTest' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
public static class CpuGraphicsTopologyTest
{
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct DEVMODE
    {
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmDeviceName;
        public short dmSpecVersion; public short dmDriverVersion; public short dmSize; public short dmDriverExtra;
        public int dmFields; public int dmPositionX; public int dmPositionY;
        public int dmDisplayOrientation; public int dmDisplayFixedOutput;
        public short dmColor; public short dmDuplex; public short dmYResolution; public short dmTTOption; public short dmCollate;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmFormName;
        public short dmLogPixels; public int dmBitsPerPel; public int dmPelsWidth; public int dmPelsHeight;
        public int dmDisplayFlags; public int dmDisplayFrequency; public int dmICMMethod; public int dmICMIntent;
        public int dmMediaType; public int dmDitherType; public int dmReserved1; public int dmReserved2;
        public int dmPanningWidth; public int dmPanningHeight;
    }
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct DISPLAY_DEVICE
    {
        public int cb;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string DeviceName;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceString;
        public int StateFlags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceID;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceKey;
    }
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool EnumDisplayDevices(string dev, uint index, ref DISPLAY_DEVICE data, uint flags);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool EnumDisplaySettings(string deviceName, int modeNum, ref DEVMODE data);
    [DllImport("user32.dll", CharSet = CharSet.Unicode, EntryPoint = "ChangeDisplaySettingsExW")]
    static extern int ChangeRef(string deviceName, ref DEVMODE data, IntPtr hwnd, uint flags, IntPtr param);
    [DllImport("user32.dll", CharSet = CharSet.Unicode, EntryPoint = "ChangeDisplaySettingsExW")]
    static extern int ChangeNull(string deviceName, IntPtr data, IntPtr hwnd, uint flags, IntPtr param);

    const uint DM_POSITION = 0x20;
    const uint CDS_UPDATEREGISTRY = 1;
    const uint CDS_SET_PRIMARY = 0x10;
    const uint CDS_NORESET = 0x10000000;
    const uint CDS_RESET = 0x40000000;

    public static string[] Active()
    {
        List<string> r = new List<string>();
        for (uint i = 0; ; i++)
        {
            DISPLAY_DEVICE d = new DISPLAY_DEVICE(); d.cb = Marshal.SizeOf(typeof(DISPLAY_DEVICE));
            if (!EnumDisplayDevices(null, i, ref d, 0)) break;
            if ((d.StateFlags & 1) != 0 && (d.StateFlags & 8) == 0)
                r.Add(d.DeviceName + "|" + d.DeviceString + "|0x" + d.StateFlags.ToString("X"));
        }
        return r.ToArray();
    }

    public static string MakeBasicPrimaryAndExtendCpuGfx()
    {
        List<DISPLAY_DEVICE> active = new List<DISPLAY_DEVICE>();
        for (uint i = 0; ; i++)
        {
            DISPLAY_DEVICE d = new DISPLAY_DEVICE(); d.cb = Marshal.SizeOf(typeof(DISPLAY_DEVICE));
            if (!EnumDisplayDevices(null, i, ref d, 0)) break;
            if ((d.StateFlags & 1) != 0 && (d.StateFlags & 8) == 0) active.Add(d);
        }
        DISPLAY_DEVICE target = active.Find(delegate(DISPLAY_DEVICE d) { return d.DeviceString == "Microsoft Basic Display Driver"; });
        DISPLAY_DEVICE other = active.Find(delegate(DISPLAY_DEVICE d) { return d.DeviceString == "CpuGraphics Virtual Display Adapter"; });
        if (target.DeviceName == null || other.DeviceName == null) return "FAIL missing target/other: " + string.Join("; ", Active());
        DEVMODE targetMode = new DEVMODE(); targetMode.dmSize = (short)Marshal.SizeOf(typeof(DEVMODE));
        if (!EnumDisplaySettings(target.DeviceName, -1, ref targetMode)) return "FAIL EnumDisplaySettings target error=" + Marshal.GetLastWin32Error();
        DEVMODE otherMode = new DEVMODE(); otherMode.dmSize = (short)Marshal.SizeOf(typeof(DEVMODE));
        if (!EnumDisplaySettings(other.DeviceName, -1, ref otherMode)) return "FAIL EnumDisplaySettings other error=" + Marshal.GetLastWin32Error();
        int targetWidth = targetMode.dmPelsWidth;
        targetMode.dmPositionX = 0; targetMode.dmPositionY = 0; targetMode.dmFields |= (int)DM_POSITION;
        int rc1 = ChangeRef(target.DeviceName, ref targetMode, IntPtr.Zero, CDS_UPDATEREGISTRY | CDS_NORESET | CDS_SET_PRIMARY, IntPtr.Zero);
        otherMode.dmPositionX = targetWidth; otherMode.dmPositionY = 0; otherMode.dmFields |= (int)DM_POSITION;
        int rc2 = ChangeRef(other.DeviceName, ref otherMode, IntPtr.Zero, CDS_UPDATEREGISTRY | CDS_NORESET, IntPtr.Zero);
        int rc3 = ChangeNull(null, IntPtr.Zero, IntPtr.Zero, CDS_RESET, IntPtr.Zero);
        return string.Format("target={0} ({1}x{2}) rcTarget={3} rcOther={4} rcCommit={5} active=[{6}]",
            target.DeviceName, targetMode.dmPelsWidth, targetMode.dmPelsHeight, rc1, rc2, rc3, string.Join("; ", Active()));
    }
}
'@
}
$vm = 'PCI\VEN_15AD&DEV_0405&SUBSYS_040515AD&REV_00\3&61AAA01&0&78'
$probe = 'C:\ProgramData\CpuGraphics\bin\CpuGraphicsProbe.exe'
function Snap([string]$Tag) {
    $pnps = (Get-PnpDevice -Class Display -ErrorAction SilentlyContinue | ForEach-Object { "$($_.Status):$($_.FriendlyName)" }) -join '; '
    Log "SNAP $Tag display=[$pnps] active=[$([CpuGraphicsTopologyTest]::Active() -join '; ')]"
}
try {
    Snap 'start'
    Log 'ACTION stop Display Guard'
    Stop-ScheduledTask -TaskPath $script:CpuGraphicsGuardTaskPath -TaskName $script:CpuGraphicsGuardTaskName
    for ($i=0; $i -lt 30 -and (Get-Process CpuGraphicsDisplayGuard -ErrorAction SilentlyContinue); $i++) { Start-Sleep -Milliseconds 300 }
    Log 'ACTION disable VMware SVGA 3D (Guard stopped, CpuGraphics stays enabled)'
    & pnputil.exe /disable-device $vm 2>&1 | ForEach-Object { Log "  $_" }
    Start-Sleep -Seconds 5
    Snap 'after-vmware-disable'
    Log 'ACTION /extend so Windows attaches BOTH Microsoft Basic Display Driver and CpuGraphics while VMware is disabled'
    & "$env:WINDIR\System32\DisplaySwitch.exe" /extend | Out-Null
    Start-Sleep -Seconds 5
    Snap 'both-extended'
    Log ('ACTION make Basic Display primary, extend CpuGraphics: ' + [CpuGraphicsTopologyTest]::MakeBasicPrimaryAndExtendCpuGfx())
    Start-Sleep -Seconds 5
    Snap 'basic-primary-cpugfx-extended'
    Log 'ACTION run GL/VK probe with windows on the extended CpuGraphics display while Basic Display is primary'
    $probeOut = Join-Path $OutputDir 'probe'
    $p = Start-Process -FilePath $probe -ArgumentList @('--all','--output',$probeOut,'--hold-ms','1000','--require-virtual-display') -PassThru -NoNewWindow -RedirectStandardOutput (Join-Path $OutputDir 'probe-stdout.txt') -RedirectStandardError (Join-Path $OutputDir 'probe-stderr.txt')
    if (-not $p.WaitForExit(90000)) { try { $p.Kill() } catch {}; Log 'PROBE TIMEOUT' } else { Log "PROBE exit=$($p.ExitCode)" }
    if (Test-Path (Join-Path $probeOut 'results.json')) {
        $r = Get-Content (Join-Path $probeOut 'results.json') -Raw | ConvertFrom-Json
        Log "PROBE_RESULT passed=$($r.passed) displays=$($r.displays.Count)"
        foreach ($item in $r.results) { Log "PROBE_ITEM name=$($item.name) passed=$($item.passed) renderer=$($item.fields.renderer)$($item.fields.device_name) error=$($item.error)" }
    } else { Log 'PROBE_RESULT no results.json' }
    Snap 'after-probe'
} catch { Log "ERROR: $($_.Exception.Message)" } finally {
    Log 'ACTION restore VMware SVGA 3D'
    $d = Get-PnpDevice -InstanceId $vm -ErrorAction SilentlyContinue
    if ($d -and $d.Status -ne 'OK') { & pnputil.exe /enable-device $vm 2>&1 | ForEach-Object { Log "  recovery $_" } }
    Start-Sleep -Seconds 5
    $task = Get-CpuGraphicsGuardTask
    if ($task -and $task.State -ne 'Running') { Start-ScheduledTask -TaskPath $script:CpuGraphicsGuardTaskPath -TaskName $script:CpuGraphicsGuardTaskName }
    Start-Sleep -Seconds 8
    # Put the original VMware WDDM display back as primary and extend CpuGraphics if needed.
    try { & "$env:WINDIR\System32\DisplaySwitch.exe" /external | Out-Null } catch {}
    Start-Sleep -Seconds 4
    try { & "$env:WINDIR\System32\DisplaySwitch.exe" /extend | Out-Null } catch {}
    Start-Sleep -Seconds 8
    Snap 'restored'
}
Log 'DONE'
exit 0
