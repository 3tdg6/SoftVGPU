// EXPERIMENTAL local compatibility shim for 3DMark's dxinfo.exe / adapter_info.exe.
// These helper executables describe DXGI adapters to 3DMark. The Microsoft
// Basic Render Driver is a real D3D12 FL 12.1 WARP device but 3DMark filters
// it out by its literal description and reads the D3D11 FL 11.0 value from
// dxinfo. This shim runs the backed-up original helper and rewrites the WARP
// entries to make Time Spy runnable. It exposes all three WARP entries; the
// WDDM 3.2 / CpuGFX-monitor entry (LUID 44384) renders actual (slow) frames,
// whereas the primary Basic Display WARP entry (44193, WDDM 1.3) only showed
// a loading screen then black. The launcher/mirror handles visibility.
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
            return Regex.Replace(text, "<Adapter>.*?</Adapter>", delegate(Match m)
            {
                string block = m.Value;
                if (block.Contains("<Description>" + warped + "</Description>"))
                {
                    block = block.Replace("<Description>" + warped + "</Description>", "<Description>" + shown + "</Description>");
                    block = block.Replace("<DxFeatureLevel>11.0</DxFeatureLevel>", "<DxFeatureLevel>12.1</DxFeatureLevel>");
                    block = block.Replace("<Flags>2</Flags>", "<Flags>0</Flags>");
                }
                return block;
            }, RegexOptions.Singleline);
        }

        // adapter_info and DXR_info: rename all WARP adapter descriptions.
        return Regex.Replace(text, "\"description\"\\s*:\\s*\"" + Regex.Escape(warped) + "\"",
            "\"description\" : \"" + shown + "\"");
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
