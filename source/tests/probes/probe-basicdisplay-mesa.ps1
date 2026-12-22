[CmdletBinding()]
param([Parameter(Mandatory = $true)][string]$OutputDir)

# Diagnostic: with Display Guard running, disable VMware SVGA 3D. The Guard
# should park CpuGraphics and Windows should use Microsoft Basic Display Driver
# as the sole active display. Then verify that Mesa's OpenGL and Vulkan probes
# still render and present windows on that Basic Display primary screen.
$ErrorActionPreference = 'Continue'
if (-not (Test-Path -LiteralPath $OutputDir)) { New-Item -ItemType Directory -Force -Path $OutputDir | Out-Null }
$log = Join-Path $OutputDir 'basicdisplay-mesa.log'
function Log([string]$Text) { Add-Content -LiteralPath $log -Value ('{0:HH:mm:ss.fff} {1}' -f (Get-Date),$Text) -Encoding UTF8; Write-Host $Text }
if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { Log 'Not elevated'; exit 2 }
. "$env:ProgramData\CpuGraphics\common.ps1"
if (-not ('CpuGraphicsBasicDisplayProbeEnum' -as [type])) {
    Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices; using System.Collections.Generic;
public class CpuGraphicsBasicDisplayProbeEnum {
 [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)] public struct DD { public int cb; [MarshalAs(UnmanagedType.ByValTStr,SizeConst=32)] public string DeviceName; [MarshalAs(UnmanagedType.ByValTStr,SizeConst=128)] public string DeviceString; public int StateFlags; [MarshalAs(UnmanagedType.ByValTStr,SizeConst=128)] public string DeviceID; [MarshalAs(UnmanagedType.ByValTStr,SizeConst=128)] public string DeviceKey; }
 [DllImport("user32.dll",CharSet=CharSet.Unicode)] public static extern bool EnumDisplayDevices(string d,uint i,ref DD x,uint f);
 public static string[] List() { var r=new List<string>(); for(uint i=0;;i++){ DD x=new DD();x.cb=Marshal.SizeOf(typeof(DD)); if(!EnumDisplayDevices(null,i,ref x,0))break; if((x.StateFlags&1)!=0 && (x.StateFlags&8)==0) r.Add(x.DeviceString+"(flags=0x"+x.StateFlags.ToString("X")+")"); } return r.ToArray(); }
}
'@
}
$vm = 'PCI\VEN_15AD&DEV_0405&SUBSYS_040515AD&REV_00\3&61AAA01&0&78'
$root = 'C:\ProgramData\CpuGraphics'
$probe = Join-Path $root 'bin\CpuGraphicsProbe.exe'
$d3dProbe = @((Join-Path $root 'bin\CpuGraphicsD3DProbe.exe'), (Join-Path $PSScriptRoot 'build\CpuGraphicsD3DProbe.exe')) |
    Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
function Snap([string]$Tag) {
    $pnps = @(Get-PnpDevice -Class Display -ErrorAction SilentlyContinue | ForEach-Object { "$($_.Status):$($_.FriendlyName):problem=$($_.Problem)" }) -join '; '
    $mon = @(Get-PnpDevice -Class Monitor -ErrorAction SilentlyContinue | Where-Object Status -eq OK | ForEach-Object { $_.FriendlyName }) -join '; '
    $parked = Get-CpuGraphicsGuardParked
    Log "SNAP $Tag display=[$($pnps)] active=[$([CpuGraphicsBasicDisplayProbeEnum]::List() -join '; ')] parked=$parked monitors=[$mon]"
}
function Capture([string]$Name) {
    try {
        Add-Type -AssemblyName System.Windows.Forms -ErrorAction SilentlyContinue
        $vs=[System.Windows.Forms.SystemInformation]::VirtualScreen
        $bmp=Join-Path $OutputDir ($Name+'.bmp')
        $h=Join-Path $root 'extras\furmark\bin\CpuGraphicsCapture.exe'
        $p=Start-Process -FilePath $h -ArgumentList @([string]$vs.X,[string]$vs.Y,[string]$vs.Width,[string]$vs.Height,$bmp) -PassThru -WindowStyle Hidden
        if(-not $p.WaitForExit(10000)){try{$p.Kill()}catch{};Log "CAPTURE $Name timeout"}else{Log "CAPTURE $Name exit=$($p.ExitCode) rect=$($vs.X),$($vs.Y),$($vs.Width),$($vs.Height) bytes=$(if(Test-Path $bmp){(Get-Item $bmp).Length}else{-1})"}
    } catch { Log "CAPTURE $Name ERROR $($_.Exception.Message)" }
}
try {
    Snap 'start'
    Log 'ACTION ensure Display Guard task is running'
    $task=Get-CpuGraphicsGuardTask
    if($task -and $task.State -ne 'Running'){ Start-ScheduledTask -TaskPath $script:CpuGraphicsGuardTaskPath -TaskName $script:CpuGraphicsGuardTaskName; Start-Sleep -Seconds 3 }
    Snap 'guard-running'
    Log 'ACTION disable VMware SVGA 3D; Display Guard should park CpuGraphics and leave Basic Display as sole screen'
    & pnputil.exe /disable-device $vm 2>&1 | ForEach-Object { Log "  $_" }
    $ready=$false
    for($i=0;$i -lt 30;$i++){
        Start-Sleep -Milliseconds 500
        $a=[CpuGraphicsBasicDisplayProbeEnum]::List()
        if(($a -join ';') -match 'Microsoft Basic Display Driver' -and @($a).Count -eq 1 -and (Get-CpuGraphicsGuardParked)){ $ready=$true; break }
    }
    Log "READY_BASIC_ONLY=$ready after wait"
    Snap 'basic-only'
    Capture 'basic-only'
    Log 'ACTION run CpuGraphicsProbe --all (without --require-virtual-display) on the Graphics Basic Display primary screen'
    $probeOut=Join-Path $OutputDir 'probe'
    $stdout=Join-Path $OutputDir 'probe-console.txt'; $stderr=Join-Path $OutputDir 'probe-stderr.txt'
    $p=Start-Process -FilePath $probe -ArgumentList @('--all','--output',$probeOut,'--hold-ms','1200') -PassThru -NoNewWindow -RedirectStandardOutput $stdout -RedirectStandardError $stderr
    $finished=$p.WaitForExit(90000)
    if(-not $finished){try{$p.Kill()}catch{};Log 'PROBE TIMEOUT after 90s'}else{Log "PROBE exit=$($p.ExitCode)"}
    if(Test-Path (Join-Path $probeOut 'results.json')){
        $r=Get-Content (Join-Path $probeOut 'results.json') -Raw | ConvertFrom-Json
        Log "PROBE_RESULT passed=$($r.passed) displays=$($r.displays.Count)"
        foreach($d in $r.displays){ Log "PROBE_DISPLAY adapter=$($d.adapter) rect=$($d.rect) virtual=$($d.virtual)" }
        foreach($item in $r.results){ Log "PROBE_ITEM name=$($item.name) ran=$($item.ran) passed=$($item.passed) renderer=$($item.fields.renderer)$($item.fields.device_name) window_on_virtual=$($item.fields.window_on_virtual_display) error=$($item.error)"; foreach($c in $item.checks){ if($c -match '^FAIL'){ Log "PROBE_FAIL $c" } } }
    } else { Log 'PROBE_RESULT no results.json' }
    if ($d3dProbe) {
        Log 'ACTION run Direct3D 11 WARP probe on the Basic Display-only desktop'
        $d3dOut = Join-Path $OutputDir 'd3d-warp.txt'
        $d3dErr = Join-Path $OutputDir 'd3d-warp-stderr.txt'
        $pd = Start-Process -FilePath $d3dProbe -PassThru -NoNewWindow -RedirectStandardOutput $d3dOut -RedirectStandardError $d3dErr
        if (-not $pd.WaitForExit(30000)) { try { $pd.Kill() } catch {}; Log 'D3D_PROBE TIMEOUT' }
        else {
            Log "D3D_PROBE exit=$($pd.ExitCode)"
            Get-Content -LiteralPath $d3dOut -ErrorAction SilentlyContinue | ForEach-Object { Log "D3D $($_)" }
        }
    } else { Log 'D3D_PROBE not available' }
    Snap 'after-probe'
} catch { Log "ERROR: $($_.Exception.Message)" } finally {
    Log 'ACTION re-enable VMware SVGA 3D and let Display Guard restore CpuGraphics'
    $vmDev=Get-PnpDevice -InstanceId $vm -ErrorAction SilentlyContinue
    if($vmDev -and $vmDev.Status -ne 'OK'){ & pnputil.exe /enable-device $vm 2>&1 | ForEach-Object { Log "  recovery $_" } }
    for($i=0;$i -lt 40;$i++){ Start-Sleep -Milliseconds 500; $d=(Get-PnpDevice -Class Display -ErrorAction SilentlyContinue | Where-Object FriendlyName -like 'CpuGraphics Virtual Display Adapter*' | Select-Object -First 1); if($d -and $d.Status -eq 'OK'){ break } }
    Start-Sleep -Seconds 2
    try { & "$env:WINDIR\System32\DisplaySwitch.exe" /extend | Out-Null } catch {}
    Start-Sleep -Seconds 8
    Snap 'restored'
}
Log 'DONE'
exit 0
