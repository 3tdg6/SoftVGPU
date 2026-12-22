[CmdletBinding()]
param(
    [string]$BinDir = 'C:\Program Files (x86)\Steam\steamapps\common\3DMark\bin\x64'
)

# Undo apply-shim.ps1: put the original 3DMark adapter helpers back.
$ErrorActionPreference = 'Stop'
$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Run restore-shim.ps1 from an elevated PowerShell window.'
}
if (Get-Process -Name 3DMark,3DMarkTimeSpy,javaw -ErrorAction SilentlyContinue) {
    Write-Warning '3DMark appears to be running. Close it first.'
}
foreach ($name in @('dxinfo.exe', 'adapter_info.exe', 'DXR_info.exe')) {
    $destination = Join-Path $BinDir $name
    $original = Join-Path $BinDir ($name -replace '\.exe$', '.real.exe')
    if (-not (Test-Path -LiteralPath $original)) {
        Write-Host "No .real.exe backup for $name; skipped."
        continue
    }
    Copy-Item -LiteralPath $original -Destination $destination -Force
    Remove-Item -LiteralPath $original -Force
    Write-Host "restored original $name"
}
Write-Host 'Done. Restart 3DMark to reload the original adapter scan.'
