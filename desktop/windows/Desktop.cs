using System.Runtime.InteropServices;
using System.Text;
using Microsoft.Win32;
using static Desk.Native;

namespace Desk;

/// The desktop's own windows. Explorer draws the icons in a SysListView32
/// (named FolderView) inside SHELLDLL_DefView, which sits in Progman or, once
/// a wallpaper engine has split it, in a WorkerW. The wallpaper is drawn by
/// a WorkerW behind it: Desk's calendar goes into that WorkerW, so it is
/// under the icons and every click lands on the icons' list as before.
internal static class DesktopWindows
{
    /// Asks Progman for the WorkerW behind the icons and returns it.
    ///
    /// Before Windows 11 24H2: 0x052C makes Progman split off a top-level
    /// WorkerW holding SHELLDLL_DefView, and the wallpaper WorkerW is the
    /// top-level window right after it. From 24H2 the WorkerW is a child of
    /// Progman (behind SHELLDLL_DefView, also a child of Progman), and no
    /// top-level one follows. Both are looked for, as Lively Wallpaper does.
    public static IntPtr WallpaperWorker(out string how)
    {
        how = "";
        var progman = FindWindow("Progman", null);
        if (progman == IntPtr.Zero) { how = "no Progman"; return IntPtr.Zero; }
        SendMessageTimeout(progman, 0x052C, new IntPtr(0xD), new IntPtr(0x1), SMTO_NORMAL, 1000, out _);
        SendMessageTimeout(progman, 0x052C, IntPtr.Zero, IntPtr.Zero, SMTO_NORMAL, 1000, out _);
        var worker = IntPtr.Zero;
        EnumWindows((top, _) =>
        {
            if (FindWindowEx(top, IntPtr.Zero, "SHELLDLL_DefView", null) == IntPtr.Zero) return true;
            var next = FindWindowEx(IntPtr.Zero, top, "WorkerW", null);
            if (next != IntPtr.Zero) worker = next;
            return false;
        }, IntPtr.Zero);
        if (worker != IntPtr.Zero) { how = "top-level WorkerW after the icons"; return worker; }
        // Windows 11 24H2 and later.
        worker = FindWindowEx(progman, IntPtr.Zero, "WorkerW", null);
        if (worker != IntPtr.Zero) { how = "WorkerW inside Progman (24H2)"; return worker; }
        how = "no WorkerW, Progman itself";
        return progman;
    }

    /// The icons' list view, or zero.
    public static IntPtr IconList()
    {
        var progman = FindWindow("Progman", null);
        var view = FindWindowEx(progman, IntPtr.Zero, "SHELLDLL_DefView", null);
        if (view == IntPtr.Zero)
        {
            EnumWindows((top, _) =>
            {
                var v = FindWindowEx(top, IntPtr.Zero, "SHELLDLL_DefView", null);
                if (v == IntPtr.Zero) return true;
                view = v;
                return false;
            }, IntPtr.Zero);
        }
        return view == IntPtr.Zero ? IntPtr.Zero : FindWindowEx(view, IntPtr.Zero, "SysListView32", null);
    }

    /// Whether a window is the desktop's icon list (SysListView32 in
    /// SHELLDLL_DefView in Progman or a WorkerW).
    public static bool IsDesktopList(IntPtr h, out string what)
    {
        var cls = ClassOf(h);
        var parent = GetParent(h);
        var grand = GetParent(parent);
        what = $"{cls} in {ClassOf(parent)} in {ClassOf(grand)}";
        return cls == "SysListView32" && ClassOf(parent) == "SHELLDLL_DefView" && (ClassOf(grand) == "Progman" || ClassOf(grand) == "WorkerW");
    }

    [DllImport("user32.dll")] static extern IntPtr MonitorFromPoint(POINT pt, uint flags);
    [DllImport("shcore.dll")] static extern int GetDpiForMonitor(IntPtr monitor, int type, out uint dpiX, out uint dpiY);

    /// The main screen's scale (1 at 96 DPI): screen pixels per CSS pixel.
    public static double PrimaryScale()
    {
        try
        {
            var b = Screen.PrimaryScreen!.Bounds;
            var m = MonitorFromPoint(new POINT(b.Left + 1, b.Top + 1), 1);
            if (GetDpiForMonitor(m, 0, out var x, out _) == 0 && x > 0) return x / 96.0;
        }
        catch { }
        return 1;
    }
}

/// The desktop's icon grid in screen pixels: the list view's own spacing
/// when it can be read, else Windows' settings
/// (HKCU\Control Panel\Desktop\WindowMetrics IconSpacing and
/// IconVerticalSpacing in negative twips, Shell Bags' Desktop IconSize).
internal readonly record struct IconGrid(double SpacingX, double SpacingY, double IconSize, string Source)
{
    public static IconGrid Read(double scale)
    {
        double icon = 48;
        try
        {
            using var bags = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\Shell\Bags\1\Desktop");
            if (bags?.GetValue("IconSize") is int s && s >= 16 && s <= 256) icon = s;
        }
        catch { }
        var lv = DesktopWindows.IconList();
        if (lv != IntPtr.Zero)
        {
            var v = SendMessage(lv, LVM_GETITEMSPACING, IntPtr.Zero, IntPtr.Zero).ToInt64();
            int cx = (int)(v & 0xFFFF), cy = (int)((v >> 16) & 0xFFFF);
            if (cx > 16 && cy > 16) return new IconGrid(cx, cy, icon * scale, "list view");
        }
        double Twips(string name, double fallback)
        {
            try
            {
                using var k = Registry.CurrentUser.OpenSubKey(@"Control Panel\Desktop\WindowMetrics");
                if (k?.GetValue(name) is string str && int.TryParse(str, out var t) && t != 0) return Math.Abs(t) / 15.0;
            }
            catch { }
            return fallback;
        }
        // Twips are 1/15 of a pixel at 96 DPI.
        return new IconGrid(Twips("IconSpacing", 75) * scale, Twips("IconVerticalSpacing", 75) * scale, icon * scale, "registry");
    }
}

/// One desktop icon as Explorer's list view has it, in screen pixels.
internal sealed record DesktopIcon(int Index, string Name, POINT Anchor, Rectangle Icon, Rectangle Bounds);

/// Reading and moving the desktop's icons. The list view lives in Explorer,
/// so every message that carries a pointer gets memory inside Explorer
/// (VirtualAllocEx) to write into and read back. Never touches the files.
internal sealed class IconList : IDisposable
{
    public readonly IntPtr List;
    readonly IntPtr process;
    readonly IntPtr remote;
    const int RemoteSize = 4096;

    IconList(IntPtr list, IntPtr process, IntPtr remote) { List = list; this.process = process; this.remote = remote; }

    public static IconList? Open(out string why)
    {
        why = "";
        var lv = DesktopWindows.IconList();
        if (lv == IntPtr.Zero) { why = "no desktop icon list found"; return null; }
        GetWindowThreadProcessId(lv, out var pid);
        var p = OpenProcess(PROCESS_VM_OPERATION | PROCESS_VM_READ | PROCESS_VM_WRITE | PROCESS_QUERY_INFORMATION, false, pid);
        if (p == IntPtr.Zero) { why = $"Explorer refused (error {Marshal.GetLastWin32Error()})"; return null; }
        var mem = VirtualAllocEx(p, IntPtr.Zero, (UIntPtr)RemoteSize, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE);
        if (mem == IntPtr.Zero) { why = $"no memory in Explorer (error {Marshal.GetLastWin32Error()})"; CloseHandle(p); return null; }
        return new IconList(lv, p, mem);
    }

    public void Dispose()
    {
        VirtualFreeEx(process, remote, UIntPtr.Zero, MEM_RELEASE);
        CloseHandle(process);
    }

    public bool AutoArrange => (Style(List, GWL_STYLE) & LVS_AUTOARRANGE) != 0;
    public bool SnapToGrid => (Send(LVM_GETEXTENDEDLISTVIEWSTYLE, 0, IntPtr.Zero) & LVS_EX_SNAPTOGRID) != 0;

    long Send(int msg, int w, IntPtr l)
    {
        SendMessageTimeout(List, (uint)msg, new IntPtr(w), l, SMTO_NORMAL, 1500, out var r);
        return r.ToInt64();
    }

    void Write(byte[] b, int offset = 0) => WriteProcessMemory(process, remote + offset, b, (UIntPtr)b.Length, out _);
    byte[] Read(int size, int offset = 0)
    {
        var b = new byte[size];
        ReadProcessMemory(process, remote + offset, b, (UIntPtr)size, out _);
        return b;
    }

    POINT ToScreen(POINT p) { MapWindowPoints(List, IntPtr.Zero, ref p, 1); return p; }
    POINT ToList(POINT p) { MapWindowPoints(IntPtr.Zero, List, ref p, 1); return p; }

    Rectangle ItemRect(int i, int part)
    {
        Write(Bytes(new RECT { Left = part }));
        if (Send(LVM_GETITEMRECT, i, remote) == 0) return Rectangle.Empty;
        var r = FromBytes<RECT>(Read(Marshal.SizeOf<RECT>()));
        var tl = ToScreen(new POINT(r.Left, r.Top));
        return new Rectangle(tl.X, tl.Y, r.Width, r.Height);
    }

    public List<DesktopIcon> Items()
    {
        var list = new List<DesktopIcon>();
        var n = (int)Send(LVM_GETITEMCOUNT, 0, IntPtr.Zero);
        const int textAt = 1024, textChars = 520;
        for (var i = 0; i < n && i < 2000; i++)
        {
            Write(Bytes(new POINT()));
            Send(LVM_GETITEMPOSITION, i, remote);
            var anchor = FromBytes<POINT>(Read(Marshal.SizeOf<POINT>()));
            var icon = ItemRect(i, LVIR_ICON);
            var bounds = ItemRect(i, LVIR_BOUNDS);
            Write(Bytes(new LVITEMW { iSubItem = 0, pszText = remote + textAt, cchTextMax = textChars }));
            Write(new byte[2], textAt);
            var len = (int)Send(LVM_GETITEMTEXTW, i, remote);
            var name = len > 0 ? Encoding.Unicode.GetString(Read(Math.Min(len, textChars - 1) * 2, textAt)) : $"#{i}";
            list.Add(new DesktopIcon(i, name, anchor, icon, bounds));
        }
        return list;
    }

    /// Moves an item's anchor (the list view's own position for it; the
    /// message answers nothing, so the next read is the check).
    public void Move(int index, POINT anchor)
    {
        Write(Bytes(anchor));
        Send(LVM_SETITEMPOSITION32, index, remote);
    }

    /// The item under a screen point, or -1.
    public int HitTest(POINT screen)
    {
        Write(Bytes(new LVHITTESTINFO { pt = ToList(screen) }));
        return (int)Send(LVM_HITTEST, 0, remote);
    }
}
