[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$installerDir = $PSScriptRoot
$root = Split-Path $installerDir -Parent
$vendor = Join-Path $root 'vendor'
$vc = (Get-ChildItem (Join-Path $vendor 'msvc\VC\Tools\MSVC') -Directory |
    Sort-Object Name -Descending | Select-Object -First 1).FullName
$sdkInc = Join-Path $vendor 'microsoft.windows.sdk.cpp\c\Include\10.0.26100.0'
$sdkLib = Join-Path $vendor 'microsoft.windows.sdk.cpp.x64\c'
$env:INCLUDE = "$(Join-Path $vc 'include');$(Join-Path $sdkInc 'ucrt');$(Join-Path $sdkInc 'um');$(Join-Path $sdkInc 'shared')"
$env:LIB = "$(Join-Path $vc 'lib\x64');$(Join-Path $sdkLib 'ucrt\x64');$(Join-Path $sdkLib 'um\x64')"
$env:PATH = "$(Join-Path $vc 'bin\Hostx64\x64');$env:WINDIR\System32;$env:WINDIR"
$outDir = Join-Path $installerDir 'bin'
$objDir = Join-Path $installerDir 'build'
New-Item -ItemType Directory -Force -Path $outDir, $objDir | Out-Null
$obj = Join-Path $objDir 'Launcher.obj'
$exe = Join-Path $outDir 'cpu-gfx.exe'
& cl.exe /nologo /c /O2 /MT /EHsc /std:c++17 /W3 /Fo"$obj" /DUNICODE /D_UNICODE /DWIN32_LEAN_AND_MEAN `
    (Join-Path $installerDir 'src\Launcher.cpp')
if ($LASTEXITCODE -ne 0) { throw 'Launcher compilation failed' }
& link.exe /nologo /OUT:"$exe" /DEBUG:NONE "$obj" libcmt.lib libcpmt.lib libvcruntime.lib libucrt.lib `
    kernel32.lib user32.lib
if ($LASTEXITCODE -ne 0) { throw 'Launcher link failed' }
Get-Item $exe | Select-Object FullName, Length
