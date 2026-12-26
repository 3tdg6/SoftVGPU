[CmdletBinding()]
param(
    [switch]$NoAdapterRestart,
    [switch]$SkipVerify,
    [switch]$Elevated,
    [string]$LogPath
)

$ErrorActionPreference = 'Stop'
$payloadDir = $PSScriptRoot
. (Join-Path $payloadDir 'common.ps1')

if (-not (Test-CpuGraphicsAdmin)) {
    $arguments = '-NoProfile -ExecutionPolicy Bypass -File ' + (Quote-CpuGraphicsArg $PSCommandPath) + ' -Elevated'
    if ($NoAdapterRestart) { $arguments += ' -NoAdapterRestart' }
    if ($SkipVerify) { $arguments += ' -SkipVerify' }
    if ($LogPath) { $arguments += ' -LogPath ' + (Quote-CpuGraphicsArg $LogPath) }
    $process = Start-Process -FilePath "$env:WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe" `
        -Verb RunAs -ArgumentList $arguments -PassThru -Wait
    exit $process.ExitCode
}

$installRoot = $script:CpuGraphicsInstallRoot
if (-not $LogPath) { $LogPath = Join-Path $installRoot 'logs\install.log' }
New-Item -ItemType Directory -Force -Path (Split-Path -Path $LogPath -Parent) | Out-Null
Start-Transcript -Path $LogPath -Force | Out-Null
$exitCode = 0
$state = $null
try {
    if (-not [Environment]::Is64BitOperatingSystem) { throw 'CpuGraphics requires 64-bit Windows.' }
    if ([Environment]::OSVersion.Version.Build -lt 22000) { throw 'CpuGraphics requires Windows 11 (build 22000 or newer).' }
    if (Test-Path -LiteralPath (Join-Path $installRoot 'state.json')) {
        throw "An existing CpuGraphics installation was found at $installRoot. Run uninstall.ps1 first, then run install.ps1 again."
    }
    # Stop an orphaned guard before files or devices are replaced.
    Remove-CpuGraphicsGuardTask
    if (Test-Path -LiteralPath (Join-Path $env:WINDIR 'System32\mesadrv.dll')) {
        $existing = Get-CpuGraphicsSha256 (Join-Path $env:WINDIR 'System32\mesadrv.dll')
        $ours = Get-CpuGraphicsSha256 (Join-Path $payloadDir 'runtime\x64\libgallium_wgl.dll')
        if ($existing -ne $ours) {
            # Preserve an unrelated pre-existing file; it will be backed up and restored on uninstall.
            Write-Host 'An existing System32\mesadrv.dll will be backed up and replaced.'
        }
    }

    $required = @(
        'driver\CpuGraphicsVirtualDisplay.inf', 'driver\CpuGraphicsVirtualDisplay.dll',
        'driver\CpuGraphicsVirtualDisplay.cat', 'driver\CpuGraphicsVirtualDisplay.cer',
        'runtime\x64\vulkan_lvp.dll', 'runtime\x64\lvp_icd.x86_64.json',
        'runtime\x64\libgallium_wgl.dll', 'runtime\x64\opengl32.dll',
        'runtime\x86\libgallium_wgl.dll', 'runtime\x86\opengl32.dll',
        'tools\devcon.exe', 'bin\CpuGraphicsProbe.exe', 'bin\CpuGraphicsD3DProbe.exe', 'bin\CpuGraphicsD3D12Probe.exe', 'bin\cpu-gfx.exe',
        'HumanFallFlat.bat', 'HumanFallFlatWindow.ps1', '3DMark.bat', '3DMarkWindow.ps1', '3DMarkSetup.ps1',
        '3DMarkWorkloadPatcher.exe', 'topology.ps1'
    )
    foreach ($relative in $required) {
        if (-not (Test-Path -LiteralPath (Join-Path $payloadDir $relative) -PathType Leaf)) {
            throw "The installation payload is incomplete: missing $relative"
        }
    }

    Write-Host 'Copying CpuGraphics files to the installation directory...'
    New-Item -ItemType Directory -Force -Path $installRoot | Out-Null
    foreach ($dirName in @('driver', 'runtime', 'tools', 'bin', 'licenses', 'verification', 'extras', 'guard')) {
        $source = Join-Path $payloadDir $dirName
        if (Test-Path -LiteralPath $source) {
            Copy-Item -LiteralPath $source -Destination $installRoot -Recurse -Force
        }
    }
    foreach ($fileName in @('common.ps1', 'uninstall.ps1', 'verify.ps1', 'status.ps1', 'cpu-gfx.ps1', 'topology.ps1',
                            'HumanFallFlat.bat', 'HumanFallFlatWindow.ps1', '3DMark.bat', '3DMarkWindow.ps1', '3DMarkSetup.ps1', '3DMarkWorkloadPatcher.exe',
                            'README.md', 'LICENSE', 'THIRD_PARTY_NOTICES.md')) {
        $source = Join-Path $payloadDir $fileName
        if (Test-Path -LiteralPath $source) {
            Copy-Item -LiteralPath $source -Destination (Join-Path $installRoot $fileName) -Force
        }
    }

    $driverDir = Join-Path $installRoot 'driver'
    $runtimeDir = Join-Path $installRoot 'runtime\x64'
    $devcon = Join-Path $installRoot 'tools\devcon.exe'
    $icdJson = Join-Path $runtimeDir 'lvp_icd.x86_64.json'
    $mesaDll = Join-Path $env:WINDIR 'System32\mesadrv.dll'
    $sourceMesa = Join-Path $runtimeDir 'libgallium_wgl.dll'

    $state = [ordered]@{
        SchemaVersion = 1
        Product = 'CpuGraphics Virtual Display'
        Version = '1.0.0'
        InstalledAt = (Get-Date).ToString('o')
        InstallRoot = $installRoot
        Trust = [ordered]@{ Thumbprint = $null; AddedToRoot = $false; AddedToTrustedPublisher = $false }
        Driver = [ordered]@{ HardwareId = 'Root\CpuGraphicsVirtualDisplay'; DeviceInstanceIds = @(); MonitorInstanceIds = @() }
        Runtime = [ordered]@{
            Path = $runtimeDir
            VulkanIcdValueName = $icdJson
            VulkanIcdExistedBefore = $false
            VulkanIcdPreviousKind = $null
            VulkanIcdPreviousValue = $null
            MesadrvExistedBefore = $false
            MesadrvBackupPath = $null
            MSOGLExistedBefore = $false
            MSOGLSnapshot = $null
        }
        OpenGL = [ordered]@{
            AdapterBindings = @()
            ChangedClassKeys = @()
            GalliumDriverExistedBefore = $false
            GalliumDriverPreviousKind = $null
            GalliumDriverPreviousValue = $null
            RestartedDeviceIds = @()
        }
        Verification = [ordered]@{ Passed = $null; OutputDir = $null; Timestamp = $null }
    }
    $statePath = Join-Path $installRoot 'state.json'
    Save-CpuGraphicsState -State $state -Path $statePath

    # ---- 1. Trust the driver signing certificate (public certificate only) ----
    Write-Host '[1/7] Trusting the CpuGraphics driver signing certificate'
    $certificate = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2(
        (Join-Path $driverDir 'CpuGraphicsVirtualDisplay.cer'))
    $state.Trust.Thumbprint = $certificate.Thumbprint
    foreach ($storeName in @('Root', 'TrustedPublisher')) {
        $store = New-Object System.Security.Cryptography.X509Certificates.X509Store(
            $storeName, [System.Security.Cryptography.X509Certificates.StoreLocation]::LocalMachine)
        $store.Open([System.Security.Cryptography.X509Certificates.OpenFlags]::ReadWrite)
        try {
            $alreadyThere = $store.Certificates.Find(
                [System.Security.Cryptography.X509Certificates.X509FindType]::FindByThumbprint,
                $certificate.Thumbprint, $false).Count -gt 0
            if (-not $alreadyThere) {
                $store.Add($certificate)
                if ($storeName -eq 'Root') { $state.Trust.AddedToRoot = $true }
                else { $state.Trust.AddedToTrustedPublisher = $true }
                Write-Host "  Added CpuGraphics test certificate to LocalMachine\$storeName"
            } else {
                Write-Host "  Certificate already present in LocalMachine\$storeName"
            }
        } finally {
            $store.Close()
        }
    }

    # ---- 2. Install the virtual display driver and create the root device ----
    Write-Host '[2/7] Installing the CpuGraphics Virtual Display driver'
    Remove-CpuGraphicsDeviceAndPackage
    & $devcon install (Join-Path $driverDir 'CpuGraphicsVirtualDisplay.inf') 'Root\CpuGraphicsVirtualDisplay' | Out-Host
    if ($LASTEXITCODE -ne 0) { throw 'devcon install failed.' }
    $ready = $false
    for ($attempt = 0; $attempt -lt 20; $attempt++) {
        $device = Get-PnpDevice -Class Display -ErrorAction SilentlyContinue |
            Where-Object { $_.FriendlyName -like 'CpuGraphics Virtual Display Adapter*' } |
            Select-Object -First 1
        $monitor = Get-PnpDevice -Class Monitor -ErrorAction SilentlyContinue |
            Where-Object { $_.Status -eq 'OK' -and $_.InstanceId -like 'DISPLAY\CPG0C01\*' } |
            Select-Object -First 1
        if ($device -and $device.Status -eq 'OK' -and $monitor -and $monitor.Status -eq 'OK') {
            $ready = $true
            $state.Driver.DeviceInstanceIds = @($device.InstanceId)
            $state.Driver.MonitorInstanceIds = @($monitor.InstanceId)
            break
        }
        Start-Sleep -Seconds 1
    }
    if (-not $ready) {
        $problem = $null
        if ($device) {
            $problem = Get-PnpDeviceProperty -InstanceId $device.InstanceId -ErrorAction SilentlyContinue |
                Where-Object KeyName -eq 'DEVPKEY_Device_ProblemCode'
        }
        throw "The virtual display did not become ready. Device status: $($device.Status); problem code: $($problem.Data); active CpuGFX monitor: $([bool]$monitor). See $LogPath and $env:WINDIR\INF\setupapi.dev.log."
    }
    Write-Host "  Display device OK: $($state.Driver.DeviceInstanceIds -join ', ')"
    Write-Host "  Virtual monitor OK: $($state.Driver.MonitorInstanceIds -join ', ')"
    Save-CpuGraphicsState -State $state -Path $statePath

    # ---- 3. Vulkan: register Lavapipe as a system loadable ICD ----
    Write-Host '[3/7] Registering Lavapipe (CPU Vulkan) with the system Vulkan loader'
    $vkBefore = Get-HklmValueInfo -SubKey $script:CpuGraphicsVulkanKey -Name $icdJson
    $state.Runtime.VulkanIcdExistedBefore = [bool]$vkBefore.Exists
    if ($vkBefore.Exists) {
        $state.Runtime.VulkanIcdPreviousKind = $vkBefore.Kind
        $state.Runtime.VulkanIcdPreviousValue = $vkBefore.Value
    }
    Set-HklmValue -SubKey $script:CpuGraphicsVulkanKey -Name $icdJson -Kind DWord -Value 0

    # ---- 4. OpenGL: install Mesa's WGL ICD as mesadrv.dll + persistent env ----
    Write-Host '[4/7] Registering llvmpipe (CPU OpenGL) as the x64 OpenGL ICD'
    if (Test-Path -LiteralPath $mesaDll) {
        $oldHash = Get-CpuGraphicsSha256 $mesaDll
        $newHash = Get-CpuGraphicsSha256 $sourceMesa
        $state.Runtime.MesadrvExistedBefore = $true
        if ($oldHash -ne $newHash) {
            $backupDir = Join-Path $installRoot 'backup'
            New-Item -ItemType Directory -Force -Path $backupDir | Out-Null
            $backupPath = Join-Path $backupDir 'mesadrv.previous.dll'
            Copy-Item -LiteralPath $mesaDll -Destination $backupPath -Force
            $state.Runtime.MesadrvBackupPath = $backupPath
            Write-Host "  Backed up previous mesadrv.dll to $backupPath"
        }
    }
    Copy-Item -LiteralPath $sourceMesa -Destination $mesaDll -Force

    $glSnapshot = Get-HklmKeySnapshot -SubKey $script:CpuGraphicsOpenGlKey
    $state.Runtime.MSOGLExistedBefore = [bool]$glSnapshot.Exists
    $state.Runtime.MSOGLSnapshot = $glSnapshot
    Set-HklmValue -SubKey $script:CpuGraphicsOpenGlKey -Name 'DLL' -Kind String -Value 'mesadrv.dll'
    Set-HklmValue -SubKey $script:CpuGraphicsOpenGlKey -Name 'DriverVersion' -Kind DWord -Value 1
    Set-HklmValue -SubKey $script:CpuGraphicsOpenGlKey -Name 'Flags' -Kind DWord -Value 3
    Set-HklmValue -SubKey $script:CpuGraphicsOpenGlKey -Name 'Version' -Kind DWord -Value 2

    $mesaDllFullPath = Join-Path $env:WINDIR 'System32\mesadrv.dll'
    $bindings = @()
    $changedKeys = @()
    foreach ($subName in Get-HklmSubKeyNames -SubKey $script:CpuGraphicsDisplayClassKey) {
        if ($subName -notmatch '^\d{4}$') { continue }
        $subKey = "$($script:CpuGraphicsDisplayClassKey)\$subName"
        $driverDesc = (Get-ItemProperty -Path "HKLM:\$subKey" -Name 'DriverDesc' -ErrorAction SilentlyContinue).DriverDesc
        $binding = Get-HklmValueInfo -SubKey $subKey -Name 'OpenGLDriverName'
        if ($binding.Exists -and ($binding.Value -notcontains $mesaDllFullPath)) {
            $originalText = ($binding.Value -join ';')
            Write-Host "  Re-binding OpenGL ICD for $driverDesc ($subName): $originalText -> $mesaDllFullPath"
            $bindings += [pscustomobject]@{
                SubKey = $subKey
                Name = 'OpenGLDriverName'
                Existed = $true
                Kind = $binding.Kind
                Value = $binding.Value
                DriverDesc = $driverDesc
            }
            Set-HklmValue -SubKey $subKey -Name 'OpenGLDriverName' -Kind String -Value $mesaDllFullPath
            $changedKeys += $subName
        }
    }
    $state.OpenGL.AdapterBindings = @($bindings)
    $state.OpenGL.ChangedClassKeys = @($changedKeys)

    $envBefore = Get-HklmValueInfo -SubKey $script:CpuGraphicsEnvKey -Name 'GALLIUM_DRIVER'
    $state.OpenGL.GalliumDriverExistedBefore = [bool]$envBefore.Exists
    if ($envBefore.Exists) {
        $state.OpenGL.GalliumDriverPreviousKind = $envBefore.Kind
        $state.OpenGL.GalliumDriverPreviousValue = $envBefore.Value
    }
    Set-HklmValue -SubKey $script:CpuGraphicsEnvKey -Name 'GALLIUM_DRIVER' -Kind String -Value 'llvmpipe'
    Send-CpuGraphicsEnvironmentChanged
    Save-CpuGraphicsState -State $state -Path $statePath

    # ---- 5. Reload display adapters whose OpenGL ICD binding changed ----
    if (-not $NoAdapterRestart -and $changedKeys.Count -gt 0) {
        Write-Host '[5/7] Restarting display adapters so Windows reloads the selected OpenGL ICD'
        $restarted = @()
        foreach ($device in Get-PnpDevice -Class Display -ErrorAction SilentlyContinue) {
            $driverKey = (Get-PnpDeviceProperty -InstanceId $device.InstanceId -KeyName 'DEVPKEY_Device_Driver' -ErrorAction SilentlyContinue).Data
            if ($driverKey -and ($driverKey -match '\\(\d{4})$') -and ($changedKeys -contains $Matches[1])) {
                Write-Host "  Restarting $($device.FriendlyName) ($($device.InstanceId))"
                & pnputil.exe /restart-device $device.InstanceId | Out-Host
                if ($LASTEXITCODE -eq 0) {
                    $restarted += $device.InstanceId
                    Start-Sleep -Seconds 4
                }
            }
        }
        $state.OpenGL.RestartedDeviceIds = @($restarted)
        Save-CpuGraphicsState -State $state -Path $statePath
    } else {
        Write-Host '[5/7] Display adapter restart skipped; reboot Windows before expecting OpenGL to use llvmpipe'
    }

    # ---- 6. Confirm the virtual display survived the adapter reload ----
    Write-Host '[6/7] Checking the virtual display device'
    $device = Get-PnpDevice -Class Display -ErrorAction SilentlyContinue |
        Where-Object { $_.InstanceId -in $state.Driver.DeviceInstanceIds } | Select-Object -First 1
    if (-not $device -or $device.Status -ne 'OK') {
        throw 'The CpuGraphics virtual display is not OK after installation.'
    }

    Write-Host 'Installing the CpuGraphics Display Guard...'
    Install-CpuGraphicsGuard

    # ---- 7. Run the real OpenGL + Vulkan shader/presentation probe ----
    if ($SkipVerify) {
        Write-Host '[7/7] Verification skipped (-SkipVerify)'
    } else {
        Write-Host '[7/7] Running the OpenGL + Vulkan verification probe'
        $verifyDir = Join-Path $installRoot ('verification\install-' + (Get-Date).ToString('yyyyMMdd-HHmmss'))
        & "$env:WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass `
            -File (Join-Path $installRoot 'verify.ps1') -OutputDir $verifyDir -HoldMs 900
        $verifyCode = $LASTEXITCODE
        $state.Verification.Passed = ($verifyCode -eq 0)
        $state.Verification.OutputDir = $verifyDir
        $state.Verification.Timestamp = (Get-Date).ToString('o')
        Save-CpuGraphicsState -State $state -Path $statePath
        if ($verifyCode -ne 0) {
            Write-Host 'Verification did not pass. If OpenGL still uses a vendor driver, reboot Windows and run:'
            Write-Host "  powershell -ExecutionPolicy Bypass -File `"$installRoot\verify.ps1`""
            $exitCode = 3
        }
    }

    # ---- Post-install: reapply game-specific compatibility on this machine ----
    # A fresh install/Display Guard starts in basicdisplay mode, which parks the
    # virtual display because this VM has no working WDDM hardware driver. On a
    # machine where Human Fall Flat and/or 3DMark are installed, restore their
    # tested setup: cpugraphics policy + visible topology + app-local Mesa +
    # desktop launchers. 3DMarkSetup applies the refined single-render-device
    # WARP shim (one usable Time Spy render device, not three duplicates).
    $steamRoot = $null
    try {
        $steamPath = (Get-ItemProperty -LiteralPath 'HKCU:\Software\Valve\Steam' -ErrorAction Stop).SteamPath
        if ($steamPath) { $steamRoot = $steamPath -replace '/', '\' }
    } catch { }
    if (-not $steamRoot -or -not (Test-Path -LiteralPath $steamRoot)) { $steamRoot = 'C:\Program Files (x86)\Steam' }
    $hffInstalled = Test-Path -LiteralPath (Join-Path $steamRoot 'steamapps\appmanifest_477160.acf')
    $threeDMarkInstalled = Test-Path -LiteralPath (Join-Path $steamRoot 'steamapps\appmanifest_223850.acf')
    if ($hffInstalled) {
        Write-Host '[post] Applying Human Fall Flat compatibility: cpugraphics policy, 32-bit Mesa, desktop launcher...'
        & (Join-Path $installRoot 'bin\cpu-gfx.exe') human-fall-flat
        if ($LASTEXITCODE -ne 0) { throw "Human Fall Flat compatibility setup failed (exit $LASTEXITCODE)." }
    }
    if ($threeDMarkInstalled) {
        Write-Host '[post] Applying 3DMark compatibility: cpugraphics policy, visible topology, single-device WARP shim, desktop launcher...'
        & "$env:WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass `
            -File (Join-Path $installRoot '3DMarkSetup.ps1')
        if ($LASTEXITCODE -ne 0) { throw "3DMark compatibility setup failed (exit $LASTEXITCODE)." }
    }

    Write-Host ''
    Write-Host 'CpuGraphics installed.'
    Write-Host "  Manage/verify : `"$installRoot\bin\cpu-gfx.exe`" status"
    Write-Host "                  `"$installRoot\bin\cpu-gfx.exe`" verify"
    Write-Host "  Uninstall     : `"$installRoot\bin\cpu-gfx.exe`" uninstall"
    Write-Host "  Log           : $LogPath"
} catch {
    Write-Host ''
    Write-Host "Installation failed: $($_.Exception.Message)"
    $exitCode = 1
    if ($null -ne $state) {
        try { Save-CpuGraphicsState -State $state -Path (Join-Path $installRoot 'state.json') } catch {}
    }
} finally {
    Stop-Transcript | Out-Null
}
exit $exitCode
