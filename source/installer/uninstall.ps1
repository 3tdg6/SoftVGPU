[CmdletBinding()]
param(
    [switch]$NoAdapterRestart,
    [switch]$RemoveSigningCert,
    [switch]$DeferredCleanup,
    [switch]$Elevated,
    [string]$LogPath
)

$ErrorActionPreference = 'Stop'
$payloadDir = $PSScriptRoot
$installRoot = Join-Path $env:ProgramData 'CpuGraphics'
$commonFile = Join-Path $payloadDir 'common.ps1'
if (-not (Test-Path -LiteralPath $commonFile)) { $commonFile = Join-Path $installRoot 'common.ps1' }
. $commonFile

if (-not (Test-CpuGraphicsAdmin)) {
    $arguments = '-NoProfile -ExecutionPolicy Bypass -File ' + (Quote-CpuGraphicsArg $PSCommandPath) + ' -Elevated'
    if ($NoAdapterRestart) { $arguments += ' -NoAdapterRestart' }
    if ($RemoveSigningCert) { $arguments += ' -RemoveSigningCert' }
    if ($DeferredCleanup) { $arguments += ' -DeferredCleanup' }
    if ($LogPath) { $arguments += ' -LogPath ' + (Quote-CpuGraphicsArg $LogPath) }
    $process = Start-Process -FilePath "$env:WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe" `
        -Verb RunAs -ArgumentList $arguments -PassThru -Wait
    exit $process.ExitCode
}

if (-not $LogPath) { $LogPath = Join-Path $env:TEMP 'CpuGraphics-uninstall.log' }
Start-Transcript -Path $LogPath -Force | Out-Null
$exitCode = 0
try {
    $statePath = Join-Path $installRoot 'state.json'
    $state = $null
    if (Test-Path -LiteralPath $statePath) {
        $state = Get-Content -LiteralPath $statePath -Raw | ConvertFrom-Json
    } else {
        Write-Host 'state.json was not found; performing best-effort cleanup.'
    }

    # Undo the 3DMark adapter-descriptor shim before removing the install tree.
    # Otherwise 3DMark keeps reporting the Windows WARP devices as
    # "CpuGraphics Virtual GPU (WARP)" even though the CpuGraphics driver is gone.
    # The installed copy is preferred; the extraction alongside this uninstaller
    # is a fallback for a partial/previous uninstall whose ProgramData was removed.
    $restoreShim = Join-Path $installRoot 'extras\3dmark-warp-shim\restore-shim.ps1'
    if (-not (Test-Path -LiteralPath $restoreShim)) {
        $restoreShim = Join-Path $payloadDir 'extras\3dmark-warp-shim\restore-shim.ps1'
    }
    if (Test-Path -LiteralPath $restoreShim) {
        $threeDMarkProcesses = @(Get-Process -Name 3DMark,3DMarkTimeSpy -ErrorAction SilentlyContinue)
        if ($threeDMarkProcesses.Count -gt 0) {
            Write-Host 'Closing 3DMark to restore its original adapter helper files...'
            foreach ($process in $threeDMarkProcesses) {
                try { Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue } catch { }
            }
        }
        # 3DMark's UI Java process (javaw.exe under its own jre folder) can
        # outlive a forced stop of 3DMark.exe. Close only that process, never
        # some unrelated Java application that happens to be running.
        $threeDMarkJava = @(Get-CimInstance Win32_Process -Filter "Name='javaw.exe'" -ErrorAction SilentlyContinue |
            Where-Object { ($_.ExecutablePath -like '*\Steam\steamapps\common\3DMark\*') -or ($_.CommandLine -like '*3DMark*choros.jar*') })
        foreach ($javaProcess in $threeDMarkJava) {
            try { Stop-Process -Id $javaProcess.ProcessId -Force -ErrorAction SilentlyContinue } catch { }
        }
        if ($threeDMarkProcesses.Count -gt 0 -or $threeDMarkJava.Count -gt 0) { Start-Sleep -Seconds 1 }
        Write-Host 'Restoring original 3DMark adapter helper files (undoing the WARP shim)...'
        & $restoreShim
    } else {
        Write-Warning '3DMark shim restore script not found; original helper files were not restored.'
    }

    Write-Host 'Stopping and removing the CpuGraphics Display Guard...'
    Remove-CpuGraphicsGuardTask
    Write-Host 'Removing CpuGraphics Virtual Display device and driver package...'
    Remove-CpuGraphicsDeviceAndPackage

    # Restore app-local OpenGL deployments, if the user made any with cpu-gfx deploy.
    $deployManifest = Join-Path $installRoot 'applocal-deployments.json'
    if (Test-Path -LiteralPath $deployManifest) {
        $deployments = Get-Content -LiteralPath $deployManifest -Raw | ConvertFrom-Json
        foreach ($property in $deployments.PSObject.Properties) {
            $targetDir = $property.Name
            $entry = $property.Value
            $arch = if ($entry.PSObject.Properties['Arch'] -and $entry.Arch) { [string]$entry.Arch } else { 'x64' }
            foreach ($name in @('opengl32.dll', 'libgallium_wgl.dll')) {
                $dest = Join-Path $targetDir $name
                $ours = Get-CpuGraphicsSha256 (Join-Path $installRoot "runtime\$arch\$name")
                if ((Test-Path -LiteralPath $dest) -and ((Get-CpuGraphicsSha256 $dest) -eq $ours)) {
                    Remove-Item -LiteralPath $dest -Force -ErrorAction SilentlyContinue
                }
            }
            if ($entry.BackupDir -and (Test-Path -LiteralPath $entry.BackupDir)) {
                foreach ($backup in Get-ChildItem -LiteralPath $entry.BackupDir -File -ErrorAction SilentlyContinue) {
                    Copy-Item -LiteralPath $backup.FullName -Destination (Join-Path $targetDir $backup.Name) -Force -ErrorAction SilentlyContinue
                }
            }
        }
    }

    # Restore desktop shortcuts replaced by compatibility setup (e.g. the
    # Human Fall Flat launcher), so uninstall does not leave a broken .lnk.
    $shortcutManifest = Join-Path $installRoot 'shortcut-replacements.json'
    if (Test-Path -LiteralPath $shortcutManifest) {
        $replacements = Get-Content -LiteralPath $shortcutManifest -Raw | ConvertFrom-Json
        foreach ($property in $replacements.PSObject.Properties) {
            $newShortcut = $property.Name
            $entry = $property.Value
            if (Test-Path -LiteralPath $newShortcut) { Remove-Item -LiteralPath $newShortcut -Force -ErrorAction SilentlyContinue }
            if ($entry.BackupPath -and (Test-Path -LiteralPath $entry.BackupPath) -and $entry.OriginalPath) {
                Copy-Item -LiteralPath $entry.BackupPath -Destination $entry.OriginalPath -Force -ErrorAction SilentlyContinue
            }
        }
    }

    if ($null -ne $state) {
        if ($state.Runtime -and $state.Runtime.VulkanIcdValueName) {
            if ($state.Runtime.VulkanIcdExistedBefore) {
                Set-HklmValue -SubKey $script:CpuGraphicsVulkanKey -Name $state.Runtime.VulkanIcdValueName `
                    -Kind $state.Runtime.VulkanIcdPreviousKind -Value $state.Runtime.VulkanIcdPreviousValue
            } else {
                Remove-HklmValue -SubKey $script:CpuGraphicsVulkanKey -Name $state.Runtime.VulkanIcdValueName
            }
        }

        if ($state.Runtime -and $state.Runtime.MSOGLSnapshot) {
            Restore-HklmKeySnapshot -SubKey $script:CpuGraphicsOpenGlKey -Snapshot $state.Runtime.MSOGLSnapshot
        }

        $changedKeys = @()
        if ($state.OpenGL) {
            $changedKeys = @($state.OpenGL.ChangedClassKeys)
            foreach ($binding in @($state.OpenGL.AdapterBindings)) {
                if ($null -eq $binding) { continue }
                if ($binding.Existed) {
                    Set-HklmValue -SubKey $binding.SubKey -Name $binding.Name -Kind $binding.Kind -Value $binding.Value
                } else {
                    Remove-HklmValue -SubKey $binding.SubKey -Name $binding.Name
                }
            }
            if ($state.OpenGL.GalliumDriverExistedBefore) {
                Set-HklmValue -SubKey $script:CpuGraphicsEnvKey -Name 'GALLIUM_DRIVER' `
                    -Kind $state.OpenGL.GalliumDriverPreviousKind -Value $state.OpenGL.GalliumDriverPreviousValue
            } else {
                Remove-HklmValue -SubKey $script:CpuGraphicsEnvKey -Name 'GALLIUM_DRIVER'
            }
        }
        Send-CpuGraphicsEnvironmentChanged

        if (-not $NoAdapterRestart -and $changedKeys.Count -gt 0) {
            Write-Host 'Restarting display adapters to restore their original OpenGL ICD...'
            foreach ($device in Get-PnpDevice -Class Display -ErrorAction SilentlyContinue) {
                $driverKey = (Get-PnpDeviceProperty -InstanceId $device.InstanceId -KeyName 'DEVPKEY_Device_Driver' -ErrorAction SilentlyContinue).Data
                if ($driverKey -and ($driverKey -match '\\(\d{4})$') -and ($changedKeys -contains $Matches[1])) {
                    & pnputil.exe /restart-device $device.InstanceId | Out-Host
                    Start-Sleep -Seconds 4
                }
            }
        } else {
            Write-Host 'Adapter restart skipped; reboot Windows to restore the original OpenGL ICD.'
        }

        $mesaDll = Join-Path $env:WINDIR 'System32\mesadrv.dll'
        $sourceMesa = Join-Path $installRoot 'runtime\x64\libgallium_wgl.dll'
        if ($state.Runtime -and $state.Runtime.MesadrvExistedBefore) {
            if ($state.Runtime.MesadrvBackupPath -and (Test-Path -LiteralPath $state.Runtime.MesadrvBackupPath)) {
                Copy-Item -LiteralPath $state.Runtime.MesadrvBackupPath -Destination $mesaDll -Force
                Write-Host 'Restored the original System32\mesadrv.dll.'
            }
        } elseif (Test-Path -LiteralPath $mesaDll) {
            if (-not (Test-Path -LiteralPath $sourceMesa) -or
                ((Get-CpuGraphicsSha256 $mesaDll) -eq (Get-CpuGraphicsSha256 $sourceMesa))) {
                Remove-Item -LiteralPath $mesaDll -Force -ErrorAction SilentlyContinue
            }
        }

        if ($state.Trust -and $state.Trust.Thumbprint) {
            foreach ($storeName in @('Root', 'TrustedPublisher')) {
                $wasAdded = if ($storeName -eq 'Root') { $state.Trust.AddedToRoot } else { $state.Trust.AddedToTrustedPublisher }
                if (-not $wasAdded) { continue }
                $store = New-Object System.Security.Cryptography.X509Certificates.X509Store(
                    $storeName, [System.Security.Cryptography.X509Certificates.StoreLocation]::LocalMachine)
                $store.Open([System.Security.Cryptography.X509Certificates.OpenFlags]::ReadWrite)
                try {
                    $found = $store.Certificates.Find(
                        [System.Security.Cryptography.X509Certificates.X509FindType]::FindByThumbprint,
                        $state.Trust.Thumbprint, $false)
                    foreach ($cert in $found) { $store.Remove($cert) }
                    if ($found.Count -gt 0) { Write-Host "Removed CpuGraphics certificate from LocalMachine\$storeName" }
                } finally {
                    $store.Close()
                }
            }
        }
    } else {
        # Best-effort cleanup when the state file is unavailable.
        if (Test-Path -LiteralPath (Join-Path $installRoot 'runtime\x64\lvp_icd.x86_64.json')) {
            Remove-HklmValue -SubKey $script:CpuGraphicsVulkanKey -Name (Join-Path $installRoot 'runtime\x64\lvp_icd.x86_64.json')
        }
        $gl = Get-HklmValueInfo -SubKey $script:CpuGraphicsOpenGlKey -Name 'DLL'
        if ($gl.Exists -and $gl.Value -eq 'mesadrv.dll') {
            [Microsoft.Win32.Registry]::LocalMachine.DeleteSubKeyTree($script:CpuGraphicsOpenGlKey, $false)
        }
        $mesaDll = Join-Path $env:WINDIR 'System32\mesadrv.dll'
        $sourceMesa = Join-Path $installRoot 'runtime\x64\libgallium_wgl.dll'
        if ((Test-Path -LiteralPath $mesaDll) -and (Test-Path -LiteralPath $sourceMesa) -and
            ((Get-CpuGraphicsSha256 $mesaDll) -eq (Get-CpuGraphicsSha256 $sourceMesa))) {
            Remove-Item -LiteralPath $mesaDll -Force -ErrorAction SilentlyContinue
        }
    }

    if ($RemoveSigningCert) {
        Get-ChildItem Cert:\CurrentUser\My -ErrorAction SilentlyContinue |
            Where-Object { $_.Subject -eq 'CN=CpuGraphics Local Test Signing' } |
            ForEach-Object { Remove-Item -LiteralPath $_.PSPath -Force -ErrorAction SilentlyContinue }
        Write-Host 'Removed the CpuGraphics local signing private key from the current user store.'
    }

    Write-Host 'CpuGraphics uninstalled. Log:'
    Write-Host "  $LogPath"
    Set-Location $env:TEMP
} catch {
    Write-Host "Uninstall failed: $($_.Exception.Message)"
    $exitCode = 1
} finally {
    Stop-Transcript | Out-Null
}

if ($DeferredCleanup -and (Test-Path -LiteralPath $installRoot)) {
    # "cpu-gfx.exe uninstall" is itself stored in the install root. Let the
    # launcher return normally first, then remove the leftover files from a
    # process that is not a child of cpu-gfx.exe. A WMI-created process avoids
    # PowerShell's "-Wait waits for descendants" behavior; otherwise the
    # launcher stays alive while the cleanup is waiting and keeps its own exe
    # locked. The cleanup retries until the launcher has exited.
    $escapedRoot = $installRoot.Replace("'", "''")
    $cleanupPath = Join-Path $env:TEMP ('CpuGraphics-cleanup-' + [guid]::NewGuid().ToString('N') + '.ps1')
    $cleanupLines = @(
        "`$root = '$escapedRoot'",
        "for (`$i = 0; `$i -lt 60; `$i++) { Start-Sleep -Seconds 1; if (-not (Test-Path -LiteralPath `$root)) { break }; try { Remove-Item -LiteralPath `$root -Recurse -Force -ErrorAction Stop } catch { } }",
        "Remove-Item -LiteralPath `$PSCommandPath -Force -ErrorAction SilentlyContinue"
    )
    Set-Content -LiteralPath $cleanupPath -Value $cleanupLines -Encoding ASCII
    $cleanupCommand = '"' + "$env:WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe" + '" -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "' + $cleanupPath + '"'
    $cleanupResult = Invoke-CimMethod -ClassName Win32_Process -MethodName Create -Arguments @{ CommandLine = $cleanupCommand } -ErrorAction SilentlyContinue
    if ($null -eq $cleanupResult -or $cleanupResult.ReturnValue -ne 0) {
        # Fallback for machines where WMI process creation is disabled.
        Start-Process -FilePath "$env:WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe" `
            -ArgumentList '-NoProfile', '-WindowStyle', 'Hidden', '-ExecutionPolicy', 'Bypass', '-File', $cleanupPath -WindowStyle Hidden
    }
} elseif (Test-Path -LiteralPath $installRoot) {
    try {
        Remove-Item -LiteralPath $installRoot -Recurse -Force -ErrorAction Stop
    } catch {
        Write-Host "Could not completely remove $installRoot : $($_.Exception.Message)"
        $exitCode = 1
    }
}
exit $exitCode
