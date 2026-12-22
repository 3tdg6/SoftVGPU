[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$FurMarkExe,
    [Parameter(Mandatory = $true)][string]$OutputDir,
    [Parameter(Mandatory = $true)][string]$Label,
    [Parameter(Mandatory = $true)][string]$FurMarkArgs,
    [int]$TimeoutSeconds = 120,
    [string]$CaptureAt = '7,16,26,34',
    [string]$CaptureExe = ''
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;

public static class FurMarkWin
{
    public delegate bool EnumProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc callback, IntPtr lParam);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint processId);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowText(IntPtr hWnd, StringBuilder text, int maxCount);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetClassName(IntPtr hWnd, StringBuilder text, int maxCount);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hWnd, out RECT rect);
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr hWnd, IntPtr after, int x, int y, int cx, int cy, uint flags);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int command);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);

    [StructLayout(LayoutKind.Sequential)]
    public struct RECT { public int Left, Top, Right, Bottom; }

    public static string Title(IntPtr hWnd)
    {
        StringBuilder text = new StringBuilder(512);
        GetWindowText(hWnd, text, text.Capacity);
        return text.ToString();
    }

    public static string ClassName(IntPtr hWnd)
    {
        StringBuilder text = new StringBuilder(256);
        GetClassName(hWnd, text, text.Capacity);
        return text.ToString();
    }

    public static uint Pid(IntPtr hWnd)
    {
        uint pid = 0;
        GetWindowThreadProcessId(hWnd, out pid);
        return pid;
    }

    public static int[] Rect(IntPtr hWnd)
    {
        RECT r;
        GetWindowRect(hWnd, out r);
        return new int[] { r.Left, r.Top, r.Right, r.Bottom };
    }

    public static IntPtr[] Find(string titlePart)
    {
        List<IntPtr> list = new List<IntPtr>();
        EnumWindows(delegate(IntPtr hWnd, IntPtr lParam)
        {
            if (!IsWindowVisible(hWnd)) return true;
            string title = Title(hWnd);
            if (title.IndexOf(titlePart, StringComparison.OrdinalIgnoreCase) < 0) return true;
            RECT r;
            if (GetWindowRect(hWnd, out r) && (r.Right - r.Left) > 200 && (r.Bottom - r.Top) > 150)
                list.Add(hWnd);
            return true;
        }, IntPtr.Zero);
        list.Sort(delegate(IntPtr a, IntPtr b)
        {
            int[] ra = Rect(a), rb = Rect(b);
            int areaA = (ra[2] - ra[0]) * (ra[3] - ra[1]);
            int areaB = (rb[2] - rb[0]) * (rb[3] - rb[1]);
            return areaB.CompareTo(areaA);
        });
        return list.ToArray();
    }

    public static bool Move(IntPtr hWnd, int x, int y)
    {
        ShowWindow(hWnd, 9); // SW_RESTORE
        bool ok = SetWindowPos(hWnd, IntPtr.Zero, x, y, 0, 0, 0x0001 | 0x0004 | 0x0040); // NOSIZE, NOZORDER, SHOWWINDOW
        SetForegroundWindow(hWnd);
        return ok;
    }
}
'@

if (-not $CaptureExe) { $CaptureExe = Join-Path $PSScriptRoot 'bin\CpuGraphicsCapture.exe' }
if (-not (Test-Path -LiteralPath $CaptureExe)) {
    throw "Capture helper not found: $CaptureExe (run build-capture.ps1 first)."
}
$CaptureExe = (Resolve-Path -LiteralPath $CaptureExe).Path

function Save-ScreenRegion {
    param([System.Drawing.Rectangle]$Rect, [string]$Path)
    # Capture in a separate process. GDI desktop capture can block for a long
    # time while a busy software GL app is rendering; a timeout keeps the
    # FurMark run (and its logs) alive.
    if (Test-Path -LiteralPath $Path) { Remove-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue }
    $arguments = "$($Rect.X) $($Rect.Y) $($Rect.Width) $($Rect.Height) `"$Path`""
    Write-ProgressLog "helper launch $arguments"
    $captureProcess = Start-Process -FilePath $CaptureExe -ArgumentList $arguments -PassThru -WindowStyle Hidden
    $exited = $captureProcess.WaitForExit(8000)
    Write-ProgressLog "helper waited exited=$exited"
    if (-not $exited) {
        try { $captureProcess.Kill() } catch {}
        Write-ProgressLog 'helper killed after timeout'
        return $false
    }
    return ($captureProcess.ExitCode -eq 0 -and (Test-Path -LiteralPath $Path))
}

$OutputDir = (New-Item -ItemType Directory -Force -Path $OutputDir).FullName
$FurMarkExe = (Resolve-Path -LiteralPath $FurMarkExe).Path
$workDir = Split-Path -Path $FurMarkExe -Parent
$progressPath = Join-Path $OutputDir "$Label-progress.log"
function Write-ProgressLog([string]$Message) {
    Add-Content -LiteralPath $progressPath -Value ("{0:HH:mm:ss.fff} {1}" -f (Get-Date), $Message)
}

$screens = @([System.Windows.Forms.Screen]::AllScreens)
if ($screens.Count -lt 2) {
    # Windows can leave the idle virtual monitor out of the active desktop
    # topology after long idle periods. "Extend" brings it back without reboot.
    & "$env:WINDIR\System32\DisplaySwitch.exe" /extend | Out-Null
    Start-Sleep -Seconds 3
    $screens = @([System.Windows.Forms.Screen]::AllScreens)
}
$virtual = $screens | Where-Object { -not $_.Primary } |
    Sort-Object { $_.Bounds.Width * $_.Bounds.Height } -Descending | Select-Object -First 1
if (-not $virtual) { throw 'No non-primary (CpuGraphics virtual) display was found.' }
$vb = $virtual.Bounds
$stdoutPath = Join-Path $OutputDir "$Label-stdout.txt"
$stderrPath = Join-Path $OutputDir "$Label-stderr.txt"
$summary = [ordered]@{
    label = $Label
    startedAt = (Get-Date).ToString('o')
    furmarkExe = $FurMarkExe
    furmarkArgs = $FurMarkArgs
    virtualScreen = [ordered]@{ device = $virtual.DeviceName; x = $vb.X; y = $vb.Y; width = $vb.Width; height = $vb.Height }
    displays = @($screens | ForEach-Object { [ordered]@{ device = $_.DeviceName; primary = $_.Primary; x = $_.Bounds.X; y = $_.Bounds.Y; width = $_.Bounds.Width; height = $_.Bounds.Height } })
    window = $null
    captures = @()
    processCpuSecondsMax = 0
    avgCpuCores = 0
    workingSetMBMax = 0
    timedOut = $false
}

$process = Start-Process -FilePath $FurMarkExe -ArgumentList $FurMarkArgs -WorkingDirectory $workDir `
    -PassThru -RedirectStandardOutput $stdoutPath -RedirectStandardError $stderrPath
$started = Get-Date
Write-ProgressLog "started pid=$($process.Id)"

try {
    $hwnd = [IntPtr]::Zero
    $windowDeadline = $started.AddSeconds(20)
    while (-not $process.HasExited -and (Get-Date) -lt $windowDeadline) {
        # Only the 3D render window owned by our demo process. Do not select the
        # FurMark GUI window (class GeeXLabWindowClass), which may belong to the user.
        $wins = @([FurMarkWin]::Find('FurMark') | Where-Object {
            [FurMarkWin]::Pid($_) -eq $process.Id -and [FurMarkWin]::ClassName($_) -eq 'gmWindow3DClass'
        })
        if ($wins.Count -gt 0) { $hwnd = $wins[0]; break }
        Start-Sleep -Milliseconds 100
    }
    if ($hwnd -eq [IntPtr]::Zero) {
        throw "No visible FurMark window appeared. See $stdoutPath and $stderrPath."
    }
    Write-ProgressLog "window found hwnd=$($hwnd.ToInt64()) title=$([FurMarkWin]::Title($hwnd))"

    $rectBefore = [FurMarkWin]::Rect($hwnd)
    $w = $rectBefore[2] - $rectBefore[0]
    $h = $rectBefore[3] - $rectBefore[1]
    $targetX = $vb.X + [Math]::Max(0, [int](($vb.Width - $w) / 2))
    $targetY = $vb.Y + [Math]::Max(0, [int](($vb.Height - $h) / 2))
    [void][FurMarkWin]::Move($hwnd, $targetX, $targetY)
    Start-Sleep -Milliseconds 400
    $rectAfter = [FurMarkWin]::Rect($hwnd)
    $title = [FurMarkWin]::Title($hwnd)
    $summary.window = [ordered]@{
        handle = ('0x{0:X}' -f $hwnd.ToInt64())
        title = $title
        className = [FurMarkWin]::ClassName($hwnd)
        rectBefore = $rectBefore
        rectOnVirtualScreen = $rectAfter
        onVirtualScreen = ($rectAfter[0] -ge $vb.X -and $rectAfter[1] -ge $vb.Y -and
                           $rectAfter[2] -le ($vb.X + $vb.Width) -and $rectAfter[3] -le ($vb.Y + $vb.Height))
    }

    $captureTimes = @($CaptureAt.Split(',') | ForEach-Object { [double]$_.Trim() } | Sort-Object)
    $captureIndex = 0
    $nextMetric = 0.0
    $movedAt = Get-Date
    while ($true) {
        $process.Refresh()
        if ($process.HasExited) { break }
        Start-Sleep -Milliseconds 150
        $elapsed = ((Get-Date) - $movedAt).TotalSeconds
        if ($elapsed -ge $TimeoutSeconds) {
            Write-ProgressLog "timeout reached elapsed=$elapsed; calling taskkill pid=$($process.Id)"
            $summary.timedOut = $true
            try { & taskkill.exe /PID $process.Id /T /F | Out-Null } catch {}
            Write-ProgressLog 'taskkill returned'
            break
        }
        if ($elapsed -ge $nextMetric) {
            $nextMetric = $elapsed + 1.0
            $live = Get-Process -Id $process.Id -ErrorAction SilentlyContinue
            if ($live) {
                try {
                    $cpuSeconds = $live.TotalProcessorTime.TotalSeconds
                    if ($cpuSeconds -gt $summary.processCpuSecondsMax) { $summary.processCpuSecondsMax = $cpuSeconds }
                } catch {}
                if ($live.WorkingSet64 / 1MB -gt $summary.workingSetMBMax) {
                    $summary.workingSetMBMax = [Math]::Round($live.WorkingSet64 / 1MB, 1)
                }
            }
        }
        if ($captureIndex -lt $captureTimes.Count -and $elapsed -ge $captureTimes[$captureIndex]) {
            Write-ProgressLog "capture start at=$($captureTimes[$captureIndex]) elapsed=$elapsed"
            $seconds = [int][Math]::Round($captureTimes[$captureIndex])
            $virtualPath = Join-Path $OutputDir ("$Label-t{0:00}-virtual-display.bmp" -f $seconds)
            $saved = Save-ScreenRegion -Rect (New-Object System.Drawing.Rectangle($vb.X, $vb.Y, $vb.Width, $vb.Height)) -Path $virtualPath
            Write-ProgressLog "virtual capture helper returned saved=$saved"
            $capture = [ordered]@{ atSeconds = [Math]::Round($elapsed, 1); file = $virtualPath; kind = 'virtual-display'; saved = $saved }
            $latestRect = [FurMarkWin]::Rect($hwnd)
            $winX = [int]$latestRect[0]
            $winY = [int]$latestRect[1]
            $winW = [int]$latestRect[2] - [int]$latestRect[0]
            $winH = [int]$latestRect[3] - [int]$latestRect[1]
            if (($winW -gt 0) -and ($winH -gt 0)) {
                $windowPath = Join-Path $OutputDir ("$Label-t{0:00}-window.bmp" -f $seconds)
                $windowRect = [System.Drawing.Rectangle]::new($winX, $winY, $winW, $winH)
                $windowSaved = Save-ScreenRegion -Rect $windowRect -Path $windowPath
                Write-ProgressLog "window capture helper returned saved=$windowSaved"
                $capture.windowFile = $windowPath
                $capture.windowRect = $latestRect
                $capture.windowSaved = $windowSaved
            }
            $summary.captures += $capture
            $captureIndex++
        }
    }
    if (-not $process.HasExited) { $process.WaitForExit(5000) | Out-Null }
    Write-ProgressLog 'render loop finished; sleeping 500ms'
    Start-Sleep -Milliseconds 500
} catch {
    Write-ProgressLog "exception: $($_.Exception.Message)"
    $summary.error = $_.Exception.Message
    if (-not $process.HasExited) {
        try { & taskkill.exe /PID $process.Id /T /F | Out-Null } catch {}
    }
} finally {
    Write-ProgressLog 'entering finally'
    $summary.wallSeconds = [Math]::Round(((Get-Date) - $started).TotalSeconds, 1)
    if ($summary.wallSeconds -gt 0) {
        $summary.avgCpuCores = [Math]::Round($summary.processCpuSecondsMax / $summary.wallSeconds, 2)
    }
    Write-ProgressLog 'finally: wall computed'
    try { $summary.exitCode = $process.ExitCode } catch {}
    Write-ProgressLog 'finally: exit code read'
    foreach ($pair in @(@('_furmark_log.txt', "$Label-furmark-log.txt"), @('_scores_maxtime.csv', "$Label-scores-maxtime.csv"))) {
        $source = Join-Path $workDir $pair[0]
        if (Test-Path -LiteralPath $source) {
            Write-ProgressLog "finally: copying $source"
            Copy-Item -LiteralPath $source -Destination (Join-Path $OutputDir $pair[1]) -Force
            Write-ProgressLog "finally: copied $source"
        }
    }
    Write-ProgressLog 'finally: logs copied'
    try { $summary.stdout = Get-Content -LiteralPath $stdoutPath -Raw -ErrorAction SilentlyContinue } catch {}
    try { $summary.stderr = Get-Content -LiteralPath $stderrPath -Raw -ErrorAction SilentlyContinue } catch {}
    Write-ProgressLog 'finally: stdout/stderr read'
    $summaryLines = @(
        "label=$($summary.label)",
        "exitCode=$($summary.exitCode)",
        "wallSeconds=$($summary.wallSeconds)",
        "timedOut=$($summary.timedOut)",
        "error=$($summary.error)",
        "windowTitle=$($summary.window.title)",
        "windowOnVirtualScreen=$($summary.window.onVirtualScreen)",
        "windowRect=$($summary.window.rectOnVirtualScreen -join ',')",
        "captures=$(@($summary.captures | Where-Object { $_.saved }).Count)",
        "processCpuSecondsMax=$($summary.processCpuSecondsMax)",
        "avgCpuCores=$($summary.avgCpuCores)",
        "workingSetMBMax=$($summary.workingSetMBMax)"
    )
    foreach ($capture in @($summary.captures)) {
        $summaryLines += "capture=$($capture.atSeconds)s file=$($capture.file) saved=$($capture.saved) windowFile=$($capture.windowFile) windowSaved=$($capture.windowSaved)"
    }
    $summaryLines | Set-Content -LiteralPath (Join-Path $OutputDir "$Label-summary.txt") -Encoding UTF8
    Write-ProgressLog 'summary written'
}

Write-Host "Label: $Label; exit=$($summary.exitCode); wall=$($summary.wallSeconds)s; onVirtual=$($summary.window.onVirtualScreen)"
Write-Host "Window: $($summary.window.title) rect=$($summary.window.rectOnVirtualScreen -join ',')"
Write-Host "Captures: $($summary.captures.Count); process CPU time: $($summary.processCpuSecondsMax)s (~$($summary.avgCpuCores) cores avg); peak working set: $($summary.workingSetMBMax) MB"
if ($summary.error) { Write-Host "ERROR: $($summary.error)"; exit 1 }
if (-not $summary.window.onVirtualScreen) { Write-Host 'ERROR: window was not moved onto the virtual display.'; exit 1 }
if (@($summary.captures | Where-Object { $_.saved }).Count -eq 0) { Write-Host 'ERROR: no captures were made.'; exit 1 }
exit 0
