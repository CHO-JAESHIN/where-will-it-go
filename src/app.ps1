$ErrorActionPreference = 'Stop'

# Acquire before UI, settings or history initialization; retain ownership on this STA thread.
Add-Type -TypeDefinition @'
using System;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Threading;

public sealed class WhereWillItGoInstance : IDisposable
{
    private readonly Mutex mutex;
    private readonly string tag;
    private readonly uint message;
    private IntPtr published;
    public bool IsPrimary { get; private set; }

    public WhereWillItGoInstance(string dataRoot)
    {
        string identity = Path.GetFullPath(dataRoot).TrimEnd('\\', '/').ToUpperInvariant();
        string key;
        using (SHA256 hash = SHA256.Create())
            key = BitConverter.ToString(hash.ComputeHash(Encoding.UTF8.GetBytes(identity))).Replace("-", "");
        tag = "WhereWillItGo.Instance." + key;
        message = RegisterWindowMessage(tag + ".Activate");
        if (message == 0) throw new System.ComponentModel.Win32Exception();
        mutex = new Mutex(false, @"Local\" + tag);
        TryAcquire();
    }
    private bool TryAcquire()
    {
        if (IsPrimary) return true;
        try { IsPrimary = mutex.WaitOne(0); }
        catch (AbandonedMutexException) { IsPrimary = true; }
        return IsPrimary;
    }
    public bool ActivateExisting(int timeout)
    {
        Stopwatch timer = Stopwatch.StartNew();
        do {
            if (TryAcquire()) return false;
            IntPtr found = IntPtr.Zero;
            EnumWindows(delegate(IntPtr hwnd, IntPtr unused) {
                uint pid;
                GetWindowThreadProcessId(hwnd, out pid);
                if (GetProp(hwnd, tag).ToInt64() == pid && pid != 0) {
                    found = hwnd;
                    return false;
                }
                return true;
            }, IntPtr.Zero);
            if (found != IntPtr.Zero) {
                uint pid;
                GetWindowThreadProcessId(found, out pid);
                AllowSetForegroundWindow(pid);
                if (PostMessage(found, message, IntPtr.Zero, IntPtr.Zero)) return true;
            }
            Thread.Sleep(50);
        } while (timer.ElapsedMilliseconds < timeout);
        return false;
    }
    public void Attach(IntPtr hwnd)
    {
        if (!IsPrimary) throw new InvalidOperationException("Only the primary instance may attach.");
        if (!SetProp(hwnd, tag, new IntPtr(Process.GetCurrentProcess().Id)))
            throw new System.ComponentModel.Win32Exception();
        published = hwnd;
    }
    public bool HandleMessage(int msg)
    {
        if ((uint)msg != message) return false;
        if (published == IntPtr.Zero) return true;
        // Restore only minimized windows; preserve maximized windows and owned dialogs.
        if (IsIconic(published)) ShowWindow(published, 9);
        IntPtr target = published;
        for (int i = 0; i < 16; i++) {
            IntPtr popup = GetLastActivePopup(target);
            if (popup == IntPtr.Zero || popup == target || !IsWindowVisible(popup)) break;
            target = popup;
        }
        if (IsIconic(target)) ShowWindow(target, 9);
        if (!SetForegroundWindow(target)) {
            var flash = new FLASHWINFO();
            flash.cbSize = (uint)Marshal.SizeOf(flash);
            flash.hwnd = target; flash.dwFlags = 3; flash.uCount = 3;
            FlashWindowEx(ref flash);
        }
        return true;
    }
    public void Dispose()
    {
        if (published != IntPtr.Zero) { RemoveProp(published, tag); published = IntPtr.Zero; }
        if (IsPrimary) { mutex.ReleaseMutex(); IsPrimary = false; }
        mutex.Dispose();
    }
    [StructLayout(LayoutKind.Sequential)]
    private struct FLASHWINFO { public uint cbSize; public IntPtr hwnd; public uint dwFlags, uCount, dwTimeout; }
    private delegate bool EnumWindowsProc(IntPtr h, IntPtr p);
    [DllImport("user32.dll")] private static extern bool EnumWindows(EnumWindowsProc callback, IntPtr p);
    [DllImport("user32.dll", CharSet=CharSet.Unicode, SetLastError=true)] private static extern bool SetProp(IntPtr h, string n, IntPtr v);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] private static extern IntPtr GetProp(IntPtr h, string n);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] private static extern IntPtr RemoveProp(IntPtr h, string n);
    [DllImport("user32.dll", CharSet=CharSet.Unicode, SetLastError=true)] private static extern uint RegisterWindowMessage(string n);
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll")] private static extern bool AllowSetForegroundWindow(uint pid);
    [DllImport("user32.dll")] private static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
    [DllImport("user32.dll")] private static extern bool IsIconic(IntPtr h);
    [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] private static extern IntPtr GetLastActivePopup(IntPtr h);
    [DllImport("user32.dll")] private static extern bool ShowWindow(IntPtr h, int c);
    [DllImport("user32.dll")] private static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] private static extern bool FlashWindowEx(ref FLASHWINFO f);
}
'@
$instanceDataRoot = [Environment]::GetEnvironmentVariable('WHEREWILLITGO_TEST_DATA_ROOT', [EnvironmentVariableTarget]::Process)
if ([string]::IsNullOrWhiteSpace($instanceDataRoot)) {
    $instanceDataRoot = Join-Path ([Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData)) 'WhereWillItGo'
}
$script:singleInstance = [WhereWillItGoInstance]::new($instanceDataRoot)
try {
    if (-not $script:singleInstance.IsPrimary) {
        $activated = $script:singleInstance.ActivateExisting(15000)
        if (-not $script:singleInstance.IsPrimary) {
            if (-not $activated) { throw '기존 프로그램이 시작 중이거나 응답하지 않습니다. 잠시 후 다시 실행해 주세요.' }
            return
        }
    }

Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase

Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Security.Cryptography.X509Certificates;
using System.Text;
using System.Threading;
using Microsoft.Win32;

public static class RamPeekMemory
{
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Auto)]
    public class MEMORYSTATUSEX
    {
        public uint dwLength;
        public uint dwMemoryLoad;
        public ulong ullTotalPhys;
        public ulong ullAvailPhys;
        public ulong ullTotalPageFile;
        public ulong ullAvailPageFile;
        public ulong ullTotalVirtual;
        public ulong ullAvailVirtual;
        public ulong ullAvailExtendedVirtual;

        public MEMORYSTATUSEX()
        {
            dwLength = (uint)Marshal.SizeOf(typeof(MEMORYSTATUSEX));
        }
    }

    [DllImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GlobalMemoryStatusEx([In, Out] MEMORYSTATUSEX buffer);

    public static MEMORYSTATUSEX Read()
    {
        var status = new MEMORYSTATUSEX();
        if (!GlobalMemoryStatusEx(status))
            throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
        return status;
    }
}

public sealed class RamPeekProcessSample
{
    public string Name;
    public int Id;
    public long WorkingSet;
    public long PrivateBytes;
    public string Path;
}

public sealed class RamPeekFileInfo
{
    public bool Ready;
    public string Path;
    public string Company;
    public string Description;
    public string ProductName;
    public string Signer;
}

public sealed class RamPeekMetricSnapshot
{
    public DateTime CapturedAt;
    public double RamPercent;
    public long RamUsed;
    public long RamTotal;
    public double CpuPercent;
    public bool CpuAvailable;
    public double GpuPercent;
    public bool GpuAvailable;
    public long VramUsed;
    public long VramTotal;
    public int GpuAdapterCount;
    public RamPeekProcessSample[] Processes = new RamPeekProcessSample[0];
}

public static class RamPeekSystemWorker
{
    [StructLayout(LayoutKind.Sequential)]
    private struct FILETIME { public uint Low; public uint High; }

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool GetSystemTimes(out FILETIME idle, out FILETIME kernel, out FILETIME user);

    private static readonly object Gate = new object();
    private static Timer timer;
    private static int collecting;
    private static ulong lastIdle, lastKernel, lastUser;
    private static bool haveCpuBaseline;
    private static RamPeekMetricSnapshot current = new RamPeekMetricSnapshot();
    [StructLayout(LayoutKind.Sequential)] private struct PDH_VALUE { public uint Status; public double Value; }
    [StructLayout(LayoutKind.Sequential)] private struct PDH_RAW_ITEM { public IntPtr Name; public PDH_VALUE FormattedValue; }
    private sealed class CounterItem
    {
        public string Name;
        public uint Status;
        public double Value;
    }
    [DllImport("pdh.dll", CharSet = CharSet.Unicode)] private static extern uint PdhOpenQuery(string source, IntPtr userData, out IntPtr query);
    [DllImport("pdh.dll", CharSet = CharSet.Unicode)] private static extern uint PdhAddEnglishCounter(IntPtr query, string path, IntPtr userData, out IntPtr counter);
    [DllImport("pdh.dll")] private static extern uint PdhCollectQueryData(IntPtr query);
    [DllImport("pdh.dll", CharSet = CharSet.Unicode)] private static extern uint PdhGetFormattedCounterArray(IntPtr counter, uint format, ref uint size, out uint count, IntPtr items);
    [DllImport("pdh.dll")] private static extern uint PdhCloseQuery(IntPtr query);
    private static IntPtr gpuQuery, gpuUtilCounter, vramCounter;
    private static DateTime nextGpuRefresh = DateTime.MinValue;
    private static long cachedVramTotal;
    private static int cachedAdapterCount;
    private static readonly object MetadataGate = new object();
    private static readonly Dictionary<int, string> processPaths = new Dictionary<int, string>();
    private static readonly HashSet<int> pathAttempted = new HashSet<int>();
    private static readonly Dictionary<string, RamPeekFileInfo> fileInfoCache = new Dictionary<string, RamPeekFileInfo>(StringComparer.OrdinalIgnoreCase);
    private static int metadataCleanupTick;

    public static void Start()
    {
        lock (Gate)
        {
            if (timer != null) return;
            cachedVramTotal = ReadVramTotal(out cachedAdapterCount);
            timer = new Timer(Collect, null, 0, 1000);
        }
    }

    public static void Stop()
    {
        lock (Gate)
        {
            if (timer != null) { timer.Dispose(); timer = null; }
            DisposeGpuCounters();
        }
    }

    public static RamPeekMetricSnapshot GetSnapshot()
    {
        lock (Gate) { return current; }
    }

    public static RamPeekFileInfo GetFileInfo(int processId)
    {
        lock (MetadataGate)
        {
            string path;
            RamPeekFileInfo info;
            if (processPaths.TryGetValue(processId, out path) && fileInfoCache.TryGetValue(path, out info)) return info;
            return null;
        }
    }

    private static ulong ToUInt64(FILETIME value) { return ((ulong)value.High << 32) | value.Low; }

    private static double ReadCpu()
    {
        FILETIME idle, kernel, user;
        if (!GetSystemTimes(out idle, out kernel, out user)) return -1;
        ulong i = ToUInt64(idle), k = ToUInt64(kernel), u = ToUInt64(user);
        if (!haveCpuBaseline)
        {
            lastIdle = i; lastKernel = k; lastUser = u; haveCpuBaseline = true;
            return 0;
        }
        ulong idleDelta = i - lastIdle, kernelDelta = k - lastKernel, userDelta = u - lastUser;
        lastIdle = i; lastKernel = k; lastUser = u;
        ulong total = kernelDelta + userDelta;
        if (total == 0) return 0;
        return Math.Max(0, Math.Min(100, 100.0 * (total - idleDelta) / total));
    }

    private static void Collect(object state)
    {
        if (Interlocked.Exchange(ref collecting, 1) != 0) return;
        try
        {
            var next = new RamPeekMetricSnapshot { CapturedAt = DateTime.Now };
            try
            {
                var memory = RamPeekMemory.Read();
                next.RamTotal = unchecked((long)memory.ullTotalPhys);
                next.RamUsed = unchecked((long)(memory.ullTotalPhys - memory.ullAvailPhys));
                next.RamPercent = next.RamTotal > 0 ? 100.0 * next.RamUsed / next.RamTotal : 0;
            }
            catch { }

            try
            {
                next.CpuPercent = ReadCpu();
                next.CpuAvailable = next.CpuPercent >= 0;
            }
            catch { next.CpuAvailable = false; }

            try { ReadGpu(out next.GpuPercent, out next.GpuAvailable, out next.VramUsed); }
            catch { next.GpuAvailable = false; }
            next.VramTotal = cachedVramTotal;
            next.GpuAdapterCount = cachedAdapterCount;

            var processes = new List<RamPeekProcessSample>();
            var activeIds = new HashSet<int>();
            int metadataBudget = 6;
            foreach (Process process in Process.GetProcesses())
            {
                try
                {
                    long working = process.WorkingSet64;
                    if (working <= 0 || String.IsNullOrWhiteSpace(process.ProcessName)) continue;
                    long privateBytes = 0;
                    try { privateBytes = process.PrivateMemorySize64; } catch { }
                    activeIds.Add(process.Id);
                    string path = ""; bool attempted;
                    lock (MetadataGate) { processPaths.TryGetValue(process.Id, out path); attempted = pathAttempted.Contains(process.Id); }
                    if (!attempted)
                    {
                        try { path = process.MainModule.FileName; } catch { path = ""; }
                        lock (MetadataGate) {
                            pathAttempted.Add(process.Id);
                            if (!String.IsNullOrWhiteSpace(path)) processPaths[process.Id] = path;
                        }
                    }
                    if (!String.IsNullOrWhiteSpace(path) && metadataBudget > 0)
                    {
                        bool known; lock (MetadataGate) { known = fileInfoCache.ContainsKey(path); }
                        if (!known) { RamPeekFileInfo info = ReadFileInfo(path); lock (MetadataGate) { fileInfoCache[path] = info; } metadataBudget--; }
                    }
                    processes.Add(new RamPeekProcessSample {
                        Name = process.ProcessName, Id = process.Id,
                        WorkingSet = working, PrivateBytes = privateBytes, Path = path
                    });
                }
                catch { }
                finally { process.Dispose(); }
            }
            lock (MetadataGate)
            {
                if ((++metadataCleanupTick % 60) == 0 || pathAttempted.Count > 2000)
                {
                    var stale = new List<int>();
                    foreach (int id in pathAttempted) if (!activeIds.Contains(id)) stale.Add(id);
                    foreach (int id in stale) { processPaths.Remove(id); pathAttempted.Remove(id); }
                }
            }
            next.Processes = processes.ToArray();
            lock (Gate) { current = next; }
        }
        catch { }
        finally { Volatile.Write(ref collecting, 0); }
    }

    private static RamPeekFileInfo ReadFileInfo(string path)
    {
        var result = new RamPeekFileInfo { Ready = true, Path = path, Company = "", Description = "", ProductName = "", Signer = "" };
        try
        {
            FileVersionInfo version = FileVersionInfo.GetVersionInfo(path);
            result.Company = version.CompanyName ?? "";
            result.Description = version.FileDescription ?? "";
            result.ProductName = version.ProductName ?? "";
        }
        catch { }
        try
        {
            using (var certificate = new X509Certificate2(X509Certificate.CreateFromSignedFile(path)))
                result.Signer = certificate.GetNameInfo(X509NameType.SimpleName, false) ?? "";
        }
        catch { }
        return result;
    }

    private static void RefreshGpuCounters()
    {
        DisposeGpuCounters();
        try
        {
            if (PdhOpenQuery(null, IntPtr.Zero, out gpuQuery) != 0) { gpuQuery = IntPtr.Zero; return; }
            if (PdhAddEnglishCounter(gpuQuery, @"\GPU Engine(*)\Utilization Percentage", IntPtr.Zero, out gpuUtilCounter) != 0)
                gpuUtilCounter = IntPtr.Zero;
            if (PdhAddEnglishCounter(gpuQuery, @"\GPU Adapter Memory(*)\Dedicated Usage", IntPtr.Zero, out vramCounter) != 0)
                vramCounter = IntPtr.Zero;
            PdhCollectQueryData(gpuQuery);
        }
        catch { }
        nextGpuRefresh = DateTime.UtcNow.AddSeconds(30);
    }

    private static CounterItem[] ReadCounterArray(IntPtr counter)
    {
        if (counter == IntPtr.Zero) return new CounterItem[0];
        const uint FormatDouble = 0x00000200;
        const uint MoreData = 0x800007D2;
        uint size = 0, count;
        uint status = PdhGetFormattedCounterArray(counter, FormatDouble, ref size, out count, IntPtr.Zero);
        if (status != MoreData && status != 0) return new CounterItem[0];
        if (size == 0 || count == 0) return new CounterItem[0];
        IntPtr buffer = Marshal.AllocHGlobal((int)size);
        try
        {
            status = PdhGetFormattedCounterArray(counter, FormatDouble, ref size, out count, buffer);
            if (status != 0) return new CounterItem[0];
            int itemSize = Marshal.SizeOf(typeof(PDH_RAW_ITEM));
            var result = new CounterItem[count];
            for (int i = 0; i < count; i++)
            {
                var raw = (PDH_RAW_ITEM)Marshal.PtrToStructure(
                    new IntPtr(buffer.ToInt64() + i * itemSize), typeof(PDH_RAW_ITEM));
                // Name 포인터는 buffer 안을 가리키므로 buffer를 해제하기 전에 관리 문자열로 복사해야 한다.
                result[i] = new CounterItem {
                    Name = Marshal.PtrToStringUni(raw.Name) ?? "",
                    Status = raw.FormattedValue.Status,
                    Value = raw.FormattedValue.Value
                };
            }
            return result;
        }
        finally { Marshal.FreeHGlobal(buffer); }
    }

    private static void ReadGpu(out double utilization, out bool available, out long vramUsed)
    {
        if (gpuQuery == IntPtr.Zero && DateTime.UtcNow >= nextGpuRefresh) RefreshGpuCounters();
        if (gpuQuery == IntPtr.Zero || PdhCollectQueryData(gpuQuery) != 0) { utilization = 0; available = false; vramUsed = 0; return; }
        var engineTotals = new Dictionary<string, double>(StringComparer.OrdinalIgnoreCase);
        int validEngineItems = 0;
        foreach (CounterItem item in ReadCounterArray(gpuUtilCounter))
        {
            try
            {
                string instance = item.Name ?? "";
                int luid = instance.IndexOf("luid_", StringComparison.OrdinalIgnoreCase);
                int engineType = instance.IndexOf("_engtype_", StringComparison.OrdinalIgnoreCase);
                if (luid < 0 || engineType <= luid || item.Status != 0) continue;
                string engine = instance.Substring(luid, engineType - luid);
                double value = Math.Max(0, item.Value);
                double old;
                engineTotals.TryGetValue(engine, out old);
                engineTotals[engine] = old + value;
                validEngineItems++;
            }
            catch { }
        }
        utilization = 0;
        foreach (double value in engineTotals.Values) utilization = Math.Max(utilization, value);
        utilization = Math.Min(100, utilization);
        available = gpuUtilCounter != IntPtr.Zero && validEngineItems > 0;

        double used = 0;
        foreach (CounterItem item in ReadCounterArray(vramCounter))
        {
            try { if (item.Status == 0) used += Math.Max(0, item.Value); } catch { }
        }
        vramUsed = used > Int64.MaxValue ? Int64.MaxValue : (long)used;
    }

    private static void DisposeGpuCounters()
    {
        if (gpuQuery != IntPtr.Zero) try { PdhCloseQuery(gpuQuery); } catch { }
        gpuQuery = IntPtr.Zero; gpuUtilCounter = IntPtr.Zero; vramCounter = IntPtr.Zero;
    }

    private static long ReadVramTotal(out int adapterCount)
    {
        adapterCount = 0;
        long total = 0;
        try
        {
            using (RegistryKey video = Registry.LocalMachine.OpenSubKey(@"SYSTEM\CurrentControlSet\Control\Video"))
            {
                if (video == null) return 0;
                foreach (string adapter in video.GetSubKeyNames())
                {
                    using (RegistryKey key = video.OpenSubKey(adapter + @"\0000"))
                    {
                        if (key == null) continue;
                        object raw = key.GetValue("HardwareInformation.qwMemorySize");
                        long bytes = 0;
                        if (raw is long) bytes = (long)raw;
                        else if (raw is int) bytes = (uint)(int)raw;
                        else if (raw is byte[]) {
                            byte[] data = (byte[])raw;
                            if (data.Length >= 8) bytes = BitConverter.ToInt64(data, 0);
                            else if (data.Length >= 4) bytes = BitConverter.ToUInt32(data, 0);
                        }
                        if (bytes > 0 && bytes < (1L << 50)) { total += bytes; adapterCount++; }
                    }
                }
            }
        }
        catch { }
        return total;
    }
}

public sealed class RamPeekMonitor
{
    public string DeviceName;
    public string DeviceId;
    public int Left, Top, Right, Bottom;
    public bool Primary;
    public int Width { get { return Right - Left; } }
    public int Height { get { return Bottom - Top; } }
    public string StableKey { get { return String.IsNullOrWhiteSpace(DeviceId) ? DeviceName : DeviceId; } }
}

public sealed class RamPeekWindowRect
{
    public int Left, Top, Width, Height;
}

public static class RamPeekWindowing
{
    [StructLayout(LayoutKind.Sequential)] private struct RECT { public int Left, Top, Right, Bottom; }
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct MONITORINFOEX { public int Size; public RECT Monitor; public RECT Work; public int Flags; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string Device; }
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct DISPLAY_DEVICE { public int Size; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string DeviceName; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceString; public int StateFlags; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceID; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceKey; }
    private delegate bool MonitorEnumProc(IntPtr monitor, IntPtr dc, IntPtr rect, IntPtr data);

    [DllImport("user32.dll")] private static extern bool EnumDisplayMonitors(IntPtr dc, IntPtr clip, MonitorEnumProc callback, IntPtr data);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern bool GetMonitorInfo(IntPtr monitor, ref MONITORINFOEX info);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern bool EnumDisplayDevices(string device, uint number, ref DISPLAY_DEVICE display, uint flags);
    [DllImport("user32.dll")] private static extern bool GetWindowRect(IntPtr hwnd, out RECT rect);
    [DllImport("user32.dll")] private static extern bool SetWindowPos(IntPtr hwnd, IntPtr after, int x, int y, int cx, int cy, uint flags);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();

    private static readonly IntPtr HwndTopmost = new IntPtr(-1);
    private const uint NoSize = 0x0001, NoMove = 0x0002, NoActivate = 0x0010;

    public static RamPeekMonitor[] GetMonitors()
    {
        var result = new List<RamPeekMonitor>();
        EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, delegate(IntPtr handle, IntPtr dc, IntPtr rect, IntPtr data) {
            var info = new MONITORINFOEX(); info.Size = Marshal.SizeOf(info);
            if (!GetMonitorInfo(handle, ref info)) return true;
            string deviceId = "";
            var display = new DISPLAY_DEVICE(); display.Size = Marshal.SizeOf(display);
            if (EnumDisplayDevices(info.Device, 0, ref display, 0)) deviceId = display.DeviceID ?? "";
            result.Add(new RamPeekMonitor {
                DeviceName = info.Device ?? "", DeviceId = deviceId,
                Left = info.Work.Left, Top = info.Work.Top, Right = info.Work.Right, Bottom = info.Work.Bottom,
                Primary = (info.Flags & 1) != 0
            });
            return true;
        }, IntPtr.Zero);
        return result.ToArray();
    }

    public static string GetTopologyKey()
    {
        var parts = new List<string>();
        foreach (RamPeekMonitor m in GetMonitors())
            parts.Add(String.Format(CultureInfo.InvariantCulture, "{0}|{1},{2},{3},{4}", m.StableKey, m.Left, m.Top, m.Width, m.Height));
        parts.Sort(StringComparer.OrdinalIgnoreCase);
        string joined = String.Join(";", parts.ToArray());
        using (var sha = System.Security.Cryptography.SHA256.Create())
        {
            byte[] hash = sha.ComputeHash(Encoding.UTF8.GetBytes(joined));
            var text = new StringBuilder();
            for (int i = 0; i < 12; i++) text.Append(hash[i].ToString("x2"));
            return text.ToString();
        }
    }

    public static RamPeekWindowRect GetRect(IntPtr hwnd)
    {
        RECT rect; if (!GetWindowRect(hwnd, out rect)) return null;
        return new RamPeekWindowRect { Left = rect.Left, Top = rect.Top, Width = rect.Right - rect.Left, Height = rect.Bottom - rect.Top };
    }

    public static RamPeekMonitor FindBestMonitor(RamPeekWindowRect rect)
    {
        RamPeekMonitor best = null; long bestArea = -1;
        foreach (RamPeekMonitor m in GetMonitors())
        {
            int left = Math.Max(rect.Left, m.Left), top = Math.Max(rect.Top, m.Top);
            int right = Math.Min(rect.Left + rect.Width, m.Right), bottom = Math.Min(rect.Top + rect.Height, m.Bottom);
            long area = Math.Max(0, right - left) * (long)Math.Max(0, bottom - top);
            if (area > bestArea) { best = m; bestArea = area; }
        }
        return best;
    }

    public static RamPeekMonitor FindMonitor(string stableKey)
    {
        foreach (RamPeekMonitor m in GetMonitors()) if (String.Equals(m.StableKey, stableKey, StringComparison.OrdinalIgnoreCase)) return m;
        return null;
    }

    public static RamPeekMonitor PrimaryMonitor()
    {
        RamPeekMonitor[] monitors = GetMonitors();
        foreach (RamPeekMonitor m in monitors) if (m.Primary) return m;
        return monitors.Length > 0 ? monitors[0] : null;
    }

    public static bool PlaceNormalized(IntPtr hwnd, RamPeekMonitor monitor, double nx, double ny, double nw, double nh)
    {
        if (monitor == null || hwnd == IntPtr.Zero) return false;
        RamPeekWindowRect rect = CalculateNormalizedRect(monitor, nx, ny, nw, nh);
        return SetWindowPos(hwnd, IntPtr.Zero, rect.Left, rect.Top, rect.Width, rect.Height, NoActivate);
    }

    public static RamPeekWindowRect CalculateNormalizedRect(RamPeekMonitor monitor, double nx, double ny, double nw, double nh)
    {
        if (monitor == null) return null;
        int width = Math.Max(280, Math.Min(monitor.Width, (int)Math.Round(monitor.Width * nw)));
        int height = Math.Max(205, Math.Min(monitor.Height, (int)Math.Round(monitor.Height * nh)));
        int x = monitor.Left + (int)Math.Round((monitor.Width - width) * Math.Max(0, Math.Min(1, nx)));
        int y = monitor.Top + (int)Math.Round((monitor.Height - height) * Math.Max(0, Math.Min(1, ny)));
        return new RamPeekWindowRect { Left = x, Top = y, Width = width, Height = height };
    }

    public static bool EnsureVisible(IntPtr hwnd)
    {
        RamPeekWindowRect rect = GetRect(hwnd); if (rect == null) return false;
        RamPeekMonitor monitor = FindBestMonitor(rect); if (monitor == null) return false;
        int visibleWidth = Math.Max(0, Math.Min(rect.Left + rect.Width, monitor.Right) - Math.Max(rect.Left, monitor.Left));
        int visibleHeight = Math.Max(0, Math.Min(rect.Top + rect.Height, monitor.Bottom) - Math.Max(rect.Top, monitor.Top));
        if (visibleWidth >= 80 && visibleHeight >= 40) return true;
        RamPeekMonitor primary = PrimaryMonitor(); if (primary == null) return false;
        int width = Math.Min(Math.Max(280, rect.Width), primary.Width);
        int height = Math.Min(Math.Max(205, rect.Height), primary.Height);
        int x = primary.Left + Math.Max(0, (primary.Width - width) / 2);
        int y = primary.Top + Math.Max(0, (primary.Height - height) / 2);
        return SetWindowPos(hwnd, IntPtr.Zero, x, y, width, height, NoActivate);
    }

    public static bool SetTopmostNoActivate(IntPtr hwnd)
    {
        return hwnd != IntPtr.Zero && SetWindowPos(hwnd, HwndTopmost, 0, 0, 0, 0, NoMove | NoSize | NoActivate);
    }
}

public sealed class RamPeekSqliteRow
{
    public readonly Dictionary<string, string> Values = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
}

public static class RamPeekSqlite
{
    private const int OpenReadWrite = 0x2, OpenCreate = 0x4, OpenFullMutex = 0x10000;
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int ExecCallback(IntPtr arg, int count, IntPtr values, IntPtr names);
    [DllImport("winsqlite3.dll", CallingConvention = CallingConvention.Cdecl)] private static extern int sqlite3_open_v2(IntPtr filename, out IntPtr db, int flags, IntPtr vfs);
    [DllImport("winsqlite3.dll", CallingConvention = CallingConvention.Cdecl)] private static extern int sqlite3_close(IntPtr db);
    [DllImport("winsqlite3.dll", CallingConvention = CallingConvention.Cdecl)] private static extern int sqlite3_busy_timeout(IntPtr db, int milliseconds);
    [DllImport("winsqlite3.dll", CallingConvention = CallingConvention.Cdecl)] private static extern int sqlite3_exec(IntPtr db, IntPtr sql, ExecCallback callback, IntPtr arg, out IntPtr error);
    [DllImport("winsqlite3.dll", CallingConvention = CallingConvention.Cdecl)] private static extern void sqlite3_free(IntPtr value);

    private static IntPtr Utf8(string value)
    {
        byte[] bytes = Encoding.UTF8.GetBytes((value ?? "") + "\0");
        IntPtr pointer = Marshal.AllocHGlobal(bytes.Length);
        Marshal.Copy(bytes, 0, pointer, bytes.Length);
        return pointer;
    }

    private static string FromUtf8(IntPtr value)
    {
        if (value == IntPtr.Zero) return "";
        int length = 0; while (Marshal.ReadByte(value, length) != 0) length++;
        byte[] bytes = new byte[length]; Marshal.Copy(value, bytes, 0, length);
        return Encoding.UTF8.GetString(bytes);
    }

    private static IntPtr Open(string path)
    {
        IntPtr name = Utf8(path), db;
        try {
            if (sqlite3_open_v2(name, out db, OpenReadWrite | OpenCreate | OpenFullMutex, IntPtr.Zero) != 0) throw new InvalidOperationException("기록 DB를 열 수 없습니다.");
            sqlite3_busy_timeout(db, 2000);
        }
        finally { Marshal.FreeHGlobal(name); }
        return db;
    }

    public static void Execute(string path, string sql)
    {
        IntPtr db = Open(path), command = Utf8(sql), error = IntPtr.Zero;
        try
        {
            int code = sqlite3_exec(db, command, null, IntPtr.Zero, out error);
            if (code != 0) throw new InvalidOperationException(FromUtf8(error));
        }
        finally
        {
            if (error != IntPtr.Zero) sqlite3_free(error);
            Marshal.FreeHGlobal(command); sqlite3_close(db);
        }
    }

    public static RamPeekSqliteRow[] Query(string path, string sql)
    {
        IntPtr db = Open(path), command = Utf8(sql), error = IntPtr.Zero;
        var rows = new List<RamPeekSqliteRow>();
        ExecCallback callback = delegate(IntPtr arg, int count, IntPtr values, IntPtr names) {
            var row = new RamPeekSqliteRow();
            for (int i = 0; i < count; i++)
            {
                string name = FromUtf8(Marshal.ReadIntPtr(names, i * IntPtr.Size));
                string value = FromUtf8(Marshal.ReadIntPtr(values, i * IntPtr.Size));
                row.Values[name] = value;
            }
            rows.Add(row); return 0;
        };
        try
        {
            int code = sqlite3_exec(db, command, callback, IntPtr.Zero, out error);
            if (code != 0) throw new InvalidOperationException(FromUtf8(error));
            return rows.ToArray();
        }
        finally
        {
            GC.KeepAlive(callback);
            if (error != IntPtr.Zero) sqlite3_free(error);
            Marshal.FreeHGlobal(command); sqlite3_close(db);
        }
    }
}
'@

$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="어디까지올라가는거에요?" Width="390" Height="540" MinWidth="340" MinHeight="430"
        WindowStartupLocation="CenterScreen" WindowStyle="None" ResizeMode="CanResizeWithGrip"
        AllowsTransparency="True" Background="Transparent" Topmost="True"
        FontFamily="Segoe UI Variable Text, Segoe UI" Foreground="#FFF7FAFC"
        UseLayoutRounding="True" SnapsToDevicePixels="True">
    <Window.Resources>
        <Style x:Key="PillToggleStyle" TargetType="{x:Type ToggleButton}">
            <Setter Property="Foreground" Value="#FFE8EEF4"/>
            <Setter Property="Background" Value="#FF1A2028"/>
            <Setter Property="BorderBrush" Value="#35FFFFFF"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="{x:Type ToggleButton}">
                        <Border x:Name="Surface" CornerRadius="7" Background="{TemplateBinding Background}"
                                BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}"
                                Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Surface" Property="Background" Value="#FF252D37"/>
                                <Setter TargetName="Surface" Property="BorderBrush" Value="#70FFFFFF"/>
                            </Trigger>
                            <Trigger Property="IsChecked" Value="True">
                                <Setter TargetName="Surface" Property="Background" Value="#FF28534F"/>
                                <Setter TargetName="Surface" Property="BorderBrush" Value="#FF62E5D7"/>
                            </Trigger>
                            <Trigger Property="IsKeyboardFocused" Value="True">
                                <Setter TargetName="Surface" Property="BorderBrush" Value="#FFFFFFFF"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="MetricTabStyle" TargetType="{x:Type ToggleButton}">
            <Setter Property="Foreground" Value="#FFF7FAFC"/>
            <Setter Property="Background" Value="#FF181E26"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="{x:Type ToggleButton}">
                        <Border x:Name="MetricCard" CornerRadius="9" Background="{TemplateBinding Background}"
                                BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}"
                                Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Stretch" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="MetricCard" Property="Background" Value="#FF222A34"/>
                            </Trigger>
                            <Trigger Property="IsChecked" Value="True">
                                <Setter TargetName="MetricCard" Property="Background" Value="#FF202A31"/>
                                <Setter TargetName="MetricCard" Property="BorderThickness" Value="2"/>
                            </Trigger>
                            <Trigger Property="IsKeyboardFocused" Value="True">
                                <Setter TargetName="MetricCard" Property="BorderBrush" Value="#FFFFFFFF"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="QuietButtonStyle" TargetType="{x:Type Button}">
            <Setter Property="Foreground" Value="#FFE8EEF4"/>
            <Setter Property="Background" Value="#FF1A2028"/>
            <Setter Property="BorderBrush" Value="#35FFFFFF"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="{x:Type Button}">
                        <Border x:Name="Surface" CornerRadius="7" Background="{TemplateBinding Background}"
                                BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}"
                                Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Surface" Property="Background" Value="#FF2A333E"/>
                                <Setter TargetName="Surface" Property="BorderBrush" Value="#70FFFFFF"/>
                            </Trigger>
                            <Trigger Property="IsPressed" Value="True">
                                <Setter TargetName="Surface" Property="Background" Value="#FF11161C"/>
                            </Trigger>
                            <Trigger Property="IsKeyboardFocused" Value="True">
                                <Setter TargetName="Surface" Property="BorderBrush" Value="#FFFFFFFF"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="ChipToggleStyle" TargetType="{x:Type ToggleButton}" BasedOn="{StaticResource PillToggleStyle}">
            <Setter Property="FontSize" Value="10"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="Padding" Value="9,4"/>
        </Style>
    </Window.Resources>
    <Border x:Name="RootBorder" Margin="8" Padding="14,8,14,12" CornerRadius="16"
            Background="#FF11141A" BorderBrush="#42FFFFFF" BorderThickness="1">
        <Border.Effect>
            <DropShadowEffect BlurRadius="20" ShadowDepth="2" Opacity="0.42" Color="#FF000000"/>
        </Border.Effect>
        <Grid>
            <Grid.RowDefinitions>
                <RowDefinition Height="38"/>
                <RowDefinition Height="68"/>
                <RowDefinition Height="Auto"/>
                <RowDefinition x:Name="GraphRow" Height="68" MaxHeight="76"/>
                <RowDefinition x:Name="ProcessRow" Height="*"/>
                <RowDefinition Height="Auto"/>
            </Grid.RowDefinitions>

            <Grid x:Name="DragBar" Grid.Row="0" Background="Transparent" Cursor="SizeAll">
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="*" MinWidth="58"/>
                    <ColumnDefinition Width="Auto"/>
                    <ColumnDefinition Width="Auto"/>
                    <ColumnDefinition Width="Auto"/>
                </Grid.ColumnDefinitions>
                <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                    <Ellipse Width="8" Height="8" Fill="#FF52D6C7" Margin="0,0,8,0"/>
                    <TextBlock x:Name="MemoryLabel" Text="시스템 사용량" FontSize="14" FontWeight="SemiBold"/>
                    <TextBlock x:Name="RealtimeLabel" Text="실시간" Margin="8,0,0,0" FontSize="10"
                               Foreground="#FF7F8A99" VerticalAlignment="Center"/>
                </StackPanel>
                <ToggleButton x:Name="ProcessToggle" Grid.Column="1" Content="간단히 보기" IsChecked="True"
                              ToolTip="프로그램별 RAM 사용량 보기" Cursor="Hand" Margin="4,0" Padding="9,3"
                              FontSize="11" FontWeight="SemiBold" Style="{StaticResource PillToggleStyle}"/>
                <ToggleButton x:Name="TopToggle" Grid.Column="2" Content="항상 위" IsChecked="True"
                              ToolTip="다른 창보다 항상 위에 표시" Cursor="Hand" Margin="4,0" Padding="9,3"
                              FontSize="11" FontWeight="SemiBold" Style="{StaticResource PillToggleStyle}"/>
                <Button x:Name="CloseButton" Grid.Column="3" Content="&#x2715;" ToolTip="닫기"
                        Cursor="Hand" Margin="4,0,0,0" Padding="8,2" FontSize="11"
                        Style="{StaticResource QuietButtonStyle}"/>
            </Grid>

            <Grid Grid.Row="1" Margin="0,4,0,7">
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="*"/>
                </Grid.ColumnDefinitions>
                <ToggleButton x:Name="RamTab" IsChecked="True" Cursor="Hand" Margin="0,0,4,0" Padding="10,6"
                              BorderBrush="#FF52D6C7" Style="{StaticResource MetricTabStyle}" ToolTip="RAM 사용률 보기">
                    <StackPanel>
                        <TextBlock Text="RAM" FontSize="10" FontWeight="SemiBold" Foreground="#FFAAB4C0"/>
                        <TextBlock x:Name="RamTabValue" Text="--%" Margin="0,1,0,0" FontSize="19" FontWeight="Bold" Foreground="#FF65E6D8"/>
                    </StackPanel>
                </ToggleButton>
                <ToggleButton x:Name="CpuTab" Grid.Column="1" Cursor="Hand" Margin="2,0" Padding="10,6"
                              BorderBrush="#FF77A9FF" Style="{StaticResource MetricTabStyle}" ToolTip="CPU 사용률 보기">
                    <StackPanel>
                        <TextBlock Text="CPU" FontSize="10" FontWeight="SemiBold" Foreground="#FFAAB4C0"/>
                        <TextBlock x:Name="CpuTabValue" Text="--%" Margin="0,1,0,0" FontSize="19" FontWeight="Bold" Foreground="#FF8AB8FF"/>
                    </StackPanel>
                </ToggleButton>
                <ToggleButton x:Name="GpuTab" Grid.Column="2" Cursor="Hand" Margin="4,0,0,0" Padding="10,6"
                              BorderBrush="#FFFFA95C" Style="{StaticResource MetricTabStyle}" ToolTip="GPU 사용률 보기">
                    <StackPanel>
                        <TextBlock Text="GPU" FontSize="10" FontWeight="SemiBold" Foreground="#FFAAB4C0"/>
                        <TextBlock x:Name="GpuTabValue" Text="--%" Margin="0,1,0,0" FontSize="19" FontWeight="Bold" Foreground="#FFFFB56E"/>
                    </StackPanel>
                </ToggleButton>
            </Grid>

            <Grid Grid.Row="2" Margin="0,5,0,2">
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="Auto"/>
                    <ColumnDefinition Width="*"/>
                </Grid.ColumnDefinitions>
                <TextBlock x:Name="PercentText" Text="--%" FontSize="44" FontWeight="SemiBold"
                           VerticalAlignment="Bottom"/>
                <StackPanel x:Name="GbPanel" Grid.Column="1" Margin="14,0,0,5" VerticalAlignment="Bottom">
                    <TextBlock Text="사용 / 전체" FontSize="9" Foreground="#FF7F8A99"/>
                    <TextBlock x:Name="GbText" Text="-- / -- GB" FontSize="14" FontWeight="SemiBold"/>
                </StackPanel>
            </Grid>

            <Grid x:Name="GraphHost" Grid.Row="3" Margin="0,4,0,10" MinHeight="48" MaxHeight="76" ClipToBounds="True">
                <Border CornerRadius="8" Background="#241C2430"/>
                <Canvas x:Name="GraphCanvas" Margin="7">
                    <Line x:Name="Line25" Stroke="#15FFFFFF" StrokeThickness="1"/>
                    <Line x:Name="Line50" Stroke="#20FFFFFF" StrokeThickness="1"/>
                    <Line x:Name="Line75" Stroke="#15FFFFFF" StrokeThickness="1"/>
                    <Polygon x:Name="GraphFill" Fill="#2D52D6C7"/>
                    <Polyline x:Name="GraphLine" Stroke="#FF52D6C7" StrokeThickness="2.5"
                              StrokeLineJoin="Round" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
                </Canvas>
            </Grid>

            <Border x:Name="ProcessHost" Grid.Row="4" MinHeight="170" Margin="0,0,0,10" Padding="10,8"
                    CornerRadius="8" Background="#241C2430" Visibility="Visible">
                <Grid>
                    <Grid.RowDefinitions>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="*"/>
                        <RowDefinition Height="Auto"/>
                    </Grid.RowDefinitions>
                    <Grid Margin="2,0,6,5">
                        <Grid.ColumnDefinitions>
                            <ColumnDefinition Width="*"/>
                            <ColumnDefinition Width="Auto"/>
                            <ColumnDefinition Width="Auto"/>
                        </Grid.ColumnDefinitions>
                        <TextBlock Text="프로그램" FontSize="12" Foreground="#FF9AA5B3"
                                   ToolTip="프로그램 이름을 클릭하면 개별 프로세스가 펼쳐집니다."/>
                        <Button x:Name="HistoryButton" Grid.Column="1" Content="7일 기록" ToolTip="최근 메모리 기록 보기"
                                Cursor="Hand" Padding="8,2" Margin="0,0,10,0" FontSize="9"
                                Style="{StaticResource QuietButtonStyle}"/>
                        <TextBlock Grid.Column="2" Text="현재 RAM" FontSize="12" Foreground="#FF9AA5B3"
                                   VerticalAlignment="Center"/>
                    </Grid>
                    <ScrollViewer x:Name="ProcessScroller" Grid.Row="1" VerticalScrollBarVisibility="Auto"
                                  HorizontalScrollBarVisibility="Disabled" CanContentScroll="False">
                        <StackPanel x:Name="ProcessList"/>
                    </ScrollViewer>
                    <Border x:Name="DetailHost" Grid.Row="2" Margin="0,8,0,0" Padding="9,7"
                            CornerRadius="6" Background="#3210161D" BorderBrush="#3052D6C7"
                            BorderThickness="1" Visibility="Collapsed">
                        <Grid>
                            <Grid.RowDefinitions>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="Auto"/>
                            </Grid.RowDefinitions>
                            <Grid>
                                <Grid.ColumnDefinitions>
                                    <ColumnDefinition Width="*"/>
                                    <ColumnDefinition Width="Auto"/>
                                </Grid.ColumnDefinitions>
                                <TextBlock x:Name="DetailTitle" FontSize="13" FontWeight="SemiBold"
                                           TextTrimming="CharacterEllipsis"/>
                                <Button x:Name="DetailClose" Grid.Column="1" Content="&#x2715;" ToolTip="상세 정보 닫기"
                                        Cursor="Hand" Padding="5,0" Margin="6,0,0,0" FontSize="10"
                                        Style="{StaticResource QuietButtonStyle}"/>
                            </Grid>
                            <TextBlock x:Name="DetailDescription" Grid.Row="1" Margin="0,3,0,4" FontSize="11"
                                       Foreground="#FFB8C1CC" TextWrapping="Wrap" MaxHeight="54"/>
                            <ScrollViewer Grid.Row="2" MaxHeight="110" VerticalScrollBarVisibility="Auto"
                                          HorizontalScrollBarVisibility="Disabled">
                                <TextBlock x:Name="DetailValues" FontSize="11" Foreground="#FFF0F4F8"
                                           TextWrapping="Wrap"/>
                            </ScrollViewer>
                        </Grid>
                    </Border>
                </Grid>
            </Border>

            <Grid Grid.Row="5">
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="Auto"/>
                    <ColumnDefinition Width="*"/>
                </Grid.ColumnDefinitions>
                <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                    <ToggleButton x:Name="GraphToggle" Content="그래프" IsChecked="True" ToolTip="그래프 표시"
                                  Cursor="Hand" Margin="0,0,4,0" Style="{StaticResource ChipToggleStyle}"/>
                    <ToggleButton x:Name="PercentToggle" Content="%" IsChecked="True" ToolTip="퍼센트 표시"
                                  Cursor="Hand" Margin="0,0,4,0" Style="{StaticResource ChipToggleStyle}"/>
                    <ToggleButton x:Name="GbToggle" Content="용량" IsChecked="True" ToolTip="실제 사용량 표시"
                                  Cursor="Hand" Style="{StaticResource ChipToggleStyle}"/>
                </StackPanel>

                <StackPanel Grid.Column="1" Margin="14,0,0,0" VerticalAlignment="Center">
                    <TextBlock x:Name="OpacityLabel" Text="투명도 94%" FontSize="10" Foreground="#FF9AA5B3" HorizontalAlignment="Center"/>
                    <Slider x:Name="OpacitySlider" Minimum="10" Maximum="100" Value="94"
                            TickFrequency="1" IsSnapToTickEnabled="False" ToolTip="창 전체 투명도 조절 · 더블클릭하면 기본값"/>
                </StackPanel>
            </Grid>
        </Grid>
    </Border>
</Window>
'@

$reader = [System.Xml.XmlNodeReader]::new([xml]$xaml)
$window = [Windows.Markup.XamlReader]::Load($reader)
$iconPath = Join-Path $PSScriptRoot '어디까지올라가는거에요-icon.ico'
if (Test-Path -LiteralPath $iconPath) {
    $window.Icon = [Windows.Media.Imaging.BitmapFrame]::Create([Uri]::new($iconPath))
}

$names = @(
    'RootBorder', 'DragBar', 'MemoryLabel', 'RealtimeLabel', 'ProcessToggle', 'TopToggle', 'CloseButton', 'RamTab', 'CpuTab', 'GpuTab',
    'RamTabValue', 'CpuTabValue', 'GpuTabValue', 'PercentText', 'GbPanel', 'GbText',
    'GraphRow', 'ProcessRow', 'GraphHost', 'GraphCanvas', 'GraphFill', 'GraphLine', 'Line25', 'Line50', 'Line75',
    'ProcessHost', 'ProcessScroller', 'ProcessList', 'DetailHost', 'DetailTitle', 'DetailDescription',
    'DetailValues', 'DetailClose', 'HistoryButton', 'GraphToggle', 'PercentToggle', 'GbToggle', 'OpacityLabel', 'OpacitySlider'
)
foreach ($name in $names) { Set-Variable -Name $name -Value $window.FindName($name) }

$testDataRoot = [Environment]::GetEnvironmentVariable('WHEREWILLITGO_TEST_DATA_ROOT', [EnvironmentVariableTarget]::Process)
$script:appRoot = if ([string]::IsNullOrWhiteSpace($testDataRoot)) {
    Join-Path ([Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData)) 'WhereWillItGo'
} else {
    [IO.Path]::GetFullPath($testDataRoot)
}
$settingsPath = Join-Path $script:appRoot 'settings.json'
$settingsLastGoodPath = Join-Path $script:appRoot 'settings.last-good.json'
$script:metricSamples = @{
    RAM = [System.Collections.Generic.List[double]]::new()
    CPU = [System.Collections.Generic.List[double]]::new()
    GPU = [System.Collections.Generic.List[double]]::new()
}
$script:selectedMetric = 'RAM'
$script:lastSnapshot = $null
$script:lastPercent = 0.0
$script:baseHeight = 300.0
$script:processTick = 0
$script:processHovering = $false
$script:processToolTipOpen = $false
$script:processKnowledgeCache = @{}
$script:processPanelExtra = 260.0
$script:expandedHeight = 540.0
$script:listFontSize = 14.0
$script:childFontSize = 13.0
$script:groupRows = @{}
$script:childRows = @{}
$script:selectedProcessId = 0
$script:expandedGroups = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
$script:lastUsedBytes = 0.0
$script:lastTotalBytes = 0.0
$script:historySampleTick = 0
$script:historyMinute = ''
$script:historySampleCount = 0
$script:historyPercentSum = 0.0
$script:historyMaxPercent = 0.0
$script:historyEndPercent = 0.0
$script:historyEndUsedBytes = 0.0
$script:historyTotalBytes = 0.0
$script:historyCpuSum = 0.0
$script:historyCpuMax = 0.0
$script:historyGpuSum = 0.0
$script:historyGpuMax = 0.0
$script:historyGpuSamples = 0
$script:historyVramSum = 0.0
$script:historyVramMax = 0.0
$script:historyProcessStats = @{}
$script:historyPreviousEnds = @{}
$script:historyLastCleanup = [DateTime]::MinValue
$script:historyWindow = $null
$script:historyPeriod = '1h'
$script:historyRoot = $script:appRoot
$script:historyDir = Join-Path $script:historyRoot 'History'
$script:historyDb = Join-Path $script:historyDir 'system-history.db'
$script:historyMaxDiskBytes = 100MB
$script:windowHandle = [IntPtr]::Zero
$script:currentTopology = ''
$script:usingTemporaryPosition = $false
$script:restoringPosition = $false
$script:userMovedWindow = $false
$script:userSizeMoveActive = $false
$script:windowMessageSource = $null
$script:windowMessageHook = $null
$script:settingsData = $null
$script:lastForeground = [IntPtr]::Zero
$script:lastTopmostCheck = [DateTime]::MinValue
$brushConverter = [Windows.Media.BrushConverter]::new()
$script:accentBrush = $brushConverter.ConvertFromString('#FF52D6C7')
$script:hoverBrush = $brushConverter.ConvertFromString('#25FFFFFF')
$script:childHoverBrush = $brushConverter.ConvertFromString('#182A3642')
$script:transparentBrush = [Windows.Media.Brushes]::Transparent

function Set-AppSize([string]$size) {
    $script:restoringPosition = $true
    switch ($size) {
        'S' { $window.Width = 340; $script:baseHeight = 300; $script:expandedHeight = 430 }
        'L' { $window.Width = 520; $script:baseHeight = 330; $script:expandedHeight = 680 }
        default { $window.Width = 390; $script:baseHeight = 310; $script:expandedHeight = 540 }
    }
    $window.Height = if ($ProcessToggle.IsChecked) { $script:expandedHeight } else { $script:baseHeight }
    Update-ResponsiveTypography
    $script:restoringPosition = $false
    $script:userMovedWindow = $true
    $script:usingTemporaryPosition = $false
    Schedule-SettingsSave
}

function Update-Visibility {
    $GraphHost.Visibility = if ($GraphToggle.IsChecked) { 'Visible' } else { 'Collapsed' }
    $PercentText.Visibility = if ($PercentToggle.IsChecked) { 'Visible' } else { 'Collapsed' }
    $GbPanel.Visibility = if ($GbToggle.IsChecked) { 'Visible' } else { 'Collapsed' }
    Update-ResponsiveRows
}

function Update-ResponsiveRows {
    if ($ProcessToggle.IsChecked) {
        $ProcessRow.Height = [Windows.GridLength]::new(1, [Windows.GridUnitType]::Star)
        $GraphRow.Height = if ($GraphToggle.IsChecked) { [Windows.GridLength]::new(68) } else { [Windows.GridLength]::new(0) }
    } else {
        $ProcessRow.Height = [Windows.GridLength]::new(0)
        $GraphRow.Height = if ($GraphToggle.IsChecked) { [Windows.GridLength]::new(76) } else { [Windows.GridLength]::new(0) }
    }
}

function Update-ResponsiveTypography {
    $wide = $window.ActualWidth -ge 430
    $newListSize = if ($wide) { 15.0 } else { 14.0 }
    $changed = $script:listFontSize -ne $newListSize
    $script:listFontSize = $newListSize
    $script:childFontSize = if ($wide) { 14.0 } else { 13.0 }
    $PercentText.FontSize = if ($wide) { 48 } else { 44 }
    $GbText.FontSize = if ($wide) { 16 } else { 15 }
    $metricTabFontSize = if ($wide) { 21 } else { 19 }
    $RamTabValue.FontSize = $metricTabFontSize
    $CpuTabValue.FontSize = $metricTabFontSize
    $GpuTabValue.FontSize = $metricTabFontSize
    $RealtimeLabel.Visibility = if ($window.ActualWidth -lt 350) { 'Collapsed' } else { 'Visible' }
    if ($window.ActualWidth -lt 350) {
        $ProcessToggle.Padding = [Windows.Thickness]::new(6, 3, 6, 3)
        $ProcessToggle.Margin = [Windows.Thickness]::new(2, 0, 2, 0)
        $TopToggle.Padding = [Windows.Thickness]::new(6, 3, 6, 3)
        $TopToggle.Margin = [Windows.Thickness]::new(2, 0, 2, 0)
        $CloseButton.Padding = [Windows.Thickness]::new(5, 2, 5, 2)
        $CloseButton.Margin = [Windows.Thickness]::new(2, 0, 0, 0)
    } else {
        $ProcessToggle.Padding = [Windows.Thickness]::new(9, 3, 9, 3)
        $ProcessToggle.Margin = [Windows.Thickness]::new(4, 0, 4, 0)
        $TopToggle.Padding = [Windows.Thickness]::new(9, 3, 9, 3)
        $TopToggle.Margin = [Windows.Thickness]::new(4, 0, 4, 0)
        $CloseButton.Padding = [Windows.Thickness]::new(8, 2, 8, 2)
        $CloseButton.Margin = [Windows.Thickness]::new(4, 0, 0, 0)
    }

    if ($changed -and $ProcessToggle.IsChecked) { Update-Processes }
}

function Format-Bytes([double]$bytes) {
    if ($bytes -ge 1GB) { return ('{0:0.0} GB' -f ($bytes / 1GB)) }
    if ($bytes -ge 1MB) { return ('{0:0} MB' -f ($bytes / 1MB)) }
    return ('{0:0} KB' -f ($bytes / 1KB))
}

function Initialize-HistoryStore {
    try {
        if (-not (Test-Path -LiteralPath $script:historyDir)) {
            [void][IO.Directory]::CreateDirectory($script:historyDir)
        }
        try {
            $attributes = [IO.File]::GetAttributes($script:historyDir)
            [IO.File]::SetAttributes($script:historyDir, ($attributes -bor [IO.FileAttributes]::Hidden))
        } catch { }
        Remove-OldHistory
    } catch { }
}

function Get-HistoryFiles {
    if (-not (Test-Path -LiteralPath $script:historyDir)) { return @() }
    return @(Get-ChildItem -LiteralPath $script:historyDir -Filter 'memory-*.jsonl' -File -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime)
}

function Get-HistoryStorageBytes {
    $files = @(Get-HistoryFiles)
    if ($files.Count -eq 0) { return 0.0 }
    return [double](($files | Measure-Object Length -Sum).Sum)
}

function Remove-OldHistory {
    try {
        $expectedRoot = [IO.Path]::GetFullPath($script:historyRoot)
        $resolvedHistory = [IO.Path]::GetFullPath($script:historyDir)
        if (-not $resolvedHistory.StartsWith($expectedRoot, [StringComparison]::OrdinalIgnoreCase)) { return }

        $cutoff = [DateTime]::Now.AddDays(-7)
        foreach ($file in @(Get-HistoryFiles)) {
            if ($file.LastWriteTime -lt $cutoff) {
                Remove-Item -LiteralPath $file.FullName -Force -ErrorAction SilentlyContinue
            }
        }

        $files = @(Get-HistoryFiles)
        $totalBytes = [double](if ($files.Count -gt 0) { ($files | Measure-Object Length -Sum).Sum } else { 0 })
        foreach ($file in $files) {
            if ($totalBytes -le $script:historyMaxDiskBytes -or $files.Count -le 1) { break }
            $length = [double]$file.Length
            Remove-Item -LiteralPath $file.FullName -Force -ErrorAction SilentlyContinue
            if (-not (Test-Path -LiteralPath $file.FullName)) { $totalBytes -= $length }
        }
        $script:historyLastCleanup = [DateTime]::Now
    } catch { }
}

function Reset-HistoryBucket([string]$minuteKey) {
    $script:historyMinute = $minuteKey
    $script:historySampleCount = 0
    $script:historyPercentSum = 0.0
    $script:historyMaxPercent = 0.0
    $script:historyEndPercent = 0.0
    $script:historyEndUsedBytes = 0.0
    $script:historyTotalBytes = 0.0
    $script:historyProcessStats = @{}
}

function Write-HistoryBucket {
    if ([string]::IsNullOrWhiteSpace($script:historyMinute) -or $script:historySampleCount -le 0) { return }
    try {
        if (-not (Test-Path -LiteralPath $script:historyDir)) { [void][IO.Directory]::CreateDirectory($script:historyDir) }

        $processes = @($script:historyProcessStats.Values | Sort-Object MaxMB -Descending | Select-Object -First 20 | ForEach-Object {
            [ordered]@{
                n = [string]$_.Name
                c = [int]$_.EndCount
                a = [Math]::Round([double]$_.SumMB / [Math]::Max(1, $script:historySampleCount), 1)
                m = [Math]::Round([double]$_.MaxMB, 1)
                e = [Math]::Round([double]$_.EndMB, 1)
            }
        })

        $reasons = [System.Collections.Generic.List[string]]::new()
        if ($script:historyMaxPercent -ge 85) {
            $reasons.Add(('전체 RAM {0:0}% 도달' -f $script:historyMaxPercent))
        }
        foreach ($process in $processes) {
            $previous = 0.0
            if ($script:historyPreviousEnds.ContainsKey([string]$process.n)) {
                $previous = [double]$script:historyPreviousEnds[[string]$process.n]
            }
            $growth = [double]$process.m - $previous
            if ($previous -gt 0 -and $growth -ge 2048) {
                $reasons.Add(('{0} 약 {1:0.0} GB 급증' -f $process.n, ($growth / 1024)))
                break
            }
        }

        $record = [ordered]@{
            t = $script:historyMinute
            a = [Math]::Round($script:historyPercentSum / $script:historySampleCount, 1)
            m = [Math]::Round($script:historyMaxPercent, 1)
            e = [Math]::Round($script:historyEndPercent, 1)
            u = [Math]::Round($script:historyEndUsedBytes / 1MB, 0)
            g = [Math]::Round($script:historyTotalBytes / 1MB, 0)
            r = ($reasons -join ', ')
            p = $processes
        }
        $json = $record | ConvertTo-Json -Compress -Depth 5
        $fileDate = $script:historyMinute.Substring(0, 10)
        $historyFile = Join-Path $script:historyDir ("memory-$fileDate.jsonl")
        [IO.File]::AppendAllText($historyFile, ($json + [Environment]::NewLine), [Text.UTF8Encoding]::new($false))

        $script:historyPreviousEnds = @{}
        foreach ($process in $processes) { $script:historyPreviousEnds[[string]$process.n] = [double]$process.e }
        if (([DateTime]::Now - $script:historyLastCleanup).TotalHours -ge 6) { Remove-OldHistory }
    } catch { }
}

function Add-HistorySample([double]$percent, [double]$usedBytes, [double]$totalBytes, $groups) {
    $minuteKey = [DateTime]::Now.ToString('yyyy-MM-ddTHH:mm')
    if ([string]::IsNullOrWhiteSpace($script:historyMinute)) {
        Reset-HistoryBucket $minuteKey
    } elseif ($script:historyMinute -ne $minuteKey) {
        Write-HistoryBucket
        Reset-HistoryBucket $minuteKey
    }

    $script:historySampleCount++
    $script:historyPercentSum += $percent
    $script:historyMaxPercent = [Math]::Max($script:historyMaxPercent, $percent)
    $script:historyEndPercent = $percent
    $script:historyEndUsedBytes = $usedBytes
    $script:historyTotalBytes = $totalBytes

    foreach ($group in @($groups | Select-Object -First 20)) {
        $name = [string]$group.Name
        $megabytes = [double]$group.Bytes / 1MB
        if (-not $script:historyProcessStats.ContainsKey($name)) {
            $script:historyProcessStats[$name] = [pscustomobject]@{
                Name = $name; SumMB = 0.0; MaxMB = 0.0; EndMB = 0.0; EndCount = 0
            }
        }
        $stat = $script:historyProcessStats[$name]
        $stat.SumMB += $megabytes
        $stat.MaxMB = [Math]::Max([double]$stat.MaxMB, $megabytes)
        $stat.EndMB = $megabytes
        $stat.EndCount = [int]$group.Count
    }
}

function Get-ProcessGroups {
    $groups = @{}
    foreach ($process in Get-Process -ErrorAction SilentlyContinue) {
        try {
            $name = [string]$process.ProcessName
            $bytes = [double]$process.WorkingSet64
            if ([string]::IsNullOrWhiteSpace($name) -or $bytes -le 0) { continue }
            $privateBytes = 0.0
            try { $privateBytes = [double]$process.PrivateMemorySize64 } catch { }
            $info = [pscustomobject]@{
                Name = $name
                Id = [int]$process.Id
                Bytes = $bytes
                PrivateBytes = $privateBytes
            }
            if (-not $groups.ContainsKey($name)) {
                $groups[$name] = [System.Collections.Generic.List[object]]::new()
            }
            $groups[$name].Add($info)
        } catch { }
    }

    $items = @($groups.Keys | ForEach-Object {
        $groupName = [string]$_
        $processes = @($groups[$groupName] | Sort-Object Bytes -Descending)
        [pscustomobject]@{
            Name = $groupName
            Count = $processes.Count
            Bytes = [double](($processes | Measure-Object Bytes -Sum).Sum)
            Processes = $processes
        }
    } | Sort-Object Bytes -Descending)
    return $items
}

# Windows 10/11에 기본 포함된 winsqlite3.dll을 사용한다. 외부 DLL이나 설치가 필요 없다.
function ConvertTo-SqlText([string]$value) {
    if ($null -eq $value) { return 'NULL' }
    return "'" + $value.Replace("'", "''") + "'"
}

function Invoke-HistorySql([string]$sql) {
    [RamPeekSqlite]::Execute($script:historyDb, $sql)
}

function Initialize-HistoryStore {
    try {
        if (-not (Test-Path -LiteralPath $script:historyDir)) {
            [void][IO.Directory]::CreateDirectory($script:historyDir)
        }
        try {
            $attributes = [IO.File]::GetAttributes($script:historyDir)
            [IO.File]::SetAttributes($script:historyDir, ($attributes -bor [IO.FileAttributes]::Hidden))
        } catch { }

        $schema = @"
PRAGMA journal_mode=WAL;
PRAGMA synchronous=NORMAL;
PRAGMA busy_timeout=2000;
CREATE TABLE IF NOT EXISTS system_samples (
    ts INTEGER PRIMARY KEY,
    minute TEXT NOT NULL,
    ram_avg REAL, ram_max REAL, ram_end REAL, ram_used_mb REAL, ram_total_mb REAL,
    cpu_avg REAL, cpu_max REAL,
    gpu_avg REAL, gpu_max REAL, vram_avg_mb REAL, vram_max_mb REAL,
    reasons TEXT NOT NULL DEFAULT ''
);
CREATE TABLE IF NOT EXISTS process_samples (
    ts INTEGER NOT NULL,
    name TEXT NOT NULL COLLATE NOCASE,
    process_count INTEGER,
    working_avg_mb REAL, working_max_mb REAL, working_end_mb REAL,
    private_avg_mb REAL, private_max_mb REAL, private_end_mb REAL,
    PRIMARY KEY (ts, name)
);
CREATE INDEX IF NOT EXISTS ix_process_name_ts ON process_samples(name, ts);
"@
        Invoke-HistorySql $schema
        $check = [RamPeekSqlite]::Query($script:historyDb, 'PRAGMA quick_check;')
        if ($check.Count -eq 0 -or $check[0].Values.Values -notcontains 'ok') { throw '기록 DB 무결성 검사 실패' }
        Remove-OldHistory
    } catch {
        try {
            if (Test-Path -LiteralPath $script:historyDb) {
                $safeName = 'system-history-corrupt-{0:yyyyMMdd-HHmmss}.db' -f [DateTime]::Now
                [IO.File]::Move($script:historyDb, (Join-Path $script:historyDir $safeName))
            }
            Invoke-HistorySql $schema
        } catch { }
    }
}

function Get-HistoryStorageBytes {
    $total = 0.0
    foreach ($path in @($script:historyDb, "$($script:historyDb)-wal", "$($script:historyDb)-shm")) {
        try { if (Test-Path -LiteralPath $path) { $total += [double](Get-Item -LiteralPath $path).Length } } catch { }
    }
    foreach ($file in @(Get-HistoryFiles)) { $total += [double]$file.Length }
    return $total
}

function Remove-OldHistory {
    try {
        $expectedRoot = [IO.Path]::GetFullPath($script:historyRoot)
        $resolvedHistory = [IO.Path]::GetFullPath($script:historyDir)
        if (-not $resolvedHistory.StartsWith($expectedRoot, [StringComparison]::OrdinalIgnoreCase)) { return }

        $cutoff = [DateTimeOffset]::new([DateTime]::Now.AddDays(-7)).ToUnixTimeSeconds()
        Invoke-HistorySql ("BEGIN; DELETE FROM process_samples WHERE ts < {0}; DELETE FROM system_samples WHERE ts < {0}; COMMIT; PRAGMA wal_checkpoint(PASSIVE);" -f $cutoff)
        foreach ($file in @(Get-HistoryFiles)) {
            if ($file.LastWriteTime -lt [DateTime]::Now.AddDays(-7)) {
                Remove-Item -LiteralPath $file.FullName -Force -ErrorAction SilentlyContinue
            }
        }

        if ((Get-HistoryStorageBytes) -gt $script:historyMaxDiskBytes) {
            for ($attempt = 0; $attempt -lt 8 -and (Get-HistoryStorageBytes) -gt $script:historyMaxDiskBytes; $attempt++) {
                Invoke-HistorySql 'BEGIN; DELETE FROM process_samples WHERE ts IN (SELECT ts FROM system_samples ORDER BY ts LIMIT 1440); DELETE FROM system_samples WHERE ts IN (SELECT ts FROM system_samples ORDER BY ts LIMIT 1440); COMMIT;'
            }
            Invoke-HistorySql 'PRAGMA wal_checkpoint(TRUNCATE); VACUUM;'
        }
        $script:historyLastCleanup = [DateTime]::Now
    } catch { }
}

function Reset-HistoryBucket([string]$minuteKey) {
    $script:historyMinute = $minuteKey
    $script:historySampleCount = 0
    $script:historyPercentSum = 0.0
    $script:historyMaxPercent = 0.0
    $script:historyEndPercent = 0.0
    $script:historyEndUsedBytes = 0.0
    $script:historyTotalBytes = 0.0
    $script:historyCpuSum = 0.0
    $script:historyCpuMax = 0.0
    $script:historyCpuSamples = 0
    $script:historyGpuSum = 0.0
    $script:historyGpuMax = 0.0
    $script:historyGpuSamples = 0
    $script:historyVramSum = 0.0
    $script:historyVramMax = 0.0
    $script:historyProcessStats = @{}
}

function Test-MemoryLeakSuspicion([string]$name, [double]$privateEndMb, [double]$workingEndMb) {
    try {
        $current = if ($privateEndMb -gt 0) { $privateEndMb } else { $workingEndMb }
        if ($current -lt 512) { return $false }
        $cutoff = [DateTimeOffset]::new([DateTime]::Now.AddMinutes(-90)).ToUnixTimeSeconds()
        $quoted = ConvertTo-SqlText $name
        $rows = @([RamPeekSqlite]::Query($script:historyDb,
            "SELECT private_end_mb, working_end_mb FROM process_samples WHERE name=$quoted AND ts >= $cutoff ORDER BY ts;"))
        if ($rows.Count -lt 30) { return $false }
        $values = [System.Collections.Generic.List[double]]::new()
        foreach ($row in $rows) {
            $private = 0.0; $working = 0.0
            [void][double]::TryParse($row.Values['private_end_mb'], [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$private)
            [void][double]::TryParse($row.Values['working_end_mb'], [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$working)
            $values.Add($(if ($private -gt 0) { $private } else { $working }))
        }
        $values.Add($current)
        $growth = $values[$values.Count - 1] - $values[0]
        if ($growth -lt 512 -or $values[$values.Count - 1] -lt ($values[0] * 1.25)) { return $false }
        $rising = 0; $checks = 0
        for ($i = 5; $i -lt $values.Count; $i += 5) {
            $checks++
            if ($values[$i] -ge ($values[$i - 5] - 32)) { $rising++ }
        }
        $peak = ($values | Measure-Object -Maximum).Maximum
        return ($checks -ge 5 -and ($rising / [double]$checks) -ge 0.7 -and $current -ge ($peak * 0.8))
    } catch { return $false }
}

function Write-HistoryBucket {
    if ([string]::IsNullOrWhiteSpace($script:historyMinute) -or $script:historySampleCount -le 0) { return }
    try {
        $processes = @($script:historyProcessStats.Values | Sort-Object PrivateMaxMB,MaxMB -Descending | Select-Object -First 30)
        $reasons = [System.Collections.Generic.List[string]]::new()
        if ($script:historyMaxPercent -ge 85) { $reasons.Add(('전체 RAM {0:0}% 도달' -f $script:historyMaxPercent)) }
        foreach ($process in $processes) {
            $previous = 0.0
            if ($script:historyPreviousEnds.ContainsKey([string]$process.Name)) { $previous = [double]$script:historyPreviousEnds[[string]$process.Name] }
            $growth = [double]$process.MaxMB - $previous
            if ($previous -gt 0 -and $growth -ge 2048) { $reasons.Add(('{0} 약 {1:0.0} GB 급증' -f $process.Name, ($growth / 1024))); break }
        }
        foreach ($process in @($processes | Select-Object -First 8)) {
            if (Test-MemoryLeakSuspicion $process.Name $process.PrivateEndMB $process.EndMB) {
                $reasons.Add(('{0} 메모리 누수 의심' -f $process.Name))
            }
        }

        $minuteTime = [DateTime]::ParseExact($script:historyMinute, 'yyyy-MM-ddTHH:mm', [Globalization.CultureInfo]::InvariantCulture)
        $timestamp = [DateTimeOffset]::new($minuteTime).ToUnixTimeSeconds()
        $invariant = [Globalization.CultureInfo]::InvariantCulture
        $ramAvg = ($script:historyPercentSum / $script:historySampleCount).ToString('0.###', $invariant)
        $ramMax = $script:historyMaxPercent.ToString('0.###', $invariant)
        $ramEnd = $script:historyEndPercent.ToString('0.###', $invariant)
        $usedMb = ($script:historyEndUsedBytes / 1MB).ToString('0.###', $invariant)
        $totalMb = ($script:historyTotalBytes / 1MB).ToString('0.###', $invariant)
        $cpuAvg = $(if ($script:historyCpuSamples -gt 0) { ($script:historyCpuSum / $script:historyCpuSamples).ToString('0.###', $invariant) } else { 'NULL' })
        $cpuMax = $(if ($script:historyCpuSamples -gt 0) { $script:historyCpuMax.ToString('0.###', $invariant) } else { 'NULL' })
        $gpuAvg = $(if ($script:historyGpuSamples -gt 0) { ($script:historyGpuSum / $script:historyGpuSamples).ToString('0.###', $invariant) } else { 'NULL' })
        $gpuMax = $(if ($script:historyGpuSamples -gt 0) { $script:historyGpuMax.ToString('0.###', $invariant) } else { 'NULL' })
        $vramAvg = $(if ($script:historyGpuSamples -gt 0) { ($script:historyVramSum / $script:historyGpuSamples / 1MB).ToString('0.###', $invariant) } else { 'NULL' })
        $vramMax = $(if ($script:historyGpuSamples -gt 0) { ($script:historyVramMax / 1MB).ToString('0.###', $invariant) } else { 'NULL' })
        $reasonSql = ConvertTo-SqlText ($reasons -join ', ')
        $minuteSql = ConvertTo-SqlText $script:historyMinute
        $commands = [Text.StringBuilder]::new()
        [void]$commands.AppendLine('BEGIN;')
        [void]$commands.AppendLine("INSERT OR REPLACE INTO system_samples VALUES($timestamp,$minuteSql,$ramAvg,$ramMax,$ramEnd,$usedMb,$totalMb,$cpuAvg,$cpuMax,$gpuAvg,$gpuMax,$vramAvg,$vramMax,$reasonSql);")
        foreach ($process in $processes) {
            $nameSql = ConvertTo-SqlText ([string]$process.Name)
            $wAvg = ($process.SumMB / [Math]::Max(1,$script:historySampleCount)).ToString('0.###',$invariant)
            $wMax = $process.MaxMB.ToString('0.###',$invariant); $wEnd = $process.EndMB.ToString('0.###',$invariant)
            $pAvg = ($process.PrivateSumMB / [Math]::Max(1,$script:historySampleCount)).ToString('0.###',$invariant)
            $pMax = $process.PrivateMaxMB.ToString('0.###',$invariant); $pEnd = $process.PrivateEndMB.ToString('0.###',$invariant)
            [void]$commands.AppendLine("INSERT OR REPLACE INTO process_samples VALUES($timestamp,$nameSql,$($process.EndCount),$wAvg,$wMax,$wEnd,$pAvg,$pMax,$pEnd);")
        }
        [void]$commands.AppendLine('COMMIT;')
        Invoke-HistorySql $commands.ToString()

        $script:historyPreviousEnds = @{}
        foreach ($process in $processes) { $script:historyPreviousEnds[[string]$process.Name] = [double]$process.EndMB }
        if (([DateTime]::Now - $script:historyLastCleanup).TotalHours -ge 24) { Remove-OldHistory }
    } catch { }
}

function Add-HistorySample($snapshot, $groups, [DateTime]$sampleTime = [DateTime]::Now) {
    if ($null -eq $snapshot) { return }
    $minuteKey = $sampleTime.ToString('yyyy-MM-ddTHH:mm')
    if ([string]::IsNullOrWhiteSpace($script:historyMinute)) { Reset-HistoryBucket $minuteKey }
    elseif ($script:historyMinute -ne $minuteKey) { Write-HistoryBucket; Reset-HistoryBucket $minuteKey }

    $script:historySampleCount++
    $script:historyPercentSum += [double]$snapshot.RamPercent
    $script:historyMaxPercent = [Math]::Max($script:historyMaxPercent, [double]$snapshot.RamPercent)
    $script:historyEndPercent = [double]$snapshot.RamPercent
    $script:historyEndUsedBytes = [double]$snapshot.RamUsed
    $script:historyTotalBytes = [double]$snapshot.RamTotal
    if ($snapshot.CpuAvailable) {
        $script:historyCpuSamples++; $script:historyCpuSum += [double]$snapshot.CpuPercent
        $script:historyCpuMax = [Math]::Max($script:historyCpuMax, [double]$snapshot.CpuPercent)
    }
    if ($snapshot.GpuAvailable) {
        $script:historyGpuSamples++; $script:historyGpuSum += [double]$snapshot.GpuPercent
        $script:historyGpuMax = [Math]::Max($script:historyGpuMax, [double]$snapshot.GpuPercent)
        $script:historyVramSum += [double]$snapshot.VramUsed
        $script:historyVramMax = [Math]::Max($script:historyVramMax, [double]$snapshot.VramUsed)
    }

    foreach ($group in @($groups | Select-Object -First 30)) {
        $name = [string]$group.Name; $workingMb = [double]$group.Bytes / 1MB; $privateMb = [double]$group.PrivateBytes / 1MB
        if (-not $script:historyProcessStats.ContainsKey($name)) {
            $script:historyProcessStats[$name] = [pscustomobject]@{ Name=$name; SumMB=0.0; MaxMB=0.0; EndMB=0.0; PrivateSumMB=0.0; PrivateMaxMB=0.0; PrivateEndMB=0.0; EndCount=0 }
        }
        $stat = $script:historyProcessStats[$name]
        $stat.SumMB += $workingMb; $stat.MaxMB = [Math]::Max($stat.MaxMB,$workingMb); $stat.EndMB = $workingMb
        $stat.PrivateSumMB += $privateMb; $stat.PrivateMaxMB = [Math]::Max($stat.PrivateMaxMB,$privateMb); $stat.PrivateEndMB = $privateMb
        $stat.EndCount = [int]$group.Count
    }
}

function Get-ProcessGroups {
    $snapshot = [RamPeekSystemWorker]::GetSnapshot()
    if ($null -eq $snapshot -or $null -eq $snapshot.Processes) { return @() }
    $groups = @{}
    foreach ($process in $snapshot.Processes) {
        try {
            $name = [string]$process.Name
            if ([string]::IsNullOrWhiteSpace($name) -or $process.WorkingSet -le 0) { continue }
            $info = [pscustomobject]@{ Name=$name; Id=[int]$process.Id; Bytes=[double]$process.WorkingSet; PrivateBytes=[double]$process.PrivateBytes; Path=[string]$process.Path }
            if (-not $groups.ContainsKey($name)) { $groups[$name] = [System.Collections.Generic.List[object]]::new() }
            $groups[$name].Add($info)
        } catch { }
    }
    return @($groups.Keys | ForEach-Object {
        $name = [string]$_; $processes = @($groups[$name] | Sort-Object Bytes -Descending)
        [pscustomobject]@{
            Name=$name; Count=$processes.Count
            Bytes=[double](($processes | Measure-Object Bytes -Sum).Sum)
            PrivateBytes=[double](($processes | Measure-Object PrivateBytes -Sum).Sum)
            Processes=$processes
        }
    } | Sort-Object Bytes -Descending)
}

function Get-HistoryRecords([DateTime]$cutoff) {
    $records = [System.Collections.Generic.List[object]]::new()
    $seen = @{}
    try {
        $cutoffUnix = [DateTimeOffset]::new($cutoff).ToUnixTimeSeconds()
        $rows = @([RamPeekSqlite]::Query($script:historyDb, "SELECT * FROM system_samples WHERE ts >= $cutoffUnix ORDER BY ts;"))
        foreach ($row in $rows) {
            $v = $row.Values
            $timestamp = [long]$v['ts']
            $recordedAt = [DateTimeOffset]::FromUnixTimeSeconds($timestamp).LocalDateTime
            $record = [pscustomobject]@{
                t=$v['minute']; RecordedAt=$recordedAt; Source='db'; UnixTs=$timestamp
                a=[double]$v['ram_avg']; m=[double]$v['ram_max']; e=[double]$v['ram_end']
                u=[double]$v['ram_used_mb']; g=[double]$v['ram_total_mb']
                ca=$v['cpu_avg']; cm=$v['cpu_max']; ga=$v['gpu_avg']; gm=$v['gpu_max']
                va=$v['vram_avg_mb']; vm=$v['vram_max_mb']; r=$v['reasons']; p=@()
            }
            $records.Add($record); $seen[[string]$record.t] = $true
        }
    } catch { }

    # 이전 버전의 JSONL 기록도 7일 동안 계속 읽어 사용자의 기존 기록을 보존한다.
    foreach ($file in @(Get-HistoryFiles)) {
        try {
            foreach ($line in [IO.File]::ReadLines($file.FullName, [Text.Encoding]::UTF8)) {
                if ([string]::IsNullOrWhiteSpace($line)) { continue }
                try {
                    $record = $line | ConvertFrom-Json
                    $time = [DateTime]::ParseExact([string]$record.t, 'yyyy-MM-ddTHH:mm', [Globalization.CultureInfo]::InvariantCulture)
                    if ($time -ge $cutoff -and -not $seen.ContainsKey([string]$record.t)) {
                        $record | Add-Member -NotePropertyName RecordedAt -NotePropertyValue $time -Force
                        $record | Add-Member -NotePropertyName Source -NotePropertyValue 'legacy' -Force
                        $records.Add($record)
                    }
                } catch { }
            }
        } catch { }
    }
    return $records.ToArray()
}

function Populate-HistoryProcesses($records) {
    $dbRecords = @($records | Where-Object { $_.Source -eq 'db' -and $null -ne $_.UnixTs })
    if ($dbRecords.Count -eq 0) { return }
    $timestamps = @($dbRecords | ForEach-Object { [long]$_.UnixTs } | Sort-Object -Unique)
    if ($timestamps.Count -eq 0) { return }

    # 화면에 실제로 표시할 최대 100개 시점만 한 번에 읽는다.
    # 7일치 모든 분에 대해 쿼리를 반복하지 않아 기록이 쌓여도 창이 멈추지 않는다.
    $processMap = @{}
    try {
        $rows = @([RamPeekSqlite]::Query($script:historyDb,
            ('SELECT * FROM process_samples WHERE ts IN ({0}) ORDER BY ts, working_max_mb DESC;' -f ($timestamps -join ','))))
        foreach ($row in $rows) {
            $v = $row.Values
            $key = [string]$v['ts']
            if (-not $processMap.ContainsKey($key)) { $processMap[$key] = [System.Collections.Generic.List[object]]::new() }
            if ($processMap[$key].Count -lt 30) {
                $processMap[$key].Add([pscustomobject]@{
                    n=$v['name']; c=[int]$v['process_count']
                    a=[double]::Parse($v['working_avg_mb'],[Globalization.CultureInfo]::InvariantCulture)
                    m=[double]::Parse($v['working_max_mb'],[Globalization.CultureInfo]::InvariantCulture)
                    e=[double]::Parse($v['working_end_mb'],[Globalization.CultureInfo]::InvariantCulture)
                    pa=[double]::Parse($v['private_avg_mb'],[Globalization.CultureInfo]::InvariantCulture)
                    pm=[double]::Parse($v['private_max_mb'],[Globalization.CultureInfo]::InvariantCulture)
                    pe=[double]::Parse($v['private_end_mb'],[Globalization.CultureInfo]::InvariantCulture)
                })
            }
        }
    } catch { return }

    foreach ($record in $dbRecords) {
        $key = [string]$record.UnixTs
        $record.p = if ($processMap.ContainsKey($key)) { $processMap[$key].ToArray() } else { @() }
    }
}

function Set-HistoryDetail($record) {
    if ($null -eq $record -or $null -eq $script:historyDetailText) { return }
    $lines = [System.Collections.Generic.List[string]]::new()
    $lines.Add(('{0:yyyy-MM-dd HH:mm}' -f $record.RecordedAt))
    $lines.Add(('전체 RAM  평균 {0:0.0}% · 최고 {1:0.0}% · 마지막 {2:0.0}%' -f $record.a, $record.m, $record.e))
    $lines.Add(('마지막 사용량  {0} / {1}' -f (Format-Bytes ([double]$record.u * 1MB)), (Format-Bytes ([double]$record.g * 1MB))))
    if (-not [string]::IsNullOrWhiteSpace([string]$record.ca)) {
        $lines.Add(('CPU  평균 {0:0.0}% · 최고 {1:0.0}%' -f [double]$record.ca, [double]$record.cm))
    }
    if (-not [string]::IsNullOrWhiteSpace([string]$record.ga)) {
        $gpuLine = 'GPU  평균 {0:0.0}% · 최고 {1:0.0}%' -f [double]$record.ga, [double]$record.gm
        if (-not [string]::IsNullOrWhiteSpace([string]$record.va)) {
            $gpuLine += ' · VRAM 평균 {0} · 최고 {1}' -f (Format-Bytes ([double]$record.va * 1MB)), (Format-Bytes ([double]$record.vm * 1MB))
        }
        $lines.Add($gpuLine)
    }
    if (-not [string]::IsNullOrWhiteSpace([string]$record.r)) {
        $lines.Add(('주의 신호  {0}' -f $record.r))
    }
    $lines.Add('')
    $lines.Add('당시 RAM을 많이 사용한 프로그램')
    foreach ($process in @($record.p | Sort-Object m -Descending | Select-Object -First 12)) {
        $lines.Add(('{0} ({1}개)  평균 {2} · 최고 {3} · 마지막 {4}' -f
            $process.n, $process.c,
            (Format-Bytes ([double]$process.a * 1MB)),
            (Format-Bytes ([double]$process.m * 1MB)),
            (Format-Bytes ([double]$process.e * 1MB))))
        if ($null -ne $process.pe -and [double]$process.pe -gt 0) {
            $lines.Add(('  개인 메모리 마지막 {0}' -f (Format-Bytes ([double]$process.pe * 1MB))))
        }
    }
    $script:historyDetailText.Text = $lines -join [Environment]::NewLine
}

function Update-HistoryGraph {
    if ($null -eq $script:historyGraphCanvas -or $null -eq $script:historyGraphRecords) { return }
    $canvas = $script:historyGraphCanvas
    $canvas.Children.Clear()
    $width = [Math]::Max(1, $canvas.ActualWidth)
    $height = [Math]::Max(1, $canvas.ActualHeight)

    foreach ($level in @(70, 85)) {
        $line = [Windows.Shapes.Line]::new()
        $line.X1 = 0; $line.X2 = $width
        $line.Y1 = $height * (1 - ($level / 100.0)); $line.Y2 = $line.Y1
        $line.Stroke = $brushConverter.ConvertFromString($(if ($level -eq 85) { '#45FF6B6B' } else { '#35FFC857' }))
        $line.StrokeThickness = 1
        $dashPattern = [Windows.Media.DoubleCollection]::new()
        $dashPattern.Add(4.0)
        $dashPattern.Add(4.0)
        $line.StrokeDashArray = $dashPattern
        [void]$canvas.Children.Add($line)
    }

    $records = @($script:historyGraphRecords)
    if ($records.Count -eq 0) { return }
    $maxPoints = 360
    $step = [Math]::Max(1, [int][Math]::Ceiling($records.Count / [double]$maxPoints))
    $points = [System.Collections.Generic.List[double]]::new()
    for ($start = 0; $start -lt $records.Count; $start += $step) {
        $end = [Math]::Min($records.Count - 1, $start + $step - 1)
        $maximum = 0.0
        for ($index = $start; $index -le $end; $index++) { $maximum = [Math]::Max($maximum, [double]$records[$index].m) }
        $points.Add($maximum)
    }

    $polyline = [Windows.Shapes.Polyline]::new()
    $polyline.Stroke = $script:accentBrush
    $polyline.StrokeThickness = 2.5
    $polyline.StrokeLineJoin = [Windows.Media.PenLineJoin]::Round
    $pointCollection = [Windows.Media.PointCollection]::new()
    for ($index = 0; $index -lt $points.Count; $index++) {
        $x = if ($points.Count -le 1) { 0 } else { $width * $index / ($points.Count - 1) }
        $y = $height * (1 - ([Math]::Min(100, $points[$index]) / 100.0))
        $pointCollection.Add([Windows.Point]::new($x, $y))
    }
    if ($points.Count -eq 1) { $pointCollection.Add([Windows.Point]::new($width, $pointCollection[0].Y)) }
    $polyline.Points = $pointCollection
    [void]$canvas.Children.Add($polyline)
}

function Refresh-HistoryWindow([string]$period) {
    if ($null -eq $script:historyWindow) { return }
    $script:historyPeriod = $period
    $now = [DateTime]::Now
    $cutoff = switch ($period) {
        'today' { $now.Date }
        '7d' { $now.AddDays(-7) }
        default { $now.AddHours(-1) }
    }
    $records = @(Get-HistoryRecords $cutoff | Sort-Object RecordedAt)
    $script:historyGraphRecords = $records
    Update-HistoryGraph

    $storageBytes = Get-HistoryStorageBytes
    if ($records.Count -eq 0) {
        $script:historySummaryText.Text = ('아직 표시할 기록이 없습니다. 첫 기록은 실행 후 약 1분 뒤 저장됩니다. · 저장공간 {0}' -f (Format-Bytes $storageBytes))
    } else {
        $highest = @($records | Sort-Object m -Descending | Select-Object -First 1)[0]
        $script:historySummaryText.Text = ('{0}분 기록 · 최고 {1:0.0}% · 저장공간 {2} / 최대 100 MB' -f
            $records.Count, $highest.m, (Format-Bytes $storageBytes))
    }

    $script:historyList.Items.Clear()
    $candidates = @($records | Sort-Object @{ Expression = { if ([string]::IsNullOrWhiteSpace([string]$_.r)) { 0 } else { 1 } }; Descending = $true },
        @{ Expression = { [double]$_.m }; Descending = $true }, RecordedAt -Descending | Select-Object -First 100)
    Populate-HistoryProcesses $candidates
    foreach ($record in $candidates) {
        $top = @($record.p | Sort-Object m -Descending | Select-Object -First 1)
        $topText = if ($top.Count -gt 0) { '{0} {1}' -f $top[0].n, (Format-Bytes ([double]$top[0].m * 1MB)) } else { '프로그램 정보 없음' }
        $prefix = if ([string]::IsNullOrWhiteSpace([string]$record.r)) { '  ' } else { '● ' }
        $item = [Windows.Controls.ListBoxItem]::new()
        $item.Content = ('{0}{1:MM/dd HH:mm}   전체 {2,5:0.0}%   {3}' -f $prefix, $record.RecordedAt, $record.m, $topText)
        $item.Tag = $record
        $item.Padding = [Windows.Thickness]::new(5, 4, 5, 4)
        if (-not [string]::IsNullOrWhiteSpace([string]$record.r)) { $item.Foreground = $brushConverter.ConvertFromString('#FFFFC857') }
        [void]$script:historyList.Items.Add($item)
    }

    if ($script:historyList.Items.Count -gt 0) {
        $script:historyList.SelectedIndex = 0
    } else {
        $script:historyDetailText.Text = "선택한 기간에 저장된 기록이 없습니다.`n프로그램을 켜 둔 동안 자동으로 기록합니다."
    }
}

function Show-HistoryWindow {
    if ($null -ne $script:historyWindow -and $script:historyWindow.IsVisible) {
        $script:historyWindow.Activate()
        return
    }

    $historyXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="7일 메모리 기록" Width="720" Height="570" MinWidth="540" MinHeight="430"
        WindowStartupLocation="CenterOwner" Background="#FF11141A" Foreground="#FFF7FAFC"
        FontFamily="Segoe UI Variable Text, Segoe UI" ResizeMode="CanResizeWithGrip">
    <Grid Margin="16">
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="150"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>
        <Grid>
            <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
            <StackPanel>
                <TextBlock Text="메모리 블랙박스" FontSize="20" FontWeight="SemiBold"/>
                <TextBlock Text="평상시는 1분 요약, RAM 급증은 주의 신호로 표시합니다." FontSize="11" Foreground="#FF9AA5B3" Margin="0,3,0,0"/>
            </StackPanel>
            <StackPanel Grid.Column="1" Orientation="Horizontal" VerticalAlignment="Center">
                <Button x:Name="HourButton" Content="1시간" Padding="10,5" Margin="0,0,5,0"/>
                <Button x:Name="TodayButton" Content="오늘" Padding="10,5" Margin="0,0,5,0"/>
                <Button x:Name="WeekButton" Content="7일" Padding="10,5"/>
            </StackPanel>
        </Grid>
        <TextBlock x:Name="HistorySummaryText" Grid.Row="1" Margin="0,12,0,8" FontSize="12" Foreground="#FFB8C1CC"/>
        <Border Grid.Row="2" CornerRadius="8" Background="#241C2430" Padding="8">
            <Canvas x:Name="HistoryGraphCanvas" ClipToBounds="True"/>
        </Border>
        <Grid Grid.Row="3" Margin="0,10,0,10">
            <Grid.ColumnDefinitions><ColumnDefinition Width="0.9*"/><ColumnDefinition Width="12"/><ColumnDefinition Width="1.1*"/></Grid.ColumnDefinitions>
            <Border CornerRadius="8" Background="#241C2430" Padding="6">
                <Grid>
                    <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
                    <TextBlock Text="높은 기록 · 주의 신호 우선" FontSize="11" Foreground="#FF9AA5B3" Margin="4,2,4,6"/>
                    <ListBox x:Name="HistoryList" Grid.Row="1" Background="Transparent" BorderThickness="0" Foreground="#FFF7FAFC"
                             FontFamily="Consolas, D2Coding" FontSize="11" ScrollViewer.HorizontalScrollBarVisibility="Auto"/>
                </Grid>
            </Border>
            <Border Grid.Column="2" CornerRadius="8" Background="#241C2430" Padding="10">
                <ScrollViewer VerticalScrollBarVisibility="Auto">
                    <TextBlock x:Name="HistoryDetailText" FontSize="12" TextWrapping="Wrap" LineHeight="20"/>
                </ScrollViewer>
            </Border>
        </Grid>
        <Grid Grid.Row="4">
            <TextBlock Text="최근 7일만 보관 · 최대 100 MB · 문서명과 웹 주소는 기록하지 않음"
                       FontSize="10" Foreground="#FF7F8A99" VerticalAlignment="Center"/>
            <Button x:Name="HistoryCloseButton" Content="닫기" HorizontalAlignment="Right" Padding="15,5"/>
        </Grid>
    </Grid>
</Window>
'@
    $historyReader = [System.Xml.XmlNodeReader]::new([xml]$historyXaml)
    $script:historyWindow = [Windows.Markup.XamlReader]::Load($historyReader)
    $script:historyWindow.Owner = $window
    $script:historyWindow.Topmost = [bool]$TopToggle.IsChecked
    if ($null -ne $window.Icon) { $script:historyWindow.Icon = $window.Icon }

    $script:historySummaryText = $script:historyWindow.FindName('HistorySummaryText')
    $script:historyGraphCanvas = $script:historyWindow.FindName('HistoryGraphCanvas')
    $script:historyList = $script:historyWindow.FindName('HistoryList')
    $script:historyDetailText = $script:historyWindow.FindName('HistoryDetailText')
    $hourButton = $script:historyWindow.FindName('HourButton')
    $todayButton = $script:historyWindow.FindName('TodayButton')
    $weekButton = $script:historyWindow.FindName('WeekButton')
    $historyCloseButton = $script:historyWindow.FindName('HistoryCloseButton')

    $hourButton.Add_Click({ Refresh-HistoryWindow '1h' })
    $todayButton.Add_Click({ Refresh-HistoryWindow 'today' })
    $weekButton.Add_Click({ Refresh-HistoryWindow '7d' })
    $historyCloseButton.Add_Click({ $script:historyWindow.Close() })
    $script:historyList.Add_SelectionChanged({
        if ($null -ne $script:historyList.SelectedItem) { Set-HistoryDetail $script:historyList.SelectedItem.Tag }
    })
    $script:historyGraphCanvas.Add_SizeChanged({ Update-HistoryGraph })
    $script:historyWindow.Add_Closed({
        $script:historyWindow = $null
        $script:historyGraphCanvas = $null
        $script:historyGraphRecords = $null
        $script:historyList = $null
        $script:historyDetailText = $null
        $script:historySummaryText = $null
    })
    Refresh-HistoryWindow $script:historyPeriod
    $script:historyWindow.Show()
}

function Get-ProcessMetadataKnowledge([string]$name, [int]$processId) {
    $nameKey = if ($null -eq $name) { '' } else { $name.ToLowerInvariant() }
    if ($script:processKnowledgeCache.ContainsKey($nameKey)) {
        return $script:processKnowledgeCache[$nameKey]
    }

    $path = ''
    $company = ''
    $fileDescription = ''
    $productName = ''
    $signer = ''
    $metadata = [RamPeekSystemWorker]::GetFileInfo($processId)
    if ($null -eq $metadata -or -not $metadata.Ready) {
        return [pscustomobject]@{
            Category = '정보 확인 중'
            Summary = '실행 파일의 제작사와 설명을 백그라운드에서 확인하고 있습니다. 잠시 후 다시 올리면 확인된 정보를 보여줍니다.'
            Caution = ''
        }
    }
    $path = [string]$metadata.Path
    $company = [string]$metadata.Company
    $fileDescription = [string]$metadata.Description
    $productName = [string]$metadata.ProductName
    $signer = [string]$metadata.Signer

    $cacheKey = if ($path) { $path.ToLowerInvariant() } else { $nameKey }
    if ($script:processKnowledgeCache.ContainsKey($cacheKey)) { return $script:processKnowledgeCache[$cacheKey] }

    $signatureText = if ($signer) { " 서명자 정보는 '$signer'입니다." } else { '' }

    $displayName = ''
    if (-not [string]::IsNullOrWhiteSpace($fileDescription)) {
        $displayName = $fileDescription.Trim()
    } elseif (-not [string]::IsNullOrWhiteSpace($productName)) {
        $displayName = $productName.Trim()
    }

    if ($displayName) {
        $summary = if ($company) {
            "실행 파일의 정식 설명은 '$displayName'이며 제작사는 $($company.Trim())입니다.$signatureText"
        } else {
            "실행 파일에 '$displayName' 프로그램으로 등록되어 있습니다.$signatureText"
        }
        $result = [pscustomobject]@{ Category = '설치된 프로그램'; Summary = $summary; Caution = '' }
        $script:processKnowledgeCache[$cacheKey] = $result
        $script:processKnowledgeCache[$nameKey] = $result
        return $result
    }

    if ($path) {
        $folderName = Split-Path -Leaf (Split-Path -Parent $path)
        if ([string]::IsNullOrWhiteSpace($folderName)) { $folderName = '설치 폴더' }
        $result = [pscustomobject]@{
            Category = '설치된 프로그램'
            Summary = "'$folderName' 폴더에 설치된 프로그램 또는 보조 프로세스입니다. 클릭하면 전체 실행 위치를 확인할 수 있습니다."
            Caution = ''
        }
        $script:processKnowledgeCache[$cacheKey] = $result
        $script:processKnowledgeCache[$nameKey] = $result
        return $result
    }

    return [pscustomobject]@{
        Category = '정보 제한'
        Summary = 'Windows 권한 때문에 실행 파일 정보를 자동으로 읽지 못했습니다. 클릭하면 확인 가능한 PID와 세부 정보를 보여줍니다.'
        Caution = ''
    }
}

function Get-ProcessKnowledge([string]$name, [int]$processId = 0) {
    $key = if ($null -eq $name) { '' } else { $name.ToLowerInvariant() }
    switch -Regex ($key) {
        '^chrome$' { return [pscustomobject]@{ Category = '사용자 앱'; Summary = 'Google Chrome 웹 브라우저입니다. 탭, 확장 프로그램, 그래픽 작업을 나눠 실행해 여러 개로 보일 수 있습니다.'; Caution = '' } }
        '^msedge$' { return [pscustomobject]@{ Category = '사용자 앱'; Summary = 'Microsoft Edge 웹 브라우저입니다. 탭과 부가 기능을 분리해 여러 프로세스로 실행됩니다.'; Caution = '' } }
        '^firefox$' { return [pscustomobject]@{ Category = '사용자 앱'; Summary = 'Mozilla Firefox 웹 브라우저입니다. 탭과 콘텐츠를 나눠 여러 프로세스로 실행할 수 있습니다.'; Caution = '' } }
        '^chatgpt$' { return [pscustomobject]@{ Category = '사용자 앱'; Summary = 'ChatGPT 데스크톱 앱입니다. 화면 표시와 백그라운드 작업 때문에 여러 프로세스가 함께 실행될 수 있습니다.'; Caution = '' } }
        '^discord$' { return [pscustomobject]@{ Category = '사용자 앱'; Summary = '음성 채팅과 메신저 기능을 제공하는 Discord 앱입니다.'; Caution = '' } }
        '^steam$' { return [pscustomobject]@{ Category = '게임 플랫폼'; Summary = '게임 설치, 실행, 업데이트와 친구 기능을 제공하는 Steam PC 클라이언트입니다.'; Caution = '' } }
        '^steamwebhelper$' { return [pscustomobject]@{ Category = '게임 플랫폼'; Summary = 'Steam 상점, 라이브러리와 친구 목록 같은 웹 화면을 표시하는 보조 프로세스입니다. 화면을 나눠 처리해 여러 개가 실행될 수 있습니다.'; Caution = '' } }
        '^wow$' { return [pscustomobject]@{ Category = '게임'; Summary = 'Blizzard Entertainment의 월드 오브 워크래프트 게임 본체입니다.'; Caution = '' } }
        '^battle\.net$' { return [pscustomobject]@{ Category = '게임 플랫폼'; Summary = 'Blizzard 게임의 설치, 업데이트와 실행을 담당하는 Battle.net 데스크톱 앱입니다.'; Caution = '' } }
        '^stove$' { return [pscustomobject]@{ Category = '게임 플랫폼'; Summary = '여러 게임을 설치하고 실행하는 STOVE PC 클라이언트입니다.'; Caution = '' } }
        '^stovecefhelper$' { return [pscustomobject]@{ Category = '게임 플랫폼'; Summary = 'STOVE 클라이언트의 웹 화면을 표시하는 Chromium 기반 보조 프로세스입니다. 여러 개가 실행될 수 있습니다.'; Caution = '' } }
        '^clipstudiopaint$' { return [pscustomobject]@{ Category = '그림 프로그램'; Summary = '일러스트, 만화와 애니메이션 제작에 사용하는 CLIP STUDIO PAINT입니다.'; Caution = '' } }
        '^kakaotalk$' { return [pscustomobject]@{ Category = '메신저'; Summary = '채팅과 파일 전송 등에 사용하는 카카오톡 PC 버전입니다.'; Caution = '' } }
        '^honeyview$' { return [pscustomobject]@{ Category = '이미지 뷰어'; Summary = '사진과 압축 파일 속 이미지를 보는 Honeyview 이미지 뷰어입니다.'; Caution = '' } }
        '^wallpaper(32|64)$' { return [pscustomobject]@{ Category = '바탕 화면'; Summary = '움직이는 배경 화면을 재생하는 Wallpaper Engine의 주 실행 프로세스입니다.'; Caution = '' } }
        '^wacom_tablet$' { return [pscustomobject]@{ Category = '장치 드라이버'; Summary = 'Wacom 펜 태블릿의 입력과 장치 설정을 지원하는 백그라운드 프로세스입니다.'; Caution = '태블릿 사용 중 종료 비권장' } }
        '^powershell$' { return [pscustomobject]@{ Category = 'Windows 도구'; Summary = 'Windows PowerShell 명령 창 또는 자동화 스크립트를 실행하는 프로세스입니다.'; Caution = '실행 중인 작업이 있을 수 있음' } }
        '^pwsh$' { return [pscustomobject]@{ Category = '개발·자동화 도구'; Summary = '최신 PowerShell 명령 창 또는 자동화 스크립트를 실행하는 프로세스입니다.'; Caution = '실행 중인 작업이 있을 수 있음' } }
        '^codex$' { return [pscustomobject]@{ Category = '개발 도구'; Summary = 'OpenAI Codex 앱의 코드 작업과 명령 실행을 담당하는 프로세스입니다.'; Caution = '현재 Codex 작업 중이면 종료 비권장' } }
        '^msmpeng$' { return [pscustomobject]@{ Category = 'Windows 보안'; Summary = 'Microsoft Defender Antivirus의 악성 코드 검사와 실시간 보호를 담당하는 프로세스입니다.'; Caution = '강제 종료 비권장' } }
        '^nvidia overlay$' { return [pscustomobject]@{ Category = '그래픽 도구'; Summary = '녹화, 스크린샷과 성능 수치를 게임 위에 표시하는 NVIDIA 인게임 오버레이입니다.'; Caution = '' } }
        '^(nvcontainer|nvdisplay\.container)$' { return [pscustomobject]@{ Category = '그래픽 드라이버'; Summary = 'NVIDIA 그래픽 드라이버와 제어 기능을 지원하는 백그라운드 컨테이너 프로세스입니다.'; Caution = '그래픽 기능 사용 중 종료 비권장' } }
        '^msedgewebview2$' { return [pscustomobject]@{ Category = '앱 화면 엔진'; Summary = 'Windows 앱 안에 웹 화면을 표시하는 Microsoft Edge WebView2 런타임입니다. 사용하는 앱마다 여러 개가 실행될 수 있습니다.'; Caution = '' } }
        '^phoneexperiencehost$' { return [pscustomobject]@{ Category = 'Windows 연결'; Summary = 'PC에서 휴대폰 알림, 문자, 사진과 통화 기능을 쓰게 해 주는 Microsoft 휴대폰과 연결 앱입니다.'; Caution = '' } }
        '^crossdeviceservice$' { return [pscustomobject]@{ Category = 'Windows 연결'; Summary = 'Windows와 휴대폰 사이의 연결 및 기기 간 기능을 지원하는 Microsoft 백그라운드 서비스입니다.'; Caution = '' } }
        '^svchost$' { return [pscustomobject]@{ Category = 'Windows 시스템'; Summary = 'Windows 서비스를 실행하는 서비스 호스트입니다. 서비스를 서로 분리하기 때문에 여러 개가 실행되는 것이 정상일 수 있습니다.'; Caution = '강제 종료 비권장' } }
        '^memory compression$' { return [pscustomobject]@{ Category = 'Windows 시스템'; Summary = 'Windows가 사용 중인 메모리를 압축해 RAM 공간을 절약하는 시스템 기능입니다.'; Caution = '종료 대상 아님' } }
        '^dwm$' { return [pscustomobject]@{ Category = 'Windows 시스템'; Summary = '창, 투명 효과와 화면 합성을 담당하는 Windows 바탕 화면 관리자입니다.'; Caution = '종료 비권장' } }
        '^explorer$' { return [pscustomobject]@{ Category = 'Windows 시스템'; Summary = '바탕 화면, 작업 표시줄과 파일 탐색기를 담당하는 Windows 셸입니다.'; Caution = '종료 시 바탕 화면이 잠시 사라질 수 있음' } }
        '^runtimebroker$' { return [pscustomobject]@{ Category = 'Windows 시스템'; Summary = 'Windows 앱의 권한과 백그라운드 동작을 중개하는 시스템 프로세스입니다.'; Caution = '종료 비권장' } }
        '^(searchapp|searchhost|searchindexer)$' { return [pscustomobject]@{ Category = 'Windows 시스템'; Summary = 'Windows 검색 화면 또는 파일 검색 색인을 담당하는 프로세스입니다.'; Caution = '종료 비권장' } }
        '^(startmenuexperiencehost|shellexperiencehost)$' { return [pscustomobject]@{ Category = 'Windows 시스템'; Summary = '시작 메뉴와 Windows 화면 요소를 표시하는 시스템 프로세스입니다.'; Caution = '종료 비권장' } }
        '^conhost$' { return [pscustomobject]@{ Category = 'Windows 시스템'; Summary = '명령 프롬프트와 PowerShell 같은 콘솔 창을 표시하고 입출력을 연결하는 Windows 프로세스입니다.'; Caution = '연결된 작업이 있을 수 있음' } }
        '^textinputhost$' { return [pscustomobject]@{ Category = 'Windows 시스템'; Summary = '터치 키보드, 이모지, 음성 입력 같은 Windows 문자 입력 화면을 담당합니다.'; Caution = '종료 비권장' } }
        '^sihost$' { return [pscustomobject]@{ Category = 'Windows 시스템'; Summary = '작업 표시줄 알림과 여러 Windows 화면 요소를 지원하는 셸 인프라 호스트입니다.'; Caution = '종료 비권장' } }
        '^(audiodg|spoolsv|taskhostw|dllhost|wmiprvse|fontdrvhost|ctfmon)$' { return [pscustomobject]@{ Category = 'Windows 시스템'; Summary = '소리, 인쇄, 글꼴, 입력 또는 백그라운드 작업을 담당하는 Windows 구성 요소입니다. 클릭하면 정확한 실행 위치를 확인할 수 있습니다.'; Caution = '용도를 확인하기 전 종료 비권장' } }
        '^(system|registry|csrss|lsass|winlogon|services|smss)$' { return [pscustomobject]@{ Category = 'Windows 핵심'; Summary = 'Windows 실행과 보안을 담당하는 핵심 시스템 프로세스입니다.'; Caution = '강제 종료 금지' } }
        '^razerappengine$' { return [pscustomobject]@{ Category = '백그라운드'; Summary = 'Razer 장치 설정과 관련 기능을 실행하는 백그라운드 프로세스입니다.'; Caution = '' } }
        default {
            if ($processId -gt 0) { return Get-ProcessMetadataKnowledge $name $processId }
            return [pscustomobject]@{ Category = '정보 확인 중'; Summary = '마우스를 올리면 실행 파일의 정식 설명과 제작사 정보를 자동으로 확인합니다.'; Caution = '' }
        }
    }
}

function New-ProcessTooltipText($knowledge, $item) {
    return ("{0}`n{1}개 프로세스 · 현재 RAM {2}{3}`n클릭하면 개별 프로세스가 펼쳐집니다." -f
        $knowledge.Summary, $item.Count, (Format-Bytes $item.Bytes),
        $(if ($knowledge.Caution) { " · $($knowledge.Caution)" } else { '' }))
}

function Hide-ProcessDetail {
    $script:selectedProcessId = 0
    $script:selectedDetail = $null
    $DetailHost.Visibility = 'Collapsed'
}

function Update-ProcessDetailValues($processInfo) {
    if ($null -eq $processInfo -or $null -eq $script:selectedDetail) { return }
    $lines = [System.Collections.Generic.List[string]]::new()
    $lines.Add(('현재 RAM: {0}' -f (Format-Bytes $processInfo.Bytes)))
    $lines.Add(('개인 메모리: {0}' -f (Format-Bytes $processInfo.PrivateBytes)))
    $lines.Add(('PID: {0}' -f $processInfo.Id))
    foreach ($line in $script:selectedDetail.ExtraLines) { $lines.Add([string]$line) }
    $DetailValues.Text = $lines -join [Environment]::NewLine
    $DetailValues.ToolTip = $DetailValues.Text
}

function Get-SvchostServices([int]$processId) {
    try {
        $taskListPath = Join-Path $env:SystemRoot 'System32\tasklist.exe'
        $raw = @(& $taskListPath /svc /FI ("PID eq {0}" -f $processId) /FO CSV /NH 2>$null)
        $csvLine = @($raw | Where-Object { $_ -is [string] -and $_.TrimStart().StartsWith('"') } | Select-Object -First 1)
        if ($csvLine.Count -eq 0) { return @() }
        $entry = $csvLine[0] | ConvertFrom-Csv -Header ImageName, PID, Services
        $serviceNames = @([string]$entry.Services -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ -and $_ -ne 'N/A' })
        $displayNames = [System.Collections.Generic.List[string]]::new()
        foreach ($serviceName in $serviceNames) {
            try {
                $service = Get-Service -Name $serviceName -ErrorAction Stop
                $displayNames.Add(('{0} ({1})' -f $service.DisplayName, $serviceName))
            } catch {
                $displayNames.Add($serviceName)
            }
        }
        return ,$displayNames.ToArray()
    } catch {
        return @()
    }
}

function Open-ProcessDetail($processInfo) {
    $knowledge = Get-ProcessKnowledge $processInfo.Name $processInfo.Id
    $extraLines = [System.Collections.Generic.List[string]]::new()
    $path = ''
    $company = ''
    $fileDescription = ''

    $metadata = [RamPeekSystemWorker]::GetFileInfo([int]$processInfo.Id)
    if ($null -ne $metadata -and $metadata.Ready) {
        $path = [string]$metadata.Path
        $company = [string]$metadata.Company
        $fileDescription = [string]$metadata.Description
    } elseif ($processInfo.PSObject.Properties.Name -contains 'Path') {
        $path = [string]$processInfo.Path
    }

    try {
        $liveProcess = Get-Process -Id $processInfo.Id -ErrorAction Stop
        try { $extraLines.Add(('시작: {0:yyyy-MM-dd HH:mm:ss}' -f $liveProcess.StartTime)) } catch { }
    } catch {
        $DetailHost.Visibility = 'Visible'
        $DetailTitle.Text = ('{0}.exe · PID {1}' -f $processInfo.Name, $processInfo.Id)
        $DetailDescription.Text = '이 프로세스는 방금 종료되었습니다.'
        $DetailValues.Text = '목록이 다음 갱신 때 정리됩니다.'
        return
    }

    if ($company) { $extraLines.Add(('제작사: {0}' -f $company)) }
    if ($fileDescription -and $fileDescription -ne $knowledge.Summary) { $extraLines.Add(('파일 설명: {0}' -f $fileDescription)) }
    if ($path) { $extraLines.Add(('실행 위치: {0}' -f $path)) } else { $extraLines.Add('실행 위치: Windows 권한으로 확인 제한') }

    if ($processInfo.Name -ieq 'svchost') {
        $serviceNames = @(Get-SvchostServices $processInfo.Id)
        if ($serviceNames.Count -gt 0) {
            $extraLines.Add(('담당 서비스: {0}' -f ($serviceNames -join ', ')))
        } else {
            $extraLines.Add('담당 서비스: 확인되지 않음 또는 권한 제한')
        }
    }
    if ($knowledge.Caution) { $extraLines.Add(('주의: {0}' -f $knowledge.Caution)) }

    $script:selectedProcessId = [int]$processInfo.Id
    $script:selectedDetail = [pscustomobject]@{ ExtraLines = $extraLines.ToArray() }
    $DetailTitle.Text = ('{0}.exe · PID {1}' -f $processInfo.Name, $processInfo.Id)
    $DetailDescription.Text = ('{0} · {1}' -f $knowledge.Category, $knowledge.Summary)
    $DetailHost.Visibility = 'Visible'
    Update-ProcessDetailValues $processInfo
}

function Update-Graph {
    $width = [Math]::Max(1, $GraphCanvas.ActualWidth)
    $height = [Math]::Max(1, $GraphCanvas.ActualHeight)

    foreach ($pair in @(@($Line25, 0.75), @($Line50, 0.50), @($Line75, 0.25))) {
        $pair[0].X1 = 0; $pair[0].X2 = $width
        $pair[0].Y1 = $height * $pair[1]; $pair[0].Y2 = $height * $pair[1]
    }

    $samples = $script:metricSamples[$script:selectedMetric]
    $linePoints = [Windows.Media.PointCollection]::new()
    $fillPoints = [Windows.Media.PointCollection]::new()
    $fillPoints.Add([Windows.Point]::new(0, $height))
    if ($samples.Count -eq 1) {
        $y = $height * (1 - ($samples[0] / 100))
        $linePoints.Add([Windows.Point]::new(0, $y))
        $linePoints.Add([Windows.Point]::new($width, $y))
        $fillPoints.Add([Windows.Point]::new(0, $y))
        $fillPoints.Add([Windows.Point]::new($width, $y))
    } elseif ($samples.Count -gt 1) {
        for ($i = 0; $i -lt $samples.Count; $i++) {
            $x = $width * $i / ($samples.Count - 1)
            $y = $height * (1 - ($samples[$i] / 100))
            $point = [Windows.Point]::new($x, $y)
            $linePoints.Add($point)
            $fillPoints.Add($point)
        }
    }
    $fillPoints.Add([Windows.Point]::new($width, $height))
    $GraphLine.Points = $linePoints
    $GraphFill.Points = $fillPoints
}

function Set-SelectedMetric([string]$metric) {
    if ($metric -notin @('RAM','CPU','GPU')) { $metric = 'RAM' }
    $script:selectedMetric = $metric
    $RamTab.IsChecked = $metric -eq 'RAM'
    $CpuTab.IsChecked = $metric -eq 'CPU'
    $GpuTab.IsChecked = $metric -eq 'GPU'
    Update-SystemMetrics
}

function Add-MetricPoint([string]$metric, [double]$value) {
    $list = $script:metricSamples[$metric]
    $list.Add([Math]::Max(0, [Math]::Min(100, $value)))
    while ($list.Count -gt 60) { $list.RemoveAt(0) }
}

function Update-SystemMetrics {
    try {
        $snapshot = [RamPeekSystemWorker]::GetSnapshot()
        if ($null -eq $snapshot -or $snapshot.RamTotal -le 0) {
            $memory = [RamPeekMemory]::Read()
            $snapshot = [RamPeekMetricSnapshot]::new()
            $snapshot.CapturedAt = [DateTime]::Now
            $snapshot.RamTotal = [long]$memory.ullTotalPhys
            $snapshot.RamUsed = [long]($memory.ullTotalPhys - $memory.ullAvailPhys)
            $snapshot.RamPercent = if ($snapshot.RamTotal -gt 0) { 100.0 * $snapshot.RamUsed / $snapshot.RamTotal } else { 0 }
        }
        $isNew = $null -eq $script:lastSnapshot -or $snapshot.CapturedAt -ne $script:lastSnapshot.CapturedAt
        $script:lastSnapshot = $snapshot
        $script:lastPercent = [double]$snapshot.RamPercent
        $script:lastUsedBytes = [double]$snapshot.RamUsed
        $script:lastTotalBytes = [double]$snapshot.RamTotal

        $RamTabValue.Text = ('{0:0}%' -f $snapshot.RamPercent)
        $CpuTabValue.Text = if ($snapshot.CpuAvailable) { '{0:0}%' -f $snapshot.CpuPercent } else { '--' }
        $GpuTabValue.Text = if ($snapshot.GpuAvailable) { '{0:0}%' -f $snapshot.GpuPercent } else { '사용 불가' }

        if ($isNew) {
            Add-MetricPoint 'RAM' $snapshot.RamPercent
            if ($snapshot.CpuAvailable) { Add-MetricPoint 'CPU' $snapshot.CpuPercent }
            if ($snapshot.GpuAvailable) { Add-MetricPoint 'GPU' $snapshot.GpuPercent }
        }

        $percent = 0.0; $available = $true; $color = '#FF52D6C7'
        switch ($script:selectedMetric) {
            'CPU' {
                $available = [bool]$snapshot.CpuAvailable; $percent = [double]$snapshot.CpuPercent; $color = '#FF77A9FF'
                $GbText.Text = '전체 프로세서 사용률'
            }
            'GPU' {
                $available = [bool]$snapshot.GpuAvailable; $percent = [double]$snapshot.GpuPercent; $color = '#FFFFA95C'
                if (-not $available) { $GbText.Text = 'GPU 정보 사용 불가' }
                elseif ($snapshot.VramTotal -gt 0) { $GbText.Text = ('VRAM {0} / {1}' -f (Format-Bytes $snapshot.VramUsed), (Format-Bytes $snapshot.VramTotal)) }
                elseif ($snapshot.VramUsed -gt 0) { $GbText.Text = ('VRAM {0} 사용 · 전체 용량 확인 불가' -f (Format-Bytes $snapshot.VramUsed)) }
                else { $GbText.Text = 'GPU 사용률 · VRAM 확인 불가' }
            }
            default {
                $percent = [double]$snapshot.RamPercent
                $GbText.Text = ('{0:0.0} / {1:0.0} GB' -f ($snapshot.RamUsed / 1GB), ($snapshot.RamTotal / 1GB))
            }
        }

        if (-not $available) {
            $PercentText.Text = '--%'; $PercentText.Foreground = $brushConverter.ConvertFromString('#FF9AA5B3')
        } else {
            $PercentText.Text = ('{0:0}%' -f $percent)
            if ($percent -ge 85) { $color = '#FFFF6B6B' } elseif ($percent -ge 70) { $color = '#FFFFC857' }
            $PercentText.Foreground = $brushConverter.ConvertFromString($color)
        }
        $GraphLine.Stroke = $brushConverter.ConvertFromString($color)
        $GraphFill.Fill = $brushConverter.ConvertFromString($(switch ($script:selectedMetric) { 'CPU' {'#2D77A9FF'} 'GPU' {'#2DFFA95C'} default {'#2D52D6C7'} }))
        Update-Graph
    } catch {
        $PercentText.Text = '--%'; $GbText.Text = '확인 불가'
    }
}

function Update-Memory { Update-SystemMetrics }

function New-ProcessGroupRow($item) {
    $knowledge = Get-ProcessKnowledge $item.Name
    $expanded = $script:expandedGroups.Contains([string]$item.Name)

    $row = [Windows.Controls.Border]::new()
    $row.MinHeight = 30
    $row.Margin = [Windows.Thickness]::new(0, 1, 0, 1)
    $row.Padding = [Windows.Thickness]::new(5, 3, 5, 3)
    $row.CornerRadius = [Windows.CornerRadius]::new(4)
    $row.Background = $script:transparentBrush
    $row.Cursor = [Windows.Input.Cursors]::Hand
    $row.Tag = $item
    $row.ToolTip = New-ProcessTooltipText $knowledge $item
    [Windows.Controls.ToolTipService]::SetInitialShowDelay($row, 250)
    [Windows.Controls.ToolTipService]::SetShowDuration($row, 30000)
    $row.Add_ToolTipOpening({
        param($sender, $eventArgs)
        $script:processToolTipOpen = $true
        $group = $sender.Tag
        if ($null -ne $group -and $group.Processes.Count -gt 0) {
            $resolved = Get-ProcessKnowledge ([string]$group.Name) ([int]$group.Processes[0].Id)
            $sender.ToolTip = New-ProcessTooltipText $resolved $group
        }
    })
    $row.Add_ToolTipClosing({ $script:processToolTipOpen = $false })

    $grid = [Windows.Controls.Grid]::new()
    $arrowColumn = [Windows.Controls.ColumnDefinition]::new()
    $arrowColumn.Width = [Windows.GridLength]::new(20)
    $grid.ColumnDefinitions.Add($arrowColumn)
    $grid.ColumnDefinitions.Add([Windows.Controls.ColumnDefinition]::new())
    $valueColumn = [Windows.Controls.ColumnDefinition]::new()
    $valueColumn.Width = [Windows.GridLength]::Auto
    $grid.ColumnDefinitions.Add($valueColumn)

    $arrow = [Windows.Controls.TextBlock]::new()
    $arrow.Text = if ($expanded) { '▼' } else { '▶' }
    $arrow.FontSize = 10
    $arrow.Foreground = $script:accentBrush
    $arrow.VerticalAlignment = [Windows.VerticalAlignment]::Center

    $nameText = [Windows.Controls.TextBlock]::new()
    $nameText.Text = ('{0} · {1}개' -f $item.Name, $item.Count)
    $nameText.FontSize = $script:listFontSize
    $nameText.FontWeight = [Windows.FontWeights]::SemiBold
    $nameText.TextTrimming = [Windows.TextTrimming]::CharacterEllipsis
    $nameText.VerticalAlignment = [Windows.VerticalAlignment]::Center
    [Windows.Controls.Grid]::SetColumn($nameText, 1)

    $valueText = [Windows.Controls.TextBlock]::new()
    $valueText.Text = Format-Bytes $item.Bytes
    $valueText.FontSize = $script:listFontSize
    $valueText.FontWeight = [Windows.FontWeights]::SemiBold
    $valueText.Foreground = $script:accentBrush
    $valueText.Margin = [Windows.Thickness]::new(10, 0, 0, 0)
    $valueText.VerticalAlignment = [Windows.VerticalAlignment]::Center
    [Windows.Controls.Grid]::SetColumn($valueText, 2)

    [void]$grid.Children.Add($arrow)
    [void]$grid.Children.Add($nameText)
    [void]$grid.Children.Add($valueText)
    $row.Child = $grid
    $row.Add_MouseEnter({ param($sender, $eventArgs) $sender.Background = $script:hoverBrush })
    $row.Add_MouseLeave({ param($sender, $eventArgs) $sender.Background = $script:transparentBrush })
    $row.Add_MouseLeftButtonUp({
        param($sender, $eventArgs)
        $groupName = [string]$sender.Tag.Name
        if ($script:expandedGroups.Contains($groupName)) {
            [void]$script:expandedGroups.Remove($groupName)
        } else {
            [void]$script:expandedGroups.Add($groupName)
        }
        Update-Processes
        $eventArgs.Handled = $true
    })
    return $row
}

function New-ProcessChildRow($processInfo) {
    $row = [Windows.Controls.Border]::new()
    $row.MinHeight = 27
    $row.Margin = [Windows.Thickness]::new(20, 0, 0, 1)
    $row.Padding = [Windows.Thickness]::new(5, 2, 5, 2)
    $row.CornerRadius = [Windows.CornerRadius]::new(4)
    $row.Background = $script:transparentBrush
    $row.Cursor = [Windows.Input.Cursors]::Hand
    $row.Tag = $processInfo
    $row.ToolTip = ("PID {0} · 현재 RAM {1}`n클릭하면 실행 위치와 상세 정보가 표시됩니다." -f
        $processInfo.Id, (Format-Bytes $processInfo.Bytes))
    [Windows.Controls.ToolTipService]::SetInitialShowDelay($row, 250)
    [Windows.Controls.ToolTipService]::SetShowDuration($row, 30000)
    $row.Add_ToolTipOpening({ $script:processToolTipOpen = $true })
    $row.Add_ToolTipClosing({ $script:processToolTipOpen = $false })

    $grid = [Windows.Controls.Grid]::new()
    $grid.ColumnDefinitions.Add([Windows.Controls.ColumnDefinition]::new())
    $valueColumn = [Windows.Controls.ColumnDefinition]::new()
    $valueColumn.Width = [Windows.GridLength]::Auto
    $grid.ColumnDefinitions.Add($valueColumn)

    $nameText = [Windows.Controls.TextBlock]::new()
    $nameText.Text = ('↳ {0}.exe · PID {1}' -f $processInfo.Name, $processInfo.Id)
    $nameText.FontSize = $script:childFontSize
    $nameText.Foreground = $brushConverter.ConvertFromString('#FFD5DCE5')
    $nameText.TextTrimming = [Windows.TextTrimming]::CharacterEllipsis
    $nameText.VerticalAlignment = [Windows.VerticalAlignment]::Center

    $valueText = [Windows.Controls.TextBlock]::new()
    $valueText.Text = Format-Bytes $processInfo.Bytes
    $valueText.FontSize = $script:childFontSize
    $valueText.Foreground = $brushConverter.ConvertFromString('#FFB8C1CC')
    $valueText.Margin = [Windows.Thickness]::new(10, 0, 0, 0)
    $valueText.VerticalAlignment = [Windows.VerticalAlignment]::Center
    [Windows.Controls.Grid]::SetColumn($valueText, 1)

    [void]$grid.Children.Add($nameText)
    [void]$grid.Children.Add($valueText)
    $row.Child = $grid
    $row.Add_MouseEnter({ param($sender, $eventArgs) $sender.Background = $script:childHoverBrush })
    $row.Add_MouseLeave({ param($sender, $eventArgs) $sender.Background = $script:transparentBrush })
    $row.Add_MouseLeftButtonUp({
        param($sender, $eventArgs)
        Open-ProcessDetail $sender.Tag
        $eventArgs.Handled = $true
    })
    return $row
}

function Update-ProcessGroupRowVisual($row, $item) {
    $row.Tag = $item
    $expanded = $script:expandedGroups.Contains([string]$item.Name)
    $grid = $row.Child
    $grid.Children[0].Text = if ($expanded) { '▼' } else { '▶' }
    $grid.Children[1].Text = ('{0} · {1}개' -f $item.Name, $item.Count)
    $grid.Children[1].FontSize = $script:listFontSize
    $grid.Children[2].Text = Format-Bytes $item.Bytes
    $grid.Children[2].FontSize = $script:listFontSize
    if (-not $script:processToolTipOpen) {
        $knowledge = Get-ProcessKnowledge $item.Name
        $row.ToolTip = New-ProcessTooltipText $knowledge $item
    }
}

function Update-ProcessChildRowVisual($row, $processInfo) {
    $row.Tag = $processInfo
    $grid = $row.Child
    $grid.Children[0].Text = ('↳ {0}.exe · PID {1}' -f $processInfo.Name, $processInfo.Id)
    $grid.Children[0].FontSize = $script:childFontSize
    $grid.Children[1].Text = Format-Bytes $processInfo.Bytes
    $grid.Children[1].FontSize = $script:childFontSize
    if (-not $script:processToolTipOpen) {
        $row.ToolTip = ("PID {0} · 현재 RAM {1}`n개인 메모리 {2}`n클릭하면 실행 위치와 상세 정보가 표시됩니다." -f
            $processInfo.Id, (Format-Bytes $processInfo.Bytes), (Format-Bytes $processInfo.PrivateBytes))
    }
}

function Sync-ProcessRows($desiredRows) {
    for ($index = 0; $index -lt $desiredRows.Count; $index++) {
        $desired = $desiredRows[$index]
        if ($index -lt $ProcessList.Children.Count -and [object]::ReferenceEquals($ProcessList.Children[$index], $desired)) { continue }
        if ($ProcessList.Children.Contains($desired)) { [void]$ProcessList.Children.Remove($desired) }
        if ($index -ge $ProcessList.Children.Count) { [void]$ProcessList.Children.Add($desired) }
        else { $ProcessList.Children.Insert($index, $desired) }
    }
    while ($ProcessList.Children.Count -gt $desiredRows.Count) {
        $ProcessList.Children.RemoveAt($ProcessList.Children.Count - 1)
    }
}

function Update-Processes($providedGroups = $null) {
    if (-not $ProcessToggle.IsChecked) { return }

    $scrollOffset = [double]$ProcessScroller.VerticalOffset
    try {
        $selectedInfo = $null
        $items = if ($null -ne $providedGroups) { @($providedGroups) } else { @(Get-ProcessGroups) }
        if ($script:selectedProcessId -gt 0) {
            foreach ($item in $items) {
                foreach ($info in @($item.Processes)) {
                    if ($script:selectedProcessId -eq $info.Id) { $selectedInfo = $info; break }
                }
                if ($null -ne $selectedInfo) { break }
            }
        }

        $desiredRows = [System.Collections.Generic.List[Windows.UIElement]]::new()
        $nextGroupRows = @{}
        $nextChildRows = @{}
        foreach ($item in $items) {
            $groupKey = [string]$item.Name
            if (-not $script:groupRows.ContainsKey($groupKey)) { $script:groupRows[$groupKey] = New-ProcessGroupRow $item }
            $groupRow = $script:groupRows[$groupKey]
            $nextGroupRows[$groupKey] = $groupRow
            Update-ProcessGroupRowVisual $groupRow $item
            $desiredRows.Add($groupRow)
            if ($script:expandedGroups.Contains([string]$item.Name)) {
                foreach ($processInfo in $item.Processes) {
                    $childKey = '{0}:{1}' -f $item.Name, $processInfo.Id
                    if (-not $script:childRows.ContainsKey($childKey)) { $script:childRows[$childKey] = New-ProcessChildRow $processInfo }
                    $childRow = $script:childRows[$childKey]
                    $nextChildRows[$childKey] = $childRow
                    Update-ProcessChildRowVisual $childRow $processInfo
                    $desiredRows.Add($childRow)
                }
            }
        }

        if ($items.Count -eq 0) {
            if ($null -eq $script:emptyProcessText) {
                $script:emptyProcessText = [Windows.Controls.TextBlock]::new()
                $script:emptyProcessText.Text = '표시할 프로그램이 없습니다.'
                $script:emptyProcessText.FontSize = 13
                $script:emptyProcessText.Foreground = $brushConverter.ConvertFromString('#FFB8C1CC')
                $script:emptyProcessText.Margin = [Windows.Thickness]::new(5)
            }
            $desiredRows.Add($script:emptyProcessText)
        }
        Sync-ProcessRows $desiredRows
        $script:groupRows = $nextGroupRows
        $script:childRows = $nextChildRows

        if ($DetailHost.Visibility -eq 'Visible' -and $script:selectedProcessId -gt 0) {
            if ($null -ne $selectedInfo) {
                Update-ProcessDetailValues $selectedInfo
            } else {
                $DetailDescription.Text = '이 프로세스는 종료되었습니다.'
                $DetailValues.Text = '목록이 갱신되었으며 더 이상 실행 중이지 않습니다.'
            }
        }

        $ProcessScroller.UpdateLayout()
        $ProcessScroller.ScrollToVerticalOffset([Math]::Min($scrollOffset, $ProcessScroller.ScrollableHeight))
    } catch {
        $script:lastProcessError = $_.Exception.ToString()
        if ($ProcessList.Children.Count -eq 0) {
            $errorText = [Windows.Controls.TextBlock]::new()
            $errorText.Text = '프로그램 목록을 불러올 수 없습니다.'
            $errorText.FontSize = 13
            $errorText.Foreground = $brushConverter.ConvertFromString('#FFFFC857')
            $errorText.Margin = [Windows.Thickness]::new(5)
            [void]$ProcessList.Children.Add($errorText)
        }
    }
}

function Update-ProcessesIfIdle($providedGroups = $null) {
    if (-not $ProcessToggle.IsChecked) { return $false }
    # 행 객체를 재사용하므로 마우스 오버 중에도 수치만 안전하게 갱신할 수 있다.
    Update-Processes $providedGroups
    return $true
}

function Set-ProcessPanel([bool]$show) {
    $script:restoringPosition = $true
    if ($show) {
        $ProcessToggle.Content = '간단히 보기'
        $ProcessHost.Visibility = 'Visible'
        $window.MinHeight = 430
        $targetHeight = [Math]::Max(430, $script:expandedHeight)
        $maxHeight = [Windows.SystemParameters]::WorkArea.Height - 20
        $window.Height = [Math]::Min($targetHeight, $maxHeight)
        Update-ResponsiveRows
        Update-ResponsiveTypography
        Update-Processes
    } else {
        $ProcessToggle.Content = '프로그램 보기'
        if ($window.Height -ge 430) { $script:expandedHeight = $window.Height }
        $script:processHovering = $false
        $script:processToolTipOpen = $false
        Hide-ProcessDetail
        $script:expandedGroups.Clear()
        $ProcessHost.Visibility = 'Collapsed'
        $window.MinHeight = 300
        $window.Height = [Math]::Max(300, $script:baseHeight)
        Update-ResponsiveRows
    }
    $script:restoringPosition = $false
    Schedule-SettingsSave
}

function Get-CurrentPositionProfile {
    if ($script:windowHandle -eq [IntPtr]::Zero) { return $null }
    $rect = [RamPeekWindowing]::GetRect($script:windowHandle)
    if ($null -eq $rect) { return $null }
    $monitor = [RamPeekWindowing]::FindBestMonitor($rect)
    if ($null -eq $monitor) { return $null }
    $profileHeight = $rect.Height
    if (-not $ProcessToggle.IsChecked -and $window.ActualHeight -gt 0) {
        $profileHeight = [int][Math]::Round($script:expandedHeight * ($rect.Height / $window.ActualHeight))
    }
    $profileHeight = [Math]::Min($monitor.Height, [Math]::Max(205, $profileHeight))
    $moveWidth = [Math]::Max(1, $monitor.Width - $rect.Width)
    $moveHeight = [Math]::Max(1, $monitor.Height - $profileHeight)
    return [ordered]@{
        topology = [RamPeekWindowing]::GetTopologyKey()
        monitor = $monitor.StableKey
        x = [Math]::Max(0, [Math]::Min(1, ($rect.Left - $monitor.Left) / [double]$moveWidth))
        y = [Math]::Max(0, [Math]::Min(1, ($rect.Top - $monitor.Top) / [double]$moveHeight))
        w = [Math]::Max(0.1, [Math]::Min(1, $rect.Width / [double]$monitor.Width))
        h = [Math]::Max(0.1, [Math]::Min(1, $profileHeight / [double]$monitor.Height))
        updated = [DateTime]::Now.ToString('o')
    }
}

function Save-Settings {
    try {
        if (-not (Test-Path -LiteralPath $script:appRoot)) { [void][IO.Directory]::CreateDirectory($script:appRoot) }
        $profiles = [System.Collections.Generic.List[object]]::new()
        if ($null -ne $script:settingsData -and $null -ne $script:settingsData.profiles) {
            foreach ($profile in @($script:settingsData.profiles)) { $profiles.Add($profile) }
        }
        $capturePosition = $script:userMovedWindow -or ($profiles.Count -eq 0 -and -not $script:usingTemporaryPosition)
        if ($capturePosition) {
            $current = Get-CurrentPositionProfile
            if ($null -ne $current) {
                for ($i = $profiles.Count - 1; $i -ge 0; $i--) {
                    if ([string]$profiles[$i].topology -eq [string]$current.topology) { $profiles.RemoveAt($i) }
                }
                $profiles.Add([pscustomobject]$current)
            }
        }
        $savedWidth = if ($capturePosition -or $null -eq $script:settingsData -or $null -eq $script:settingsData.width) { $window.Width } else { [double]$script:settingsData.width }
        $savedCollapsedHeight = if ($capturePosition -or $null -eq $script:settingsData -or $null -eq $script:settingsData.collapsedHeight) { $script:baseHeight } else { [double]$script:settingsData.collapsedHeight }
        $savedExpandedHeight = if ($capturePosition -or $null -eq $script:settingsData -or $null -eq $script:settingsData.expandedHeight) { $script:expandedHeight } else { [double]$script:settingsData.expandedHeight }
        $data = [ordered]@{
            version = 3; width = $savedWidth
            collapsedHeight = $savedCollapsedHeight; expandedHeight = $savedExpandedHeight
            topmost = [bool]$TopToggle.IsChecked; opacity = [int][Math]::Round($OpacitySlider.Value)
            graph = [bool]$GraphToggle.IsChecked; percent = [bool]$PercentToggle.IsChecked; gb = [bool]$GbToggle.IsChecked
            metric = $script:selectedMetric; profiles = $profiles.ToArray()
        }
        $json = $data | ConvertTo-Json -Depth 8
        $temporary = Join-Path $script:appRoot ('settings-{0}.tmp' -f [Guid]::NewGuid().ToString('N'))
        [IO.File]::WriteAllText($temporary, $json, [Text.UTF8Encoding]::new($false))
        if (Test-Path -LiteralPath $settingsPath) {
            # 덮어쓰기 전의 정상 JSON을 별도 파일에 보존한다. 다음 저장 때까지 지우지 않는다.
            try {
                $previousJson = [IO.File]::ReadAllText($settingsPath, [Text.Encoding]::UTF8)
                $null = $previousJson | ConvertFrom-Json
                $backupTemporary = Join-Path $script:appRoot ('settings-last-good-{0}.tmp' -f [Guid]::NewGuid().ToString('N'))
                [IO.File]::WriteAllText($backupTemporary, $previousJson, [Text.UTF8Encoding]::new($false))
                if (Test-Path -LiteralPath $settingsLastGoodPath) {
                    try { [IO.File]::Replace($backupTemporary, $settingsLastGoodPath, $null, $true) }
                    catch { [IO.File]::Copy($backupTemporary, $settingsLastGoodPath, $true); [IO.File]::Delete($backupTemporary) }
                } else { [IO.File]::Move($backupTemporary, $settingsLastGoodPath) }
            } catch { }
            try { [IO.File]::Replace($temporary, $settingsPath, $null, $true) }
            catch { [IO.File]::Copy($temporary, $settingsPath, $true); [IO.File]::Delete($temporary) }
        } else { [IO.File]::Move($temporary, $settingsPath) }
        $script:settingsData = [pscustomobject]$data
        $script:userMovedWindow = $false
    } catch { }
}

function Load-Settings {
    try {
        $legacy = Join-Path $PSScriptRoot '어디까지올라가는거에요.settings.json'
        $data = $null
        foreach ($source in @($settingsPath, $settingsLastGoodPath, $legacy)) {
            if (-not (Test-Path -LiteralPath $source)) { continue }
            try { $data = Get-Content -LiteralPath $source -Raw | ConvertFrom-Json; if ($null -ne $data) { break } }
            catch { $data = $null }
        }
        if ($null -eq $data) { return }
        # v2까지는 자동 QA가 사용자 위치를 덮어쓸 수 있었으므로 해당 위치 프로필을 신뢰하지 않는다.
        if ($null -eq $data.version -or [int]$data.version -lt 3) {
            $data | Add-Member -NotePropertyName profiles -NotePropertyValue @() -Force
            $data | Add-Member -NotePropertyName width -NotePropertyValue 390 -Force
            $data | Add-Member -NotePropertyName collapsedHeight -NotePropertyValue 310 -Force
            $data | Add-Member -NotePropertyName expandedHeight -NotePropertyValue 540 -Force
        }
        $script:settingsData = $data
        if ($data.width -ge 340) { $window.Width = [Math]::Min(1600, [double]$data.width) }
        if ($data.collapsedHeight -ge 300) { $script:baseHeight = [double]$data.collapsedHeight }
        elseif ($data.height -ge 205) { $script:baseHeight = [Math]::Max(300, [double]$data.height) }
        if ($data.expandedHeight -ge 430) { $script:expandedHeight = [double]$data.expandedHeight }
        else { $script:expandedHeight = [Math]::Max(430, $script:baseHeight + $script:processPanelExtra) }
        $window.Height = $script:expandedHeight
        if ($null -ne $data.topmost) { $TopToggle.IsChecked = [bool]$data.topmost }
        $opacity = 94
        if ($null -ne $data.opacity) { $opacity = [Math]::Max(10, [Math]::Min(100, [double]$data.opacity)) }
        $OpacitySlider.Value = $opacity
        if ($null -ne $data.graph) { $GraphToggle.IsChecked = [bool]$data.graph }
        if ($null -ne $data.percent) { $PercentToggle.IsChecked = [bool]$data.percent }
        if ($null -ne $data.gb) { $GbToggle.IsChecked = [bool]$data.gb }
        if ([string]$data.metric -in @('RAM','CPU','GPU')) { $script:selectedMetric = [string]$data.metric }
        if ($null -ne $data.left -and $null -ne $data.top) {
            $window.Left = [double]$data.left; $window.Top = [double]$data.top
            $script:legacyPosition = $true
        }
    } catch { }
}

function Restore-WindowPosition {
    if ($script:windowHandle -eq [IntPtr]::Zero) { return }
    $script:restoringPosition = $true
    try {
        $script:currentTopology = [RamPeekWindowing]::GetTopologyKey()
        $exact = $null; $fallback = $null; $hadProfiles = $false
        if ($null -ne $script:settingsData -and $null -ne $script:settingsData.profiles) {
            $hadProfiles = @($script:settingsData.profiles).Count -gt 0
            foreach ($profile in @($script:settingsData.profiles)) {
                if ([string]$profile.topology -eq $script:currentTopology) { $exact = $profile; break }
                if ($null -eq $fallback -and $null -ne [RamPeekWindowing]::FindMonitor([string]$profile.monitor)) { $fallback = $profile }
            }
        }
        $profile = if ($null -ne $exact) { $exact } else { $fallback }
        if ($null -ne $profile) {
            $monitor = [RamPeekWindowing]::FindMonitor([string]$profile.monitor)
            if ($null -eq $monitor) { $monitor = [RamPeekWindowing]::PrimaryMonitor() }
            [void][RamPeekWindowing]::PlaceNormalized($script:windowHandle, $monitor,
                [double]$profile.x, [double]$profile.y, [double]$profile.w, [double]$profile.h)
            $script:usingTemporaryPosition = $null -eq $exact
        } else {
            [void][RamPeekWindowing]::EnsureVisible($script:windowHandle)
            # 구조화된 프로필이 없는 최초 실행/구버전 설정은 현재 안전 위치를 새 프로필로 승격한다.
            $script:usingTemporaryPosition = $hadProfiles
        }
        [void][RamPeekWindowing]::EnsureVisible($script:windowHandle)
    } finally { $script:restoringPosition = $false }
}

function Schedule-SettingsSave {
    if ($null -eq $script:settingsSaveTimer -or $script:restoringPosition -or -not $window.IsLoaded) { return }
    $script:settingsSaveTimer.Stop(); $script:settingsSaveTimer.Start()
}

function Complete-UserWindowMoveOrResize {
    if (-not $window.IsLoaded -or $script:restoringPosition) { return }
    if ($ProcessToggle.IsChecked) { $script:expandedHeight = [Math]::Max(430, $window.Height) }
    else { $script:baseHeight = [Math]::Max(300, $window.Height) }
    $script:userMovedWindow = $true
    $script:usingTemporaryPosition = $false
    Schedule-SettingsSave
}

function Reinforce-Topmost([bool]$force = $false) {
    if (-not $TopToggle.IsChecked -or $script:windowHandle -eq [IntPtr]::Zero) { return }
    $foreground = [RamPeekWindowing]::GetForegroundWindow()
    if ($force -or $foreground -ne $script:lastForeground -or ([DateTime]::Now - $script:lastTopmostCheck).TotalSeconds -ge 10) {
        [void][RamPeekWindowing]::SetTopmostNoActivate($script:windowHandle)
        $script:lastForeground = $foreground; $script:lastTopmostCheck = [DateTime]::Now
    }
}

$DragBar.Add_MouseLeftButtonDown({
    param($sender, $eventArgs)
    if ($eventArgs.ClickCount -eq 2) {
        Set-AppSize 'M'
    } else {
        try {
            $window.DragMove()
            $script:userMovedWindow = $true
            $script:usingTemporaryPosition = $false
            Schedule-SettingsSave
        } catch { }
    }
})
$CloseButton.Add_Click({ $window.Close() })
$DetailClose.Add_Click({ Hide-ProcessDetail })
$HistoryButton.Add_Click({ Show-HistoryWindow })
$ProcessToggle.Add_Checked({ $script:userMovedWindow = $true; Set-ProcessPanel $true })
$ProcessToggle.Add_Unchecked({ $script:userMovedWindow = $true; Set-ProcessPanel $false })
$ProcessHost.Add_MouseEnter({ $script:processHovering = $true })
$ProcessHost.Add_MouseLeave({
    $script:processHovering = $false
    [void](Update-ProcessesIfIdle)
})
$RamTab.Add_Click({ Set-SelectedMetric 'RAM' })
$CpuTab.Add_Click({ Set-SelectedMetric 'CPU' })
$GpuTab.Add_Click({ Set-SelectedMetric 'GPU' })
$TopToggle.Add_Checked({ $window.Topmost = $true; Reinforce-Topmost $true; Schedule-SettingsSave })
$TopToggle.Add_Unchecked({ $window.Topmost = $false; Schedule-SettingsSave })
$OpacitySlider.Add_ValueChanged({
    $value = [Math]::Max(10, [Math]::Min(100, $OpacitySlider.Value))
    $window.Opacity = $value / 100.0
    $OpacityLabel.Text = ('투명도 {0:0}%' -f $value)
    Schedule-SettingsSave
})
$OpacitySlider.Add_PreviewMouseLeftButtonDown({
    param($sender, $eventArgs)
    if ($eventArgs.ClickCount -eq 2) { $OpacitySlider.Value = 94; $eventArgs.Handled = $true }
})
$GraphToggle.Add_Click({ Update-Visibility })
$PercentToggle.Add_Click({ Update-Visibility })
$GbToggle.Add_Click({ Update-Visibility })
$GraphCanvas.Add_SizeChanged({ Update-Graph })
$window.Add_SizeChanged({
    Update-ResponsiveTypography
    if ($window.IsLoaded -and -not $script:restoringPosition -and $script:userSizeMoveActive) {
        if ($ProcessToggle.IsChecked) { $script:expandedHeight = [Math]::Max(430, $window.Height) }
        else { $script:baseHeight = [Math]::Max(300, $window.Height) }
    }
})
$window.Add_KeyDown({
    param($sender, $eventArgs)
    if ($eventArgs.Key -eq 'Q' -and [Windows.Input.Keyboard]::Modifiers -eq 'Control') { $window.Close() }
    if ($eventArgs.Key -eq 'Escape' -and $DetailHost.Visibility -eq 'Visible') { Hide-ProcessDetail }
})
$window.Add_Closing({ Write-HistoryBucket; Save-Settings })
$window.Add_Closed({
    try { $timer.Stop() } catch { }
    try { $script:settingsSaveTimer.Stop() } catch { }
    try { [Microsoft.Win32.SystemEvents]::remove_DisplaySettingsChanged($script:displayChangedHandler) } catch { }
    try { if ($null -ne $script:windowMessageSource -and $null -ne $script:windowMessageHook) { $script:windowMessageSource.RemoveHook($script:windowMessageHook) } } catch { }
    [RamPeekSystemWorker]::Stop()
})

Initialize-HistoryStore
Load-Settings
$script:settingsSaveTimer = [Windows.Threading.DispatcherTimer]::new()
$script:settingsSaveTimer.Interval = [TimeSpan]::FromSeconds(1)
$script:settingsSaveTimer.Add_Tick({ $script:settingsSaveTimer.Stop(); Save-Settings })
[RamPeekSystemWorker]::Start()
$window.Topmost = [bool]$TopToggle.IsChecked
$window.Opacity = [Math]::Max(0.1, [Math]::Min(1.0, $OpacitySlider.Value / 100.0))
$OpacityLabel.Text = ('투명도 {0:0}%' -f $OpacitySlider.Value)
$ProcessToggle.IsChecked = $true
$ProcessToggle.Content = '간단히 보기'
Set-SelectedMetric $script:selectedMetric
Update-Visibility
Update-ResponsiveTypography

$window.Add_SourceInitialized({
    $script:windowHandle = [Windows.Interop.WindowInteropHelper]::new($window).Handle
    $script:windowMessageSource = [Windows.Interop.HwndSource]::FromHwnd($script:windowHandle)
    $script:windowMessageHook = [Windows.Interop.HwndSourceHook]{
        param([IntPtr]$hwnd, [int]$message, [IntPtr]$wParam, [IntPtr]$lParam, [ref]$handled)
        if ($script:singleInstance.HandleMessage($message)) {
            $handled.Value = $true
            return [IntPtr]::Zero
        }
        if ($message -eq 0x0231) {
            $script:userSizeMoveActive = $true
        } elseif ($message -eq 0x0232) {
            $script:userSizeMoveActive = $false
            Complete-UserWindowMoveOrResize
        }
        return [IntPtr]::Zero
    }
    $script:windowMessageSource.AddHook($script:windowMessageHook)
    $script:singleInstance.Attach($script:windowHandle)
    Restore-WindowPosition
    Reinforce-Topmost $true
})
$script:displayChangedHandler = [EventHandler]{
    param($sender, $eventArgs)
    try {
        [void]$window.Dispatcher.BeginInvoke([Action]{
            $newTopology = [RamPeekWindowing]::GetTopologyKey()
            if ($newTopology -ne $script:currentTopology) { Restore-WindowPosition }
        })
    } catch { }
}
try { [Microsoft.Win32.SystemEvents]::add_DisplaySettingsChanged($script:displayChangedHandler) } catch { }

$timer = [Windows.Threading.DispatcherTimer]::new()
$timer.Interval = [TimeSpan]::FromSeconds(1)
$timer.Add_Tick({
    Update-SystemMetrics
    $script:processTick++
    $sampledGroups = $null
    if ($script:processTick % 2 -eq 0) { $sampledGroups = @(Get-ProcessGroups) }
    if ($script:processTick % 5 -eq 0 -and $null -ne $script:lastSnapshot) {
        if ($null -eq $sampledGroups) { $sampledGroups = @(Get-ProcessGroups) }
        Add-HistorySample $script:lastSnapshot $sampledGroups
    }
    if ($ProcessToggle.IsChecked -and ($script:processTick % 2 -eq 0)) {
        if ($null -eq $sampledGroups) { $sampledGroups = @(Get-ProcessGroups) }
        [void](Update-ProcessesIfIdle $sampledGroups)
    }
    Reinforce-Topmost
})
$timer.Start()

[void]$window.ShowDialog()
} finally {
    $script:singleInstance.Dispose()
}
