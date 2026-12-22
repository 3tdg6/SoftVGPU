# Shared helpers for CpuGraphics install/uninstall/management scripts.

$script:CpuGraphicsInstallRoot = Join-Path $env:ProgramData 'CpuGraphics'
$script:CpuGraphicsDisplayClass = '{4d36e968-e325-11ce-bfc1-08002be10318}'
$script:CpuGraphicsDisplayClassKey = "SYSTEM\CurrentControlSet\Control\Class\$($script:CpuGraphicsDisplayClass)"
$script:CpuGraphicsOpenGlKey = 'SOFTWARE\Microsoft\Windows NT\CurrentVersion\OpenGLDrivers\MSOGL'
$script:CpuGraphicsVulkanKey = 'SOFTWARE\Khronos\Vulkan\Drivers'
$script:CpuGraphicsEnvKey = 'SYSTEM\CurrentControlSet\Control\Session Manager\Environment'
$script:CpuGraphicsGuardTaskPath = '\CpuGraphics\'
$script:CpuGraphicsGuardTaskName = 'Display Guard'
$script:CpuGraphicsGuardStateKey = 'SOFTWARE\CpuGraphics\DisplayGuard'

function Test-CpuGraphicsAdmin {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Quote-CpuGraphicsArg {
    param([Parameter(Mandatory = $true)][string]$Value)
    if ($Value -match '[\s"]') {
        return '"' + ($Value -replace '"', '\"') + '"'
    }
    return $Value
}

function Get-CpuGraphicsSha256 {
    param([Parameter(Mandatory = $true)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
}

function Get-CpuGraphicsPeArchitecture {
    param([Parameter(Mandatory = $true)][string]$Path)
    $stream = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
    $reader = $null
    try {
        $reader = New-Object System.IO.BinaryReader($stream)
        if ($stream.Length -lt 0x40) { throw "Not a PE executable: $Path" }
        $stream.Position = 0x3C
        $peOffset = $reader.ReadInt32()
        if ($peOffset -lt 0x40 -or $peOffset + 6 -gt $stream.Length) { throw "Invalid PE header offset: $Path" }
        $stream.Position = $peOffset + 4
        $machine = $reader.ReadUInt16()
        if ($machine -eq 0x8664) { return 'x64' }
        if ($machine -eq 0x14C) { return 'x86' }
        throw ('Unsupported PE architecture 0x{0:X4}: {1}' -f $machine, $Path)
    } finally {
        if ($reader) { $reader.Close() } else { $stream.Close() }
    }
}

function Get-HklmValueInfo {
    param(
        [Parameter(Mandatory = $true)][string]$SubKey,
        [Parameter(Mandatory = $true)][string]$Name
    )
    $key = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($SubKey, $false)
    if ($null -eq $key) { return [pscustomobject]@{ Exists = $false; Kind = $null; Value = $null } }
    try {
        if ($key.GetValueNames() -notcontains $Name) {
            return [pscustomobject]@{ Exists = $false; Kind = $null; Value = $null }
        }
        $kind = $key.GetValueKind($Name).ToString()
        $value = $key.GetValue($Name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        if ($kind -eq 'MultiString') { $value = @($value) }
        if ($kind -eq 'Binary') { $value = [Convert]::ToBase64String($value) }
        return [pscustomobject]@{ Exists = $true; Kind = $kind; Value = $value }
    } finally {
        $key.Close()
    }
}

function Set-HklmValue {
    param(
        [Parameter(Mandatory = $true)][string]$SubKey,
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][string]$Kind,
        $Value
    )
    $key = [Microsoft.Win32.Registry]::LocalMachine.CreateSubKey($SubKey)
    try {
        $enumKind = [Microsoft.Win32.RegistryValueKind]::$Kind
        switch ($Kind) {
            'DWord' { $Value = [int]$Value }
            'QWord' { $Value = [long]$Value }
            'MultiString' { $Value = [string[]]@($Value) }
            'Binary' { $Value = [Convert]::FromBase64String([string]$Value) }
            default { $Value = [string]$Value }
        }
        $key.SetValue($Name, $Value, $enumKind)
    } finally {
        $key.Close()
    }
}

function Remove-HklmValue {
    param(
        [Parameter(Mandatory = $true)][string]$SubKey,
        [Parameter(Mandatory = $true)][string]$Name
    )
    $key = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($SubKey, $true)
    if ($null -eq $key) { return }
    try {
        $key.DeleteValue($Name, $false)
    } finally {
        $key.Close()
    }
}

function Get-HklmSubKeyNames {
    param([Parameter(Mandatory = $true)][string]$SubKey)
    $key = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($SubKey, $false)
    if ($null -eq $key) { return @() }
    try { return @($key.GetSubKeyNames()) } finally { $key.Close() }
}

function Get-HklmKeySnapshot {
    param([Parameter(Mandatory = $true)][string]$SubKey)
    $key = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($SubKey, $false)
    if ($null -eq $key) {
        return [pscustomobject]@{ Exists = $false; Values = @(); SubKeys = @() }
    }
    try {
        $values = @()
        foreach ($name in $key.GetValueNames()) {
            $info = Get-HklmValueInfo -SubKey $SubKey -Name $name
            $values += [pscustomobject]@{ Name = $name; Kind = $info.Kind; Value = $info.Value }
        }
        return [pscustomobject]@{
            Exists = $true
            Values = @($values)
            SubKeys = @($key.GetSubKeyNames())
        }
    } finally {
        $key.Close()
    }
}

function Restore-HklmKeySnapshot {
    param(
        [Parameter(Mandatory = $true)][string]$SubKey,
        $Snapshot
    )
    if ($null -eq $Snapshot) { return }
    $machine = [Microsoft.Win32.Registry]::LocalMachine
    if (-not $Snapshot.Exists) {
        $machine.DeleteSubKeyTree($SubKey, $false)
        return
    }
    $machine.DeleteSubKeyTree($SubKey, $false)
    $machine.CreateSubKey($SubKey).Close()
    foreach ($entry in @($Snapshot.Values)) {
        if ($null -ne $entry -and $entry.Name) {
            Set-HklmValue -SubKey $SubKey -Name $entry.Name -Kind $entry.Kind -Value $entry.Value
        }
    }
}

function Save-CpuGraphicsState {
    param(
        [Parameter(Mandatory = $true)]$State,
        [Parameter(Mandatory = $true)][string]$Path
    )
    $directory = Split-Path -Path $Path -Parent
    if (-not (Test-Path -LiteralPath $directory)) {
        New-Item -ItemType Directory -Force -Path $directory | Out-Null
    }
    $State | ConvertTo-Json -Depth 16 | Set-Content -LiteralPath $Path -Encoding UTF8
}

function Send-CpuGraphicsEnvironmentChanged {
    if (-not ('CpuGraphics.NativeMethods' -as [type])) {
        Add-Type -Namespace CpuGraphics -Name NativeMethods -MemberDefinition @'
[DllImport("user32.dll", SetLastError = true, CharSet = CharSet.Auto)]
public static extern IntPtr SendMessageTimeout(IntPtr hWnd, uint Msg, UIntPtr wParam,
    string lParam, uint fuFlags, uint uTimeout, out UIntPtr lpdwResult);
'@
    }
    $result = [UIntPtr]::Zero
    [CpuGraphics.NativeMethods]::SendMessageTimeout([IntPtr]0xffff, 0x1A, [UIntPtr]::Zero,
        'Environment', 2, 5000, [ref]$result) | Out-Null
}

function Remove-CpuGraphicsDeviceAndPackage {
    # Device: only the root-enumerated device whose hardware ID belongs to us.
    $entities = Get-CimInstance Win32_PnPEntity -ErrorAction SilentlyContinue |
        Where-Object {
            ($_.HardwareID -contains 'Root\CpuGraphicsVirtualDisplay') -or
            ($_.Name -like 'CpuGraphics Virtual Display Adapter*')
        }
    foreach ($entity in @($entities)) {
        if ($entity.PNPDeviceID) {
            Write-Host "Removing device $($entity.PNPDeviceID)"
            & pnputil.exe /remove-device $entity.PNPDeviceID | Out-Host
        }
    }

    $packages = Get-WindowsDriver -Online -ErrorAction SilentlyContinue |
        Where-Object { $_.OriginalFileName -like '*CpuGraphicsVirtualDisplay.inf' }
    foreach ($package in @($packages)) {
        if ($package.Driver) {
            Write-Host "Deleting driver package $($package.Driver)"
            & pnputil.exe /delete-driver $package.Driver /uninstall /force | Out-Host
        }
    }
    Start-Sleep -Milliseconds 800
    $driverFile = Join-Path $env:WINDIR 'System32\drivers\UMDF\CpuGraphicsVirtualDisplay.dll'
    if (Test-Path -LiteralPath $driverFile) {
        Remove-Item -LiteralPath $driverFile -Force -ErrorAction SilentlyContinue
    }
}

function Get-CpuGraphicsGuardTask {
    return Get-ScheduledTask -TaskPath $script:CpuGraphicsGuardTaskPath -TaskName $script:CpuGraphicsGuardTaskName -ErrorAction SilentlyContinue
}

function Stop-CpuGraphicsGuard {
    $task = Get-CpuGraphicsGuardTask
    if ($task -and $task.State -eq 'Running') {
        # The installed guard runs as SYSTEM; an unelevated/elevated interactive
        # user cannot signal its Global named event. The task scheduler can
        # terminate it and will reap the process reliably.
        try { Stop-ScheduledTask -TaskPath $script:CpuGraphicsGuardTaskPath -TaskName $script:CpuGraphicsGuardTaskName -ErrorAction SilentlyContinue } catch {}
        for ($i = 0; $i -lt 10; $i++) {
            $task = Get-CpuGraphicsGuardTask
            if ($task.State -ne 'Running') { break }
            Start-Sleep -Milliseconds 300
        }
    }
    # A guard launched in the foreground during development can be asked to stop
    # cleanly. Ignore its message and exit status: "access denied" is expected
    # when the event belongs to the SYSTEM task, and is not an installation error.
    $guardExe = Join-Path $script:CpuGraphicsInstallRoot 'guard\CpuGraphicsDisplayGuard.exe'
    if (Test-Path -LiteralPath $guardExe) {
        $previousPreference = $ErrorActionPreference
        try {
            $ErrorActionPreference = 'Continue'
            & $guardExe --stop *> $null
        } catch {
        } finally {
            $ErrorActionPreference = $previousPreference
        }
    }
}

function Remove-CpuGraphicsGuardTask {
    Stop-CpuGraphicsGuard
    $task = Get-CpuGraphicsGuardTask
    if ($task) {
        Unregister-ScheduledTask -TaskPath $script:CpuGraphicsGuardTaskPath -TaskName $script:CpuGraphicsGuardTaskName -Confirm:$false -ErrorAction SilentlyContinue
    }
    # Also stop a foreground guard launched during development/testing, then wait for it
    # to release its executable before files are replaced or removed.
    $processes = @(Get-CimInstance Win32_Process -Filter "Name='CpuGraphicsDisplayGuard.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.ExecutablePath -like (Join-Path $script:CpuGraphicsInstallRoot 'guard\*') -or $_.CommandLine -like '*CpuGraphicsDisplayGuard.exe*' })
    foreach ($process in $processes) {
        try { Stop-Process -Id $process.ProcessId -Force -ErrorAction SilentlyContinue } catch {}
    }
    if ($processes.Count -gt 0) { Start-Sleep -Milliseconds 800 }
    if (Test-Path -LiteralPath "HKLM:\$($script:CpuGraphicsGuardStateKey)") {
        Remove-Item -LiteralPath "HKLM:\$($script:CpuGraphicsGuardStateKey)" -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Install-CpuGraphicsGuard {
    $guardExe = Join-Path $script:CpuGraphicsInstallRoot 'guard\CpuGraphicsDisplayGuard.exe'
    if (-not (Test-Path -LiteralPath $guardExe -PathType Leaf)) {
        throw "The Display Guard executable is missing: $guardExe"
    }
    $existing = Get-CpuGraphicsGuardTask
    if ($existing) {
        Stop-CpuGraphicsGuard
        $existing = Get-CpuGraphicsGuardTask
        if ($existing) {
            Unregister-ScheduledTask -TaskPath $script:CpuGraphicsGuardTaskPath -TaskName $script:CpuGraphicsGuardTaskName -Confirm:$false -ErrorAction SilentlyContinue
        }
    }
    $action = New-ScheduledTaskAction -Execute $guardExe -Argument '--run' -WorkingDirectory (Split-Path -Path $guardExe -Parent)
    $trigger = New-ScheduledTaskTrigger -AtStartup
    $principal = New-ScheduledTaskPrincipal -UserId 'NT AUTHORITY\SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
        -ExecutionTimeLimit (New-TimeSpan -Seconds 0) -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1) `
        -StartWhenAvailable -MultipleInstances IgnoreNew -Hidden
    $description = 'Keeps CpuGraphics from becoming the only active display. When no working hardware display driver remains, temporarily disables only the CpuGraphics virtual display so Windows Basic Display can drive the physical screen. Re-enables CpuGraphics when the real display driver returns.'
    Register-ScheduledTask -TaskPath $script:CpuGraphicsGuardTaskPath -TaskName $script:CpuGraphicsGuardTaskName `
        -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Description $description -Force | Out-Null
    Start-ScheduledTask -TaskPath $script:CpuGraphicsGuardTaskPath -TaskName $script:CpuGraphicsGuardTaskName
    $ready = $false
    for ($attempt = 0; $attempt -lt 20; $attempt++) {
        Start-Sleep -Milliseconds 500
        $task = Get-CpuGraphicsGuardTask
        if ($task -and $task.State -eq 'Running') { $ready = $true; break }
    }
    if (-not $ready) {
        $task = Get-CpuGraphicsGuardTask
        $state = if ($task) { $task.State } else { 'missing' }
        throw "The CpuGraphics Display Guard task did not start (state: $state)."
    }
    Write-Host '  Display Guard task is running as SYSTEM.'
}

function Get-CpuGraphicsGuardParked {
    $key = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($script:CpuGraphicsGuardStateKey, $false)
    if ($null -eq $key) { return $false }
    try {
        $value = $key.GetValue('Parked')
        return ($value -is [int] -and $value -ne 0)
    } finally {
        $key.Close()
    }
}

function Get-CpuGraphicsGuardMode {
    $key = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($script:CpuGraphicsGuardStateKey, $false)
    if ($null -eq $key) { return 'basicdisplay' }
    try {
        $value = $key.GetValue('Mode')
        if ($value -is [string] -and $value.Equals('cpugraphics', [StringComparison]::OrdinalIgnoreCase)) { return 'cpugraphics' }
        return 'basicdisplay'
    } finally {
        $key.Close()
    }
}
