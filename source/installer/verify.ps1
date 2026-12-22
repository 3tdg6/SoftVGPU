[CmdletBinding()]
param(
    [string]$OutputDir,
    [int]$HoldMs = 900,
    [switch]$Quiet
)

$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$probe = Join-Path $root 'bin\CpuGraphicsProbe.exe'
$runtime = Join-Path $root 'runtime\x64'
$icdJson = Join-Path $runtime 'lvp_icd.x86_64.json'
if (-not (Test-Path -LiteralPath $probe)) {
    $installedProbe = Join-Path $env:ProgramData 'CpuGraphics\bin\CpuGraphicsProbe.exe'
    if (Test-Path -LiteralPath $installedProbe) {
        $root = Join-Path $env:ProgramData 'CpuGraphics'
        $probe = Join-Path $root 'bin\CpuGraphicsProbe.exe'
        $runtime = Join-Path $root 'runtime\x64'
        $icdJson = Join-Path $runtime 'lvp_icd.x86_64.json'
    } else {
        throw "CpuGraphicsProbe.exe not found. Looked in $probe"
    }
}
$d3dProbe = Join-Path $root 'bin\CpuGraphicsD3DProbe.exe'
if (-not (Test-Path -LiteralPath $icdJson)) {
    throw "Lavapipe ICD JSON not found: $icdJson"
}
if (-not $OutputDir) {
    $verificationRoot = Join-Path $root 'verification'
    if (-not (Test-Path -LiteralPath $verificationRoot)) { New-Item -ItemType Directory -Force -Path $verificationRoot | Out-Null }
    $OutputDir = Join-Path $verificationRoot ('verify-' + (Get-Date).ToString('yyyyMMdd-HHmmss'))
}
New-Item -ItemType Directory -Force -Path $OutputDir | Out-Null
$OutputDir = (Resolve-Path -LiteralPath $OutputDir).Path

# Basic Display single-screen mode:
# When Display Guard has parked CpuGraphics because there is no working WDDM
# hardware display driver, Windows Basic Display drives the physical monitor.
# Mesa LLVMpipe/Lavapipe still render OpenGL/Vulkan windows on that same screen;
# Direct3D is available through WARP (Microsoft Basic Render Driver). Verify
# the real Basic Display screen rather than asking Guard to restore the virtual
# display. Do not call /extend in this mode: CpuGraphics is intentionally off.
$guardStatePath = 'HKLM:\SOFTWARE\CpuGraphics\DisplayGuard'
$parked = $false
try {
    $guardKey = Get-ItemProperty -LiteralPath $guardStatePath -ErrorAction SilentlyContinue
    $parked = ($guardKey -and $guardKey.Parked -eq 1)
    if ($parked) {
        Start-Sleep -Seconds 2
        $guardKey = Get-ItemProperty -LiteralPath $guardStatePath -ErrorAction SilentlyContinue
        $parked = ($guardKey -and $guardKey.Parked -eq 1)
    }
} catch {}
$basicDisplayMode = [bool]$parked

if ($basicDisplayMode) {
    Write-Host 'Mode: Basic Display single-screen + Mesa CPU renderers (CpuGraphics display is parked by Display Guard).'
} else {
    # Windows can leave an idle indirect monitor outside the active desktop
    # topology. Bringing the desktop back with /extend is enough; no reboot needed.
    try {
        Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop
        $activeScreens = @([System.Windows.Forms.Screen]::AllScreens)
        if ($activeScreens.Count -lt 2) {
            Write-Host 'Virtual display is not currently active in the desktop topology; running DisplaySwitch /extend...'
            & "$env:WINDIR\System32\DisplaySwitch.exe" /extend | Out-Null
            Start-Sleep -Seconds 3
        }
    } catch {
        Write-Host "Could not check active displays automatically: $($_.Exception.Message)"
    }
}

# Make the CPU renderers deterministic for the probe regardless of what other
# Vulkan ICDs or OpenGL drivers exist on the machine.
$env:GALLIUM_DRIVER = 'llvmpipe'
$env:VK_DRIVER_FILES = $icdJson
$env:VK_ICD_FILENAMES = $icdJson

if ($basicDisplayMode) {
    $probeArgs = @('--all', '--output', $OutputDir, '--hold-ms', $HoldMs)
} else {
    $probeArgs = @('--all', '--output', $OutputDir, '--hold-ms', $HoldMs, '--require-virtual-display')
}
$probeOutput = & $probe @probeArgs 2>&1
$probeCode = $LASTEXITCODE
if (-not $Quiet) {
    $probeOutput | ForEach-Object { Write-Host $_ }
}
$resultPath = Join-Path $OutputDir 'results.json'
$modeName = if ($basicDisplayMode) { 'basic-display-mesa' } else { 'virtual-display' }
Set-Content -LiteralPath (Join-Path $OutputDir 'mode.txt') -Value $modeName -Encoding ASCII
if (Test-Path -LiteralPath $resultPath) {
    $result = Get-Content -LiteralPath $resultPath -Raw | ConvertFrom-Json
    if ($basicDisplayMode) {
        $virtualDisplays = @($result.displays | Where-Object { $_.virtual })
        if ($result.displays.Count -eq 0 -or $virtualDisplays.Count -gt 0) {
            Write-Host 'FAIL: Basic Display mode was expected, but the probe did not run on a physical Basic Display screen.'
            if ($probeCode -eq 0) { $probeCode = 1 }
        }
    }
    Write-Host ''
    if ($basicDisplayMode) {
        Write-Host 'CpuGraphics verification summary (Basic Display single-screen + Mesa):'
    } else {
        Write-Host 'CpuGraphics verification summary:'
    }
    foreach ($item in $result.results) {
        $detail = if ($item.name -eq 'opengl') { $item.fields.renderer } else { $item.fields.device_name }
        Write-Host ("  {0}: {1} ({2})" -f $item.name, $(if ($item.passed) { 'PASS' } else { 'FAIL' }), $detail)
        if (-not $item.passed -and $item.error) { Write-Host "    $($item.error)" }
    }
    Write-Host "  Mode: $modeName"
    Write-Host "  Results: $resultPath"
} else {
    $probeOutput | ForEach-Object { Write-Host $_ }
    if ($probeCode -eq 0) { $probeCode = 1 }
}

# Direct3D on a machine without a hardware WDDM GPU uses Microsoft Basic Render
# Driver (WARP). Check that a D3D11 software device can actually clear a render
# target and read the expected pixels back. This is independent of the virtual
# display and also reports whether a hardware device request is available.
$d3dPassed = $false
if (Test-Path -LiteralPath $d3dProbe) {
    $d3dOutput = & $d3dProbe 2>&1
    $d3dCode = $LASTEXITCODE
    $d3dOutput | Set-Content -LiteralPath (Join-Path $OutputDir 'd3d-warp.txt') -Encoding UTF8
    if (-not $Quiet) {
        $d3dOutput | ForEach-Object { Write-Host $_ }
    }
    $resultLine = @($d3dOutput | Where-Object { $_ -match '^RESULT:\s*' } | Select-Object -Last 1)
    $d3dPassed = ($d3dCode -eq 0 -and $resultLine -match '^RESULT: PASS')
    $d3dDetail = 'Direct3D 11 WARP software device + clear/readback'
    Write-Host ("  d3d11-warp: {0} ({1})" -f $(if ($d3dPassed) { 'PASS' } else { 'FAIL' }), $d3dDetail)
} else {
    Write-Host "  d3d11-warp: NOT RUN (missing $d3dProbe)"
}
if (-not $d3dPassed -and $probeCode -eq 0) { $probeCode = 1 }
exit $probeCode
