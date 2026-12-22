[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$OutputDir,
    [switch]$SimulateUninstalledTools
)

# Acceptance test of the public CLI in Basic Display single-screen + Mesa mode.
$ErrorActionPreference = 'Continue'
if (-not (Test-Path -LiteralPath $OutputDir)) { New-Item -ItemType Directory -Force -Path $OutputDir | Out-Null }
$log = Join-Path $OutputDir 'acceptance.log'
function Log([string]$Text) { Add-Content -LiteralPath $log -Value ('{0:HH:mm:ss.fff} {1}' -f (Get-Date),$Text) -Encoding UTF8; Write-Host $Text }
if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { Log 'Not elevated'; exit 2 }
. "$env:ProgramData\CpuGraphics\common.ps1"
$vm='PCI\VEN_15AD&DEV_0405&SUBSYS_040515AD&REV_00\3&61AAA01&0&78'
$hwid='PCI\VEN_15AD&DEV_0405&SUBSYS_040515AD&REV_00'
$root='C:\ProgramData\CpuGraphics'
try {
    $task=Get-CpuGraphicsGuardTask
    if($task -and $task.State -ne 'Running'){ Start-ScheduledTask -TaskPath $script:CpuGraphicsGuardTaskPath -TaskName $script:CpuGraphicsGuardTaskName; Start-Sleep -Seconds 3 }
    if ($SimulateUninstalledTools) {
        Log 'ACTION bind VMware video device to Microsoft Basic Display Driver (simulates uninstalling the VMware Tools display driver)'
        $devcon = 'C:\ProgramData\CpuGraphics\tools\devcon.exe'
        & $devcon update 'C:\Windows\INF\display.inf' $hwid 2>&1 | ForEach-Object { Log "  $_" }
        Log "BASIC_BIND exit=$LASTEXITCODE"
    } else {
        Log 'ACTION disable VMware SVGA 3D'
        & pnputil.exe /disable-device $vm 2>&1 | ForEach-Object { Log "  $_" }
    }
    $ready=$false
    for($i=0;$i -lt 30;$i++){ Start-Sleep -Milliseconds 500; if(Get-CpuGraphicsGuardParked){ $ready=$true; break } }
    Log "PARKED=$ready"
    Start-Sleep -Seconds 2
    $status=Join-Path $OutputDir 'status-basicdisplay.txt'
    & "$root\bin\cpu-gfx.exe" status *> $status
    Log "STATUS exit=$LASTEXITCODE"
    Get-Content $status | Where-Object { $_ -match '^Mode|Display adapter:|Active desktop|Display Guard:|No usable|Last verification' } | ForEach-Object { Log "STATUS $_" }
    $verifyOut=Join-Path $OutputDir 'verify'
    $verifyConsole=Join-Path $OutputDir 'verify-console.txt'
    & "$root\bin\cpu-gfx.exe" verify -OutputDir $verifyOut *> $verifyConsole
    $videoCode=$LASTEXITCODE
    Log "VERIFY exit=$videoCode"
    Get-Content $verifyConsole -Tail 30 | ForEach-Object { Log "VERIFY $_" }
    $mode=Get-Content (Join-Path $verifyOut 'mode.txt') -ErrorAction SilentlyContinue
    Log "VERIFY_MODE=$mode"
    $r=Get-Content (Join-Path $verifyOut 'results.json') -Raw | ConvertFrom-Json
    Log "VERIFY_GL=$($r.results[0].passed) VERIFY_VK=$($r.results[1].passed) VERIFY_DISPLAY=$($r.displays[0].adapter) VERIFY_DISPLAY_COUNT=$($r.displays.Count)"
    $d3d=Get-Content (Join-Path $verifyOut 'd3d-warp.txt') -ErrorAction SilentlyContinue
    Log "VERIFY_D3D=$(@($d3d | Where-Object { $_ -match '^RESULT:' }) -join ' ')"
} catch { Log "ERROR $($_.Exception.Message)" } finally {
    Log 'ACTION re-enable VMware SVGA 3D and restore normal mode'
    if ($SimulateUninstalledTools) {
        Log 'ACTION restore VMware SVGA 3D display driver from the DriverStore'
        $devcon = 'C:\ProgramData\CpuGraphics\tools\devcon.exe'
        $vm3dDir = Get-ChildItem 'C:\Windows\System32\DriverStore\FileRepository' -Directory | Where-Object Name -match '^vm3d\.inf_' | Select-Object -First 1
        if ($vm3dDir) { & $devcon update (Join-Path $vm3dDir.FullName 'vm3d.inf') $hwid 2>&1 | ForEach-Object { Log "  recovery $_" } }
    } else {
        $d=Get-PnpDevice -InstanceId $vm -ErrorAction SilentlyContinue
        if($d -and $d.Status -ne 'OK'){ & pnputil.exe /enable-device $vm 2>&1 | ForEach-Object { Log "  recovery $_" } }
    }
    for($i=0;$i -lt 40;$i++){ Start-Sleep -Milliseconds 500; $g=Get-CpuGraphicsGuardTask; if(-not (Get-CpuGraphicsGuardParked)){ break } }
    Start-Sleep -Seconds 3
    try { & "$env:WINDIR\System32\DisplaySwitch.exe" /extend | Out-Null } catch {}
    Start-Sleep -Seconds 8
    $p=(Get-PnpDevice -Class Display -ErrorAction SilentlyContinue | ForEach-Object { "$($_.Status):$($_.FriendlyName)" }) -join '; '
    Log "RESTORED display=[$p] parked=$(Get-CpuGraphicsGuardParked)"
}
Log 'DONE'
exit 0
