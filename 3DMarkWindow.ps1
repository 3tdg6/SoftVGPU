# 3DMarkWindow.ps1
# Text helper called by 3DMark.bat. It does the window/UI work that batch cannot:
#   1. launch AppID 223850 through Steam if 3DMark is not running;
#   2. wait for and bring forward the 3DMark main window;
#   3. on a fresh launch, navigate the fixed UI to Time Spy > Custom settings,
#      leave 3DMark's "Windowed mode" switch OFF, and select the 640x480 output
#      resolution. The button then reads "Run Custom" ("运行自定义") and the
#      user clicks it;
#   4. only observe/log the native full-screen 3DMarkTimeSpy workload windows.
#      NEVER move, resize or focus-steal them.
#
# 2026-12-25 finding: a Time Spy SUCCESS log was NOT evidence of real rendering,
# and neither were our earlier loop_count=5 repeats: the 3DMark archive held only
# 26 frame timestamps in total across five short time-driven passes.
# A graphics test runs a fixed wall-clock timeline; at ~0.08 fps WARP finishes
# normal mode after only a handful of frames. Fixed-FPS mode (fixed_fps=1 test:
# 59 frames in 11m08s vs 6 frames in 1m53s normal) renders a deterministic
# number of frames per timeline second. The job is patched to enable
# enable_fixed_fps=true, fixed_fps=30 (while looping stays false). The verified
# GT1 run produced 1741 unique frames over 4h48m; do not use loop repetition.
# The same budget is now applied to BOTH GT1 and GT2. Their real workload jobs
# are also redirected to the active PHYSICAL monitor's display_id, so the engine
# creates the fullscreen output on the real screen (not virtual CpuGraphics).
# Workload job is patched after Run Custom is clicked; no window is moved.
#
# The editable Steam path / AppID live in 3DMark.bat.

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$SteamExe,
    [int]$AppId = 223850,
    [string]$ProcessName = '3DMark',
    [string]$WindowTitle = '3DMark',
    [string]$WorkloadProcessName = '3DMarkTimeSpy',
    [int]$TimeoutSeconds = 150,
    [int]$WatchSeconds = 43200,
    [switch]$NoAutoConfigure
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms

if (-not ('ThreeDMarkWindowNative' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Threading;

public static class ThreeDMarkWindowNative
{
    [StructLayout(LayoutKind.Sequential)]
    public struct RECT { public int Left, Top, Right, Bottom; }

    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);
    [DllImport("user32.dll")] static extern bool IsIconic(IntPtr hwnd);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr hwnd);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hwnd, out RECT rect);
    [DllImport("user32.dll")] static extern bool ShowWindowAsync(IntPtr hwnd, int command);
    [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr hwnd, int command);
    [DllImport("user32.dll")] static extern bool BringWindowToTop(IntPtr hwnd);
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr hwnd);
    [DllImport("user32.dll")] static extern IntPtr SetActiveWindow(IntPtr hwnd);
    [DllImport("user32.dll")] static extern IntPtr SetFocus(IntPtr hwnd);
    [DllImport("user32.dll")] static extern bool AttachThreadInput(uint attach, uint attachTo, bool doAttach);
    [DllImport("kernel32.dll")] static extern uint GetCurrentThreadId();
    [DllImport("user32.dll")] static extern bool AllowSetForegroundWindow(uint processId);
    [DllImport("user32.dll")] static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] static extern void mouse_event(uint flags, uint dx, uint dy, uint data, UIntPtr extraInfo);
    [DllImport("user32.dll")] static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extraInfo);
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr hwnd, IntPtr insertAfter, int x, int y, int width, int height, uint flags);

    public static void PermitForeground()
    {
        AllowSetForegroundWindow(0xFFFFFFFF); // ASFW_ANY
    }

    public static bool IsUsableWindow(IntPtr hwnd)
    {
        if (hwnd == IntPtr.Zero) return false;
        if (IsIconic(hwnd)) return true;
        if (!IsWindowVisible(hwnd)) return false;
        RECT rect;
        if (!GetWindowRect(hwnd, out rect)) return false;
        return (rect.Right - rect.Left) >= 64 && (rect.Bottom - rect.Top) >= 64;
    }

    public static bool IsForeground(IntPtr hwnd)
    {
        return hwnd != IntPtr.Zero && GetForegroundWindow() == hwnd;
    }

    static bool GiveFocus(IntPtr hwnd)
    {
        if (GetForegroundWindow() == hwnd) return true;
        uint ignored;
        uint targetThread = GetWindowThreadProcessId(hwnd, out ignored);
        uint foregroundThread = GetWindowThreadProcessId(GetForegroundWindow(), out ignored);
        uint currentThread = GetCurrentThreadId();
        bool attachedTarget = targetThread != 0 && targetThread != currentThread && AttachThreadInput(currentThread, targetThread, true);
        bool attachedForeground = foregroundThread != 0 && foregroundThread != currentThread && foregroundThread != targetThread && AttachThreadInput(currentThread, foregroundThread, true);
        BringWindowToTop(hwnd);
        SetForegroundWindow(hwnd);
        SetActiveWindow(hwnd);
        SetFocus(hwnd);
        if (attachedForeground) AttachThreadInput(currentThread, foregroundThread, false);
        if (attachedTarget) AttachThreadInput(currentThread, targetThread, false);
        return GetForegroundWindow() == hwnd;
    }

    // Restore the main window if minimized, show it, and focus it. It does
    // not change its size or position (3DMark's layout is designed for it).
    public static bool ShowAndFocus(IntPtr hwnd)
    {
        if (hwnd == IntPtr.Zero) return false;
        if (IsIconic(hwnd)) ShowWindowAsync(hwnd, 9); // SW_RESTORE
        ShowWindow(hwnd, 5); // SW_SHOW
        BringWindowToTop(hwnd);
        if (SetForegroundWindow(hwnd)) return true;
        return GiveFocus(hwnd);
    }

    // Focus an already-visible workspace window without changing show state or geometry.
    public static bool FocusExisting(IntPtr hwnd)
    {
        if (hwnd == IntPtr.Zero) return false;
        if (SetForegroundWindow(hwnd)) return true;
        return GiveFocus(hwnd);
    }

    // Send a real left click at absolute screen coordinates. Used only during
    // the explicit fresh-launch setup: Benchmarks > Time Spy > Custom > Windowed.
    public static void ClickAt(int x, int y)
    {
        SetCursorPos(x, y);
        Thread.Sleep(120);
        mouse_event(0x0002, 0, 0, 0, UIntPtr.Zero); // LEFTDOWN
        Thread.Sleep(70);
        mouse_event(0x0004, 0, 0, 0, UIntPtr.Zero); // LEFTUP
    }

    public static void PageDown()
    {
        keybd_event(0x22, 0, 0, UIntPtr.Zero); // VK_NEXT
        Thread.Sleep(70);
        keybd_event(0x22, 0, 2, UIntPtr.Zero);
    }

    public static void PressVirtualKey(byte key, int afterMs)
    {
        keybd_event(key, 0, 0, UIntPtr.Zero);
        Thread.Sleep(60);
        keybd_event(key, 0, 2, UIntPtr.Zero);
        Thread.Sleep(afterMs);
    }

    // Move only: SWP_NOSIZE(1) | SWP_NOZORDER(4) | SWP_NOACTIVATE(0x10).
    // Never pass a width/height here. Keep the window foreground and windowed.
    public static bool MoveToPhysical(IntPtr hwnd)
    {
        if (hwnd == IntPtr.Zero) return false;
        return SetWindowPos(hwnd, IntPtr.Zero, 0, -30, 0, 0, 0x0015);
    }
}
'@
}

function Get-SafeWindowHandle {
    param($Process)
    try {
        $Process.Refresh()
        $raw = $Process.MainWindowHandle
        if ($null -eq $raw) { return [IntPtr]::Zero }
        return [IntPtr]$raw
    } catch {
        # The process can exit between Get-Process and reading its window.
        return [IntPtr]::Zero
    }
}

function Test-ThreeDMarkShimActive {
    # The experimental shim replaces the original helper with a small launcher
    # (about 7 KB) and keeps the original as dxinfo.real.exe. Without it, do
    # not auto-open Time Spy or show fake CpuGraphics GPU entries: just open
    # the normal 3DMark main window. Opt in with: cpu-gfx.exe 3dmark shim
    try {
        $game = Get-Process -Name '3DMark' -ErrorAction SilentlyContinue |
            Where-Object { $_.Path -and (Test-Path -LiteralPath (Join-Path (Split-Path $_.Path -Parent) 'dxinfo.exe')) } |
            Select-Object -First 1
        if ($null -eq $game) { return $false }
        $binDir = Split-Path -Path $game.Path -Parent
        $dxinfo = Join-Path $binDir 'dxinfo.exe'
        $original = Join-Path $binDir 'dxinfo.real.exe'
        return ((Test-Path -LiteralPath $original) -and ((Get-Item -LiteralPath $dxinfo).Length -lt 1048576))
    } catch { return $false }
}

function Find-MainWindow {
    foreach ($process in @(Get-Process -Name $ProcessName -ErrorAction SilentlyContinue)) {
        $hwnd = Get-SafeWindowHandle $process
        if ($hwnd -eq [IntPtr]::Zero) { continue }
        try {
            if ($WindowTitle -and $process.MainWindowTitle -ne $WindowTitle) { continue }
        } catch { continue }
        if ([ThreeDMarkWindowNative]::IsUsableWindow($hwnd)) { return $process }
    }
    return $null
}

function Find-WorkloadWindow {
    foreach ($process in @(Get-Process -Name $WorkloadProcessName -ErrorAction SilentlyContinue)) {
        $hwnd = Get-SafeWindowHandle $process
        if ($hwnd -eq [IntPtr]::Zero) { continue }
        if ([ThreeDMarkWindowNative]::IsUsableWindow($hwnd)) { return $process }
    }
    return $null
}

function Click-MainRelative {
    param([int]$X, [int]$Y)
    $windowProcess = Find-MainWindow
    if ($null -eq $windowProcess) { throw '3DMark main window disappeared during setup.' }
    $rect = New-Object ThreeDMarkWindowNative+RECT
    $windowHwnd = Get-SafeWindowHandle $windowProcess
    if ($windowHwnd -eq [IntPtr]::Zero -or -not [ThreeDMarkWindowNative]::GetWindowRect($windowHwnd, [ref]$rect)) {
        throw 'Could not read the 3DMark main window rectangle.'
    }
    [ThreeDMarkWindowNative]::ClickAt($rect.Left + $X, $rect.Top + $Y)
}

$logDir = Join-Path $env:TEMP 'CpuGraphics'
New-Item -ItemType Directory -Force -Path $logDir | Out-Null
$logFile = Join-Path $logDir '3DMarkWindow.log'
function Write-LauncherLog([string]$text) {
    try { Add-Content -LiteralPath $logFile -Value ("{0} {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss.fff'), $text) -Encoding UTF8 } catch { }
}

try {
    [ThreeDMarkWindowNative]::PermitForeground()

    # If a benchmark is already on screen (for example the user re-ran the
    # launcher while Time Spy was displaying), keep that workload in front.
    $workload = Find-WorkloadWindow
    if ($null -ne $workload) {
        [void][ThreeDMarkWindowNative]::FocusExisting([IntPtr]$workload.MainWindowHandle)
        exit 0
    }

    $freshLaunch = $false
    $game = Find-MainWindow
    if ($null -eq $game) {
        $running = @(Get-Process -Name $ProcessName -ErrorAction SilentlyContinue)
        if ($running.Count -eq 0) {
            if (-not (Test-Path -LiteralPath $SteamExe -PathType Leaf)) {
                throw "Steam executable not found: $SteamExe`nEdit STEAM_EXE at the top of 3DMark.bat."
            }
            Start-Process -FilePath $SteamExe -ArgumentList "-applaunch $AppId" | Out-Null
            $freshLaunch = $true
        }
        $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
        while ((Get-Date) -lt $deadline) {
            $game = Find-MainWindow
            if ($null -ne $game) { break }
            Start-Sleep -Milliseconds 250
        }
        if ($null -eq $game) {
            throw "3DMark did not create a window within $TimeoutSeconds seconds.`nStart Steam, then run 3DMark.bat again."
        }
    }

    $mainHwnd = Get-SafeWindowHandle $game
    if ($mainHwnd -eq [IntPtr]::Zero) { throw '3DMark main window disappeared while being brought forward.' }
    $checks = 0
    for ($attempt = 0; $attempt -lt 40 -and $checks -lt 3; $attempt++) {
        if ($null -ne (Find-WorkloadWindow)) { break }
        $game.Refresh()
        if ($game.HasExited -or $game.MainWindowHandle -eq [IntPtr]::Zero) { break }
        [void][ThreeDMarkWindowNative]::ShowAndFocus($mainHwnd)
        if ([ThreeDMarkWindowNative]::IsForeground($mainHwnd)) { $checks++ } else { $checks = 0 }
        Start-Sleep -Milliseconds 250
    }

    if (-not $freshLaunch) {
        # Already open from an earlier shortcut launch: just bring main front.
        # The original watcher (if still running) keeps handling workloads.
        exit 0
    }

    if (-not (Test-ThreeDMarkShimActive)) {
        # The user explicitly restored the original helpers (3dmark restore):
        # Time Spy then correctly says a compatible DX12 GPU is required.
        # Leave the normal 3DMark main UI as-is and do not start a watcher.
        Write-LauncherLog 'WARP shim not active: normal 3DMark main UI left at home; Time Spy opt-in not configured.'
        exit 0
    }

    if (-not $NoAutoConfigure) {
        # UI automation for this fixed 3DMark 2.32 layout. The app was just
        # opened by this launcher; wait for its CEF page to finish loading.
        Start-Sleep -Seconds 10
        [void][ThreeDMarkWindowNative]::ShowAndFocus($mainHwnd)
        Start-Sleep -Milliseconds 500

        Write-LauncherLog 'config: open Benchmarks'
        Click-MainRelative -X 790 -Y 55
        Start-Sleep -Milliseconds 1800
        Click-MainRelative -X 500 -Y 134
        Start-Sleep -Milliseconds 350
        [ThreeDMarkWindowNative]::PageDown()
        Start-Sleep -Milliseconds 1300
        Write-LauncherLog 'config: open Time Spy card'
        Click-MainRelative -X 480 -Y 510
        Start-Sleep -Milliseconds 2600
        Write-LauncherLog 'config: open Custom tab'
        Click-MainRelative -X 240 -Y 411
        Start-Sleep -Milliseconds 1200
        Click-MainRelative -X 240 -Y 411
        Start-Sleep -Milliseconds 1000
        # On a fresh app launch "Windowed mode" is OFF. Do NOT click its toggle:
        # moving a windowed WARP workload to the other display intermittently
        # livelocks GT1/GT2; native full-screen 640x480 on the CpuGraphics
        # display is the only supported path. A SUCCESS log alone is not
        # accepted as proof of rendering; fixed-FPS frame budget is required.
        Write-LauncherLog 'config: keep Windowed mode OFF (native full-screen)'
        # The fixed resolution list starts at 640x480. Hold Up to clamp there.
        Write-LauncherLog 'config: select 640x480 output resolution'
        Click-MainRelative -X 823 -Y 575
        Start-Sleep -Milliseconds 700
        for ($resolutionUp = 0; $resolutionUp -lt 60; $resolutionUp++) {
            [ThreeDMarkWindowNative]::PressVirtualKey(0x26, 18) # Up -> clamps at 640x480
        }
        [ThreeDMarkWindowNative]::PressVirtualKey(0x0D, 1200) # Enter
        Write-LauncherLog 'config: 640x480 output resolution selected'
        Write-LauncherLog 'config: done; native full-screen 640x480; waiting for Run Custom and workload'
    }

    # The UI's resolution selector can miss and its Loop option repeats only
    # short time-limited passes (not a complete render).
    # A helper watches 3DMark's tmp directory for each newly-created GT1/GT2 job
    # and atomically changes its actual job fields before the workload
    # reads them: rendering_resolution [640,480], enable_fixed_fps true,
    # fixed_fps 30, is_looping_enabled false. This decouples frame count from
    # how fast WARP happens to run; the run ends naturally after the full budget.
    # display_id is set to the active physical monitor, not CpuGraphics virtual.
    $patcher = Join-Path $PSScriptRoot '3DMarkWorkloadPatcher.exe'
    if (-not (Test-Path -LiteralPath $patcher -PathType Leaf)) {
        throw "Workload patcher missing: $patcher"
    }
    Get-Process -Name '3DMarkWorkloadPatcher' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    $workloadTmp = Join-Path $env:ProgramData 'UL\3DMark\tmp'
    $patchLog = Join-Path $logDir '3DMarkWorkloadPatch.log'
    $physicalMonitors = @(Get-CimInstance Win32_PnPEntity -Filter "PNPClass='Monitor'" |
        Where-Object { $_.Status -eq 'OK' -and $_.PNPDeviceID -match '^DISPLAY\\(?!CPG0C01\\)' })
    if ($physicalMonitors.Count -lt 1) { throw 'No active physical monitor was found for Time Spy output.' }
    $physical = $physicalMonitors | Where-Object { $_.PNPDeviceID -match 'DEFAULT_MONITOR' } | Select-Object -First 1
    if ($null -eq $physical) { $physical = $physicalMonitors | Select-Object -First 1 }
    $physicalDisplayId = '\\?\' + $physical.PNPDeviceID.Replace('\', '#') + '#{e6f07b5f-ee97-4a90-b076-33f57bf4eaa7}'
    # The physical output is attached to the WDDM primary WARP adapter (LUID is
    # dynamic after reboot), while the old single-device shim only kept the
    # faster CpuGraphics WARP visible. Read the backed-up original adapter_info
    # output for the object with primaryDisplay=true. Use its EXACT canonical
    # deviceId string (case matters to the engine) and its adapterUid.lowPart,
    # then redirect the job to that real adapter/output pair. The original
    # helper is only executed, never modified.
    $aiReal = Join-Path (Split-Path $game.Path -Parent) 'adapter_info.real.exe'
    if (-not (Test-Path -LiteralPath $aiReal -PathType Leaf)) { throw "Original adapter probe missing: $aiReal" }
    $aiText = (& $aiReal 2>$null | Out-String)
    $primaryMatch = [regex]::Match($aiText, '"primaryDisplay"\s*:\s*true')
    if (-not $primaryMatch.Success) { throw 'Could not find primaryDisplay=true in adapter_info.real.exe output.' }
    $primaryPrefix = $aiText.Substring(0, $primaryMatch.Index)
    $deviceMatches = [regex]::Matches($primaryPrefix, '"deviceId"\s*:\s*"([^"]+)"')
    $luidMatches = [regex]::Matches($primaryPrefix, '"lowPart"\s*:\s*(\d+)')
    if ($deviceMatches.Count -lt 1 -or $luidMatches.Count -lt 1) { throw 'Could not parse physical monitor deviceId/LUID.' }
    $physicalDisplayId = $deviceMatches[$deviceMatches.Count - 1].Groups[1].Value
    $physicalLuid = [uint32]$luidMatches[$luidMatches.Count - 1].Groups[1].Value
    if ($physicalDisplayId -notmatch '^\\\\\?\\DISPLAY#') { throw "Unexpected physical display id: $physicalDisplayId" }
    Start-Process -FilePath $patcher -ArgumentList @(('"' + $workloadTmp + '"'), ('"' + $patchLog + '"'), [string]$WatchSeconds, ('"' + $physicalDisplayId + '"'), [string]$physicalLuid) -WindowStyle Hidden | Out-Null
    Write-LauncherLog ('workload patcher armed: GT1+GT2 rendering_resolution=[640,480] enable_fixed_fps=true fixed_fps=30 is_looping_enabled=false display_id=' + $physicalDisplayId + ' dxgi_adapter_luid=' + $physicalLuid)

    # Leave 3DMark on Time Spy > Custom settings with Windowed mode OFF.
    # The user clicks "Run Custom" (运行自定义). The workload-job patcher above
    # only edits the new temp JSON; the window watcher below is read-only and
    # records appearance with the ORIGINAL rectangle. Never call MoveToPhysical
    # or FocusExisting on a running workload.
    $watchDeadline = (Get-Date).AddSeconds($WatchSeconds)
    $lastWorkloadHandle = [IntPtr]::Zero
    $lastLog = [DateTime]::MinValue
    while ((Get-Date) -lt $watchDeadline) {
        $main = Find-MainWindow
        if ($null -eq $main) { break }
        $mainHwnd = Get-SafeWindowHandle $main
        if ($mainHwnd -eq [IntPtr]::Zero) { break }
        $work = Find-WorkloadWindow
        $workHwnd = [IntPtr]::Zero
        if ($null -ne $work) { $workHwnd = Get-SafeWindowHandle $work }
        if ($workHwnd -ne [IntPtr]::Zero) {
            if ($workHwnd -ne $lastWorkloadHandle) {
                $lastWorkloadHandle = $workHwnd
                $rect = New-Object ThreeDMarkWindowNative+RECT
                [void][ThreeDMarkWindowNative]::GetWindowRect($workHwnd, [ref]$rect)
                Write-LauncherLog ("workload appeared native full-screen unchanged rect {0},{1},{2},{3} fg={4}" -f $rect.Left,$rect.Top,$rect.Right,$rect.Bottom,[ThreeDMarkWindowNative]::IsForeground($workHwnd))
            }
        } elseif ($lastWorkloadHandle -ne [IntPtr]::Zero) {
            $lastWorkloadHandle = [IntPtr]::Zero
            Write-LauncherLog 'workload window hidden (not touched; native focus handling)'
        }
        Start-Sleep -Milliseconds 160
    }
    exit 0
} catch {
    $message = $_.Exception.Message
    Write-LauncherLog ('ERROR ' + $message)
    try {
        [void][System.Windows.Forms.MessageBox]::Show($message, '3DMark launcher', 'OK', 'Error')
    } catch { }
    exit 1
}
