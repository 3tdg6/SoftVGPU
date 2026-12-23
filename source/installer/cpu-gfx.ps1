[CmdletBinding()]
param(
    [Parameter(Position = 0)][string]$Command = 'help',
    [Parameter(ValueFromRemainingArguments = $true)][string[]]$Rest
)

$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
. (Join-Path $root 'common.ps1')
$powershell = "$env:WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe"

function Show-CpuGraphicsHelp {
    Write-Host @'
CpuGraphics command line

  cpu-gfx status
      Show the current mode (virtual display or Basic Display single-screen +
      Mesa), CPU renderer registrations and last test.

  cpu-gfx verify [verify.ps1 options]
      Run the OpenGL + Vulkan shader/presentation and Direct3D 11 WARP tests.
      In Basic Display single-screen mode this verifies the physical Basic
      Display screen; in normal mode it verifies the CpuGFX virtual display.

  cpu-gfx run <exe> [arguments...]
      Launch an application with CPU Vulkan and CPU OpenGL forced through
      CpuGraphics environment variables.

  cpu-gfx deploy <exe>
      Copy Mesa's opengl32.dll + libgallium_wgl.dll beside a 32-bit (x86) or
      64-bit application so that application uses llvmpipe immediately.

  cpu-gfx remove <exe>
      Undo "deploy" for that application, restoring any backed-up DLLs.

  cpu-gfx mode [basicdisplay|cpugraphics]
      Show or set the Display Guard policy. basicdisplay parks the virtual
      display when no WDDM hardware driver exists; cpugraphics keeps it
      enabled for CPU-rendered apps/games without VMware Tools.

  cpu-gfx human-fall-flat
      Apply the tested Human Fall Flat fix: keep CpuGraphics enabled and
      extended, make the physical Basic Display the primary monitor, deploy
      32-bit Mesa LLVMpipe beside Human.exe, and point the desktop shortcut
      at the editable HumanFallFlat.bat launcher (OpenGL Core via Steam,
      with window restore/foreground handled by its text PowerShell helper).

  cpu-gfx 3dmark
      Restore the CpuGraphics 3DMark setup: cpugraphics policy + visible
      topology, the single-render-device WARP descriptor shim, and the desktop
      3DMark.bat launcher. The shim exposes ONLY the WARP adapter attached to
      the CpuGraphics monitor, so Time Spy lists one usable render device
      (CpuGraphics Virtual GPU (WARP)). The launcher configures Time Spy
      custom windowed mode and moves its window onto the physical display.
      This is also applied automatically after install/reinstall.

  cpu-gfx 3dmark restore
      Undo the WARP descriptor shim only: restore the original 3DMark adapter
      helpers (Microsoft Basic Render Driver). Time Spy then honestly reports
      that a compatible DirectX 12 GPU is required and lists no render device.

  cpu-gfx uninstall
      Remove the driver, runtime registrations and trust certificate.
'@
}

function Invoke-CpuGraphicsChildScript {
    param([string]$ScriptFile, [string[]]$Arguments = @())
    $argString = '-NoProfile -ExecutionPolicy Bypass -File ' + (Quote-CpuGraphicsArg $ScriptFile)
    foreach ($argument in $Arguments) { $argString += ' ' + (Quote-CpuGraphicsArg $argument) }
    $process = Start-Process -FilePath $powershell -ArgumentList $argString -NoNewWindow -PassThru -Wait
    return $process.ExitCode
}

function Invoke-CpuGraphicsDeployAppLocal {
    param([Parameter(Mandatory = $true)][string]$ExePath)
    $exe = (Resolve-Path -LiteralPath $ExePath).Path
    $targetDir = Split-Path -Path $exe -Parent
    $arch = Get-CpuGraphicsPeArchitecture $exe
    $runtime = Join-Path $root "runtime\$arch"
    foreach ($name in @('opengl32.dll', 'libgallium_wgl.dll')) {
        if (-not (Test-Path -LiteralPath (Join-Path $runtime $name))) {
            throw "The $arch Mesa runtime is missing from $runtime. Reinstall the current CpuGraphics package."
        }
    }
    $manifestPath = Join-Path $root 'applocal-deployments.json'
    $manifest = [ordered]@{}
    if (Test-Path -LiteralPath $manifestPath) {
        $existing = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
        foreach ($property in $existing.PSObject.Properties) { $manifest[$property.Name] = $property.Value }
    }
    $backupDir = $null
    if ($manifest.Contains($targetDir)) {
        $backupDir = $manifest[$targetDir].BackupDir
    }
    try {
        foreach ($name in @('opengl32.dll', 'libgallium_wgl.dll')) {
            $source = Join-Path $runtime $name
            $destination = Join-Path $targetDir $name
            if (Test-Path -LiteralPath $destination) {
                $sourceHash = Get-CpuGraphicsSha256 $source
                $destinationHash = Get-CpuGraphicsSha256 $destination
                if ($sourceHash -eq $destinationHash) { continue } # already the right Mesa DLL
                if (-not $backupDir) {
                    $backupDir = Join-Path $root ('backups\applocal\' + [guid]::NewGuid().ToString('N'))
                    New-Item -ItemType Directory -Force -Path $backupDir | Out-Null
                }
                Copy-Item -LiteralPath $destination -Destination (Join-Path $backupDir $name) -Force
                Write-Host "Backed up existing $name to $backupDir"
            }
            Copy-Item -LiteralPath $source -Destination $destination -Force
        }
    } catch {
        throw "Could not write to $targetDir. Re-run this command from an elevated prompt. $($_.Exception.Message)"
    }
    if (-not $manifest.Contains($targetDir)) {
        $manifest[$targetDir] = [pscustomobject]@{
            TargetDir = $targetDir
            Arch = $arch
            BackupDir = $backupDir
            InstalledAt = (Get-Date).ToString('o')
        }
    } else {
        if ($manifest[$targetDir].PSObject.Properties['Arch']) { $manifest[$targetDir].Arch = $arch }
        else { $manifest[$targetDir] | Add-Member -NotePropertyName Arch -NotePropertyValue $arch }
        if ($backupDir -and -not $manifest[$targetDir].BackupDir) { $manifest[$targetDir].BackupDir = $backupDir }
    }
    $manifest | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $manifestPath -Encoding UTF8
    Write-Host "Per-application Mesa OpenGL ($arch) deployed beside $exe"
    return [pscustomobject]@{ Exe = $exe; Arch = $arch; TargetDir = $targetDir }
}

function Find-CpuGraphicsHumanFallFlat {
    $candidates = New-Object System.Collections.Generic.List[string]
    try {
        $steamPath = (Get-ItemProperty -LiteralPath 'HKCU:\Software\Valve\Steam' -ErrorAction Stop).SteamPath
        if ($steamPath) { $candidates.Add(($steamPath -replace '/', '\')) }
    } catch {}
    Get-Process -Name steam -ErrorAction SilentlyContinue | ForEach-Object {
        if ($_.Path) { $candidates.Add((Split-Path -Path $_.Path -Parent)) }
    }
    $candidates.Add('C:\Program Files (x86)\Steam')
    $steamRoot = $null
    foreach ($candidate in $candidates) {
        if ($candidate -and (Test-Path -LiteralPath (Join-Path $candidate 'steam.exe'))) {
            $steamRoot = (Resolve-Path -LiteralPath $candidate).Path
            break
        }
    }
    if (-not $steamRoot) { throw 'Steam installation was not found.' }
    $libraries = New-Object System.Collections.Generic.List[string]
    $libraries.Add($steamRoot)
    $libraryFile = Join-Path $steamRoot 'steamapps\libraryfolders.vdf'
    if (Test-Path -LiteralPath $libraryFile) {
        $text = Get-Content -LiteralPath $libraryFile -Raw
        foreach ($match in [regex]::Matches($text, '"path"\s+"([^"]+)"')) {
            $library = $match.Groups[1].Value -replace '\\\\', '\'
            if ((Test-Path -LiteralPath $library) -and -not $libraries.Contains($library)) { $libraries.Add($library) }
        }
    }
    foreach ($library in $libraries) {
        $appsDir = Join-Path $library 'steamapps'
        $manifest = Join-Path $appsDir 'appmanifest_477160.acf'
        if (-not (Test-Path -LiteralPath $manifest)) { continue }
        $text = Get-Content -LiteralPath $manifest -Raw
        $match = [regex]::Match($text, '"installdir"\s+"([^"]+)"')
        if (-not $match.Success) { continue }
        $installDir = $match.Groups[1].Value -replace '\\\\', '\'
        $gameDir = Join-Path $appsDir ('common\' + $installDir)
        $gameExe = Join-Path $gameDir 'Human.exe'
        if (Test-Path -LiteralPath $gameExe) {
            return [pscustomobject]@{
                SteamRoot = $steamRoot
                SteamExe = (Join-Path $steamRoot 'steam.exe')
                GameDir = $gameDir
                GameExe = (Resolve-Path -LiteralPath $gameExe).Path
            }
        }
    }
    throw 'Human Fall Flat (Steam app 477160) was not found in the Steam libraries.'
}

function Invoke-CpuGraphicsHumanFallFlat {
    $game = Find-CpuGraphicsHumanFallFlat
    Write-Host "Human Fall Flat: $($game.GameExe)"
    $guardExe = Join-Path $root 'guard\CpuGraphicsDisplayGuard.exe'
    if (-not (Test-Path -LiteralPath $guardExe)) { throw 'The Display Guard executable is missing.' }
    & $guardExe --mode cpugraphics
    if ($LASTEXITCODE -ne 0) { throw 'Could not set Display Guard mode to cpugraphics.' }

    # Keep CpuGraphics enabled, but make the physical Microsoft Basic Display
    # the primary monitor. Otherwise a virtual-only primary has no physical
    # scan-out and the user sees neither desktop icons nor the game window.
    $topologyScript = Join-Path $root 'topology.ps1'
    if (Test-Path -LiteralPath $topologyScript) {
        . $topologyScript
        try {
            $topologyResult = Set-CpuGraphicsVisibleTopology
            Write-Host "Display topology: Basic Display primary, CpuGraphics extended ($topologyResult)"
        } catch {
            Write-Warning ("Could not set Basic Display primary: " + $_.Exception.Message)
        }
    }

    $deployment = Invoke-CpuGraphicsDeployAppLocal -ExePath $game.GameExe
    $desktop = [Environment]::GetFolderPath('Desktop')
    $links = @(Get-ChildItem -LiteralPath $desktop -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -like '*Human Fall Flat*' -and $_.Extension -in @('.url', '.lnk') })
    $oldUrl = $links | Where-Object Extension -eq '.url' | Select-Object -First 1
    $oldLnk = $links | Where-Object Extension -eq '.lnk' | Select-Object -First 1
    $backupDir = Join-Path $root 'backups\shortcuts'
    $backupFile = Join-Path $backupDir 'HumanFallFlat.url'
    $replacementsPath = Join-Path $root 'shortcut-replacements.json'
    $replacements = [ordered]@{}
    if (Test-Path -LiteralPath $replacementsPath) {
        $existingReplacements = Get-Content -LiteralPath $replacementsPath -Raw | ConvertFrom-Json
        foreach ($property in $existingReplacements.PSObject.Properties) { $replacements[$property.Name] = $property.Value }
    }
    if ($oldUrl) {
        New-Item -ItemType Directory -Force -Path $backupDir | Out-Null
        if (-not (Test-Path -LiteralPath $backupFile)) { Copy-Item -LiteralPath $oldUrl.FullName -Destination $backupFile -Force }
        $newShortcut = Join-Path $desktop ($oldUrl.BaseName + '.lnk')
        $replacements[$newShortcut] = [pscustomobject]@{
            OriginalPath = $oldUrl.FullName
            BackupPath = $backupFile
        }
        Remove-Item -LiteralPath $oldUrl.FullName -Force
    } elseif ($oldLnk) {
        $newShortcut = $oldLnk.FullName
    } else {
        $newShortcut = Join-Path $desktop 'Human Fall Flat.lnk'
    }
    $iconFile = $null
    if ($oldUrl) {
        $urlText = Get-Content -LiteralPath $backupFile -Raw -ErrorAction SilentlyContinue
        $iconMatch = [regex]::Match([string]$urlText, '(?m)^IconFile=(.+)$')
        if ($iconMatch.Success) { $iconFile = $iconMatch.Groups[1].Value.Trim() }
    }
    $shell = New-Object -ComObject WScript.Shell
    $gameLauncher = Join-Path $root 'HumanFallFlat.bat'
    $windowHelper = Join-Path $root 'HumanFallFlatWindow.ps1'
    if (-not (Test-Path -LiteralPath $gameLauncher)) { throw 'HumanFallFlat.bat is missing from the installed package.' }
    if (-not (Test-Path -LiteralPath $windowHelper)) { throw 'HumanFallFlatWindow.ps1 is missing from the installed package.' }
    # The launcher is intentionally user-editable plain text. The installer
    # inherits ProgramData's read-only-for-Users ACL, so allow the local Users
    # group to modify just these two text files (not the installation folder).
    foreach ($editableFile in @($gameLauncher, $windowHelper)) {
        & "$env:WINDIR\System32\icacls.exe" $editableFile /grant '*S-1-5-32-545:(M)' | Out-Null
    }
    $shortcut = $shell.CreateShortcut($newShortcut)
    $shortcut.TargetPath = $gameLauncher
    $shortcut.Arguments = ''
    $shortcut.WorkingDirectory = $root
    $shortcut.WindowStyle = 7
    if ($iconFile -and (Test-Path -LiteralPath $iconFile)) { $shortcut.IconLocation = "$iconFile,0" }
    else { $shortcut.IconLocation = "$($game.GameExe),0" }
    $shortcut.Description = 'Human Fall Flat on CpuGraphics CPU renderer (32-bit Mesa LLVMpipe / OpenGL Core)'
    $shortcut.Save()
    $replacements | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $replacementsPath -Encoding UTF8
    Write-Host "Desktop launcher updated: $newShortcut"
    Write-Host 'It runs the editable HumanFallFlat.bat: Steam -force-glcore (960x600 window), 32-bit Mesa beside Human.exe,'
    Write-Host 'and the text PowerShell helper restores/moves the game window to the visible Basic Display in the foreground.'
    Write-Host 'Display Guard policy is cpugraphics: the virtual display stays enabled without VMware Tools.'
}

switch ($Command.ToLowerInvariant()) {
    'help' { Show-CpuGraphicsHelp; exit 0 }
    { $_ -in '-h', '--help', '/?' } { Show-CpuGraphicsHelp; exit 0 }
    'status' { exit (Invoke-CpuGraphicsChildScript (Join-Path $root 'status.ps1') $Rest) }
    'verify' { exit (Invoke-CpuGraphicsChildScript (Join-Path $root 'verify.ps1') $Rest) }
    'run' {
        if ($Rest.Count -lt 1) { throw 'Usage: cpu-gfx run <exe> [arguments...]' }
        $target = $Rest[0]
        if (-not (Test-Path -LiteralPath $target)) {
            $resolved = Get-Command $target -ErrorAction SilentlyContinue
            if ($resolved) { $target = $resolved.Source } else { throw "Executable not found: $target" }
        }
        $target = (Resolve-Path -LiteralPath $target).Path
        $arguments = @()
        if ($Rest.Count -gt 1) { $arguments = @($Rest[1..($Rest.Count - 1)]) }
        $env:GALLIUM_DRIVER = 'llvmpipe'
        $env:VK_DRIVER_FILES = Join-Path $root 'runtime\x64\lvp_icd.x86_64.json'
        $env:VK_ICD_FILENAMES = $env:VK_DRIVER_FILES
        & $target @arguments
        exit $LASTEXITCODE
    }
    'deploy' {
        if ($Rest.Count -lt 1) { throw 'Usage: cpu-gfx deploy <exe>' }
        Invoke-CpuGraphicsDeployAppLocal -ExePath $Rest[0] | Out-Null
        Write-Host 'Run the application normally to use llvmpipe OpenGL; use "cpu-gfx run <exe>" to also force CPU Vulkan.'
        exit 0
    }
    'mode' {
        $guardExe = Join-Path $root 'guard\CpuGraphicsDisplayGuard.exe'
        if (-not (Test-Path -LiteralPath $guardExe)) { throw 'The Display Guard executable is missing.' }
        if ($Rest.Count -lt 1) {
            Write-Host ("Display Guard policy mode: " + (Get-CpuGraphicsGuardMode))
            Write-Host 'basicdisplay = park CpuGraphics when no WDDM hardware driver exists (Basic Display single-screen + Mesa)'
            Write-Host 'cpugraphics = keep CpuGraphics enabled without VMware Tools / SVGA 3D driver'
            exit 0
        }
        $mode = $Rest[0].ToLowerInvariant()
        if ($mode -in @('basic-display', 'safe')) { $mode = 'basicdisplay' }
        if ($mode -in @('standalone', 'allow-cpugraphics')) { $mode = 'cpugraphics' }
        if ($mode -notin @('basicdisplay', 'cpugraphics')) { throw 'Usage: cpu-gfx mode [basicdisplay|cpugraphics]' }
        if (-not (Test-CpuGraphicsAdmin)) {
            $process = Start-Process -FilePath $guardExe -ArgumentList @('--mode', $mode) -Verb RunAs -PassThru -Wait
            exit $process.ExitCode
        }
        & $guardExe --mode $mode
        exit $LASTEXITCODE
    }
    'human-fall-flat' {
        if (-not (Test-CpuGraphicsAdmin)) {
            $selfArgs = '-NoProfile -ExecutionPolicy Bypass -File ' + (Quote-CpuGraphicsArg $PSCommandPath) + ' human-fall-flat'
            $process = Start-Process -FilePath $powershell -Verb RunAs -ArgumentList $selfArgs -PassThru -Wait
            exit $process.ExitCode
        }
        Invoke-CpuGraphicsHumanFallFlat
        exit 0
    }
    '3dmark' {
        $restoreOriginal = $false
        if ($Rest.Count -gt 0) {
            if ($Rest -contains 'restore' -or $Rest -contains 'off' -or $Rest -contains '-RestoreOriginal') { $restoreOriginal = $true }
            elseif ($Rest -contains 'shim' -or $Rest -contains '-ApplyShim') { $restoreOriginal = $false }
            else { throw 'Usage: cpu-gfx 3dmark [restore]' }
        }
        if (-not (Test-CpuGraphicsAdmin)) {
            $selfArgs = '-NoProfile -ExecutionPolicy Bypass -File ' + (Quote-CpuGraphicsArg $PSCommandPath) + ' 3dmark'
            if ($restoreOriginal) { $selfArgs += ' restore' }
            $process = Start-Process -FilePath $powershell -Verb RunAs -ArgumentList $selfArgs -PassThru -Wait
            exit $process.ExitCode
        }
        $setupScript = Join-Path $root '3DMarkSetup.ps1'
        if (-not (Test-Path -LiteralPath $setupScript)) { throw '3DMarkSetup.ps1 is missing from the installed package.' }
        $setupArgs = @('-NoProfile','-ExecutionPolicy','Bypass','-File',$setupScript)
        if ($restoreOriginal) { $setupArgs += '-RestoreOriginal' }
        & $powershell @setupArgs
        exit $LASTEXITCODE
    }
    'remove' {
        if ($Rest.Count -lt 1) { throw 'Usage: cpu-gfx remove <exe>' }
        $exe = (Resolve-Path -LiteralPath $Rest[0]).Path
        $targetDir = Split-Path -Path $exe -Parent
        $manifestPath = Join-Path $root 'applocal-deployments.json'
        if (-not (Test-Path -LiteralPath $manifestPath)) { Write-Host 'No per-application deployments are recorded.'; exit 0 }
        $existing = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
        $manifest = [ordered]@{}
        foreach ($property in $existing.PSObject.Properties) { $manifest[$property.Name] = $property.Value }
        if (-not $manifest.Contains($targetDir)) { Write-Host "No deployment is recorded for $targetDir"; exit 0 }
        $entry = $manifest[$targetDir]
        $arch = if ($entry.PSObject.Properties['Arch'] -and $entry.Arch) { [string]$entry.Arch } else { 'x64' }
        $runtime = Join-Path $root "runtime\$arch"
        foreach ($name in @('opengl32.dll', 'libgallium_wgl.dll')) {
            $destination = Join-Path $targetDir $name
            if ((Test-Path -LiteralPath $destination) -and
                ((Get-CpuGraphicsSha256 $destination) -eq (Get-CpuGraphicsSha256 (Join-Path $runtime $name)))) {
                Remove-Item -LiteralPath $destination -Force
            }
        }
        if ($entry.BackupDir -and (Test-Path -LiteralPath $entry.BackupDir)) {
            Get-ChildItem -LiteralPath $entry.BackupDir -File | ForEach-Object {
                Copy-Item -LiteralPath $_.FullName -Destination (Join-Path $targetDir $_.Name) -Force
            }
            Write-Host "Restored backed-up DLLs in $targetDir"
        }
        $manifest.Remove($targetDir)
        $manifest | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $manifestPath -Encoding UTF8
        Write-Host "Removed the CpuGraphics per-application OpenGL deployment from $targetDir"
        exit 0
    }
    'uninstall' {
        $temporary = Join-Path $env:TEMP ('CpuGraphics-uninstall-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Force -Path $temporary | Out-Null
        Copy-Item -LiteralPath (Join-Path $root 'uninstall.ps1') -Destination $temporary -Force
        Copy-Item -LiteralPath (Join-Path $root 'common.ps1') -Destination $temporary -Force
        # The compiled launcher cpu-gfx.exe is itself inside the install root.
        # Let the elevated uninstaller return first; it removes the last files
        # from a detached process a few seconds later.
        $arguments = '-NoProfile -ExecutionPolicy Bypass -File ' + (Quote-CpuGraphicsArg (Join-Path $temporary 'uninstall.ps1')) + ' -DeferredCleanup'
        $process = Start-Process -FilePath $powershell -Verb RunAs -ArgumentList $arguments -PassThru -Wait
        Remove-Item -LiteralPath $temporary -Recurse -Force -ErrorAction SilentlyContinue
        exit $process.ExitCode
    }
    default {
        Write-Host "Unknown command: $Command"
        Show-CpuGraphicsHelp
        exit 2
    }
}
