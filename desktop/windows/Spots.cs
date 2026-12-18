using System.Text.Json.Nodes;
using static Desk.Native;

namespace Desk;

/// The calendar's clickable parts, as the Mac's DeskSpots: the small buttons
/// after the month's name (Desk settings, widgets, a new sticky note) and the
/// sign-in box with its ✕.
///
/// The calendar lives inside the wallpaper's WorkerW, under the icons, and
/// takes no clicks, so the desktop and its icons keep working. The page draws
/// the buttons and says where they are (message "spots": groups of regions in
/// the page's units); Desk lays one small window of its own over each group,
/// owned by the desktop (Progman) and kept at the bottom of the windows: over
/// the icons, under every program (the widgets' "In front of icons"). Only
/// those rectangles take clicks. The window is all but transparent (alpha
/// 2/255: a layered window at alpha 0 lets clicks through) and draws nothing
/// of its own; the pointer's place goes back to the page (deskSpotHover),
/// which draws the hover and the press. The double-click hook ignores a press
/// here: the window under it is not the desktop's icon list.
internal sealed class SpotStore
{
    internal sealed record Region(string Id, string Label, RectangleF Rect);
    internal sealed record Group(string Id, RectangleF Rect, List<Region> Regions);

    readonly CalendarController calendar;
    readonly Dictionary<string, SpotForm> forms = new();
    List<Group> groups = new();
    bool shown = true;
    /// A press on a region: its id, the window and the region's rectangle in it (pixels).
    public Action<string, Control, Rectangle>? Pressed;
    /// An entry was dragged to another date: the page's answer ({ok, text, undo}).
    public Action<JsonObject?>? Moved;
    /// While an entry is dragged the windows stay as they are.
    bool dragging;
    bool moveBusy;
    PointF? movePending;

    public SpotStore(CalendarController calendar) => this.calendar = calendar;

    /// The desktop's icons at the last read (page units), or null before one.
    /// An entry or a date's "+3" takes a click only clear of every icon, so a
    /// click on an icon is always Explorer's.
    List<RectangleF>? icons;
    bool reading;

    async void ReadIcons()
    {
        if (reading) return;
        reading = true;
        try
        {
            var raw = await Task.Run(() => { using var l = IconList.Open(out _); return l?.Items(); });
            icons = raw?.Select(r =>
            {
                var a = calendar.PagePoint(r.Bounds.Location);
                var b = calendar.PagePoint(new Point(r.Bounds.Right, r.Bounds.Bottom));
                return RectangleF.FromLTRB(a.X, a.Y, b.X, b.Y);
            }).ToList();
        }
        catch (Exception e) { Log.Write("spots: icons not read, " + e.Message); icons = null; }
        finally { reading = false; }
        Place();
    }

    List<Group> ClearOfIcons(List<Group> all) => all.Where(g =>
    {
        if (!g.Id.StartsWith("item:") && !g.Id.StartsWith("more:")) return true;
        return icons != null && !icons.Any(i => i.IntersectsWith(g.Rect));
    }).ToList();

    /// While the calendar is not shown, nothing takes clicks.
    public bool Shown { get => shown; set { if (value == shown) return; shown = value; Place(); } }

    static RectangleF? RectOf(JsonObject? o)
    {
        if (o == null) return null;
        static double N(JsonNode? n) => n is JsonValue v && v.TryGetValue<double>(out var d) ? d : double.NaN;
        double l = N(o["l"]), t = N(o["t"]), w = N(o["w"]), h = N(o["h"]);
        if (double.IsNaN(l) || double.IsNaN(t) || !(w > 0) || !(h > 0)) return null;
        return new RectangleF((float)l, (float)t, (float)w, (float)h);
    }

    /// The page's "spots" message.
    public void Update(JsonObject data)
    {
        var list = new List<Group>();
        foreach (var g in (data["groups"] as JsonArray ?? new JsonArray()).OfType<JsonObject>())
        {
            if (g["id"]?.GetValue<string>() is not string id || RectOf(g) is not RectangleF r) continue;
            var regions = new List<Region>();
            foreach (var x in (g["regions"] as JsonArray ?? new JsonArray()).OfType<JsonObject>())
                if (x["id"]?.GetValue<string>() is string rid && RectOf(x) is RectangleF rr)
                    regions.Add(new Region(rid, x["label"]?.GetValue<string>() ?? "", rr));
            list.Add(new Group(id, r, regions));
        }
        groups = list;
        Place();
        if (list.Any(g => g.Id.StartsWith("item:") || g.Id.StartsWith("more:"))) ReadIcons();
    }

    /// A new page loads: what the old one said no longer holds.
    public void Clear() { groups = new(); Place(); }

    /// Lays the windows over the groups (again when the calendar moves).
    public void Place()
    {
        if (dragging) return;
        var live = shown ? ClearOfIcons(groups) : new List<Group>();
        foreach (var id in forms.Keys.Where(k => live.All(g => g.Id != k)).ToList())
        {
            forms[id].Close();
            forms[id].Dispose();
            forms.Remove(id);
        }
        foreach (var g in live)
        {
            var a = calendar.ScreenPoint(new PointF(g.Rect.Left, g.Rect.Top));
            var b = calendar.ScreenPoint(new PointF(g.Rect.Right, g.Rect.Bottom));
            var screen = Rectangle.FromLTRB(a.X, a.Y, b.X, b.Y);
            if (!forms.TryGetValue(g.Id, out var f))
            {
                f = new SpotForm(this);
                forms[g.Id] = f;
            }
            f.Regions = g.Regions.Select(r =>
            {
                var p = calendar.ScreenPoint(new PointF(r.Rect.Left, r.Rect.Top));
                var q = calendar.ScreenPoint(new PointF(r.Rect.Right, r.Rect.Bottom));
                return (r.Id, r.Label, Rectangle.FromLTRB(p.X - screen.X, p.Y - screen.Y, q.X - screen.X, q.Y - screen.Y));
            }).ToList();
            f.AccessibleName = g.Regions.FirstOrDefault()?.Label ?? "";
            f.Place(screen);
        }
    }

    /// Desk 0.27 (his ask, 19 Dec: "Make it possible to drag around stuff in
    /// the calendar"): a press on an entry that moves a few pixels becomes a
    /// drag. The window it began in holds the mouse until it is let go, so
    /// the drag goes on across the desktop; the page draws the ghost and the
    /// date under it, and moves the entry on release. Nothing reaches
    /// Explorer, so no icon moves.
    internal async void DragStart(string id, Point screen)
    {
        dragging = true;
        movePending = null;
        Log.Write($"calendar: drag {(id.Length > 40 ? id[..40] : id)}");
        try { await calendar.Call("return typeof deskDragStart === 'function' ? deskDragStart(id) : null", new JsonObject { ["id"] = id }); } catch { }
        DragMove(screen);
    }

    internal async void DragMove(Point screen)
    {
        var p = calendar.PagePoint(screen);
        if (moveBusy) { movePending = p; return; }
        moveBusy = true;
        try
        {
            while (true)
            {
                await calendar.Call("return typeof deskDragMove === 'function' ? deskDragMove(x, y) : false", new JsonObject { ["x"] = p.X, ["y"] = p.Y });
                if (movePending is not PointF next || !dragging) break;
                movePending = null;
                p = next;
            }
        }
        catch { }
        finally { moveBusy = false; }
    }

    internal async void DragEnd(Point screen, bool cancel)
    {
        movePending = null;
        var p = calendar.PagePoint(screen);
        JsonObject? r = null;
        try
        {
            r = cancel
                ? null
                : await calendar.Call("return typeof deskDragEnd === 'function' ? await deskDragEnd(x, y) : null", new JsonObject { ["x"] = p.X, ["y"] = p.Y }) as JsonObject;
            if (cancel) await calendar.Call("return typeof deskDragCancel === 'function' ? deskDragCancel() : false");
        }
        catch { }
        dragging = false;
        Place();
        Log.Write($"calendar: drop {(r?["ok"] is JsonValue ok && ok.TryGetValue<bool>(out var b) && b ? "moved" : "nothing moved")}");
        Moved?.Invoke(r);
    }

    string lastHover = "";
    internal async void Hover(string? id, bool press)
    {
        var key = $"{id}|{press}";
        if (key == lastHover) return;
        lastHover = key;
        try { await calendar.Call("return typeof deskSpotHover === 'function' ? deskSpotHover(id, press) : false", new JsonObject { ["id"] = id ?? "", ["press"] = press }); }
        catch { }
    }

    /// --selftest: one window made and thrown away.
    public static void SelfTest(CalendarController calendar)
    {
        var s = new SpotStore(calendar);
        using var f = new SpotForm(s) { Regions = new() { ("settings", "Desk settings", new Rectangle(0, 0, 28, 28)) } };
        _ = f.Handle;
    }
}

/// One click window over a group of the calendar's buttons.
internal sealed class SpotForm : Form
{
    readonly SpotStore store;
    public List<(string id, string label, Rectangle rect)> Regions = new();
    string? pressed;
    Point downAt;
    bool dragging;

    public SpotForm(SpotStore store)
    {
        this.store = store;
        FormBorderStyle = FormBorderStyle.None;
        ShowInTaskbar = false;
        StartPosition = FormStartPosition.Manual;
        BackColor = Color.Black;
        // Seen by the mouse, not by the eye (alpha 0 would let clicks through).
        Opacity = 2 / 255.0;
        AccessibleRole = AccessibleRole.PushButton;
        Text = "Desk";
    }

    protected override CreateParams CreateParams
    {
        get
        {
            var cp = base.CreateParams;
            cp.ExStyle |= (int)(WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE);
            return cp;
        }
    }

    protected override bool ShowWithoutActivation => true;

    public void Place(Rectangle r)
    {
        if (!IsHandleCreated) CreateHandle();
        // Owned by the desktop: above it and its icons, under every window.
        SetWindowLongPtr(Handle, -8 /* GWLP_HWNDPARENT */, FindWindow("Progman", null));
        Bounds = r;
        if (!Visible) Show();
        SetWindowPos(Handle, HWND_BOTTOM, r.X, r.Y, r.Width, r.Height, SWP_NOACTIVATE | SWP_SHOWWINDOW);
    }

    protected override void WndProc(ref Message m)
    {
        const int WM_WINDOWPOSCHANGING = 0x0046, WM_MOUSEACTIVATE = 0x0021, MA_NOACTIVATE = 3;
        if (m.Msg == WM_MOUSEACTIVATE) { m.Result = new IntPtr(MA_NOACTIVATE); return; }
        if (m.Msg == WM_WINDOWPOSCHANGING)
        {
            // Stays at the bottom of the windows (hwndInsertAfter is the second field).
            var wp = System.Runtime.InteropServices.Marshal.PtrToStructure<WINDOWPOS>(m.LParam);
            wp.hwndInsertAfter = HWND_BOTTOM;
            wp.flags &= ~SWP_NOZORDER;
            System.Runtime.InteropServices.Marshal.StructureToPtr(wp, m.LParam, false);
        }
        base.WndProc(ref m);
    }

    [System.Runtime.InteropServices.StructLayout(System.Runtime.InteropServices.LayoutKind.Sequential)]
    struct WINDOWPOS { public IntPtr hwnd, hwndInsertAfter; public int x, y, cx, cy; public uint flags; }

    /// The last region under the point (the page lists the box before the ✕ inside it).
    (string id, string label, Rectangle rect)? At(Point p)
    {
        for (var i = Regions.Count - 1; i >= 0; i--) if (Regions[i].rect.Contains(p)) return Regions[i];
        return null;
    }

    protected override void OnMouseMove(MouseEventArgs e)
    {
        base.OnMouseMove(e);
        // A few pixels away from where it was pressed, an entry starts to move.
        if (pressed is string pid && pid.StartsWith("item:") && (e.Button & MouseButtons.Left) != 0)
        {
            var sp = PointToScreen(e.Location);
            if (!dragging && (Math.Abs(sp.X - downAt.X) >= 5 || Math.Abs(sp.Y - downAt.Y) >= 5))
            {
                dragging = true;
                store.Hover(null, false);
                store.DragStart(pid, downAt);
            }
            if (dragging) { store.DragMove(sp); return; }
        }
        var id = At(e.Location)?.id;
        store.Hover(id, pressed != null && id == pressed);
    }

    protected override void OnMouseLeave(EventArgs e)
    {
        base.OnMouseLeave(e);
        if (dragging) return;
        pressed = null;
        store.Hover(null, false);
    }

    protected override void OnMouseDown(MouseEventArgs e)
    {
        base.OnMouseDown(e);
        if (e.Button != MouseButtons.Left) return;
        pressed = At(e.Location)?.id;
        downAt = PointToScreen(e.Location);
        dragging = false;
        // The mouse stays with this window until it is let go, wherever it goes.
        if (pressed != null && pressed.StartsWith("item:")) Capture = true;
        store.Hover(pressed, pressed != null);
    }

    protected override void OnMouseCaptureChanged(EventArgs e)
    {
        base.OnMouseCaptureChanged(e);
        // The mouse went in the middle of a drag: let go (WinForms may give
        // the mouse back before OnMouseUp) drops it there; taken by another
        // window while still held, nothing moves.
        if (dragging && !Capture)
        {
            dragging = false;
            pressed = null;
            var released = (MouseButtons & MouseButtons.Left) == 0;
            store.DragEnd(Cursor.Position, !released);
        }
    }

    protected override void OnMouseUp(MouseEventArgs e)
    {
        base.OnMouseUp(e);
        if (e.Button != MouseButtons.Left) return;
        if (dragging)
        {
            dragging = false;
            pressed = null;
            Capture = false;
            store.DragEnd(PointToScreen(e.Location), false);
            return;
        }
        Capture = false;
        var r = At(e.Location);
        var was = pressed;
        pressed = null;
        store.Hover(r?.id, false);
        if (r is { } hit && hit.id == was)
            // After this click is done (the window may go with it).
            BeginInvoke(() => store.Pressed?.Invoke(hit.id, this, hit.rect));
    }
}
