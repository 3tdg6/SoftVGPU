# HumanFallFlatWindow.ps1
# Text helper called by HumanFallFlat.bat. Windows batch cannot call the
# Win32 window APIs itself, so this script performs only the window part:
#   - if Human is already running: restore its window and bring it forward;
#   - otherwise: start Steam with the given options, wait for the window,
#     restore it, center it on the primary (visible Basic Display) monitor,
#     and bring it to the foreground.
# The editable launch options and Steam path live in HumanFallFlat.bat.

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$SteamExe,
    [int]$AppId = 477160,
    [string]$GameOptions = '-force-glcore -screen-width 960 -screen-height 600 -screen-fullscreen 0',
    [string]$ProcessName = 'Human',
    [string]$WindowTitle = 'Human',
    [int]$TimeoutSeconds = 150
)

$ErrorActionPreference = 'Stop'

if (-not ('HumanFallFlatWindowNative' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

public static class HumanFallFlatWindowNative
{
    [StructLayout(LayoutKind.Sequential)]
    public struct RECT { public int Left, Top, Right, Bottom; }

    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);
    [DllImport("user32.dll")] static extern bool IsIconic(IntPtr hwnd);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr hwnd);
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr hwnd, out RECT rect);
    [DllImport("user32.dll")] static extern bool ShowWindowAsync(IntPtr hwnd, int command);
    [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr hwnd, int command);
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr hwnd, IntPtr insertAfter, int x, int y, int width, int height, uint flags);
    [DllImport("user32.dll")] static extern bool BringWindowToTop(IntPtr hwnd);
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr hwnd);
    [DllImport("user32.dll")] static extern IntPtr SetActiveWindow(IntPtr hwnd);
    [DllImport("user32.dll")] static extern IntPtr SetFocus(IntPtr hwnd);
    [DllImport("user32.dll")] static extern bool AttachThreadInput(uint attach, uint attachTo, bool doAttach);
    [DllImport("kernel32.dll")] static extern uint GetCurrentThreadId();
    [DllImport("user32.dll")] static extern bool AllowSetForegroundWindow(uint processId);

    public static void PermitForeground()
    {
        AllowSetForegroundWindow(0xFFFFFFFF); // ASFW_ANY
    }

    public static bool IsUsableWindow(IntPtr hwnd)
    {
        if (hwnd == IntPtr.Zero) return false;
        // A minimized window reports a -32000,-32000 restore rectangle, so
        // check the iconic state before requiring a normal-size visible rect.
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

    // Restore if minimized, fit inside the work area, center there, and focus.
    public static bool ShowCentered(IntPtr hwnd, int workX, int workY, int workWidth, int workHeight)
    {
        if (hwnd == IntPtr.Zero) return false;
        if (IsIconic(hwnd)) ShowWindowAsync(hwnd, 9); // SW_RESTORE
        ShowWindow(hwnd, 5); // SW_SHOW
        RECT rect;
        if (GetWindowRect(hwnd, out rect))
        {
            int width = rect.Right - rect.Left;
            int height = rect.Bottom - rect.Top;
            if (width > workWidth) width = workWidth;
            if (height > workHeight) height = workHeight;
            if (width > 0 && height > 0 && workWidth > 0 && workHeight > 0)
            {
                int x = workX + (workWidth - width) / 2;
                int y = workY + (workHeight - height) / 2;
                SetWindowPos(hwnd, IntPtr.Zero, x, y, width, height, 0x0040); // SWP_SHOWWINDOW
            }
        }
        return GiveFocus(hwnd);
    }
}
'@
}

Add-Type -AssemblyName System.Windows.Forms

function Find-GameWindow {
    foreach ($process in @(Get-Process -Name $ProcessName -ErrorAction SilentlyContinue)) {
        if ($process.MainWindowHandle -eq [IntPtr]::Zero) { continue }
        if ($WindowTitle -and $process.MainWindowTitle -ne $WindowTitle) { continue }
        if ([HumanFallFlatWindowNative]::IsUsableWindow([IntPtr]$process.MainWindowHandle)) {
            return $process
        }
    }
    return $null
}

function Show-GameWindow([System.Diagnostics.Process]$Process) {
    $area = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    $hwnd = [IntPtr]$Process.MainWindowHandle
    return [HumanFallFlatWindowNative]::ShowCentered($hwnd, $area.X, $area.Y, $area.Width, $area.Height)
}

try {
    [HumanFallFlatWindowNative]::PermitForeground()

    $game = Find-GameWindow
    if ($null -eq $game) {
        $running = @(Get-Process -Name $ProcessName -ErrorAction SilentlyContinue)
        if ($running.Count -eq 0) {
            if (-not (Test-Path -LiteralPath $SteamExe -PathType Leaf)) {
                throw "Steam executable not found: $SteamExe`nEdit STEAM_EXE at the top of HumanFallFlat.bat."
            }
            $steamArguments = "-applaunch $AppId $GameOptions"
            Start-Process -FilePath $SteamExe -ArgumentList $steamArguments | Out-Null
        }

        $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
        while ((Get-Date) -lt $deadline) {
            $game = Find-GameWindow
            if ($null -ne $game) { break }
            Start-Sleep -Milliseconds 250
        }
        if ($null -eq $game) {
            throw "Human Fall Flat did not create a window within $TimeoutSeconds seconds.`nStart Steam, then run HumanFallFlat.bat again."
        }
    }

    # Steam/Unity may create the window minimized or behind another window.
    # Re-assert visible placement and focus until it stays in the foreground.
    $foregroundChecks = 0
    for ($attempt = 0; $attempt -lt 50 -and $foregroundChecks -lt 3; $attempt++) {
        $game.Refresh()
        if ($game.HasExited -or $game.MainWindowHandle -eq [IntPtr]::Zero) { break }
        [void](Show-GameWindow $game)
        if ([HumanFallFlatWindowNative]::IsForeground([IntPtr]$game.MainWindowHandle)) { $foregroundChecks++ }
        else { $foregroundChecks = 0 }
        Start-Sleep -Milliseconds 250
    }
    exit 0
} catch {
    $message = $_.Exception.Message
    try {
        [void][System.Windows.Forms.MessageBox]::Show($message, 'Human Fall Flat launcher', 'OK', 'Error')
    } catch { }
    exit 1
}
