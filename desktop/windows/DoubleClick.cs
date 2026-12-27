using System.Runtime.InteropServices;
using System.Text.Json.Nodes;
using System.Windows.Automation;
using static Desk.Native;

namespace Desk;

/// The calendar sits under the icons and takes no clicks, so a double-click
/// on a date is heard from outside: a low-level mouse hook. Two presses
/// within Windows' double-click time and distance count as one
/// double-click. It acts only on the empty desktop: the window under the
/// point is the desktop's icon list, and no icon is there (UI Automation
/// says ListItem on an icon; the list view's own hit test says the same).
/// Each decision goes to Desk.log with the test that refused it.
internal sealed class DoubleClickWatcher
{
    readonly CalendarController calendar;
    readonly Action<string, JsonObject?, string?, Point> onHit;
    readonly LowLevelMouseProc proc;
    readonly SynchronizationContext ui;
    IntPtr hook;
    uint lastTime;
    POINT lastPt;
    bool haveLast;
    POINT downPt;
    /// A drag that ended on the desktop (a file dropped on a date, perhaps).
    public Action<Point>? OnDrop;

    public DoubleClickWatcher(CalendarController calendar, Action<string, JsonObject?, string?, Point> onHit)
    {
        this.calendar = calendar;
        this.onHit = onHit;
        proc = Hook;
        ui = SynchronizationContext.Current ?? new WindowsFormsSynchronizationContext();
    }

    public void Start()
    {
        if (hook != IntPtr.Zero) return;
        hook = SetWindowsHookEx(WH_MOUSE_LL, proc, GetModuleHandle(null), 0);
        Log.Write(hook == IntPtr.Zero ? $"double-click: no mouse hook (error {Marshal.GetLastWin32Error()})" : "double-click: watching");
    }

    public void Stop()
    {
        if (hook != IntPtr.Zero) UnhookWindowsHookEx(hook);
        hook = IntPtr.Zero;
    }

    /// Runs on the UI thread for every mouse event in the session: it only
    /// notes the press and hands the rest on, so the mouse never waits.
    IntPtr Hook(int code, IntPtr wParam, IntPtr lParam)
    {
        if (code >= 0 && wParam.ToInt32() == WM_MOUSEWHEEL)
        {
            // The wheel over the desktop (0.30): the week's hours scroll.
            var m = Marshal.PtrToStructure<MSLLHOOKSTRUCT>(lParam);
            var delta = (short)((m.mouseData >> 16) & 0xFFFF);
            var p = new Point(m.pt.X, m.pt.Y);
            ui.Post(_ => Scrolled(p, delta), null);
        }
        else if (code >= 0 && wParam.ToInt32() == WM_LBUTTONDOWN)
        {
            var m = Marshal.PtrToStructure<MSLLHOOKSTRUCT>(lParam);
            downPt = m.pt;
            var dx = GetSystemMetrics(SM_CXDOUBLECLK) / 2;
            var dy = GetSystemMetrics(SM_CYDOUBLECLK) / 2;
            if (haveLast && unchecked(m.time - lastTime) <= GetDoubleClickTime()
                && Math.Abs(m.pt.X - lastPt.X) <= dx && Math.Abs(m.pt.Y - lastPt.Y) <= dy)
            {
                haveLast = false;
                var p = new Point(m.pt.X, m.pt.Y);
                ui.Post(_ => Pressed(p), null);
            }
            else
            {
                haveLast = true;
                lastTime = m.time;
                lastPt = m.pt;
            }
        }
        else if (code >= 0 && wParam.ToInt32() == WM_LBUTTONUP)
        {
            var m = Marshal.PtrToStructure<MSLLHOOKSTRUCT>(lParam);
            if (Math.Abs(m.pt.X - downPt.X) + Math.Abs(m.pt.Y - downPt.Y) > 6)
            {
                var p = m.pt;
                ui.Post(_ => { if (Prefs.FilesOn && Prefs.CalendarShown && DesktopWindows.IsDesktopList(WindowFromPoint(p), out string _)) OnDrop?.Invoke(new Point(p.X, p.Y)); }, null);
            }
        }
        return CallNextHookEx(hook, code, wParam, lParam);
    }

    static void Refuse(string why, Point p) => Log.Write($"double-click at {p.X},{p.Y}: refused, {why}");

    async void Pressed(Point p)
    {
        if (!Prefs.CalendarShown) { Refuse(Prefs.AllHidden ? "everything is hidden" : "the calendar is switched off", p); return; }
        var work = Screen.PrimaryScreen!.WorkingArea;
        if (!work.Contains(p)) { Refuse("outside the calendar (taskbar or another screen)", p); return; }
        var under = WindowFromPoint(new POINT(p.X, p.Y));
        if (!DesktopWindows.IsDesktopList(under, out var what)) { Refuse($"not on the desktop ({what})", p); return; }
        // An icon under the press: that double-click opens the file.
        var onIcon = await Task.Run(() => IconAt(p));
        if (onIcon != null) { Refuse($"on a desktop icon ({onIcon}; Explorer opens it)", p); return; }
        var pp = calendar.PagePoint(p);
        var hit = await calendar.Hit(pp);
        var date = hit?["date"] is JsonValue dv && dv.TryGetValue<string>(out var d) ? d : null;
        if (date == null)
        {
            Refuse(calendar.PageReady ? $"no date under page point {(int)pp.X},{(int)pp.Y}" : "the calendar page is not loaded", p);
            return;
        }
        var entry = hit!["entry"] as JsonObject;
        var time = hit["time"] is JsonValue tv && tv.TryGetValue<string>(out var ts) ? ts : null;
        var whatHit = entry != null ? $"{entry["kind"]} {entry["id"]}" : "empty part";
        Log.Write($"double-click at {p.X},{p.Y}: accepted, {date}, {whatHit}");
        onHit(date, entry, time, p);
    }

    double scrollPending;
    bool scrollBusy;
    PointF scrollAt;

    /// Over the empty desktop or one of Desk's own click windows: passed to
    /// the page (deskScrollBy), which scrolls the week's hours only when the
    /// point is on them. One notch = 48 points; events coalesce while the
    /// page answers.
    void Scrolled(Point p, short delta)
    {
        if (delta == 0 || !Prefs.CalendarShown || !calendar.PageReady) return;
        if (!Screen.PrimaryScreen!.WorkingArea.Contains(p)) return;
        var under = WindowFromPoint(new POINT(p.X, p.Y));
        GetWindowThreadProcessId(under, out var pid);
        if (pid != (uint)Environment.ProcessId && !DesktopWindows.IsDesktopList(under, out _)) return;
        scrollPending += -delta / 120.0 * 48;
        scrollAt = calendar.PagePoint(p);
        FlushScroll();
    }

    async void FlushScroll()
    {
        if (scrollBusy || scrollPending == 0) return;
        var dy = scrollPending;
        scrollPending = 0;
        scrollBusy = true;
        try
        {
            await calendar.Call("return typeof deskScrollBy === 'function' ? deskScrollBy(dy, x, y) : false",
                new JsonObject { ["dy"] = dy, ["x"] = scrollAt.X, ["y"] = scrollAt.Y });
        }
        catch { }
        scrollBusy = false;
        FlushScroll();
    }

    /// What is under the point if it is an icon (UI Automation, then the
    /// list view's hit test), or null for the empty desktop.
    static string? IconAt(Point p)
    {
        try
        {
            var el = AutomationElement.FromPoint(new System.Windows.Point(p.X, p.Y));
            if (el != null && el.Current.ControlType == ControlType.ListItem) return $"UI Automation: {el.Current.Name}";
        }
        catch (Exception e) { Log.Write("double-click: UI Automation failed, " + e.Message); }
        try
        {
            using var list = IconList.Open(out _);
            if (list != null && list.HitTest(new POINT(p.X, p.Y)) >= 0) return "list view hit test";
        }
        catch { }
        return null;
    }
}
