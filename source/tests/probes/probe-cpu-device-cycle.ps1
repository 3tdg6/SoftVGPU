[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$OutputDir,
    [int]$WaitSeconds = 8
)

# Administrative diagnostic helper: temporarily removes only the CpuGraphics
# display device (not its driver package), waits for the VMware adapter to be
# promoted, then re-enables CpuGraphics and reports the resulting topology.
$ErrorActionPreference = 'Continue'
if (-not (Test-Path -LiteralPath $OutputDir)) { New-Item -ItemType Directory -Force -Path $OutputDir | Out-Null }
$log = Join-Path $OutputDir 'cpu-cycle.log'
function Log([string]$Text) { Add-Content -LiteralPath $log -Value ('{0:HH:mm:ss.fff} {1}' -f (Get-Date),$Text) -Encoding UTF8; Write-Host $Text }
function ScreenList {
    $py = 'C:\Users\a\.dsh\dsh-runtimes\dsh-primary-runtime\dependencies\python\python.exe'
    # Use a fresh Windows PowerShell process: Screen.AllScreens is cached per process.
    $out = & "$env:WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -Command 'Add-Type -AssemblyName System.Windows.Forms; [System.Windows.Forms.Screen]::AllScreens | ForEach-Object { "{0} {1},{2} {3}x{4} primary={5}" -f $_.DeviceName,$_.Bounds.X,$_.Bounds.Y,$_.Bounds.Width,$_.Bounds.Height,$_.Primary }' 2>&1
    return ($out -join '; ')
}
function Snap([string]$Tag) {
    $d = (Get-PnpDevice -Class Display -ErrorAction SilentlyContinue | ForEach-Object { "$($_.Status):$($_.FriendlyName)" }) -join '; '
    Log "SNAP $Tag display=[$d] screens=[$(ScreenList)]"
}
if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { Log 'Not elevated'; exit 2 }
$cg = 'ROOT\DISPLAY\0000'
$vm = 'PCI\VEN_15AD&DEV_0405&SUBSYS_040515AD&REV_00\3&61AAA01&0&78'
try {
    Snap 'before'
    Log 'ACTION disable CpuGraphics virtual display device'
    & pnputil.exe /disable-device $cg 2>&1 | ForEach-Object { Log "  $_" }
    Start-Sleep -Seconds $WaitSeconds
    Snap 'after-cpu-disable'
    Log 'ACTION enable CpuGraphics virtual display device'
    & pnputil.exe /enable-device $cg 2>&1 | ForEach-Object { Log "  $_" }
    Start-Sleep -Seconds $WaitSeconds
    Snap 'after-cpu-enable'
    Write-Host 'VM status:' (Get-PnpDevice -InstanceId $vm).Status
} catch { Log "ERROR: $($_.Exception.Message)" }
Log 'DONE'
exit 0
