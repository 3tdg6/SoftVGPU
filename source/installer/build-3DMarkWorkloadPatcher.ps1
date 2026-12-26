[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
$csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$source = Join-Path $PSScriptRoot 'src\3DMarkWorkloadPatcher.cs'
$output = Join-Path $PSScriptRoot '3DMarkWorkloadPatcher.exe'
& $csc /nologo /optimize+ /target:exe /platform:anycpu /reference:System.Core.dll "/out:$output" "$source"
if ($LASTEXITCODE -ne 0) { throw "csc failed: $LASTEXITCODE" }
Get-Item -LiteralPath $output | Select-Object FullName, Length, LastWriteTime
