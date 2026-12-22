[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
$csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path -LiteralPath $csc)) { throw "In-box .NET Framework x64 C# compiler not found: $csc" }
$source = Join-Path $PSScriptRoot 'CpuGraphicsGuard.cs'
$binDir = Join-Path $PSScriptRoot 'bin'
New-Item -ItemType Directory -Force -Path $binDir | Out-Null
$exe = Join-Path $binDir 'CpuGraphicsDisplayGuard.exe'
& $csc /nologo /target:exe /platform:x64 /optimize+ /debug- /out:$exe $source
if ($LASTEXITCODE -ne 0) { throw "csc failed with exit code $LASTEXITCODE" }
$info = Get-Item -LiteralPath $exe
Write-Host "Built $($info.FullName) ($($info.Length) bytes)"
