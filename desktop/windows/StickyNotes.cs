using System.Runtime.InteropServices;
using System.Text.Json;
using System.Text.Json.Nodes;
using static Desk.Strings;

namespace Desk;

internal sealed class NoteFrame
{
    public double x { get; set; }
    public double y { get; set; }
    public double w { get; set; }
    public double h { get; set; }
    public bool? hidden { get; set; }
    public Rectangle Rect => new((int)x, (int)y, (int)w, (int)h);
    public static NoteFrame From(Rectangle r, bool? hidden = null) => new() { x = r.X, y = r.Y, w = r.Width, h = r.Height, hidden = hidden };
}

/// One note as kept on this PC (the Mac keeps the same fields).
internal sealed class StickyNote
{
    public string id { get; set; } = "";
    public string body { get; set; } = "";
    public string color { get; set; } = NoteColor.All[0].Hex;
    public bool showWeb { get; set; }
    /// Each device's place for the note, by Prefs.DeviceId (here: screen pixels, top left).
    public Dictionary<string, NoteFrame> frames { get; set; } = new();
    public string updatedAt { get; set; } = "";
    /// Changed here and not yet saved to the account.
    public bool dirty { get; set; }
}

internal static class NoteColor
{
    public static readonly (string Hex, string Name)[] All =
    {
        ("#FFF2A8", "Yellow"), ("#FFD1DC", "Pink"), ("#CDEFC4", "Green"),
        ("#CDE4FF", "Blue"), ("#E3D4FF", "Purple"), ("#E8E8E8", "Grey"),
    };

    public static Color Of(string hex)
    {
        var s = hex.Trim().TrimStart('#');
        return s.Length == 6 && int.TryParse(s, System.Globalization.NumberStyles.HexNumber, null, out var v)
            ? Color.FromArgb((v >> 16) & 0xFF, (v >> 8) & 0xFF, v & 0xFF)
            : Color.FromArgb(0xFF, 0xF2, 0xA8);
    }
}

/// The notes on this PC and their windows, as the Mac's NotesStore. Kept on
/// the PC (so they show signed out and offline) and saved to the account's
/// sticky_notes table through the page in the calendar's web view, a second
/// after typing stops.
internal sealed class NotesStore
{
    readonly CalendarController calendar;
    readonly Dictionary<string, StickyNote> notes = new();
    readonly Dictionary<string, NoteForm> windows = new();
    readonly Dictionary<string, System.Windows.Forms.Timer> saveTimers = new();
    HashSet<string> pendingDeletes = new();
    (StickyNote note, System.Windows.Forms.Timer timer)? undo;
    static string Device => Prefs.DeviceId;
    static readonly JsonSerializerOptions json = new();

    public NotesStore(CalendarController calendar)
    {
        this.calendar = calendar;
        foreach (var n in Prefs.Notes)
        {
            try { var note = n.Deserialize<StickyNote>(json); if (note != null && note.id.Length > 0) notes[note.id] = note; } catch { }
        }
        pendingDeletes = new HashSet<string>(Prefs.NoteDeletes);
    }

    public int Count => notes.Count;

    void StoreLocal()
    {
        Prefs.Notes = new JsonArray(notes.Values.OrderBy(n => n.id, StringComparer.Ordinal).Select(n => JsonSerializer.SerializeToNode(n, json)).ToArray());
        Prefs.NoteDeletes = pendingDeletes.ToList();
    }

    // Windows

    /// "Show sticky notes": off puts every note away without touching which
    /// ones are hidden one by one; on brings back those that are not (all of
    /// them when every one was hidden).
    public void SetShown(bool on)
    {
        if (!on) { foreach (var w in windows.Values) w.Hide(); return; }
        if (notes.Count > 0 && !notes.Values.Any(n => !(n.frames.GetValueOrDefault(Device)?.hidden ?? false))) ShowAll(); else ShowVisible();
    }

    void ShowAll()
    {
        foreach (var id in notes.Keys.ToList())
        {
            if (notes[id].frames.TryGetValue(Device, out var f)) f.hidden = false;
            WindowFor(id).Show();
        }
        StoreLocal();
    }

    public void ShowVisible()
    {
        foreach (var (id, n) in notes.ToList())
            if (!(n.frames.GetValueOrDefault(Device)?.hidden ?? false)) WindowFor(id).Show();
    }

    NoteForm WindowFor(string id)
    {
        if (windows.TryGetValue(id, out var w) && !w.IsDisposed) return w;
        var n = notes[id];
        var frame = n.frames.TryGetValue(Device, out var f) ? f.Rect : NextFrame();
        // A place on a screen that is gone: back onto the main one.
        if (!Screen.AllScreens.Any(s => s.WorkingArea.IntersectsWith(frame))) frame = NextFrame();
        w = new NoteForm(n, frame, this);
        windows[id] = w;
        if (!n.frames.ContainsKey(Device)) n.frames[Device] = NoteFrame.From(frame);
        return w;
    }

    Rectangle NextFrame()
    {
        var area = Screen.PrimaryScreen!.WorkingArea;
        var k = windows.Count % 8 * 26;
        var s = DesktopWindows.PrimaryScale();
        int w = (int)(240 * s), h = (int)(220 * s);
        return new Rectangle(area.Right - w - (int)(50 * s) - k, area.Top + (int)(40 * s) + k, w, h);
    }

    public void Create()
    {
        var id = Guid.NewGuid().ToString().ToLowerInvariant();
        notes[id] = new StickyNote { id = id, updatedAt = DateTime.UtcNow.ToString("o"), dirty = true };
        var w = WindowFor(id);
        StoreLocal();
        w.Show();
        w.Activate();
        w.FocusText();
        ScheduleSave(id);
    }

    // Edits from a window

    public void Edited(string id, string? body = null, string? color = null, bool? showWeb = null, Rectangle? frame = null, bool? hidden = null)
    {
        if (!notes.TryGetValue(id, out var n)) return;
        if (body != null) n.body = body.Length > 20000 ? body[..20000] : body;
        if (color != null) n.color = color;
        if (showWeb != null) n.showWeb = showWeb.Value;
        var f = n.frames.GetValueOrDefault(Device) ?? NoteFrame.From(frame ?? NextFrame());
        if (frame != null) f = NoteFrame.From(frame.Value, f.hidden);
        if (hidden != null) f.hidden = hidden;
        n.frames[Device] = f;
        n.dirty = true;
        StoreLocal();
        ScheduleSave(id);
    }

    /// One note goes at once, with Undo for five seconds; then it is deleted
    /// for good (and from the account). A second delete finishes the first.
    public void Delete(string id)
    {
        if (!notes.TryGetValue(id, out var n)) return;
        FinishUndo();
        if (windows.Remove(id, out var w)) w.Close();
        notes.Remove(id);
        if (saveTimers.Remove(id, out var st)) st.Dispose();
        StoreLocal();
        var t = new System.Windows.Forms.Timer { Interval = 5000 };
        t.Tick += (_, _) => FinishUndo();
        t.Start();
        undo = (n, t);
        Toast.Show(L("Note deleted"), L("Undo"), UndoDelete);
    }

    void UndoDelete()
    {
        if (undo is not { } u) return;
        u.timer.Dispose();
        undo = null;
        notes[u.note.id] = u.note;
        StoreLocal();
        WindowFor(u.note.id).Show();
    }

    public void FinishUndo()
    {
        if (undo is not { } u) return;
        u.timer.Dispose();
        undo = null;
        Toast.Dismiss();
        pendingDeletes.Add(u.note.id);
        StoreLocal();
        PushDeletes();
    }

    // The account

    void ScheduleSave(string id)
    {
        if (saveTimers.Remove(id, out var old)) old.Dispose();
        var t = new System.Windows.Forms.Timer { Interval = 1000 };
        t.Tick += (_, _) => { t.Dispose(); saveTimers.Remove(id); Push(id); };
        saveTimers[id] = t;
        t.Start();
    }

    static JsonObject Row(StickyNote n)
    {
        var frames = new JsonObject();
        foreach (var (k, f) in n.frames)
        {
            var d = new JsonObject { ["x"] = f.x, ["y"] = f.y, ["w"] = f.w, ["h"] = f.h };
            if (f.hidden != null) d["hidden"] = f.hidden;
            frames[k] = d;
        }
        return new JsonObject { ["id"] = n.id, ["body"] = n.body, ["color"] = n.color, ["show_web"] = n.showWeb, ["frames"] = frames };
    }

    static bool Ok(JsonNode? r) => r?["ok"] is JsonValue v && v.TryGetValue<bool>(out var b) && b;

    async void Push(string id)
    {
        if (!calendar.SignedIn || !notes.TryGetValue(id, out var n) || !n.dirty) return;
        string body = n.body, color = n.color; bool web = n.showWeb;
        var r = await calendar.Call("return typeof deskNoteSave === 'function' ? await deskNoteSave(n) : null", new JsonObject { ["n"] = Row(n) });
        if (!Ok(r)) return;
        // Typed again while it was saving: that newer text saves next.
        if (notes.TryGetValue(id, out var cur) && cur.body == body && cur.color == color && cur.showWeb == web)
        {
            cur.dirty = false;
            if (r!["row"]?["updated_at"] is JsonValue u && u.TryGetValue<string>(out var at)) cur.updatedAt = at;
            StoreLocal();
        }
    }

    async void PushDeletes()
    {
        if (!calendar.SignedIn) return;
        foreach (var id in pendingDeletes.ToList())
        {
            var r = await calendar.Call("return typeof deskNoteDelete === 'function' ? await deskNoteDelete(id) : null", new JsonObject { ["id"] = id });
            if (!Ok(r)) continue;
            pendingDeletes.Remove(id);
            StoreLocal();
        }
    }

    /// Signed in (or the page reloaded): deletions go first, then the
    /// account's notes are read and joined with this PC's.
    public async void PageState(bool signedIn)
    {
        if (!signedIn) return;
        PushDeletes();
        var r = await calendar.Call("return typeof deskNotesList === 'function' ? await deskNotesList() : null") as JsonObject;
        if (r == null || r["error"] != null || !(r["signedIn"] is JsonValue s && s.TryGetValue<bool>(out var si) && si) || r["rows"] is not JsonArray rows) return;
        var seen = new HashSet<string>();
        foreach (var row in rows.OfType<JsonObject>())
        {
            if (row["id"]?.GetValue<string>() is not string id || pendingDeletes.Contains(id)) continue;
            seen.Add(id);
            Apply(row);
        }
        // Saved before and gone from the account now: deleted elsewhere.
        foreach (var (id, n) in notes.ToList()) if (!seen.Contains(id) && !n.dirty) Drop(id);
        foreach (var (id, n) in notes.ToList()) if (n.dirty) Push(id);
        StoreLocal();
    }

    /// A change from another device or the site (realtime through the page).
    public void RemoteChange(JsonObject data)
    {
        if (data["event"]?.GetValue<string>() == "DELETE")
        {
            if (data["id"]?.GetValue<string>() is string id && !(notes.TryGetValue(id, out var n) && n.dirty)) { Drop(id); StoreLocal(); }
            return;
        }
        if (data["row"] is JsonObject row) { Apply(row); StoreLocal(); }
    }

    void Apply(JsonObject row)
    {
        if (row["id"]?.GetValue<string>() is not string id) return;
        if (notes.TryGetValue(id, out var cur) && cur.dirty) return;
        var frames = new Dictionary<string, NoteFrame>();
        if (row["frames"] is JsonObject fr)
            foreach (var (k, v) in fr)
            {
                if (v is not JsonObject d) continue;
                try
                {
                    frames[k] = new NoteFrame { x = d["x"]!.GetValue<double>(), y = d["y"]!.GetValue<double>(), w = d["w"]!.GetValue<double>(), h = d["h"]!.GetValue<double>(),
                        hidden = d["hidden"] is JsonValue hv && hv.TryGetValue<bool>(out var hb) ? hb : null };
                }
                catch { }
            }
        // This PC's own place stays as it is here.
        if (cur != null && cur.frames.TryGetValue(Device, out var mine)) frames[Device] = mine;
        var n = new StickyNote
        {
            id = id,
            body = row["body"]?.GetValue<string>() ?? "",
            color = row["color"]?.GetValue<string>() ?? NoteColor.All[0].Hex,
            showWeb = row["show_web"] is JsonValue sw && sw.TryGetValue<bool>(out var swb) && swb,
            frames = frames,
            updatedAt = row["updated_at"]?.GetValue<string>() ?? "",
        };
        var isNew = cur == null;
        notes[id] = n;
        if (windows.TryGetValue(id, out var w) && !w.IsDisposed) w.UpdateFrom(n);
        else if (isNew && !(n.frames.GetValueOrDefault(Device)?.hidden ?? false) && Prefs.NotesOn) WindowFor(id).Show();
    }

    void Drop(string id)
    {
        if (windows.Remove(id, out var w)) w.Close();
        notes.Remove(id);
    }

    /// --selftest: one note window, made and thrown away.
    public static void SelfTest()
    {
        var n = new StickyNote { id = "selftest" };
        using var f = new NoteForm(n, new Rectangle(-32000, -32000, 240, 220), null);
        _ = f.Handle;
    }
}

/// A note's window: typed plain text on its colour, moved by its top bar,
/// resized from its edges. ✕ hides it on this PC; Delete is in its menu.
internal sealed class NoteForm : Form
{
    readonly string id;
    readonly NotesStore? store;
    readonly TextBox text = new() { Multiline = true, BorderStyle = BorderStyle.None, ScrollBars = ScrollBars.None, AcceptsReturn = true, AcceptsTab = false };
    readonly Panel bar = new() { Dock = DockStyle.Top, Height = 28 };
    bool showWeb;
    string colorHex;
    bool applying;
    const int Grip = 7;

    public NoteForm(StickyNote note, Rectangle frame, NotesStore? store)
    {
        id = note.id;
        this.store = store;
        showWeb = note.showWeb;
        colorHex = note.color;
        Text = L("Sticky note");
        Icon = DeskApp.AppIcon;
        FormBorderStyle = FormBorderStyle.None;
        ShowInTaskbar = false;
        StartPosition = FormStartPosition.Manual;
        Bounds = frame;
        MinimumSize = new Size(160, 120);
        Font = new Font("Segoe UI", 10.5f);
        // The window's own edge, where the resize arrows are (WndProc).
        Padding = new Padding(3);

        text.Dock = DockStyle.Fill;
        text.Text = note.body.Replace("\r\n", "\n").Replace("\n", "\r\n");
        text.ForeColor = Color.FromArgb(0x26, 0x24, 0x1A);
        text.TextChanged += (_, _) => { if (!applying) store?.Edited(id, body: text.Text.Replace("\r\n", "\n")); };
        var textHolder = new Panel { Dock = DockStyle.Fill, Padding = new Padding(10, 2, 8, 8) };
        textHolder.Controls.Add(text);

        var tools = new FlowLayoutPanel { Dock = DockStyle.Right, AutoSize = true, WrapContents = false, Padding = new Padding(0, 6, 4, 0), BackColor = Color.Transparent };
        for (var i = 0; i < NoteColor.All.Length; i++)
        {
            var c = NoteColor.All[i];
            var b = new Swatch(NoteColor.Of(c.Hex)) { Margin = new Padding(2, 2, 2, 0) };
            new ToolTip().SetToolTip(b, L(c.Name));
            b.AccessibleName = L(c.Name);
            var hex = c.Hex;
            b.Click += (_, _) => { colorHex = hex; Paint2(); store?.Edited(id, color: hex); };
            tools.Controls.Add(b);
        }
        var more = new BarButton(BarButton.Kind.More) { Margin = new Padding(6, 0, 0, 0) };
        more.AccessibleName = L("More");
        new ToolTip().SetToolTip(more, L("More"));
        more.Click += (_, _) => ShowMenu(more);
        tools.Controls.Add(more);
        var close = new BarButton(BarButton.Kind.Close) { Margin = new Padding(2, 0, 0, 0) };
        close.AccessibleName = L("Close");
        close.Click += (_, _) => { Hide(); store?.Edited(id, hidden: true); };
        tools.Controls.Add(close);
        bar.Controls.Add(tools);
        bar.MouseDown += DragByBar;

        Controls.Add(textHolder);
        Controls.Add(bar);
        Paint2();
        // After a move or a resize (WM_EXITSIZEMOVE), not on every pixel.
        ResizeEnd += (_, _) => store?.Edited(id, frame: Bounds);
    }

    protected override CreateParams CreateParams
    {
        get
        {
            var cp = base.CreateParams;
            cp.ClassStyle |= 0x00020000; // CS_DROPSHADOW
            cp.ExStyle |= (int)Native.WS_EX_TOOLWINDOW;
            return cp;
        }
    }

    public void FocusText() { text.Focus(); text.SelectionStart = text.TextLength; }

    void Paint2()
    {
        var c = NoteColor.Of(colorHex);
        BackColor = c;
        bar.BackColor = ControlPaint.Dark(c, 0.02f);
        text.BackColor = c;
        foreach (Control ch in Controls) if (ch is Panel p && p != bar) p.BackColor = c;
    }

    public void UpdateFrom(StickyNote n)
    {
        showWeb = n.showWeb;
        if (colorHex != n.color) { colorHex = n.color; Paint2(); }
        var body = n.body.Replace("\r\n", "\n").Replace("\n", "\r\n");
        // Never under the person's fingers: a note being typed in keeps its text.
        if (text.Text != body && !(ContainsFocus && text.Focused))
        {
            applying = true;
            text.Text = body;
            applying = false;
        }
    }

    void ShowMenu(Control at)
    {
        var m = new ContextMenuStrip();
        var web = new ToolStripMenuItem(L("Also show on the site and phone")) { Checked = showWeb };
        web.Click += (_, _) => { showWeb = !showWeb; store?.Edited(id, showWeb: showWeb); };
        m.Items.Add(web);
        m.Items.Add(new ToolStripSeparator());
        var del = new ToolStripMenuItem(L("Delete note"));
        del.Click += (_, _) => store?.Delete(id);
        m.Items.Add(del);
        m.Show(at, new Point(0, at.Height + 2));
    }

    [DllImport("user32.dll")] static extern bool ReleaseCapture();
    [DllImport("user32.dll")] static extern IntPtr SendMessage(IntPtr h, int msg, IntPtr w, IntPtr l);

    void DragByBar(object? sender, MouseEventArgs e)
    {
        if (e.Button != MouseButtons.Left) return;
        ReleaseCapture();
        SendMessage(Handle, 0xA1 /* WM_NCLBUTTONDOWN */, new IntPtr(2) /* HTCAPTION */, IntPtr.Zero);
    }

    /// Resizing from the edges of a window with no border.
    protected override void WndProc(ref Message m)
    {
        const int WM_NCHITTEST = 0x84;
        base.WndProc(ref m);
        if (m.Msg != WM_NCHITTEST) return;
        var p = PointToClient(new Point((short)(m.LParam.ToInt64() & 0xFFFF), (short)((m.LParam.ToInt64() >> 16) & 0xFFFF)));
        bool l = p.X < Grip, r = p.X >= ClientSize.Width - Grip, t = p.Y < Grip, b = p.Y >= ClientSize.Height - Grip;
        if (t && l) m.Result = 13; else if (t && r) m.Result = 14;
        else if (b && l) m.Result = 16; else if (b && r) m.Result = 17;
        else if (l) m.Result = 10; else if (r) m.Result = 11;
        else if (t) m.Result = 12; else if (b) m.Result = 15;
    }
}

/// A small colour square in a note's bar.
internal sealed class Swatch : Control
{
    public Swatch(Color c)
    {
        BackColor = c;
        Size = new Size(13, 13);
        Cursor = Cursors.Hand;
        SetStyle(ControlStyles.Selectable, true);
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        using var pen = new Pen(Color.FromArgb(64, 0, 0, 0));
        e.Graphics.DrawRectangle(pen, 0, 0, Width - 1, Height - 1);
    }
}

/// The bar's two marks, drawn: three dots (More) and the close cross.
internal sealed class BarButton : Control
{
    public enum Kind { More, Close }
    readonly Kind kind;

    public BarButton(Kind kind)
    {
        this.kind = kind;
        Size = new Size(18, 18);
        Cursor = Cursors.Hand;
        SetStyle(ControlStyles.SupportsTransparentBackColor | ControlStyles.OptimizedDoubleBuffer | ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint, true);
        BackColor = Color.Transparent;
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        var g = e.Graphics;
        g.SmoothingMode = System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
        var ink = Color.FromArgb(140, 0, 0, 0);
        if (kind == Kind.More)
        {
            using var b = new SolidBrush(ink);
            for (var i = 0; i < 3; i++) g.FillEllipse(b, 3 + i * 5, Height / 2 - 1.5f, 3, 3);
        }
        else
        {
            using var p = new Pen(ink, 1.6f) { StartCap = System.Drawing.Drawing2D.LineCap.Round, EndCap = System.Drawing.Drawing2D.LineCap.Round };
            g.DrawLine(p, 5, 5, Width - 5, Height - 5);
            g.DrawLine(p, Width - 5, 5, 5, Height - 5);
        }
    }
}
