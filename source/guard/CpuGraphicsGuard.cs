// CpuGraphics Display Guard
//
// A virtual/indirect display is a display sink, not a physical scan-out path.
// When Windows loses its real display driver it may promote CpuGraphics to the
// only active display. Frames then end up in our sink and the physical screen
// stays black. This small privileged helper watches the Display device class
// and temporarily disables only the CpuGraphics device while no other usable
// hardware display driver exists. Windows then activates its Basic Display
// Driver on the real video hardware. When a real display driver returns, the
// helper re-enables CpuGraphics exactly once.
//
// It records why it disabled the device in HKLM so it does not fight a user
// who disabled CpuGraphics manually, and it never touches any other device.
//
// Build: guard\build.ps1 (uses the in-box .NET Framework csc.exe).

using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using Microsoft.Win32;

namespace CpuGraphics
{
    internal static class DisplayGuard
    {
        private const string CpuGraphicsHardwareId = @"Root\CpuGraphicsVirtualDisplay";
        private const string StateKey = @"SOFTWARE\CpuGraphics\DisplayGuard";
        private const string StopEventName = @"Global\CpuGraphicsDisplayGuardStop";
        private const string DisplayClassKey = @"SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}";
        private const string MesadrvPath = @"C:\WINDOWS\System32\mesadrv.dll";
        private static readonly Guid DisplayClassGuid = new Guid("4d36e968-e325-11ce-bfc1-08002be10318");
        private static readonly string[] BasicDisplayServices = new string[] { "BasicDisplay", "BasicRender" };
        private static readonly string LogDirectory = Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData), "CpuGraphics", "logs");
        private static readonly string LogPath = Path.Combine(LogDirectory, "display-guard.log");
        private static readonly object LogLock = new object();
        private static string lastDecision = null;
        private static DateTime lastHeartbeat = DateTime.MinValue;

        [StructLayout(LayoutKind.Sequential)]
        private struct SP_DEVINFO_DATA
        {
            public uint cbSize;
            public Guid ClassGuid;
            public uint DevInst;
            public IntPtr Reserved;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct SP_CLASSINSTALL_HEADER
        {
            public uint cbSize;
            public uint InstallFunction;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct SP_PROPCHANGE_PARAMS
        {
            public SP_CLASSINSTALL_HEADER ClassInstallHeader;
            public uint StateChange;
            public uint Scope;
            public uint HwProfile;
        }

        [DllImport("setupapi.dll", CharSet = CharSet.Unicode, SetLastError = true, EntryPoint = "SetupDiGetClassDevsW")]
        private static extern IntPtr SetupDiGetClassDevs(ref Guid ClassGuid, string Enumerator, IntPtr hwndParent, uint Flags);

        [DllImport("setupapi.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool SetupDiEnumDeviceInfo(IntPtr DeviceInfoSet, uint MemberIndex, ref SP_DEVINFO_DATA DeviceInfoData);

        [DllImport("setupapi.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool SetupDiDestroyDeviceInfoList(IntPtr DeviceInfoSet);

        [DllImport("setupapi.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool SetupDiGetDeviceInstanceId(IntPtr DeviceInfoSet, ref SP_DEVINFO_DATA DeviceInfoData,
            StringBuilder DeviceInstanceId, uint DeviceInstanceIdSize, out uint RequiredSize);

        [DllImport("setupapi.dll", CharSet = CharSet.Unicode, SetLastError = true, EntryPoint = "SetupDiGetDeviceRegistryPropertyW")]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool SetupDiGetDeviceRegistryProperty(IntPtr DeviceInfoSet, ref SP_DEVINFO_DATA DeviceInfoData,
            uint Property, out uint PropertyRegDataType, byte[] PropertyBuffer, uint PropertyBufferSize, out uint RequiredSize);

        [DllImport("setupapi.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool SetupDiSetClassInstallParams(IntPtr DeviceInfoSet, ref SP_DEVINFO_DATA DeviceInfoData,
            ref SP_PROPCHANGE_PARAMS ClassInstallParams, uint ClassInstallParamsSize);

        [DllImport("setupapi.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool SetupDiCallClassInstaller(uint InstallFunction, IntPtr DeviceInfoSet,
            ref SP_DEVINFO_DATA DeviceInfoData);

        [DllImport("cfgmgr32.dll")]
        private static extern int CM_Get_DevNode_Status(out uint Status, out uint ProblemNumber, uint DevInst, uint Flags);

        [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern IntPtr SendMessageTimeout(IntPtr hWnd, uint Msg, UIntPtr wParam,
            string lParam, uint fuFlags, uint uTimeout, out UIntPtr lpdwResult);

        private sealed class DeviceInfo
        {
            public uint DevInst;
            public string InstanceId = "";
            public string FriendlyName = "";
            public string Service = "";
            public string HardwareId = "";
            public uint StatusFlags;
            public uint Problem;
            public bool StatusOk;
            public bool IsCpuGraphics;
            public bool IsBasicDisplay;
            public bool Ok = true;
        }

        private static void Log(string message)
        {
            lock (LogLock)
            {
                try
                {
                    Directory.CreateDirectory(LogDirectory);
                    FileInfo fi = new FileInfo(LogPath);
                    if (fi.Exists && fi.Length > 2 * 1024 * 1024)
                    {
                        string old = LogPath + ".old";
                        if (File.Exists(old)) File.Delete(old);
                        File.Move(LogPath, old);
                    }
                    string line = string.Format("{0:yyyy-MM-dd HH:mm:ss.fff} [{1}] {2}\r\n",
                        DateTime.Now, Thread.CurrentThread.ManagedThreadId, message);
                    File.AppendAllText(LogPath, line, new UTF8Encoding(false));
                }
                catch
                {
                    // A guard must never terminate just because its diagnostic log is unavailable.
                }
            }
        }

        private static string GetStringProperty(IntPtr set, ref SP_DEVINFO_DATA info, uint property, bool multi)
        {
            uint type;
            uint required;
            byte[] buffer = new byte[1024];
            if (!SetupDiGetDeviceRegistryProperty(set, ref info, property, out type, buffer, (uint)buffer.Length, out required))
            {
                int error = Marshal.GetLastWin32Error();
                if (error == 122 && required > 0 && required < 65536)
                {
                    buffer = new byte[required];
                    if (!SetupDiGetDeviceRegistryProperty(set, ref info, property, out type, buffer, (uint)buffer.Length, out required))
                        return "";
                }
                else
                {
                    return "";
                }
            }
            string value = Encoding.Unicode.GetString(buffer);
            int firstNul = value.IndexOf('\0');
            if (firstNul >= 0) value = value.Substring(0, firstNul);
            if (!multi) return value;
            string[] parts = value.Split(new char[] { '\0' }, StringSplitOptions.RemoveEmptyEntries);
            return parts.Length == 0 ? "" : parts[0];
        }

        private static List<DeviceInfo> EnumerateDisplayDevices()
        {
            List<DeviceInfo> result = new List<DeviceInfo>();
            Guid guid = DisplayClassGuid;
            IntPtr set = SetupDiGetClassDevs(ref guid, null, IntPtr.Zero, 0x2 /* DIGCF_PRESENT */);
            if (set == new IntPtr(-1)) throw new Win32Exception(Marshal.GetLastWin32Error(), "SetupDiGetClassDevs(Display) failed");
            try
            {
                SP_DEVINFO_DATA data = new SP_DEVINFO_DATA();
                data.cbSize = (uint)Marshal.SizeOf(typeof(SP_DEVINFO_DATA));
                for (uint index = 0; SetupDiEnumDeviceInfo(set, index, ref data); index++)
                {
                    DeviceInfo d = new DeviceInfo();
                    d.DevInst = data.DevInst;
                    StringBuilder id = new StringBuilder(512);
                    uint required;
                    if (SetupDiGetDeviceInstanceId(set, ref data, id, (uint)id.Capacity, out required)) d.InstanceId = id.ToString();
                    d.FriendlyName = GetStringProperty(set, ref data, 0x0C /* SPDRP_FRIENDLYNAME */, false);
                    if (d.FriendlyName.Length == 0)
                        d.FriendlyName = GetStringProperty(set, ref data, 0x00 /* SPDRP_DEVICEDESC */, false);
                    d.Service = GetStringProperty(set, ref data, 0x04 /* SPDRP_SERVICE */, false);
                    d.HardwareId = GetStringProperty(set, ref data, 0x01 /* SPDRP_HARDWAREID */, true);
                    int statusResult = CM_Get_DevNode_Status(out d.StatusFlags, out d.Problem, d.DevInst, 0);
                    d.StatusOk = statusResult == 0; // CR_SUCCESS
                    d.IsCpuGraphics = string.Equals(d.HardwareId, CpuGraphicsHardwareId, StringComparison.OrdinalIgnoreCase);
                    foreach (string basic in BasicDisplayServices)
                    {
                        if (string.Equals(d.Service, basic, StringComparison.OrdinalIgnoreCase)) d.IsBasicDisplay = true;
                    }
                    // A real, rendered display adapter has a working devnode and is not the
                    // in-box display-only/basic-render fallback. The CpuGraphics sink itself
                    // and an in-box BasicDisplay binding are never considered a safe peer.
                    d.Ok = d.StatusOk && d.Problem == 0 && !d.IsBasicDisplay;
                    result.Add(d);
                }
                int lastError = Marshal.GetLastWin32Error();
                if (lastError != 259 /* ERROR_NO_MORE_ITEMS */) throw new Win32Exception(lastError, "SetupDiEnumDeviceInfo failed");
            }
            finally
            {
                SetupDiDestroyDeviceInfoList(set);
            }
            return result;
        }

        private static bool ReadParked(out string parkedAt)
        {
            parkedAt = "";
            try
            {
                using (RegistryKey key = Registry.LocalMachine.OpenSubKey(StateKey, false))
                {
                    if (key == null) return false;
                    object value = key.GetValue("Parked");
                    if (!(value is int) || (int)value == 0) return false;
                    object at = key.GetValue("ParkedAt");
                    parkedAt = at as string ?? "";
                    return true;
                }
            }
            catch
            {
                return false;
            }
        }

        private static string ReadMode()
        {
            // basicdisplay (default): no WDDM hardware driver -> park CpuGraphics
            // so Basic Display can own the single physical screen.
            // cpugraphics: keep CpuGraphics enabled even without a WDDM hardware
            // driver. This is the mode for testing/running the virtual display
            // and CPU renderers without VMware Tools or an SVGA 3D driver.
            try
            {
                using (RegistryKey key = Registry.LocalMachine.OpenSubKey(StateKey, false))
                {
                    if (key != null)
                    {
                        string mode = key.GetValue("Mode") as string;
                        if (string.Equals(mode, "cpugraphics", StringComparison.OrdinalIgnoreCase)) return "cpugraphics";
                    }
                }
            }
            catch { }
            return "basicdisplay";
        }

        private static bool WriteMode(string mode)
        {
            try
            {
                using (RegistryKey key = Registry.LocalMachine.CreateSubKey(StateKey))
                {
                    if (key == null) return false;
                    key.SetValue("Mode", mode, RegistryValueKind.String);
                    return true;
                }
            }
            catch (Exception ex)
            {
                Log("MODE_WRITE_FAILED " + ex.Message);
                return false;
            }
        }

        private static void WriteParked(bool parked, string reason)
        {
            using (RegistryKey key = Registry.LocalMachine.CreateSubKey(StateKey))
            {
                key.SetValue("Parked", parked ? 1 : 0, RegistryValueKind.DWord);
                if (parked)
                {
                    key.SetValue("ParkedAt", DateTime.Now.ToString("o"), RegistryValueKind.String);
                    key.SetValue("Reason", reason ?? "", RegistryValueKind.String);
                }
                else
                {
                    key.DeleteValue("ParkedAt", false);
                    key.DeleteValue("Reason", false);
                }
            }
        }

        private static bool ChangeDeviceState(DeviceInfo device, bool enable, out int error)
        {
            error = 0;
            Guid guid = DisplayClassGuid;
            IntPtr set = SetupDiGetClassDevs(ref guid, null, IntPtr.Zero, 0x2 /* DIGCF_PRESENT */);
            if (set == new IntPtr(-1))
            {
                error = Marshal.GetLastWin32Error();
                return false;
            }
            try
            {
                SP_DEVINFO_DATA data = new SP_DEVINFO_DATA();
                data.cbSize = (uint)Marshal.SizeOf(typeof(SP_DEVINFO_DATA));
                bool found = false;
                for (uint index = 0; SetupDiEnumDeviceInfo(set, index, ref data); index++)
                {
                    if (data.DevInst == device.DevInst) { found = true; break; }
                }
                if (!found)
                {
                    error = 1168; // ERROR_NOT_FOUND
                    return false;
                }
                SP_PROPCHANGE_PARAMS change = new SP_PROPCHANGE_PARAMS();
                change.ClassInstallHeader.cbSize = (uint)Marshal.SizeOf(typeof(SP_CLASSINSTALL_HEADER));
                change.ClassInstallHeader.InstallFunction = 0x12; // DIF_PROPERTYCHANGE
                change.StateChange = enable ? 0x1u /* DICS_ENABLE */ : 0x2u /* DICS_DISABLE */;
                change.Scope = 0x1u; // DICS_FLAG_GLOBAL
                change.HwProfile = 0;
                if (!SetupDiSetClassInstallParams(set, ref data, ref change, (uint)Marshal.SizeOf(typeof(SP_PROPCHANGE_PARAMS))) ||
                    !SetupDiCallClassInstaller(0x12 /* DIF_PROPERTYCHANGE */, set, ref data))
                {
                    error = Marshal.GetLastWin32Error();
                    return false;
                }
                return true;
            }
            finally
            {
                SetupDiDestroyDeviceInfoList(set);
            }
        }

        private static string Describe(List<DeviceInfo> devices)
        {
            StringBuilder sb = new StringBuilder();
            foreach (DeviceInfo d in devices)
            {
                if (sb.Length > 0) sb.Append(" | ");
                sb.AppendFormat("{0}; service={1}; problem={2}; hardware={3}; ours={4}; usablePeer={5}",
                    d.FriendlyName, d.Service, d.Problem, d.HardwareId, d.IsCpuGraphics, d.Ok && !d.IsCpuGraphics);
            }
            return sb.ToString();
        }

        private static bool IsMesaValue(object value)
        {
            if (value is string) return string.Equals((string)value, MesadrvPath, StringComparison.OrdinalIgnoreCase);
            string[] list = value as string[];
            return list != null && list.Length == 1 && string.Equals(list[0], MesadrvPath, StringComparison.OrdinalIgnoreCase);
        }

        private static bool EnsureCpuOpenGlBinding()
        {
            // A VMware Tools/driver reinstall can restore the adapter's vendor
            // OpenGLDriverName even though the rest of the CpuGraphics install
            // is intact. Re-assert the installed policy so display-driver
            // recovery does not silently undo llvmpipe. We never touch non-x64
            // (Wow) bindings or devices that had no OpenGL binding.
            bool changed = false;
            try
            {
                using (RegistryKey classKey = Registry.LocalMachine.OpenSubKey(DisplayClassKey, true))
                {
                    if (classKey != null)
                    {
                        foreach (string name in classKey.GetSubKeyNames())
                        {
                            if (name.Length != 4) continue;
                            int unused;
                            if (!int.TryParse(name, System.Globalization.NumberStyles.None,
                                System.Globalization.CultureInfo.InvariantCulture, out unused)) continue;
                            using (RegistryKey adapter = classKey.OpenSubKey(name, true))
                            {
                                if (adapter == null) continue;
                                object current = adapter.GetValue("OpenGLDriverName", null,
                                    RegistryValueOptions.DoNotExpandEnvironmentNames);
                                if (current == null || IsMesaValue(current)) continue;
                                adapter.SetValue("OpenGLDriverName", new string[] { MesadrvPath },
                                    RegistryValueKind.MultiString);
                                changed = true;
                                Log("OPENGL_REBOUND adapterClass=" + name + " previous=" + current);
                            }
                        }
                    }
                }
                using (RegistryKey mosgl = Registry.LocalMachine.CreateSubKey(
                    @"SOFTWARE\Microsoft\Windows NT\CurrentVersion\OpenGLDrivers\MSOGL"))
                {
                    object currentDll = mosgl.GetValue("DLL");
                    if (!(currentDll is string) || !string.Equals((string)currentDll, "mesadrv.dll", StringComparison.OrdinalIgnoreCase) ||
                        !Equals(mosgl.GetValue("DriverVersion"), 1) || !Equals(mosgl.GetValue("Flags"), 3) ||
                        !Equals(mosgl.GetValue("Version"), 2))
                    {
                        mosgl.SetValue("DLL", "mesadrv.dll", RegistryValueKind.String);
                        mosgl.SetValue("DriverVersion", 1, RegistryValueKind.DWord);
                        mosgl.SetValue("Flags", 3, RegistryValueKind.DWord);
                        mosgl.SetValue("Version", 2, RegistryValueKind.DWord);
                        changed = true;
                        Log("OPENGL_MSOGL_RESTORED");
                    }
                }
                using (RegistryKey environment = Registry.LocalMachine.OpenSubKey(
                    @"SYSTEM\CurrentControlSet\Control\Session Manager\Environment", true))
                {
                    if (environment != null)
                    {
                        object gallium = environment.GetValue("GALLIUM_DRIVER");
                        if (!(gallium is string) || !string.Equals((string)gallium, "llvmpipe", StringComparison.OrdinalIgnoreCase))
                        {
                            environment.SetValue("GALLIUM_DRIVER", "llvmpipe", RegistryValueKind.String);
                            changed = true;
                            Log("GALLIUM_DRIVER_RESTORED");
                            UIntPtr result;
                            SendMessageTimeout(new IntPtr(0xffff), 0x1A, UIntPtr.Zero, "Environment", 2, 5000, out result);
                        }
                    }
                }
            }
            catch (Exception ex)
            {
                Log("OPENGL_REBIND_ERROR " + ex.Message);
            }
            return changed;
        }

        private static bool EnsureCpuGraphicsMesaRuntime()
        {
            // Basic Display mode does not use the CpuGraphics virtual display,
            // but it still relies on the installed Mesa runtime:
            //   OpenGL  -> C:\Windows\System32\mesadrv.dll (MSOGL key above)
            //   Vulkan  -> runtime\x64\lvp_icd.x86_64.json (registered below)
            // Keep both in place if a VMware Tools uninstall/repair or a
            // Windows servicing operation disturbs them.
            bool changed = false;
            try
            {
                string root = Path.GetFullPath(Path.Combine(AppDomain.CurrentDomain.BaseDirectory, ".."));
                string sourceMesa = Path.Combine(root, "runtime", "x64", "libgallium_wgl.dll");
                string targetMesa = Path.Combine(Environment.SystemDirectory, "mesadrv.dll");
                if (File.Exists(sourceMesa))
                {
                    FileInfo sourceInfo = new FileInfo(sourceMesa);
                    FileInfo targetInfo = new FileInfo(targetMesa);
                    bool needsCopy = !targetInfo.Exists || targetInfo.Length != sourceInfo.Length;
                    if (!needsCopy && targetInfo.Exists)
                    {
                        // Compare content only when metadata differs to keep the
                        // one-second polling loop cheap.
                        if (targetInfo.LastWriteTimeUtc != sourceInfo.LastWriteTimeUtc)
                        {
                            using (SHA256 sha = SHA256.Create())
                            using (FileStream a = File.OpenRead(sourceMesa))
                            using (FileStream b = File.OpenRead(targetMesa))
                            {
                                needsCopy = !Convert.ToBase64String(sha.ComputeHash(a)).Equals(
                                    Convert.ToBase64String(sha.ComputeHash(b)), StringComparison.Ordinal);
                            }
                        }
                    }
                    if (needsCopy)
                    {
                        File.Copy(sourceMesa, targetMesa, true);
                        changed = true;
                        Log("MESA_RUNTIME_RESTORED System32\\mesadrv.dll");
                    }
                }

                string icdJson = Path.Combine(root, "runtime", "x64", "lvp_icd.x86_64.json");
                if (File.Exists(icdJson))
                {
                    using (RegistryKey drivers = Registry.LocalMachine.CreateSubKey(@"SOFTWARE\Khronos\Vulkan\Drivers"))
                    {
                        if (drivers != null)
                        {
                            object registered = drivers.GetValue(icdJson);
                            if (!(registered is int) || (int)registered != 0)
                            {
                                drivers.SetValue(icdJson, 0, RegistryValueKind.DWord);
                                changed = true;
                                Log("VULKAN_ICD_RESTORED " + icdJson);
                            }
                        }
                    }
                }
            }
            catch (Exception ex)
            {
                Log("MESA_RUNTIME_REPAIR_ERROR " + ex.Message);
            }
            return changed;
        }

        private static bool RestartDisplayAdapter(DeviceInfo device)
        {
            try
            {
                string pnputil = Path.Combine(Environment.SystemDirectory, "pnputil.exe");
                ProcessStartInfo start = new ProcessStartInfo(pnputil,
                    "/restart-device \"" + device.InstanceId + "\"");
                start.UseShellExecute = false;
                start.CreateNoWindow = true;
                using (Process process = Process.Start(start))
                {
                    if (process == null) return false;
                    if (!process.WaitForExit(30000))
                    {
                        try { process.Kill(); } catch { }
                        Log("RELOAD_TIMEOUT device=" + device.InstanceId);
                        return false;
                    }
                    bool ok = process.ExitCode == 0;
                    Log("RELOAD_" + (ok ? "OK" : "FAILED") + " exit=" + process.ExitCode + " device=" + device.InstanceId);
                    return ok;
                }
            }
            catch (Exception ex)
            {
                Log("RELOAD_ERROR " + ex.Message);
                return false;
            }
        }

        private static void Once(bool verbose)
        {
            List<DeviceInfo> devices = EnumerateDisplayDevices();
            DeviceInfo self = devices.Find(delegate(DeviceInfo d) { return d.IsCpuGraphics; });
            bool usablePeer = devices.Exists(delegate(DeviceInfo d) { return d.Ok && !d.IsCpuGraphics; });
            // Keep the Mesa registration alive even while the CpuGraphics
            // virtual device is parked. Basic Display mode uses these same
            // user-mode renderers on the physical Basic Display monitor.
            bool openglChanged = EnsureCpuOpenGlBinding();
            EnsureCpuGraphicsMesaRuntime();
            bool rebound = usablePeer && openglChanged;
            string mode = ReadMode();
            string parkedAt;
            bool parked = ReadParked(out parkedAt);
            string deviceSummary = Describe(devices);
            string decision = string.Format("mode={0} cfg={1} statusOk={2} problem={3} usablePeer={4} parkedMarker={5}",
                mode, self != null, self != null && self.StatusOk, self != null ? self.Problem : 0, usablePeer, parked);
            if (verbose) Console.WriteLine(deviceSummary);
            if (decision != lastDecision)
            {
                Log("STATE " + decision + " | " + deviceSummary);
                lastDecision = decision;
            }
            if (self == null)
            {
                return;
            }

            if (usablePeer)
            {
                if (!parked)
                {
                    return; // Normal operation: a real WDDM display driver is present.
                }
                if (!self.Ok)
                {
                    if (rebound)
                    {
                        // A display-driver reinstall reset the adapter's OpenGLDriverName.
                        // Restart the real adapter once while CpuGraphics is still parked,
                        // so its new driver instance reads the restored llvmpipe binding.
                        // Basic Display remains available to Windows during this restart.
                        foreach (DeviceInfo peer in devices.FindAll(delegate(DeviceInfo d) { return d.Ok && !d.IsCpuGraphics; }))
                        {
                            RestartDisplayAdapter(peer);
                        }
                        Thread.Sleep(1000);
                    }
                    int error;
                    if (!ChangeDeviceState(self, true, out error))
                    {
                        Log("RESTORE_FAILED error=" + error + " (" + new Win32Exception(error).Message + ")");
                        return;
                    }
                    Log("RESTORE_OK: real display driver is available again; CpuGraphics re-enabled");
                }
                else
                {
                    Log("RESTORE_CLEARED_MARKER: real display driver is available; CpuGraphics already enabled");
                }
                try { WriteParked(false, null); } catch (Exception ex) { Log("STATE_WRITE_FAILED " + ex.Message); }
                if (verbose) Console.WriteLine("RESTORE: re-enabled CpuGraphics");
                return;
            }

            if (mode == "cpugraphics")
            {
                // Explicit CpuGraphics mode: no WDDM hardware driver is present,
                // but the user wants the virtual display/IddCx device to remain
                // enabled. If an earlier basicdisplay policy parked it, undo
                // that one state change; otherwise leave the user's choice alone.
                if (parked)
                {
                    if (!self.Ok)
                    {
                        int enableError;
                        if (ChangeDeviceState(self, true, out enableError))
                        {
                            Log("POLICY_RESTORE_OK: Mode=cpugraphics; previously parked CpuGraphics re-enabled without a WDDM hardware peer");
                            try { WriteParked(false, null); } catch (Exception ex) { Log("STATE_WRITE_FAILED " + ex.Message); }
                        }
                        else
                        {
                            Log("POLICY_RESTORE_FAILED error=" + enableError + " (" + new Win32Exception(enableError).Message + ")");
                        }
                    }
                    else
                    {
                        Log("POLICY_RESTORE_CLEARED_MARKER: Mode=cpugraphics; CpuGraphics already enabled");
                        try { WriteParked(false, null); } catch (Exception ex) { Log("STATE_WRITE_FAILED " + ex.Message); }
                    }
                }
                return;
            }

            // No usable peer. Only park a CpuGraphics device that is currently healthy.
            if (!self.StatusOk || self.Problem != 0)
            {
                if (verbose) Console.WriteLine("PARK: CpuGraphics is not currently healthy; no action");
                return;
            }
            if (parkedAt.Length == 0)
            {
                // First observation; we are about to change state. Record intent before acting
                // so a crash between recording and disabling cannot lose track of the state.
                try { WriteParked(true, "No working hardware display driver was present"); }
                catch (Exception ex) { Log("STATE_WRITE_FAILED " + ex.Message); return; }
            }
            else
            {
                Log("REPARK: parked marker exists but CpuGraphics is enabled again; disabling it again");
            }
            int changeError;
            if (ChangeDeviceState(self, false, out changeError))
            {
                Log("PARK_OK: no working WDDM hardware display driver; CpuGraphics parked -> Basic Display single-screen + Mesa OpenGL/Vulkan mode");
                if (verbose) Console.WriteLine("PARK: disabled CpuGraphics");
            }
            else
            {
                Log("PARK_FAILED error=" + changeError + " (" + new Win32Exception(changeError).Message + ")");
                if (verbose) Console.WriteLine("PARK: failed error=" + changeError);
                // Only clear the marker if it was newly written. If it existed, keep it so a
                // later retry can still own the disabled state.
                if (parkedAt.Length == 0)
                {
                    try { WriteParked(false, null); } catch { }
                }
            }
        }

        public static int Main(string[] args)
        {
            bool once = false;
            bool status = false;
            bool stop = false;
            string requestedMode = null;
            string modeError = null;
            for (int ai = 0; ai < args.Length; ++ai)
            {
                string raw = args[ai];
                string arg = raw.ToLowerInvariant();
                if (arg == "--once") once = true;
                else if (arg == "--status") status = true;
                else if (arg == "--stop") stop = true;
                else if (arg == "--mode")
                {
                    if (ai + 1 >= args.Length) { modeError = "Missing value for --mode"; break; }
                    string value = args[++ai].ToLowerInvariant();
                    if (value == "basicdisplay" || value == "basic-display" || value == "safe") requestedMode = "basicdisplay";
                    else if (value == "cpugraphics" || value == "standalone" || value == "allow-cpugraphics") requestedMode = "cpugraphics";
                    else modeError = "Unknown mode '" + value + "'. Use basicdisplay or cpugraphics.";
                }
                else if (arg == "--verbose" || arg == "-v") { /* accepted for compatibility; --once is verbose */ }
                else if (arg == "--help" || arg == "-h" || arg == "/?")
                {
                    Console.WriteLine("Usage: CpuGraphicsDisplayGuard.exe [--status|--once|--run] [--verbose]");
                    Console.WriteLine("       CpuGraphicsDisplayGuard.exe --mode basicdisplay|cpugraphics");
                    return 0;
                }
            }
            if (modeError != null)
            {
                Console.Error.WriteLine(modeError);
                return 2;
            }
            if (requestedMode != null)
            {
                if (!WriteMode(requestedMode))
                {
                    Console.Error.WriteLine("Could not write Display Guard policy mode (run as administrator).");
                    return 1;
                }
                Console.WriteLine("Display Guard policy mode set to: " + requestedMode);
                return 0;
            }

            if (stop)
            {
                try
                {
                    using (EventWaitHandle stopSignal = EventWaitHandle.OpenExisting(StopEventName))
                    {
                        stopSignal.Set();
                    }
                    Console.WriteLine("Stop signal sent.");
                    return 0;
                }
                catch (WaitHandleCannotBeOpenedException)
                {
                    Console.WriteLine("CpuGraphics Display Guard is not running in this boot session.");
                    return 0;
                }
                catch (Exception ex)
                {
                    Console.Error.WriteLine("Could not signal the guard: " + ex.Message);
                    return 1;
                }
            }

            if (status || once)
            {
                List<DeviceInfo> devices = EnumerateDisplayDevices();
                string parkedAt;
                bool parked = ReadParked(out parkedAt);
                if (status)
                {
                    bool usablePeer = devices.Exists(delegate(DeviceInfo d) { return d.Ok && !d.IsCpuGraphics; });
                    DeviceInfo self = devices.Find(delegate(DeviceInfo d) { return d.IsCpuGraphics; });
                    string policy = ReadMode();
                    Console.WriteLine("CpuGraphics Display Guard");
                    Console.WriteLine("Policy mode: " + policy + (policy == "cpugraphics" ? " (keep CpuGraphics enabled without WDDM hardware peer)" : " (park CpuGraphics -> Basic Display single-screen + Mesa when no WDDM hardware peer)"));
                    Console.WriteLine("Parked marker: " + (parked ? "set (" + parkedAt + ")" : "clear"));
                    if (policy == "cpugraphics" && !usablePeer)
                        Console.WriteLine("Mode: CpuGraphics kept enabled without a WDDM hardware display driver" + (self != null && self.Ok ? "" : " (CpuGraphics is currently disabled)"));
                    else if (parked && !usablePeer)
                        Console.WriteLine("Mode: Basic Display single-screen + Mesa CPU renderers (CpuGraphics display parked)");
                    else if (usablePeer)
                        Console.WriteLine("Mode: WDDM hardware display driver present (CpuGraphics available)");
                    else
                        Console.WriteLine("Mode: no usable hardware display driver; waiting to park CpuGraphics");
                    Console.WriteLine("Display devices (present): " + devices.Count);
                    foreach (DeviceInfo d in devices)
                    {
                        Console.WriteLine("  {0} [{1}] {2} service={3} problem={4} statusOk={5}",
                            d.Ok && !d.IsCpuGraphics ? "usable-peer" : (d.IsCpuGraphics ? "cpugraphics" : "not-peer"),
                            d.InstanceId, d.FriendlyName, d.Service, d.Problem, d.StatusOk);
                    }
                    Console.WriteLine("Rule: under basicdisplay policy CpuGraphics is parked only when no other Display-class device has service != BasicDisplay and problem 0.");
                }
                if (once)
                {
                    Once(true);
                    string p;
                    Console.WriteLine("Parked after check: " + (ReadParked(out p) ? "yes" : "no"));
                }
                return 0;
            }

            bool createdNew;
            Mutex singleInstance = new Mutex(true, @"Global\CpuGraphicsDisplayGuardInstance", out createdNew);
            if (!createdNew) return 0;
            EventWaitHandle stopEvent = new EventWaitHandle(false, EventResetMode.ManualReset, StopEventName);
            Log("START pid=" + System.Diagnostics.Process.GetCurrentProcess().Id + " session=" + System.Diagnostics.Process.GetCurrentProcess().SessionId + " user=" + Environment.UserName);
            int lastErrorLogHash = 0;
            try
            {
                for (;;)
                {
                    try { Once(false); }
                    catch (Exception ex)
                    {
                        int h = ex.Message.GetHashCode();
                        if (h != lastErrorLogHash) { Log("ERROR " + ex.GetType().Name + ": " + ex.Message); lastErrorLogHash = h; }
                    }
                    if (DateTime.Now - lastHeartbeat > TimeSpan.FromMinutes(30))
                    {
                        lastHeartbeat = DateTime.Now;
                        Log("ALIVE pid=" + System.Diagnostics.Process.GetCurrentProcess().Id);
                    }
                    if (stopEvent.WaitOne(1000)) break;
                }
            }
            finally
            {
                Log("STOP");
                stopEvent.Close();
                singleInstance.ReleaseMutex();
            }
            return 0;
        }
    }
}
