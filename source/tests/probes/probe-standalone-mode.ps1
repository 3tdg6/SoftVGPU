[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$OutputDir,
    [switch]$SkipExtendWhileTesting,
    [switch]$InternalAfterDisable
)

# Diagnostic: with Display Guard stopped, disable VMware SVGA 3D while leaving
# CpuGraphics enabled. Verify whether Windows/desktop/GL/VK can still run on
# the indirect display alone. Always re-enables VMware and restarts the guard.
$ErrorActionPreference = 'Continue'
if (-not (Test-Path -LiteralPath $OutputDir)) { New-Item -ItemType Directory -Force -Path $OutputDir | Out-Null }
$log = Join-Path $OutputDir 'standalone.log'
function Log([string]$Text) { Add-Content -LiteralPath $log -Value ('{0:HH:mm:ss.fff} {1}' -f (Get-Date),$Text) -Encoding UTF8; Write-Host $Text }
if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { Log 'Not elevated'; exit 2 }
. "$env:ProgramData\CpuGraphics\common.ps1"
if (-not ('CpuGraphicsStandaloneProbeEnum' -as [type])) {
    Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices; using System.Collections.Generic;
public class CpuGraphicsStandaloneProbeEnum {
 [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)] public struct DD { public int cb; [MarshalAs(UnmanagedType.ByValTStr,SizeConst=32)] public string DeviceName; [MarshalAs(UnmanagedType.ByValTStr,SizeConst=128)] public string DeviceString; public int StateFlags; [MarshalAs(UnmanagedType.ByValTStr,SizeConst=128)] public string DeviceID; [MarshalAs(UnmanagedType.ByValTStr,SizeConst=128)] public string DeviceKey; }
 [DllImport("user32.dll",CharSet=CharSet.Unicode)] public static extern bool EnumDisplayDevices(string d,uint i,ref DD x,uint f);
 public static string[] List() { var r=new List<string>(); for(uint i=0;;i++){ DD x=new DD();x.cb=Marshal.SizeOf(typeof(DD)); if(!EnumDisplayDevices(null,i,ref x,0))break; if((x.StateFlags&1)!=0) r.Add(x.DeviceString + "(flags=0x" + x.StateFlags.ToString("X") + ")"); } return r.ToArray(); }
}
'@
}
$vm = 'PCI\VEN_15AD&DEV_0405&SUBSYS_040515AD&REV_00\3&61AAA01&0&78'
$cgRoot = 'C:\ProgramData\CpuGraphics'
$probe = Join-Path $cgRoot 'bin\CpuGraphicsProbe.exe'
$probeOut = Join-Path $OutputDir 'probe'
function Snap([string]$Tag) {
    $pnps = (Get-PnpDevice -Class Display -ErrorAction SilentlyContinue | ForEach-Object { "$($_.Status):$($_.FriendlyName):problem=$($_.Problem)" }) -join '; '
    $procs = (Get-Process -Name dwm,WUDFHost,CpuGraphicsDisplayGuard -ErrorAction SilentlyContinue | ForEach-Object { "$($_.ProcessName)#$($_.Id)" }) -join ','
    Log "SNAP $Tag display=[$($pnps)] active=[$([CpuGraphicsStandaloneProbeEnum]::List() -join '; ')] procs=[$procs]"
    try {
        Add-Type -AssemblyName System.Windows.Forms -ErrorAction SilentlyContinue
        $vs = [System.Windows.Forms.SystemInformation]::VirtualScreen
        $bmp = Join-Path $OutputDir ("capture-{0}.bmp" -f $Tag)
        $helper = Join-Path $cgRoot 'extras\furmark\bin\CpuGraphicsCapture.exe'
        $cap = Start-Process -FilePath $helper -ArgumentList @([string]$vs.X,[string]$vs.Y,[string]$vs.Width,[string]$vs.Height,$bmp) -PassThru -WindowStyle Hidden
        if (-not $cap.WaitForExit(10000)) { try { $cap.Kill() } catch {}; Log "CAPTURE $Tag TIMEOUT" }
        else { Log "CAPTURE $Tag exit=$($cap.ExitCode) rect=$($vs.X),$($vs.Y),$($vs.Width),$($vs.Height) bytes=$(if(Test-Path $bmp){(Get-Item $bmp).Length}else{-1})" }
    } catch { Log "CAPTURE $Tag ERROR $($_.Exception.Message)" }
}

$ok = $false
try {
    Snap 'start'
    Log 'ACTION stop Display Guard task'
    Stop-ScheduledTask -TaskPath $script:CpuGraphicsGuardTaskPath -TaskName $script:CpuGraphicsGuardTaskName
    for ($i = 0; $i -lt 30 -and (Get-Process CpuGraphicsDisplayGuard -ErrorAction SilentlyContinue); $i++) { Start-Sleep -Milliseconds 300 }
    Snap 'guard-stopped'
    Log 'ACTION disable VMware SVGA 3D while CpuGraphics stays enabled (STANDALONE / HEADLESS DISPLAY MODE)'
    & pnputil.exe /disable-device $vm 2>&1 | ForEach-Object { Log "  $_" }
    Start-Sleep -Seconds 6
    Snap 'standalone'
    if (-not $SkipExtendWhileTesting) {
        # Force topology refresh through extend while CpuGraphics is the only available display.
        try { & "$env:WINDIR\System32\DisplaySwitch.exe" /extend | Out-Null } catch {}
        Start-Sleep -Seconds 3
        Snap 'standalone-after-extend'
    }
    if ($InternalAfterDisable) {
        # Select the built-in/primary output only, removing the Basic Display
        # secondary and leaving CpuGraphics as the sole active display.
        try { & "$env:WINDIR\System32\DisplaySwitch.exe" /internal | Out-Null } catch {}
        Start-Sleep -Seconds 4
        Snap 'standalone-internal-only'
    }
    Log 'ACTION run CpuGraphicsProbe --all --require-virtual-display on the standalone virtual display'
    $outFile = Join-Path $OutputDir 'probe-console.txt'
    $p = Start-Process -FilePath $probe -ArgumentList @('--all','--output',$probeOut,'--hold-ms','1000','--require-virtual-display') -PassThru -NoNewWindow -RedirectStandardOutput $outFile -RedirectStandardError (Join-Path $OutputDir 'probe-stderr.txt')
    if (-not $p.WaitForExit(90000)) { try { $p.Kill() } catch {}; Log 'PROBE TIMEOUT after 90s' } else { Log "PROBE exit=$($p.ExitCode)" }
    if (Test-Path (Join-Path $probeOut 'results.json')) {
        try {
            $r = Get-Content (Join-Path $probeOut 'results.json') -Raw | ConvertFrom-Json
            Log "PROBE_RESULT passed=$($r.passed) displays=$($r.displays.Count)"
            foreach ($item in $r.results) { Log "PROBE_ITEM name=$($item.name) ran=$($item.ran) passed=$($item.passed) renderer=$($item.fields.renderer)$($item.fields.device_name) error=$($item.error)" }
            Log "PROBE_CHECKS: $(($r.results | ForEach-Object { $_.checks } | Where-Object { $_ -like 'FAIL*' }) -join ' | ')"
        } catch { Log "PROBE_RESULT_PARSE_ERROR $($_.Exception.Message)" }
    } else { Log 'PROBE_RESULT no results.json' }
    Snap 'after-probe'
} catch { Log "ERROR: $($_.Exception.Message)" } finally {
    Log 'ACTION re-enable VMware SVGA 3D'
    $vmDev = Get-PnpDevice -InstanceId $vm -ErrorAction SilentlyContinue
    if ($vmDev -and $vmDev.Status -ne 'OK') { & pnputil.exe /enable-device $vm 2>&1 | ForEach-Object { Log "  recovery $_" } }
    Start-Sleep -Seconds 4
    $task = Get-CpuGraphicsGuardTask
    if ($task -and $task.State -ne 'Running') { Start-ScheduledTask -TaskPath $script:CpuGraphicsGuardTaskPath -TaskName $script:CpuGraphicsGuardTaskName }
    Start-Sleep -Seconds 10
    # Restore the normal extended desktop for the operator if a second display exists.
    try { & "$env:WINDIR\System32\DisplaySwitch.exe" /extend | Out-Null } catch {}
    Start-Sleep -Seconds 8
    Snap 'restored'
}
Log 'DONE'
exit 0
