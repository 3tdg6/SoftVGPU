[CmdletBinding()]
param(
    [string]$BinDir = 'C:\Program Files (x86)\Steam\steamapps\common\3DMark\bin\x64'
)

# EXPERIMENTAL: make 3DMark's adapter scanner describe the Microsoft Basic
# Render Driver as a CpuGraphics device. This is an application-side shim,
# not a graphics driver. The real originals are kept beside the shim as
# *.real.exe by this script, and restore-shim.ps1 puts them back.
$ErrorActionPreference = 'Stop'
$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Run apply-shim.ps1 from an elevated PowerShell window.'
}
if (-not (Test-Path -LiteralPath $BinDir)) { throw "3DMark bin directory not found: $BinDir" }
if (Get-Process -Name 3DMark,3DMarkTimeSpy,javaw -ErrorAction SilentlyContinue) {
    Write-Warning '3DMark appears to be running. Close it and restart it after applying the shim.'
}
$sourceDir = Join-Path $PSScriptRoot 'shim'
foreach ($name in @('dxinfo.exe', 'adapter_info.exe', 'DXR_info.exe')) {
    $destination = Join-Path $BinDir $name
    $original = Join-Path $BinDir ($name -replace '\.exe$', '.real.exe')
    $shim = Join-Path $sourceDir $name
    if (-not (Test-Path -LiteralPath $shim)) { throw "Shim payload missing: $shim" }
    if (-not (Test-Path -LiteralPath $original)) {
        if ((Get-FileHash -LiteralPath $destination).Hash -eq (Get-FileHash -LiteralPath $shim).Hash) {
            throw "Cannot backup ${name}: the original is already replaced and no .real.exe backup exists."
        }
        Copy-Item -LiteralPath $destination -Destination $original -Force
        Write-Host "backed up original: $original"
    }
    Copy-Item -LiteralPath $shim -Destination $destination -Force
    Write-Host "installed WARP-description shim: $destination"
}
Write-Host 'Done. Start 3DMark. To undo, run restore-shim.ps1 as administrator.'
