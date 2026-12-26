[CmdletBinding()]
param(
    [string]$Version = '1.0.0',
    [string]$VerificationDir
)

$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$distRoot = Join-Path $root 'dist'
$stage = Join-Path $distRoot "CpuGraphics-$Version"
if (Test-Path -LiteralPath $stage) {
    $resolved = (Resolve-Path -LiteralPath $stage).Path
    if ($resolved -notlike "$distRoot\CpuGraphics-*") { throw "Refusing to remove unexpected path: $resolved" }
    Remove-Item -LiteralPath $resolved -Recurse -Force
}
foreach ($dir in @('driver', 'runtime\x64', 'tools', 'bin', 'licenses', 'verification', 'source\driver\src',
                   'source\tests\src', 'source\tests\shaders', 'source\tests\probes', 'source\tools', 'source\installer',
                   'source\scripts', 'source\licenses', 'extras\furmark', 'source\extras\furmark',
                   'extras\human-fall-flat', 'source\extras\human-fall-flat',
                   'extras\3dmark-warp-shim', 'source\extras\3dmark-warp-shim',
                   'guard', 'source\guard')) {
    New-Item -ItemType Directory -Force -Path (Join-Path $stage $dir) | Out-Null
}

Copy-Item -LiteralPath (Join-Path $root 'installer\common.ps1'), (Join-Path $root 'installer\install.ps1'),
    (Join-Path $root 'installer\uninstall.ps1'), (Join-Path $root 'installer\verify.ps1'),
    (Join-Path $root 'installer\status.ps1'), (Join-Path $root 'installer\cpu-gfx.ps1'),
    (Join-Path $root 'installer\topology.ps1'), (Join-Path $root 'installer\HumanFallFlat.bat'),
    (Join-Path $root 'installer\HumanFallFlatWindow.ps1'),
    (Join-Path $root 'installer\3DMark.bat'), (Join-Path $root 'installer\3DMarkWindow.ps1'),
    (Join-Path $root 'installer\3DMarkSetup.ps1'), (Join-Path $root 'installer\3DMarkWorkloadPatcher.exe') -Destination $stage -Force
Copy-Item (Join-Path $root 'installer\install.cmd'), (Join-Path $root 'installer\uninstall.cmd') (Join-Path $stage '.') -Force
Copy-Item -LiteralPath (Join-Path $root 'installer\bin\cpu-gfx.exe') -Destination (Join-Path $stage 'bin\cpu-gfx.exe') -Force
Copy-Item (Join-Path $root 'driver\build\package\*') (Join-Path $stage 'driver') -Force
foreach ($file in @('vulkan_lvp.dll', 'lvp_icd.x86_64.json', 'libgallium_wgl.dll', 'opengl32.dll',
                    'libEGL.dll', 'libGLESv2.dll', 'libGLESv1_CM.dll')) {
    Copy-Item -LiteralPath (Join-Path $root "vendor\mesa\x64\$file") -Destination (Join-Path $stage "runtime\x64\$file") -Force
}
New-Item -ItemType Directory -Force -Path (Join-Path $stage 'runtime\x86') | Out-Null
foreach ($file in @('libgallium_wgl.dll', 'opengl32.dll')) {
    Copy-Item -LiteralPath (Join-Path $root "vendor\mesa\x86\$file") -Destination (Join-Path $stage "runtime\x86\$file") -Force
}
Copy-Item -LiteralPath (Join-Path $root 'vendor\wdk\c\tools\10.0.26100.0\x64\devcon.exe') `
    -Destination (Join-Path $stage 'tools\devcon.exe') -Force
Copy-Item -LiteralPath (Join-Path $root 'tests\build\CpuGraphicsProbe.exe') -Destination (Join-Path $stage 'bin\CpuGraphicsProbe.exe') -Force
Copy-Item -LiteralPath (Join-Path $root 'tests\build\CpuGraphicsD3DProbe.exe') -Destination (Join-Path $stage 'bin\CpuGraphicsD3DProbe.exe') -Force
Copy-Item -LiteralPath (Join-Path $root 'tests\build\CpuGraphicsD3D12Probe.exe') -Destination (Join-Path $stage 'bin\CpuGraphicsD3D12Probe.exe') -Force
Copy-Item -LiteralPath (Join-Path $root 'guard\bin\CpuGraphicsDisplayGuard.exe') -Destination (Join-Path $stage 'guard\CpuGraphicsDisplayGuard.exe') -Force
Copy-Item -LiteralPath (Join-Path $root 'guard\README.md') -Destination (Join-Path $stage 'guard\README.md') -Force
Copy-Item -LiteralPath (Join-Path $root 'guard\README.md') -Destination (Join-Path $stage 'source\guard\README.md') -Force

foreach ($file in @('README.md', 'LICENSE', 'THIRD_PARTY_NOTICES.md')) {
    $source = Join-Path $root $file
    if (Test-Path -LiteralPath $source) {
        Copy-Item -LiteralPath $source -Destination (Join-Path $stage $file) -Force
        Copy-Item -LiteralPath $source -Destination (Join-Path $stage "source\$file") -Force
    }
}
Copy-Item -Path (Join-Path $root 'licenses\*') -Destination (Join-Path $stage 'licenses') -Force
Copy-Item -Path (Join-Path $root 'licenses\*') -Destination (Join-Path $stage 'source\licenses') -Force

# Source needed to rebuild the driver, probe and installer scripts.
Copy-Item -Path (Join-Path $root 'driver\src\*') -Destination (Join-Path $stage 'source\driver\src') -Force
Copy-Item -LiteralPath (Join-Path $root 'driver\CpuGraphicsVirtualDisplay.inf'),
    (Join-Path $root 'driver\CpuGraphicsVirtualDisplay.rc'),
    (Join-Path $root 'driver\build.ps1') -Destination (Join-Path $stage 'source\driver') -Force
Copy-Item -Path (Join-Path $root 'tests\src\*') -Destination (Join-Path $stage 'source\tests\src') -Force
Copy-Item -Path (Join-Path $root 'tests\shaders\*') -Destination (Join-Path $stage 'source\tests\shaders') -Force
Copy-Item -LiteralPath (Join-Path $root 'tests\build.ps1') -Destination (Join-Path $stage 'source\tests\build.ps1') -Force
Copy-Item -LiteralPath (Join-Path $root 'guard\CpuGraphicsGuard.cs'), (Join-Path $root 'guard\build.ps1') `
    -Destination (Join-Path $stage 'source\guard') -Force
Copy-Item -Path (Join-Path $root 'tests\probe-*.ps1') -Destination (Join-Path $stage 'source\tests\probes') -Force
Copy-Item -LiteralPath (Join-Path $root 'tools\make_edid.py') -Destination (Join-Path $stage 'source\tools\make_edid.py') -Force
Copy-Item -LiteralPath (Join-Path $root 'scripts\assemble-dist.ps1') -Destination (Join-Path $stage 'source\scripts\assemble-dist.ps1') -Force
Copy-Item -LiteralPath (Join-Path $root 'scripts\make-vendor-manifest.ps1') -Destination (Join-Path $stage 'source\scripts\make-vendor-manifest.ps1') -Force
Copy-Item -Path (Join-Path $root 'installer\*.ps1') -Destination (Join-Path $stage 'source\installer') -Force
Copy-Item -LiteralPath (Join-Path $root 'installer\HumanFallFlat.bat') -Destination (Join-Path $stage 'source\installer\HumanFallFlat.bat') -Force
Copy-Item -LiteralPath (Join-Path $root 'installer\3DMark.bat') -Destination (Join-Path $stage 'source\installer\3DMark.bat') -Force
Copy-Item -LiteralPath (Join-Path $root 'installer\build-3DMarkWorkloadPatcher.ps1') -Destination (Join-Path $stage 'source\installer\build-3DMarkWorkloadPatcher.ps1') -Force
Copy-Item -LiteralPath (Join-Path $root 'installer\install.cmd'), (Join-Path $root 'installer\uninstall.cmd'),
    (Join-Path $root 'installer\src') -Destination (Join-Path $stage 'source\installer') -Recurse -Force
foreach ($file in @('BUILDING.md', 'vendor-manifest.json')) {
    $source = Join-Path $root $file
    if (Test-Path -LiteralPath $source) { Copy-Item -LiteralPath $source -Destination (Join-Path $stage "source\$file") -Force }
}

$extrasDir = Join-Path $root 'extras\furmark'
if (Test-Path -LiteralPath $extrasDir) {
    Copy-Item -Path (Join-Path $extrasDir '*') -Destination (Join-Path $stage 'extras\furmark') -Recurse -Force
    Copy-Item -Path (Join-Path $extrasDir '*') -Destination (Join-Path $stage 'source\extras\furmark') -Recurse -Force
}
$hffExtrasDir = Join-Path $root 'extras\human-fall-flat'
if (Test-Path -LiteralPath $hffExtrasDir) {
    Copy-Item -Path (Join-Path $hffExtrasDir '*') -Destination (Join-Path $stage 'extras\human-fall-flat') -Recurse -Force
    Copy-Item -Path (Join-Path $hffExtrasDir '*') -Destination (Join-Path $stage 'source\extras\human-fall-flat') -Recurse -Force
}
$warpShimDir = Join-Path $root 'extras\3dmark-warp-shim'
if (Test-Path -LiteralPath $warpShimDir) {
    Copy-Item -Path (Join-Path $warpShimDir '*') -Destination (Join-Path $stage 'extras\3dmark-warp-shim') -Recurse -Force
    Copy-Item -Path (Join-Path $warpShimDir '*') -Destination (Join-Path $stage 'source\extras\3dmark-warp-shim') -Recurse -Force
}

if ($VerificationDir -and (Test-Path -LiteralPath $VerificationDir)) {
    Copy-Item -Path (Join-Path $VerificationDir '*') -Destination (Join-Path $stage 'verification') -Recurse -Force
}
Get-ChildItem -LiteralPath $stage -Recurse -File |
    Get-FileHash -Algorithm SHA256 |
    Sort-Object Path |
    ForEach-Object {
        $relative = $_.Path.Substring($stage.Length + 1).Replace('\', '/')
        "$($_.Hash.ToLowerInvariant())  $relative"
    } | Set-Content -LiteralPath (Join-Path $stage 'checksums.sha256') -Encoding ASCII

$size = (Get-ChildItem -LiteralPath $stage -Recurse -File | Measure-Object Length -Sum).Sum
Write-Host ("Staged $stage ({0:N1} MB)" -f ($size / 1MB))
