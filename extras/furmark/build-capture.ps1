[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
$root = Split-Path (Split-Path $here -Parent) -Parent
$vendor = Join-Path $root 'vendor'
$vc = (Get-ChildItem (Join-Path $vendor 'msvc\VC\Tools\MSVC') -Directory |
    Sort-Object Name -Descending | Select-Object -First 1).FullName
$sdkInc = Join-Path $vendor 'microsoft.windows.sdk.cpp\c\Include\10.0.26100.0'
$sdkLib = Join-Path $vendor 'microsoft.windows.sdk.cpp.x64\c'
$env:INCLUDE = "$(Join-Path $vc 'include');$(Join-Path $sdkInc 'ucrt');$(Join-Path $sdkInc 'um');$(Join-Path $sdkInc 'shared')"
$env:LIB = "$(Join-Path $vc 'lib\x64');$(Join-Path $sdkLib 'ucrt\x64');$(Join-Path $sdkLib 'um\x64')"
$env:PATH = "$(Join-Path $vc 'bin\Hostx64\x64');$env:WINDIR\System32;$env:WINDIR"
$outDir = Join-Path $here 'bin'
$objDir = Join-Path $here 'build'
New-Item -ItemType Directory -Force -Path $outDir, $objDir | Out-Null
$obj = Join-Path $objDir 'ScreenCapture.obj'
$exe = Join-Path $outDir 'CpuGraphicsCapture.exe'
& cl.exe /nologo /c /O2 /MT /EHsc /std:c++17 /W3 /Fo"$obj" /DUNICODE /D_UNICODE /DWIN32_LEAN_AND_MEAN `
    (Join-Path $here 'src\ScreenCapture.cpp')
if ($LASTEXITCODE -ne 0) { throw 'ScreenCapture compile failed' }
& link.exe /nologo /OUT:"$exe" /DEBUG:NONE "$obj" libcmt.lib libcpmt.lib libvcruntime.lib libucrt.lib `
    kernel32.lib user32.lib gdi32.lib
if ($LASTEXITCODE -ne 0) { throw 'ScreenCapture link failed' }
Get-Item $exe | Select-Object FullName, Length
