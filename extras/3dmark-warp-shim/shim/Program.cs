// EXPERIMENTAL local compatibility shim for 3DMark's dxinfo.exe / adapter_info.exe.
// These helper executables describe DXGI adapters to 3DMark. The Microsoft
// Basic Render Driver is a real D3D12 FL 12.1 WARP device but 3DMark filters
// it out by its literal description and reads the D3D11 FL 11.0 value from
// dxinfo. This shim runs the backed-up original helper and exposes ONLY the
// WDDM 3.2 WARP adapter attached to the CpuGraphics monitor (the entry whose
// original dxinfo has Flags=2 and a non-primary DesktopCoordinates). It is the
// adapter that renders actual (slow) Time Spy frames; the primary Basic Display
// WARP entry (WDDM 1.3) only showed loading then black. Other WARP entries are
// removed so 3DMark lists ONE usable render device instead of three duplicates.
// 3DMarkWindow.ps1 still uses the built-in windowed mode and moves the window
// from the CpuGraphics monitor to the physical Basic Display.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Text;
using System.Text.RegularExpressions;

internal static class Program
{
    private static int Main(string[] args)
    {
        try
        {
            string exe = Process.GetCurrentProcess().MainModule.FileName;
            string name = Path.GetFileNameWithoutExtension(exe).ToLowerInvariant();
            string real = Path.Combine(Path.GetDirectoryName(exe), name + ".real.exe");
            if (!File.Exists(real))
            {
                Console.Error.WriteLine("Missing backed-up original helper: " + real);
                return 90;
            }

            var info = new ProcessStartInfo(real);
            info.UseShellExecute = false;
            info.RedirectStandardOutput = true;
            info.RedirectStandardError = true;
            info.CreateNoWindow = true;
            info.WindowStyle = ProcessWindowStyle.Hidden;
            info.WorkingDirectory = Directory.GetCurrentDirectory();
            foreach (string a in args) info.Arguments += Quote(a) + " ";

            using (Process child = Process.Start(info))
            {
                string output = child.StandardOutput.ReadToEnd();
                string error = child.StandardError.ReadToEnd();
                child.WaitForExit();
                Console.Out.Write(Transform(name, output));
                Console.Error.Write(error);
                return child.ExitCode;
            }
        }
        catch (Exception ex)
        {
            Console.Error.WriteLine("3DMark WARP compatibility shim failed: " + ex.Message);
            return 91;
        }
    }

    private static string Quote(string s)
    {
        return "\"" + s.Replace("\"", "\\\"") + "\"";
    }

    private static string Transform(string name, string text)
    {
        const string warped = "Microsoft Basic Render Driver";
        const string shown = "CpuGraphics Virtual GPU (WARP)";
        if (name == "dxinfo")
        {
            MatchCollection adapters = Regex.Matches(text, "<Adapter>.*?</Adapter>", RegexOptions.Singleline);
            var kept = new List<string>();
            foreach (Match m in adapters)
            {
                string block = m.Value;
                bool isFastWarp = block.Contains("<Flags>2</Flags>") && Regex.IsMatch(block, "<DesktopCoordinates>");
                if (!isFastWarp || !block.Contains("<Description>" + warped + "</Description>")) continue;
                block = block.Replace("<Description>" + warped + "</Description>", "<Description>" + shown + "</Description>");
                block = block.Replace("<DxFeatureLevel>11.0</DxFeatureLevel>", "<DxFeatureLevel>12.1</DxFeatureLevel>");
                block = block.Replace("<Flags>2</Flags>", "<Flags>0</Flags>");
                block = block.Replace("<WDDM>1300</WDDM>", "<WDDM>3200</WDDM>");
                kept.Add(block);
            }
            if (adapters.Count == 0 || kept.Count == 0) return text;
            int first = adapters[0].Index;
            int last = adapters[adapters.Count - 1].Index + adapters[adapters.Count - 1].Length;
            return text.Substring(0, first) + string.Join("\n  ", kept.ToArray()) + text.Substring(last);
        }

        // adapter_info / DXR_info: keep only the non-primary adapter object that
        // has a monitor (the CpuGraphics-display WARP). Drop the primary-display
        // WARP and the third adapter with an empty monitor list.
        int open = text.IndexOf('[');
        int close = text.LastIndexOf(']');
        if (open < 0 || close <= open) return text;
        List<string> objects = SplitTopLevelObjects(text.Substring(open + 1, close - open - 1));
        var keptObjects = new List<string>();
        foreach (string obj in objects)
        {
            if (Regex.IsMatch(obj, "\"primaryDisplay\"\\s*:\\s*true")) continue;
            if (!Regex.IsMatch(obj, "\"monitors\"\\s*:\\s*\\[\\s*\\{")) continue;
            string renamed = Regex.Replace(obj, "\"description\"\\s*:\\s*\"" + Regex.Escape(warped) + "\"",
                "\"description\" : \"" + shown + "\"");
            keptObjects.Add(renamed);
        }
        if (keptObjects.Count == 0) return text;
        return text.Substring(0, open + 1) + string.Join(",", keptObjects.ToArray()) + text.Substring(close);
    }

    // Return top-level {...} objects from a JSON array body without relying on
    // a JSON library (the original tools emit an unescaped \Registry path).
    private static List<string> SplitTopLevelObjects(string body)
    {
        var result = new List<string>();
        int depth = 0, start = -1;
        bool inString = false, escaped = false;
        for (int i = 0; i < body.Length; ++i)
        {
            char c = body[i];
            if (inString)
            {
                if (escaped) escaped = false;
                else if (c == '\\') escaped = true;
                else if (c == '"') inString = false;
                continue;
            }
            if (c == '"') { inString = true; continue; }
            if (c == '{') { if (depth == 0) start = i; ++depth; }
            else if (c == '}')
            {
                --depth;
                if (depth == 0 && start >= 0) { result.Add(body.Substring(start, i - start + 1)); start = -1; }
            }
        }
        return result;
    }
}
