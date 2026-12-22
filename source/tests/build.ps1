[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$testsDir = $PSScriptRoot
$root = Split-Path $testsDir -Parent
$vendor = Join-Path $root 'vendor'
$vc = (Get-ChildItem (Join-Path $vendor 'msvc\VC\Tools\MSVC') -Directory |
    Sort-Object Name -Descending | Select-Object -First 1).FullName
$sdkInc = Join-Path $vendor 'microsoft.windows.sdk.cpp\c\Include\10.0.26100.0'
$sdkLib = Join-Path $vendor 'microsoft.windows.sdk.cpp.x64\c'
$vulkanInclude = (Get-ChildItem (Join-Path $vendor 'vulkan-headers') -Directory |
    Select-Object -First 1).FullName + '\include'
if (-not (Test-Path (Join-Path $vulkanInclude 'vulkan\vulkan.h'))) {
    throw "Vulkan headers are missing: $vulkanInclude"
}

$buildDir = Join-Path $testsDir 'build'
$objDir = Join-Path $buildDir 'obj'
New-Item -ItemType Directory -Force -Path $objDir | Out-Null
$env:INCLUDE = @(
    (Join-Path $vc 'include'),
    (Join-Path $sdkInc 'ucrt'), (Join-Path $sdkInc 'um'), (Join-Path $sdkInc 'shared'),
    (Join-Path $sdkInc 'winrt'), (Join-Path $sdkInc 'cppwinrt'),
    $vulkanInclude, (Join-Path $testsDir 'src')
) -join ';'
$env:LIB = @(
    (Join-Path $vc 'lib\x64'), (Join-Path $sdkLib 'ucrt\x64'), (Join-Path $sdkLib 'um\x64')
) -join ';'
$env:PATH = "$(Join-Path $vc 'bin\Hostx64\x64');$env:WINDIR\System32;$env:WINDIR"

$objs = @()
foreach ($name in 'ProbeCommon', 'OpenGLProbe', 'VulkanProbe', 'ProbeMain') {
    $source = Join-Path $testsDir "src\$name.cpp"
    $obj = Join-Path $objDir "$name.obj"
    Write-Host "Compiling $name.cpp"
    & cl.exe /nologo /c /O2 /MT /EHsc /std:c++17 /W3 /wd4005 /wd4996 /Fo"$obj" `
        /DUNICODE /D_UNICODE /D_WINDOWS "$source"
    if ($LASTEXITCODE -ne 0) { throw "Compilation failed for $name.cpp" }
    $objs += $obj
}

$exe = Join-Path $buildDir 'CpuGraphicsProbe.exe'
Write-Host 'Linking CpuGraphicsProbe.exe'
& link.exe /nologo /OUT:"$exe" /DEBUG:NONE @objs user32.lib gdi32.lib opengl32.lib `
    libcmt.lib libcpmt.lib libvcruntime.lib libucrt.lib oldnames.lib
if ($LASTEXITCODE -ne 0) { throw 'Link failed' }
Get-Item $exe | Select-Object FullName, Length

Write-Host 'Compiling D3DWarpProbe.cpp'
$d3dObj = Join-Path $objDir 'D3DWarpProbe.obj'
& cl.exe /nologo /c /O2 /MT /EHsc /std:c++17 /W3 /wd4005 /wd4996 /Fo"$d3dObj" `
    /DUNICODE /D_UNICODE "$(Join-Path $testsDir 'src\D3DWarpProbe.cpp')"
if ($LASTEXITCODE -ne 0) { throw 'Compilation failed for D3DWarpProbe.cpp' }
$d3dExe = Join-Path $buildDir 'CpuGraphicsD3DProbe.exe'
Write-Host 'Linking CpuGraphicsD3DProbe.exe'
& link.exe /nologo /OUT:"$d3dExe" /DEBUG:NONE "$d3dObj" user32.lib d3d11.lib dxgi.lib `
    libcmt.lib libcpmt.lib libvcruntime.lib libucrt.lib oldnames.lib
if ($LASTEXITCODE -ne 0) { throw 'Link failed for CpuGraphicsD3DProbe.exe' }
Get-Item $d3dExe | Select-Object FullName, Length

Write-Host 'Compiling D3D12CapabilityProbe.cpp'
$d3d12Obj = Join-Path $objDir 'D3D12CapabilityProbe.obj'
& cl.exe /nologo /c /O2 /MT /EHsc /std:c++17 /W3 /wd4005 /wd4996 /Fo"$d3d12Obj" `
    /DUNICODE /D_UNICODE "$(Join-Path $testsDir 'src\D3D12CapabilityProbe.cpp')"
if ($LASTEXITCODE -ne 0) { throw 'Compilation failed for D3D12CapabilityProbe.cpp' }
$d3d12Exe = Join-Path $buildDir 'CpuGraphicsD3D12Probe.exe'
Write-Host 'Linking CpuGraphicsD3D12Probe.exe'
& link.exe /nologo /OUT:"$d3d12Exe" /DEBUG:NONE "$d3d12Obj" dxgi.lib d3d12.lib `
    libcmt.lib libcpmt.lib libvcruntime.lib libucrt.lib oldnames.lib
if ($LASTEXITCODE -ne 0) { throw 'Link failed for CpuGraphicsD3D12Probe.exe' }
Get-Item $d3d12Exe | Select-Object FullName, Length
