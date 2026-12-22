# Display topology helper for the CpuGraphics cpugraphics policy.
# Keeps the CpuGraphics virtual display enabled/extended while making the
# physical Microsoft Basic Display monitor primary, so the desktop icons,
# taskbar and games are on the screen the console user can actually see.

if (-not ('CpuGraphicsTopology' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
public static class CpuGraphicsTopology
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

    static List<DISPLAY_DEVICE> GetActive()
    {
        List<DISPLAY_DEVICE> active = new List<DISPLAY_DEVICE>();
        for (uint i = 0; ; i++)
        {
            DISPLAY_DEVICE d = new DISPLAY_DEVICE(); d.cb = Marshal.SizeOf(typeof(DISPLAY_DEVICE));
            if (!EnumDisplayDevices(null, i, ref d, 0)) break;
            if ((d.StateFlags & 1) != 0 && (d.StateFlags & 8) == 0) active.Add(d);
        }
        return active;
    }

    public static string[] Active()
    {
        List<string> r = new List<string>();
        foreach (DISPLAY_DEVICE d in GetActive()) r.Add(d.DeviceName + "|" + d.DeviceString + "|0x" + d.StateFlags.ToString("X"));
        return r.ToArray();
    }

    public static string MakeBasicPrimaryAndExtendCpuGraphics()
    {
        List<DISPLAY_DEVICE> active = GetActive();
        DISPLAY_DEVICE target = new DISPLAY_DEVICE();
        DISPLAY_DEVICE other = new DISPLAY_DEVICE();
        bool haveTarget = false, haveOther = false;
        foreach (DISPLAY_DEVICE d in active)
        {
            if (!haveTarget && d.DeviceString != null && d.DeviceString.IndexOf("Basic Display", StringComparison.OrdinalIgnoreCase) >= 0) { target = d; haveTarget = true; }
            if (!haveOther && d.DeviceString != null && d.DeviceString.IndexOf("CpuGraphics", StringComparison.OrdinalIgnoreCase) >= 0) { other = d; haveOther = true; }
        }
        if (!haveTarget || !haveOther) return "FAIL missing target/other: " + string.Join("; ", Active());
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
        return string.Format("rcTarget={0} rcOther={1} rcCommit={2} active=[{3}]", rc1, rc2, rc3, string.Join("; ", Active()));
    }
}
'@
}

function Set-CpuGraphicsVisibleTopology {
    [CmdletBinding()]
    param([int]$WaitSeconds = 12)
    $ErrorActionPreference = 'Stop'
    $deadline = (Get-Date).AddSeconds($WaitSeconds)
    $last = @()
    do {
        $last = @([CpuGraphicsTopology]::Active())
        $hasBasic = @($last | Where-Object { $_ -match 'Basic Display' }).Count -gt 0
        $hasCpu = @($last | Where-Object { $_ -match 'CpuGraphics' }).Count -gt 0
        if ($hasBasic -and $hasCpu) { break }
        Start-Sleep -Milliseconds 500
    } while ((Get-Date) -lt $deadline)
    if (-not $hasBasic) {
        throw ('No active Microsoft Basic Display monitor was found. Active: ' + ($last -join '; '))
    }
    $result = [CpuGraphicsTopology]::MakeBasicPrimaryAndExtendCpuGraphics()
    if ($result -like 'FAIL*') { throw "Could not set Basic Display as primary: $result" }
    return $result
}
