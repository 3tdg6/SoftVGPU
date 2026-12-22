# 3DMarkSetup.ps1 — reapply CpuGraphics settings for the 3DMark CPU/WARP setup.
# Must run elevated (install.ps1 already is; cpu-gfx.exe 3dmark self-elevates).
# Idempotent: safe on a fresh install, after reinstall, or when already configured.
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
. (Join-Path $root 'common.ps1')
if (-not (Test-CpuGraphicsAdmin)) {
    throw '3DMarkSetup.ps1 must run elevated. Run: C:\ProgramData\CpuGraphics\bin\cpu-gfx.exe 3dmark'
}

$guardExe = Join-Path $root 'guard\CpuGraphicsDisplayGuard.exe'
if (-not (Test-Path -LiteralPath $guardExe)) { throw 'CpuGraphics Display Guard is missing.' }
& $guardExe --mode cpugraphics
if ($LASTEXITCODE -ne 0) { throw 'Could not set Display Guard mode to cpugraphics.' }

# Keep the physical Basic Display primary and the CpuGraphics monitor attached,
# so both the launcher UI and the windowed Time Spy workload have a real screen.
$topologyScript = Join-Path $root 'topology.ps1'
if (Test-Path -LiteralPath $topologyScript) {
    . $topologyScript
    try {
        $topologyResult = Set-CpuGraphicsVisibleTopology
        Write-Host "Display topology: Basic Display primary, CpuGraphics extended ($topologyResult)"
    } catch {
        Write-Warning ('Could not set Basic Display primary: ' + $_.Exception.Message)
    }
}

# Apply the local WARP-descriptor shim if needed. Keeping this idempotent makes
# an uninstall -> reinstall from the ZIP restore a working 3DMark automatically.
$shimScript = Join-Path $root 'extras\3dmark-warp-shim\apply-shim.ps1'
if (-not (Test-Path -LiteralPath $shimScript)) { throw '3DMark WARP shim scripts are missing from the installation.' }
& "$env:WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File $shimScript
if ($LASTEXITCODE -ne 0) { throw "Could not apply the 3DMark WARP shim (exit $LASTEXITCODE)." }

# The launchers are intentionally editable plain text. ProgramData inherits a
# read-only-for-Users ACL, so allow the local Users group to modify just them.
foreach ($editableFile in @((Join-Path $root '3DMark.bat'), (Join-Path $root '3DMarkWindow.ps1'))) {
    if (-not (Test-Path -LiteralPath $editableFile)) { throw "Missing launcher file: $editableFile" }
    & "$env:WINDIR\System32\icacls.exe" $editableFile /grant '*S-1-5-32-545:(M)' | Out-Null
}

$desktop = [Environment]::GetFolderPath('Desktop')
$url = Join-Path $desktop '3DMark.url'
$lnk = Join-Path $desktop '3DMark.lnk'
$backupDir = Join-Path $root 'backups\shortcuts'
$backup = Join-Path $backupDir '3DMark.url'
New-Item -ItemType Directory -Force -Path $backupDir | Out-Null
$iconFile = 'C:\Program Files (x86)\Steam\steamapps\common\3DMark\bin\x64\3DMark.exe'
if (Test-Path -LiteralPath $url) {
    $urlText = Get-Content -LiteralPath $url -Raw
    $iconMatch = [regex]::Match([string]$urlText, '(?m)^IconFile=(.+)$')
    if ($iconMatch.Success -and (Test-Path -LiteralPath $iconMatch.Groups[1].Value.Trim())) {
        $iconFile = $iconMatch.Groups[1].Value.Trim()
    }
    if (-not (Test-Path -LiteralPath $backup)) { Copy-Item -LiteralPath $url -Destination $backup -Force }
    Remove-Item -LiteralPath $url -Force
}

$replacementsPath = Join-Path $root 'shortcut-replacements.json'
$replacements = [ordered]@{}
if (Test-Path -LiteralPath $replacementsPath) {
    $existing = Get-Content -LiteralPath $replacementsPath -Raw | ConvertFrom-Json
    foreach ($property in $existing.PSObject.Properties) { $replacements[$property.Name] = $property.Value }
}
$replacements[$lnk] = [pscustomobject]@{ OriginalPath = $url; BackupPath = $backup }
$replacements | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $replacementsPath -Encoding UTF8

$shell = New-Object -ComObject WScript.Shell
$shortcut = $shell.CreateShortcut($lnk)
$shortcut.TargetPath = Join-Path $root '3DMark.bat'
$shortcut.Arguments = ''
$shortcut.WorkingDirectory = $root
$shortcut.WindowStyle = 7
$shortcut.IconLocation = "$iconFile,0"
$shortcut.Description = '3DMark on CpuGraphics CPU renderer (WARP)'
$shortcut.Save()
Write-Host "Desktop 3DMark launcher: $lnk -> $($shortcut.TargetPath)"
Write-Host '3DMark compatibility settings restored: cpugraphics policy, visible topology, WARP shim, launcher.'
exit 0
