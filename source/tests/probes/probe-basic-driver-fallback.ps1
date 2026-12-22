[CmdletBinding()]
param([Parameter(Mandatory = $true)][string]$OutputDir)

# Diagnostic: temporarily bind VMware's video device to the in-box Microsoft
# Basic Display driver (the state after uninstalling VMware Tools' display
# driver). This does not uninstall VMware Tools itself. Restore uses the
# already-installed vm3d.inf package in the DriverStore.
$ErrorActionPreference = 'Continue'
if (-not (Test-Path -LiteralPath $OutputDir)) { New-Item -ItemType Directory -Force -Path $OutputDir | Out-Null }
$log = Join-Path $OutputDir 'basic-fallback.log'
function Log([string]$Text) { Add-Content -LiteralPath $log -Value ('{0:HH:mm:ss.fff} {1}' -f (Get-Date),$Text) -Encoding UTF8; Write-Host $Text }
if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { Log 'Not elevated'; exit 2 }
$hwid = 'PCI\VEN_15AD&DEV_0405&SUBSYS_040515AD&REV_00'
$vmInf = 'C:\Windows\INF\display.inf'
$vm3dDir = Get-ChildItem 'C:\Windows\System32\DriverStore\FileRepository' -Directory | Where-Object Name -match '^vm3d\.inf_' | Select-Object -First 1
if (-not $vm3dDir) { Log 'FATAL vm3d DriverStore package not found'; exit 2 }
$vm3dInf = Join-Path $vm3dDir.FullName 'vm3d.inf'
$devcon = Join-Path (Split-Path $PSScriptRoot -Parent) 'tools\devcon.exe'
if (-not (Test-Path -LiteralPath $devcon)) { $devcon = Join-Path $env:ProgramData 'CpuGraphics\tools\devcon.exe' }
function Snap([string]$Tag) {
    $devs = @(Get-CimInstance Win32_PnPEntity -Filter "PNPClass='Display'" -ErrorAction SilentlyContinue | ForEach-Object { "$($_.Name):service=$($_.Service):status=$($_.Status):err=$($_.ConfigManagerErrorCode):$($_.PNPDeviceID)" })
    Log "SNAP $Tag display=[$($devs -join '; ')]"
}
try {
    Snap 'start'
    Log 'ACTION bind VMware video device to in-box Microsoft Basic Display Driver'
    & $devcon update $vmInf $hwid 2>&1 | ForEach-Object { Log "  devcon: $_" }
    Log "BASIC_BIND exit=$LASTEXITCODE"
    Start-Sleep -Seconds 6
    Snap 'after-basic-bind'
    Start-Sleep -Seconds 8
    Snap 'parked-stable'
} catch { Log "ERROR: $($_.Exception.Message)" } finally {
    Log 'ACTION restore VMware SVGA 3D driver from DriverStore'
    & $devcon update $vm3dInf $hwid 2>&1 | ForEach-Object { Log "  devcon: $_" }
    Log "VENDOR_BIND exit=$LASTEXITCODE"
    Start-Sleep -Seconds 10
    Snap 'restored'
    Start-Sleep -Seconds 5
    Snap 'final'
}
Log 'DONE'
exit 0
