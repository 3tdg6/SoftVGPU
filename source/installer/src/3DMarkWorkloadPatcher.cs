// Configures every Time Spy GT1/GT2 job 3DMark creates after "Run Custom".
//
// Root cause (2026-12-25): normal graphics tests are fixed wall-clock timelines.
// At 640x480 WARP ran at ~0.08 fps and returned SUCCESS after only six frames.
// Fixed-FPS mode instead renders a deterministic number of frames per timeline
// second (GT1: fixed_fps=1 -> 59 frames; fixed_fps=30 -> 1741 frames, 4h48m).
// loop_count=5 was only five short time-driven repeats (26 frames total) and is
// explicitly NOT a complete render. Keep the real scene quality at defaults.
//
// This version stays armed for both GPU tests (GT1 then GT2), sets the same
// finite fixed_fps=30 budget on each, and redirects the actual workload job to
// the physical monitor instead of the CpuGraphics virtual display. It edits only
// the new fm-workload-*.json jobs and never moves/resizes a live workload window.
//
// Args: <tmp dir> <log file> <timeout seconds> <physical display interface id>
// Build: installer\build-3DMarkWorkloadPatcher.ps1
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;

internal static class Program
{
    private static readonly Regex Resolution = new Regex(
        "\"rendering_resolution\"\\s*:\\s*\\[\\s*\\d+\\s*,\\s*\\d+\\s*\\]",
        RegexOptions.Compiled | RegexOptions.CultureInvariant);
    private static readonly Regex EnableFixedFps = new Regex(
        "\"enable_fixed_fps\"\\s*:\\s*(true|false)",
        RegexOptions.Compiled | RegexOptions.CultureInvariant);
    private static readonly Regex Looping = new Regex(
        "\"is_looping_enabled\"\\s*:\\s*(true|false)",
        RegexOptions.Compiled | RegexOptions.CultureInvariant);
    private static readonly Regex FixedFps = new Regex(
        "\"fixed_fps\"\\s*:\\s*-?\\d+(?:\\.\\d+)?",
        RegexOptions.Compiled | RegexOptions.CultureInvariant);
    private static readonly Regex DisplayId = new Regex(
        "\"display_id\"\\s*:\\s*\"(?:\\\\.|[^\"\\\\])*\"",
        RegexOptions.Compiled | RegexOptions.CultureInvariant);
    private static readonly Regex AdapterLuid = new Regex(
        "\"dxgi_adapter_luid\"\\s*:\\s*\\d+",
        RegexOptions.Compiled | RegexOptions.CultureInvariant);
    private static readonly Regex DebugLog = new Regex(
        "\"is_debug_log_enabled\"\\s*:\\s*(true|false)",
        RegexOptions.Compiled | RegexOptions.CultureInvariant);

    private static void Log(string path, string message)
    {
        try
        {
            string dir = Path.GetDirectoryName(path);
            if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);
            File.AppendAllText(path, DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss.fff") + " " + message + Environment.NewLine, Encoding.UTF8);
        }
        catch { }
    }

    private static string JsonQuote(string s)
    {
        return "\"" + s.Replace("\\", "\\\\").Replace("\"", "\\\"") + "\"";
    }

    private static int Main(string[] args)
    {
        string tmp = args.Length > 0 ? args[0] : @"C:\ProgramData\UL\3DMark\tmp";
        string log = args.Length > 1 ? args[1] : Path.Combine(Path.GetTempPath(), "CpuGraphics", "3DMarkWorkloadPatch.log");
        int timeoutSeconds = 43200;
        if (args.Length > 2) int.TryParse(args[2], out timeoutSeconds);
        if (timeoutSeconds <= 0) timeoutSeconds = 43200;
        string physicalDisplay = args.Length > 3 ? args[3].Trim().Trim('"') : "";
        if (string.IsNullOrEmpty(physicalDisplay)) { Log(log, "ERROR missing physical display interface id argument"); return 4; }
        uint physicalLuid = 0;
        if (args.Length > 4) uint.TryParse(args[4], out physicalLuid);
        if (physicalLuid == 0) { Log(log, "ERROR missing physical WARP adapter LUID argument"); return 5; }

        HashSet<string> handled = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        try { foreach (string path in Directory.GetFiles(tmp, "fm-workload-*.json")) handled.Add(path); }
        catch (Exception e) { Log(log, "ERROR snapshot " + e.Message); return 3; }

        Log(log, "armed for GT1+GT2; fixed_fps=30, is_looping=false, rendering_resolution=[640,480], target_display=" + physicalDisplay + " physical_WARP_luid=" + physicalLuid);
        Stopwatch clock = Stopwatch.StartNew();
        int patchedCount = 0;
        using (FileSystemWatcher watcher = new FileSystemWatcher(tmp, "fm-workload-*.json"))
        using (AutoResetEvent wake = new AutoResetEvent(false))
        {
            watcher.NotifyFilter = NotifyFilters.FileName | NotifyFilters.LastWrite | NotifyFilters.Size | NotifyFilters.CreationTime;
            watcher.Created += delegate { try { wake.Set(); } catch { } };
            watcher.Changed += delegate { try { wake.Set(); } catch { } };
            watcher.Renamed += delegate { try { wake.Set(); } catch { } };
            try { watcher.EnableRaisingEvents = true; } catch { }
            while (clock.Elapsed.TotalSeconds < timeoutSeconds)
            {
                string[] now;
                try { now = Directory.GetFiles(tmp, "fm-workload-*.json"); }
                catch (Exception) { wake.WaitOne(20); continue; }
                bool didWork = false;
                foreach (string path in now)
                {
                    if (handled.Contains(path)) continue;
                    try
                    {
                        string original = File.ReadAllText(path, Encoding.UTF8);
                        // The main app writes then immediately launches the child.
                        // A partial read is ignored and retried; only complete JSON is edited.
                        if (original.IndexOf("\"workload_name\"", StringComparison.Ordinal) < 0 ||
                            !original.TrimEnd().EndsWith("}", StringComparison.Ordinal)) continue;
                        string kind = original.IndexOf("TimeSpyGt1C", StringComparison.Ordinal) >= 0 ? "GT1" :
                                      original.IndexOf("TimeSpyGt2C", StringComparison.Ordinal) >= 0 ? "GT2" : null;
                        if (kind == null) { handled.Add(path); continue; }
                        string patched = Resolution.Replace(original, "\"rendering_resolution\":[640,480]");
                        patched = Looping.Replace(patched, "\"is_looping_enabled\":false");
                        patched = EnableFixedFps.Replace(patched, "\"enable_fixed_fps\":true");
                        patched = FixedFps.Replace(patched, "\"fixed_fps\":30");
                        patched = DisplayId.Replace(patched, m => "\"display_id\":" + JsonQuote(physicalDisplay));
                        patched = AdapterLuid.Replace(patched, "\"dxgi_adapter_luid\":" + physicalLuid);
                        patched = DebugLog.Replace(patched, "\"is_debug_log_enabled\":true");
                        if (patched == original ||
                            patched.IndexOf("\"rendering_resolution\":[640,480]", StringComparison.Ordinal) < 0 ||
                            patched.IndexOf("\"is_looping_enabled\":false", StringComparison.Ordinal) < 0 ||
                            patched.IndexOf("\"enable_fixed_fps\":true", StringComparison.Ordinal) < 0 ||
                            patched.IndexOf("\"fixed_fps\":30", StringComparison.Ordinal) < 0 ||
                            patched.IndexOf("\"dxgi_adapter_luid\":" + physicalLuid, StringComparison.Ordinal) < 0 ||
                            patched.IndexOf("\"is_debug_log_enabled\":true", StringComparison.Ordinal) < 0 ||
                            patched.IndexOf(JsonQuote(physicalDisplay), StringComparison.Ordinal) < 0) continue;
                        // Never truncate/rewrite the job in place while 3DMark is
                        // reading it: publish a complete replacement atomically.
                        string temporary = path + ".cpu-gfx.tmp";
                        File.WriteAllText(temporary, patched, new UTF8Encoding(false));
                        File.Replace(temporary, path, null);
                        handled.Add(path); patchedCount++; didWork = true;
                        Log(log, "patched " + kind + " " + path + " original_bytes=" + original.Length + " rendering_resolution=[640,480] enable_fixed_fps=true fixed_fps=30 is_looping_enabled=false display_id=" + physicalDisplay + " dxgi_adapter_luid=" + physicalLuid);
                    }
                    catch (IOException) { /* still being written or open exclusively; retry */ }
                    catch (UnauthorizedAccessException) { /* brief exclusive hold; retry */ }
                    catch (Exception e) { Log(log, "WARN read/write " + path + ": " + e.Message); }
                }
                if (!didWork) wake.WaitOne(20);
            }
        }
        Log(log, "timeout/exit after patched_count=" + patchedCount);
        return patchedCount > 0 ? 0 : 2;
    }
}
