[CmdletBinding()]
param()

$root = Join-Path $env:ProgramData 'CpuGraphics'
$common = Join-Path $root 'common.ps1'
if (Test-Path -LiteralPath $common) { . $common }
Write-Host '=== CpuGraphics status ==='
Write-Host "Install root: $root"
Write-Host "State file  : $(Test-Path -LiteralPath (Join-Path $root 'state.json'))"

$guardParked = $false
$guardMode = 'basicdisplay'
if (Get-Command Get-CpuGraphicsGuardParked -ErrorAction SilentlyContinue) {
    $guardParked = Get-CpuGraphicsGuardParked
}
if (Get-Command Get-CpuGraphicsGuardMode -ErrorAction SilentlyContinue) {
    $guardMode = Get-CpuGraphicsGuardMode
}
if ($guardParked -and $guardMode -ne 'basicdisplay') { $guardParked = $false }
if ($guardParked) {
    Write-Host 'Mode        : Basic Display single-screen + Mesa CPU renderers (OpenGL/Vulkan); CpuGraphics display is parked.'
} elseif ($guardMode -eq 'cpugraphics') {
    Write-Host 'Mode        : CpuGraphics policy (keep CpuGraphics enabled without a WDDM hardware driver; Mesa CPU OpenGL/Vulkan).'
} else {
    Write-Host 'Mode        : CpuGraphics virtual display available; normal WDDM display path.'
}
$devices = @(Get-PnpDevice -Class Display -ErrorAction SilentlyContinue |
    Where-Object { $_.FriendlyName -like 'CpuGraphics Virtual Display Adapter*' })
if ($devices.Count -gt 0) {
    foreach ($device in $devices) {
        $problem = (Get-PnpDeviceProperty -InstanceId $device.InstanceId -ErrorAction SilentlyContinue |
            Where-Object KeyName -eq 'DEVPKEY_Device_ProblemCode').Data
        $version = (Get-PnpDeviceProperty -InstanceId $device.InstanceId -ErrorAction SilentlyContinue |
            Where-Object KeyName -eq 'DEVPKEY_Device_DriverVersion').Data
        $parkedNote = if ($guardParked -and $device.Status -ne 'OK') { ' (parked by Display Guard)' } else { '' }
        Write-Host "Display adapter: $($device.Status)$parkedNote  $($device.FriendlyName)  [$($device.InstanceId)]  driver=$version problem=$problem"
    }
} else {
    Write-Host 'Display adapter: NOT FOUND'
}
$allMonitors = @(Get-PnpDevice -Class Monitor -ErrorAction SilentlyContinue |
    Where-Object { $_.InstanceId -like 'DISPLAY\CPG0C01\*' })
$monitors = @($allMonitors | Where-Object { $_.Status -eq 'OK' })
foreach ($monitor in $monitors) {
    $pretty = ($monitor | Get-PnpDeviceProperty -KeyName 'DEVPKEY_Device_BusReportedDeviceDesc' -ErrorAction SilentlyContinue).Data
    Write-Host "Virtual monitor: $($monitor.Status)  $pretty  [$($monitor.InstanceId)]"
}
if ($monitors.Count -eq 0) { Write-Host 'Virtual monitor: NOT FOUND' }
if ($allMonitors.Count -gt $monitors.Count) {
    Write-Host "  (ignored $($allMonitors.Count - $monitors.Count) stale non-present monitor entries)"
}
try {
    Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop
    $activeScreens = @([System.Windows.Forms.Screen]::AllScreens)
    $expected = if ($guardParked) { '1 while Display Guard has CpuGFX parked; 2 normally' } else { '2 with CpuGFX attached' }
    Write-Host "Active desktop displays: $($activeScreens.Count) (expected $expected)"
    if ($activeScreens.Count -lt 2) {
        if ($guardParked) {
            Write-Host '  Basic Display single-screen mode: Microsoft Basic Display Driver drives the physical screen;'
            Write-Host '  Mesa LLVMpipe/Lavapipe render OpenGL/Vulkan on that same screen; Direct3D uses WARP.'
            Write-Host '  CpuGraphics was parked only to keep Basic Display visible. Re-enable/reinstall VMware SVGA 3D'
            Write-Host '  (or VMware Tools) and Guard will restore the virtual display automatically.'
        } else {
            Write-Host '  Virtual display is currently inactive in the desktop topology. Run: DisplaySwitch.exe /extend'
        }
    }
} catch {
    Write-Host "Active desktop display check failed: $($_.Exception.Message)"
}
$hosts = @(Get-Process WUDFHost -ErrorAction SilentlyContinue)
Write-Host "WUDFHost running: $($hosts.Count -gt 0)"
$guardExe = Join-Path $root 'guard\CpuGraphicsDisplayGuard.exe'
if ((Test-Path -LiteralPath $guardExe) -and (Get-Command Get-CpuGraphicsGuardTask -ErrorAction SilentlyContinue)) {
    $guardTask = Get-CpuGraphicsGuardTask
    $guardProcesses = @(Get-Process -Name CpuGraphicsDisplayGuard -ErrorAction SilentlyContinue)
    $guardState = if ($guardTask) { $guardTask.State } elseif ($guardProcesses.Count -gt 0) { 'Running' } else { 'not visible/stopped' }
    Write-Host "Display Guard: state=$guardState; process=$($guardProcesses.Count -gt 0); parked=$guardParked"
    $guardStatus = @(& $guardExe --status 2>$null)
    $peerLine = @($guardStatus | Where-Object { $_ -match '^\s+usable-peer\s' }) | Select-Object -First 1
    if ($peerLine) { Write-Host "  Hardware display driver in use: $($peerLine.Trim())" }
    elseif ($guardMode -eq 'cpugraphics') { Write-Host '  No usable WDDM hardware display driver; CpuGraphics is kept enabled by policy.' }
    else { Write-Host '  No usable WDDM hardware display driver; Basic Display single-screen + Mesa mode.' }
}

$icdJson = Join-Path $root 'runtime\x64\lvp_icd.x86_64.json'
if (Test-Path -LiteralPath $icdJson) {
    $vk = Get-HklmValueInfo -SubKey $script:CpuGraphicsVulkanKey -Name $icdJson
    Write-Host "Vulkan Lavapipe ICD registered: $($vk.Exists)"
} else {
    Write-Host 'Runtime files: NOT INSTALLED'
}
$mesaDll = Join-Path $env:WINDIR 'System32\mesadrv.dll'
$sourceMesa = Join-Path $root 'runtime\x64\libgallium_wgl.dll'
$mesaPresent = Test-Path -LiteralPath $mesaDll
$mesaMatches = $mesaPresent -and (Test-Path -LiteralPath $sourceMesa) -and
    ((Get-FileHash -LiteralPath $mesaDll -Algorithm SHA256).Hash -eq (Get-FileHash -LiteralPath $sourceMesa -Algorithm SHA256).Hash)
Write-Host "System32\mesadrv.dll present: $mesaPresent; matches CpuGraphics Mesa: $mesaMatches"
if (Test-Path -LiteralPath $common) {
    $gl = Get-HklmValueInfo -SubKey $script:CpuGraphicsOpenGlKey -Name 'DLL'
    Write-Host "OpenGL MSOGL key DLL: $($gl.Value)"
    foreach ($sub in Get-HklmSubKeyNames -SubKey $script:CpuGraphicsDisplayClassKey) {
        if ($sub -notmatch '^\d{4}$') { continue }
        $subKey = "$($script:CpuGraphicsDisplayClassKey)\$sub"
        $binding = Get-HklmValueInfo -SubKey $subKey -Name 'OpenGLDriverName'
        if ($binding.Exists) {
            $desc = (Get-ItemProperty -Path "HKLM:\$subKey" -Name 'DriverDesc' -ErrorAction SilentlyContinue).DriverDesc
            Write-Host "  Adapter $sub ($desc) OpenGLDriverName = $($binding.Value -join ';')"
        }
    }
    $envInfo = Get-HklmValueInfo -SubKey $script:CpuGraphicsEnvKey -Name 'GALLIUM_DRIVER'
    Write-Host "GALLIUM_DRIVER (machine): $($envInfo.Value)"
}
$results = Get-ChildItem -LiteralPath (Join-Path $root 'verification') -Recurse -Filter 'results.json' -ErrorAction SilentlyContinue |
    Sort-Object LastWriteTime -Descending | Select-Object -First 1
if ($results) {
    $result = Get-Content -LiteralPath $results.FullName -Raw | ConvertFrom-Json
    $modeFile = Join-Path $results.Directory.FullName 'mode.txt'
    $verifyMode = if (Test-Path -LiteralPath $modeFile) { (Get-Content -LiteralPath $modeFile -Raw).Trim() } else { 'virtual-display' }
    Write-Host "Last verification: passed=$($result.passed)  mode=$verifyMode  $($results.FullName)"
} else {
    Write-Host 'Last verification: none'
}
exit 0
