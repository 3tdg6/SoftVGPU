# 3DMarkWindow.ps1
# Text helper called by 3DMark.bat. It does the window/UI work that batch cannot:
#   1. launch AppID 223850 through Steam if 3DMark is not running;
#   2. wait for and bring forward the 3DMark main window;
#   3. on a fresh launch, navigate the fixed UI to Time Spy > Custom settings and
#      enable 3DMark's built-in "Windowed mode" option. The button then reads
#      "Run Custom" ("运行自定义") and the user clicks it;
#   4. while 3DMark is open, watch for each visible 3DMarkTimeSpy workload window
#      (GT1, GT2, CPU) and move it, WITHOUT resizing, from the CpuGraphics
#      virtual display (1024,0) to the physical Basic Display (0,-30). Moving the
#      taskbar/title bar offscreen makes the client area fill the 1024x768 screen.
#
# Why windowed mode is required: on this WARP adapter the normal full-screen
# Time Spy swapchain does not show real frames on the primary Basic Display,
# and moving a full-screen workload makes 3DMark invalidate it. In 3DMark's
# own windowed mode the fast WARP adapter (LUID 44384 / DISPLAY2) renders real
# frames; moving the already-windowed window to DISPLAY1 does not invalidate.
# Do NOT resize the workload window after launch (that made later frames black).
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
    [int]$WatchSeconds = 14400,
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
        # Honest default after a normal install: no WARP-descriptor shim, so
        # Time Spy correctly says that a compatible DX12 GPU is required.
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
        Write-LauncherLog 'config: enable Windowed mode'
        Click-MainRelative -X 240 -Y 625
        Start-Sleep -Milliseconds 1200
        Write-LauncherLog 'config: done; waiting for Run Custom and workload'
    }

    # Leave 3DMark on Time Spy > Custom settings with Windowed mode enabled.
    # The user clicks "Run Custom" (运行自定义) when ready. Then this watcher
    # moves each windowed workload window to the physical display as it appears.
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
                $before = New-Object ThreeDMarkWindowNative+RECT
                [void][ThreeDMarkWindowNative]::GetWindowRect($workHwnd, [ref]$before)
                [void][ThreeDMarkWindowNative]::MoveToPhysical($workHwnd)
                if (-not [ThreeDMarkWindowNative]::IsForeground($workHwnd)) {
                    [void][ThreeDMarkWindowNative]::FocusExisting($workHwnd)
                }
                $after = New-Object ThreeDMarkWindowNative+RECT
                [void][ThreeDMarkWindowNative]::GetWindowRect($workHwnd, [ref]$after)
                Write-LauncherLog ("workload appeared {0}->{1} moved {2},{3},{4},{5} -> {6},{7},{8},{9} fg={10}" -f $before.Left,$before.Top,$before.Left,$before.Top,$before.Right,$before.Bottom,$after.Left,$after.Top,$after.Right,$after.Bottom,[ThreeDMarkWindowNative]::IsForeground($workHwnd))
            }
        } elseif ($lastWorkloadHandle -ne [IntPtr]::Zero) {
            $lastWorkloadHandle = [IntPtr]::Zero
            Write-LauncherLog 'workload window hidden; returning focus to main'
            Start-Sleep -Milliseconds 400
            if (Find-MainWindow) { [void][ThreeDMarkWindowNative]::ShowAndFocus($mainHwnd) }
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
