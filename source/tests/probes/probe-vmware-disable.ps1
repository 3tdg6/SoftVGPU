[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$OutputDir,
    [int]$DisabledSeconds = 20,
    [int]$RecoverySeconds = 20,
    [string]$VmwareInstanceId = 'PCI\VEN_15AD&DEV_0405&SUBSYS_040515AD&REV_00\3&61AAA01&0&78'
)

# Diagnostic only. Disables the VMware display adapter briefly, records what
# Windows and the CpuGraphics indirect-display driver do, then re-enables it.
# Every state change is logged before it is performed. The finally block always
# tries to re-enable the adapter, including after a cmdlet error.
$ErrorActionPreference = 'Continue'
$start = Get-Date
if (-not (Test-Path -LiteralPath $OutputDir)) { New-Item -ItemType Directory -Force -Path $OutputDir | Out-Null }
$log = Join-Path $OutputDir 'probe.log'
$capture = Join-Path $PSScriptRoot '..\extras\furmark\bin\CpuGraphicsCapture.exe'
$capture = [IO.Path]::GetFullPath($capture)
$script:isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

if (-not ('CpuGraphicsProbeDisplayEnum' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public class CpuGraphicsProbeDisplayEnum
{
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct DD
    {
        public int cb;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string DeviceName;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceString;
        public int StateFlags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceID;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceKey;
    }
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern bool EnumDisplayDevices(string device, uint index, ref DD data, uint flags);
    public static string[] Active()
    {
        var result = new System.Collections.Generic.List<string>();
        for (uint i = 0; ; i++)
        {
            DD adapter = new DD(); adapter.cb = Marshal.SizeOf(typeof(DD));
            if (!EnumDisplayDevices(null, i, ref adapter, 0)) break;
            if ((adapter.StateFlags & 1) != 0)
                result.Add(string.Format("{0}:{1}:flags=0x{2:X}", adapter.DeviceName, adapter.DeviceString, adapter.StateFlags));
        }
        return result.ToArray();
    }
}
'@
}

function Log([string]$Text) {
    $line = '{0:HH:mm:ss.fff} {1}' -f (Get-Date), $Text
    Add-Content -LiteralPath $log -Value $line -Encoding UTF8
    Write-Host $line
}

function Snapshot([string]$Tag) {
    try {
        Add-Type -AssemblyName System.Windows.Forms -ErrorAction SilentlyContinue
        $screens = @([System.Windows.Forms.Screen]::AllScreens | ForEach-Object {
            "$($_.DeviceName) $($_.Bounds.X),$($_.Bounds.Y) $($_.Bounds.Width)x$($_.Bounds.Height) primary=$($_.Primary)"
        })
        $monitors = @(Get-PnpDevice -Class Monitor -ErrorAction SilentlyContinue | ForEach-Object {
            "$($_.Status):$($_.FriendlyName):$($_.InstanceId)"
        })
        $adapters = @(Get-PnpDevice -Class Display -ErrorAction SilentlyContinue | ForEach-Object {
            "$($_.Status):$($_.FriendlyName):$($_.InstanceId)"
        })
        $vc = @(Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | ForEach-Object {
            "$($_.Name):status=$($_.Status):$($_.CurrentHorizontalResolution)x$($_.CurrentVerticalResolution)@$($_.CurrentRefreshRate)"
        })
        $procs = @(Get-Process -Name dwm,WUDFHost,explorer -ErrorAction SilentlyContinue | ForEach-Object {
            "$($_.ProcessName)#$($_.Id)"
        })
        $activeAdapters = @([CpuGraphicsProbeDisplayEnum]::Active())
        Log "SNAP $Tag | activeAdapters=[$($activeAdapters -join '; ')] | screens(cached)=[$($screens -join '; ')] | monitors=[$($monitors -join '; ')] | display=[$($adapters -join '; ')] | vc=[$($vc -join '; ')] | procs=[$($procs -join ', ')]"
    } catch {
        Log "SNAP $Tag FAILED: $($_.Exception.Message)"
    }
}

function Capture([string]$Name) {
    try {
        Add-Type -AssemblyName System.Windows.Forms -ErrorAction SilentlyContinue
        $vs = [System.Windows.Forms.SystemInformation]::VirtualScreen
        $bmp = Join-Path $OutputDir ($Name + '.bmp')
        $stdout = Join-Path $OutputDir ($Name + '.stdout.txt')
        $stderr = Join-Path $OutputDir ($Name + '.stderr.txt')
        $p = Start-Process -FilePath $capture -ArgumentList @([string]$vs.X, [string]$vs.Y, [string]$vs.Width, [string]$vs.Height, $bmp) -PassThru -WindowStyle Hidden -RedirectStandardOutput $stdout -RedirectStandardError $stderr
        if (-not $p.WaitForExit(12000)) {
            try { $p.Kill() } catch {}
            Log "CAPTURE $Name TIMEOUT rect=$($vs.X),$($vs.Y),$($vs.Width),$($vs.Height)"
            return
        }
        $info = if (Test-Path -LiteralPath $bmp) { (Get-Item -LiteralPath $bmp).Length } else { -1 }
        Log "CAPTURE $Name exit=$($p.ExitCode) bytes=$info rect=$($vs.X),$($vs.Y),$($vs.Width),$($vs.Height)"
    } catch {
        Log "CAPTURE $Name FAILED: $($_.Exception.Message)"
    }
}

Log "START admin=$script:isAdmin target=$VmwareInstanceId pid=$PID"
Log "COMPUTER $env:COMPUTERNAME USER $env:USERNAME SESSION $((Get-Process -Id $PID).SessionId)"
if (-not $script:isAdmin) {
    Log 'FATAL not elevated'
    exit 2
}

try {
    $vm = Get-PnpDevice -InstanceId $VmwareInstanceId -ErrorAction Stop
    if (-not $vm -or $vm.FriendlyName -notlike 'VMware SVGA 3D*') { throw 'Target is not the VMware SVGA 3D display adapter.' }
    Log "TARGET before disable status=$($vm.Status) problem=$($vm.Problem)"
    Snapshot 'before'
    Capture '00-before'
    Log 'ACTION disable VMware SVGA 3D'
    & pnputil.exe /disable-device $VmwareInstanceId 2>&1 | ForEach-Object { Log "  pnputil: $_" }
    Log "DISABLE exit=$LASTEXITCODE"
    $disabledAt = Get-Date
    Snapshot 'just-after-disable'
    Capture '01-disabled-immediate'
    $captureTimes = @(3, 7, 12, 18)
    for ($i = 1; $i -le $DisabledSeconds; $i++) {
        Start-Sleep -Seconds 1
        if ($captureTimes -contains $i) {
            Snapshot "disabled-t$i"
            Capture ("02-disabled-t{0:D2}" -f $i)
        }
    }
    Snapshot 'disabled-end'
} catch {
    Log "ERROR during disable/capture: $($_.Exception.Message)"
} finally {
    Log 'ACTION enable VMware SVGA 3D'
    & pnputil.exe /enable-device $VmwareInstanceId 2>&1 | ForEach-Object { Log "  pnputil: $_" }
    Log "ENABLE exit=$LASTEXITCODE"
    try {
        Snapshot 'just-after-enable'
        Capture '03-enabled-immediate'
        $captureTimes = @(3, 7, 12, 18)
        for ($i = 1; $i -le $RecoverySeconds; $i++) {
            Start-Sleep -Seconds 1
            if ($captureTimes -contains $i) {
                Snapshot "enabled-t$i"
                Capture ("04-enabled-t{0:D2}" -f $i)
            }
        }
        Snapshot 'end'
        Capture '05-end'
    } catch {
        Log "ERROR during recovery: $($_.Exception.Message)"
    }
}

try {
    Log 'EVENTS since experiment start:'
    $events = Get-WinEvent -FilterHashtable @{LogName='System';StartTime=$start} -ErrorAction SilentlyContinue |
        Where-Object { $_.ProviderName -match 'Kernel-PnP|DriverFrameworks|Display|Dxgkrnl|Dwm|Winlogon|Wudf|UserPnp' -or $_.Message -match 'VMware SVGA|CpuGraphics|IDD|BasicDisplay' }
    foreach ($ev in ($events | Sort-Object TimeCreated)) {
        $msg = ($ev.Message -replace '\r?\n',' ' -replace ' {2,}',' ')
        if ($msg.Length -gt 600) { $msg = $msg.Substring(0,600) }
        Log ('EVENT {0:HH:mm:ss.fff} [{1}] {2} {3}: {4}' -f $ev.TimeCreated,$ev.LevelDisplayName,$ev.ProviderName,$ev.Id,$msg)
    }
    Log 'APPLICATION ERRORS since experiment start:'
    $appEvents = Get-WinEvent -FilterHashtable @{LogName='Application';Level=2;StartTime=$start} -ErrorAction SilentlyContinue |
        Where-Object { $_.ProviderName -match 'Application Error|Application Hang|Desktop Window Manager' }
    foreach ($ev in ($appEvents | Sort-Object TimeCreated)) {
        $msg = ($ev.Message -replace '\r?\n',' ' -replace ' {2,}',' ')
        if ($msg.Length -gt 600) { $msg = $msg.Substring(0,600) }
        Log ('APPEVENT {0:HH:mm:ss.fff} {1} {2}: {3}' -f $ev.TimeCreated,$ev.ProviderName,$ev.Id,$msg)
    }
} catch { Log "EVENT collection failed: $($_.Exception.Message)" }
Log 'DONE'
exit 0
