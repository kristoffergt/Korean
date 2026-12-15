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
    /// The Mac's "Behind icons" (kept for the Mac's own frame; not used on Windows).
    public bool? behind { get; set; }
    public Rectangle Rect => new((int)x, (int)y, (int)w, (int)h);
    public static NoteFrame From(Rectangle r, bool? hidden = null) => new() { x = r.X, y = r.Y, w = r.Width, h = r.Height, hidden = hidden };
}

/// A note's look, the sticky_notes.style column (the Mac's NoteStyle): paper
/// plain|lined|grid, font rounded|hand|serif|mono, size s|m|l, see
/// (see-through), min (folded to its strip). A missing key is the default.
internal sealed class NoteStyle
{
    public string? paper { get; set; }
    public string? font { get; set; }
    public string? size { get; set; }
    public bool? see { get; set; }
    public bool? min { get; set; }
    /// "paper" = the Handmade look (warm paper, a holder, a sticker); null = Clean.
    public string? look { get; set; }
    /// Handmade only: "tape" (the default), "pin" or "none".
    public string? holder { get; set; }
    /// Handmade only: "heart", "star", "flower", "smile"; null = none.
    public string? sticker { get; set; }

    public bool Handmade => look == "paper";
    public string Holder => holder is "pin" or "none" ? holder : "tape";
    public string? Sticker => sticker is "heart" or "star" or "flower" or "smile" ? sticker : null;

    public string Paper => paper is "lined" or "grid" ? paper : "plain";
    /// A Handmade note writes by hand unless another font was picked.
    public string Font => font is "rounded" or "hand" or "serif" or "mono" ? font : Handmade ? "hand" : "rounded";
    public string Size => size is "s" or "l" ? size : "m";
    public bool See => see == true;
    public bool Folded => min == true;

    public NoteStyle Copy() => new() { paper = paper, font = font, size = size, see = see, min = min, look = look, holder = holder, sticker = sticker };
    public bool Same(NoteStyle? o) => o != null && o.paper == paper && o.font == font && o.size == size && o.see == see && o.min == min
        && o.look == look && o.holder == holder && o.sticker == sticker;

    public JsonObject Json()
    {
        var d = new JsonObject();
        if (paper != null) d["paper"] = paper;
        if (font != null) d["font"] = font;
        if (size != null) d["size"] = size;
        if (see != null) d["see"] = see;
        if (min != null) d["min"] = min;
        if (look != null) d["look"] = look;
        if (holder != null) d["holder"] = holder;
        if (sticker != null) d["sticker"] = sticker;
        return d;
    }

    public static NoteStyle From(JsonObject? d)
    {
        static string? S(JsonNode? n) => n is JsonValue v && v.TryGetValue<string>(out var s) ? s : null;
        static bool? B(JsonNode? n) => n is JsonValue v && v.TryGetValue<bool>(out var b) ? b : null;
        return new NoteStyle { paper = S(d?["paper"]), font = S(d?["font"]), size = S(d?["size"]), see = B(d?["see"]), min = B(d?["min"]),
            look = S(d?["look"]), holder = S(d?["holder"]), sticker = S(d?["sticker"]) };
    }
}

/// One note as kept on this PC (the Mac keeps the same fields).
internal sealed class StickyNote
{
    public string id { get; set; } = "";
    public string body { get; set; } = "";
    public string color { get; set; } = NoteColor.All[0].Hex;
    public bool showWeb { get; set; }
    /// The look (null on notes kept before looks existed: the default).
    public NoteStyle? style { get; set; }
    /// Each device's place for the note, by Prefs.DeviceId (here: screen pixels, top left).
    public Dictionary<string, NoteFrame> frames { get; set; } = new();
    public string updatedAt { get; set; } = "";
    /// Changed here and not yet saved to the account.
    public bool dirty { get; set; }
}

/// The colours a note can be: sticky-note paper (the Mac's NoteColor and the
/// site's STICKY_PAPER_OLD). The first six pastels are still stored on older
/// notes and paint as their paper; a new pick stores the new hex.
internal static class NoteColor
{
    public static readonly (string Hex, string Name)[] All =
    {
        ("#FFE873", "Yellow"), ("#FFBCD3", "Pink"), ("#C3EDA5", "Green"),
        ("#AFD8FF", "Blue"), ("#D9C6FF", "Purple"), ("#E2DFD6", "Grey"),
    };
    static readonly Dictionary<string, string> old = new()
    {
        ["FFF2A8"] = "#FFE873", ["FFD1DC"] = "#FFBCD3", ["CDEFC4"] = "#C3EDA5",
        ["CDE4FF"] = "#AFD8FF", ["E3D4FF"] = "#D9C6FF", ["E8E8E8"] = "#E2DFD6",
    };
    /// The ink on every paper: dark and warm.
    public static readonly Color Ink = Color.FromArgb(0x2B, 0x26, 0x1A);

    public static string Paper(string hex)
    {
        var s = hex.Trim().TrimStart('#').ToUpperInvariant();
        return old.TryGetValue(s, out var n) ? n : "#" + s;
    }

    public static int IndexOf(string hex)
    {
        var p = Paper(hex);
        return Array.FindIndex(All, c => string.Equals(c.Hex, p, StringComparison.OrdinalIgnoreCase));
    }

    public static Color Of(string hex)
    {
        var s = Paper(hex).TrimStart('#');
        return s.Length == 6 && int.TryParse(s, System.Globalization.NumberStyles.HexNumber, null, out var v)
            ? Color.FromArgb((v >> 16) & 0xFF, (v >> 8) & 0xFF, v & 0xFF)
            : Color.FromArgb(0xFF, 0xE8, 0x73);
    }

    /// A few percent darker (the strip) or more (the ruling).
    public static Color Darker(Color c, double k) => Color.FromArgb((int)(c.R * (1 - k)), (int)(c.G * (1 - k)), (int)(c.B * (1 - k)));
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
        var (color, style) = DefaultLook;
        notes[id] = new StickyNote { id = id, color = color, style = style, updatedAt = DateTime.UtcNow.ToString("o"), dirty = true };
        var w = WindowFor(id);
        StoreLocal();
        w.Show();
        w.Activate();
        w.FocusText();
        ScheduleSave(id);
    }

    // Edits from a window

    public void Edited(string id, string? body = null, string? color = null, bool? showWeb = null, NoteStyle? style = null, Rectangle? frame = null, bool? hidden = null)
    {
        if (!notes.TryGetValue(id, out var n)) return;
        if (body != null) n.body = body.Length > 20000 ? body[..20000] : body;
        if (color != null) n.color = color;
        if (showWeb != null) n.showWeb = showWeb.Value;
        if (style != null) n.style = style.Copy();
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
        var w = WindowFor(u.note.id);
        if (Prefs.NotesShown) w.Show();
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

    /// The look a new note starts with on this PC ("Use as default for new notes").
    static (string color, NoteStyle style) DefaultLook
    {
        get
        {
            var d = Prefs.NoteDefaultLook;
            var st = NoteStyle.From(d?["style"] as JsonObject);
            st.min = null;
            var c = d?["color"] is JsonValue v && v.TryGetValue<string>(out var s) ? s : NoteColor.All[0].Hex;
            return (c, st);
        }
    }

    public void MakeDefault(string id)
    {
        if (!notes.TryGetValue(id, out var n)) return;
        var st = (n.style ?? new NoteStyle()).Copy();
        st.min = null;
        Prefs.NoteDefaultLook = new JsonObject { ["color"] = NoteColor.Paper(n.color), ["style"] = st.Json() };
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
            if (f.behind != null) d["behind"] = f.behind;
            frames[k] = d;
        }
        return new JsonObject { ["id"] = n.id, ["body"] = n.body, ["color"] = n.color, ["show_web"] = n.showWeb, ["style"] = (n.style ?? new NoteStyle()).Json(), ["frames"] = frames };
    }

    static bool Ok(JsonNode? r) => r?["ok"] is JsonValue v && v.TryGetValue<bool>(out var b) && b;

    async void Push(string id)
    {
        if (!calendar.SignedIn || !notes.TryGetValue(id, out var n) || !n.dirty) return;
        string body = n.body, color = n.color; bool web = n.showWeb; var style = (n.style ?? new NoteStyle()).Copy();
        var r = await calendar.Call("return typeof deskNoteSave === 'function' ? await deskNoteSave(n) : null", new JsonObject { ["n"] = Row(n) });
        if (!Ok(r)) return;
        // Typed again while it was saving: that newer text saves next.
        if (notes.TryGetValue(id, out var cur) && cur.body == body && cur.color == color && cur.showWeb == web && style.Same(cur.style ?? new NoteStyle()))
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
                        hidden = d["hidden"] is JsonValue hv && hv.TryGetValue<bool>(out var hb) ? hb : null,
                        behind = d["behind"] is JsonValue bv && bv.TryGetValue<bool>(out var bb) ? bb : null };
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
            // Before the style column exists the row has none: keep this PC's.
            style = row["style"] is JsonObject so ? NoteStyle.From(so) : cur?.style,
            frames = frames,
            updatedAt = row["updated_at"]?.GetValue<string>() ?? "",
        };
        var isNew = cur == null;
        notes[id] = n;
        if (windows.TryGetValue(id, out var w) && !w.IsDisposed) w.UpdateFrom(n);
        else if (isNew && !(n.frames.GetValueOrDefault(Device)?.hidden ?? false) && Prefs.NotesShown) WindowFor(id).Show();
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

/// A note's window: a piece of paper with no title bar. Typed plain text on
/// its colour, moved by its top strip, resized from its edges or the corner
/// grip. The ✕, the fold, the colours and More show only while the pointer
/// is over the note or it is being typed in. ✕ hides it on this PC; Delete
/// is in its menu. Its look (NoteStyle) is chosen in More; folded, only the
/// strip and the first line show. ("Behind icons" is the Mac's only.)
internal sealed class NoteForm : Form
{
    readonly string id;
    readonly NotesStore? store;
    readonly NoteTextBox text = new() { Multiline = true, BorderStyle = BorderStyle.None, ScrollBars = ScrollBars.None, AcceptsReturn = true, AcceptsTab = false };
    readonly Panel bar = new() { Dock = DockStyle.Top };
    readonly Panel textHolder = new() { Dock = DockStyle.Fill };
    readonly FlowLayoutPanel left = new() { Dock = DockStyle.Left, AutoSize = true, WrapContents = false, BackColor = Color.Transparent };
    readonly FlowLayoutPanel tools = new() { Dock = DockStyle.Right, AutoSize = true, WrapContents = false, BackColor = Color.Transparent };
    readonly Label title = new() { Dock = DockStyle.Fill, AutoEllipsis = true, TextAlign = ContentAlignment.MiddleLeft, BackColor = Color.Transparent };
    readonly GripBox grip = new();
    readonly BarButton fold = new(BarButton.Kind.FoldUp);
    readonly List<Swatch> swatches = new();
    readonly System.Windows.Forms.Timer hover = new() { Interval = 150 };
    bool showWeb;
    string colorHex;
    NoteStyle style;
    bool applying;
    bool controlsOn = true;
    int fullHeight;
    const int Grip = 6;
    int StripH => LogicalToDeviceUnits(22);
    int FoldedH => StripH + 2 * Padding.Top + LogicalToDeviceUnits(2);

    public NoteForm(StickyNote note, Rectangle frame, NotesStore? store)
    {
        id = note.id;
        this.store = store;
        showWeb = note.showWeb;
        colorHex = note.color;
        style = (note.style ?? new NoteStyle()).Copy();
        Text = L("Sticky note");
        Icon = DeskApp.AppIcon;
        FormBorderStyle = FormBorderStyle.None;
        ShowInTaskbar = false;
        StartPosition = FormStartPosition.Manual;
        Bounds = frame;
        fullHeight = Math.Max(frame.Height, 120);
        MinimumSize = new Size(160, 120);
        Font = new Font("Segoe UI", 10.5f);
        // The window's own edge, where the resize arrows are (WndProc).
        Padding = new Padding(3);
        bar.Height = StripH;

        text.Dock = DockStyle.Fill;
        text.Text = note.body.Replace("\r\n", "\n").Replace("\n", "\r\n");
        text.ForeColor = NoteColor.Ink;
        text.TextChanged += (_, _) =>
        {
            title.Text = FirstLine(text.Text);
            if (!applying) store?.Edited(id, body: text.Text.Replace("\r\n", "\n"));
        };
        text.GotFocus += (_, _) => SyncControls();
        text.LostFocus += (_, _) => SyncControls();
        // About 12px from the paper's edge, like the Mac.
        textHolder.Padding = new Padding(LogicalToDeviceUnits(9), LogicalToDeviceUnits(4), LogicalToDeviceUnits(6), LogicalToDeviceUnits(10));
        textHolder.Controls.Add(text);
        grip.Anchor = AnchorStyles.Right | AnchorStyles.Bottom;
        grip.MouseDown += (_, e) =>
        {
            if (e.Button != MouseButtons.Left) return;
            ReleaseCapture();
            SendMessage(Handle, 0xA1 /* WM_NCLBUTTONDOWN */, new IntPtr(17) /* HTBOTTOMRIGHT */, IntPtr.Zero);
        };
        textHolder.Controls.Add(grip);
        grip.BringToFront();
        textHolder.Resize += (_, _) => grip.Location = new Point(textHolder.Width - grip.Width, textHolder.Height - grip.Height);

        // The strip: ✕ and the fold at the left, the colours and More at the right.
        left.Padding = new Padding(LogicalToDeviceUnits(2), LogicalToDeviceUnits(2), 0, 0);
        var close = new BarButton(BarButton.Kind.Close) { Margin = new Padding(0) };
        close.AccessibleName = L("Close");
        new ToolTip().SetToolTip(close, L("Close"));
        close.Click += (_, _) => { Hide(); store?.Edited(id, hidden: true); };
        fold.Margin = new Padding(0);
        fold.Click += (_, _) => SetFolded(!style.Folded);
        left.Controls.Add(close);
        left.Controls.Add(fold);

        tools.Padding = new Padding(0, LogicalToDeviceUnits(4), LogicalToDeviceUnits(3), 0);
        for (var i = 0; i < NoteColor.All.Length; i++)
        {
            var c = NoteColor.All[i];
            var b = new Swatch(NoteColor.Of(c.Hex)) { Margin = new Padding(1, 1, 1, 0) };
            new ToolTip().SetToolTip(b, L(c.Name));
            b.AccessibleName = L(c.Name);
            var hex = c.Hex;
            b.Click += (_, _) => { colorHex = hex; Paint2(); store?.Edited(id, color: hex); };
            tools.Controls.Add(b);
            swatches.Add(b);
        }
        var more = new BarButton(BarButton.Kind.More) { Margin = new Padding(4, 0, 0, 0) };
        more.AccessibleName = L("More");
        new ToolTip().SetToolTip(more, L("More"));
        more.Click += (_, _) => ShowMenu(more);
        tools.Controls.Add(more);

        title.ForeColor = Color.FromArgb(0xD9, NoteColor.Ink);
        title.Padding = new Padding(LogicalToDeviceUnits(6), LogicalToDeviceUnits(1), 0, 0);
        title.MouseDown += StripMouseDown;
        bar.Controls.Add(title);
        bar.Controls.Add(left);
        bar.Controls.Add(tools);
        bar.MouseDown += StripMouseDown;
        bar.Paint += (_, e) =>
        {
            if (style.Handmade) { Handmade.DrawStrip(e.Graphics, bar.ClientRectangle, id, NoteColor.Of(colorHex), style, controlsOn); return; }
            using var line = new Pen(NoteColor.Darker(BackColor, 0.07));
            e.Graphics.DrawLine(line, 0, bar.Height - 1, bar.Width, bar.Height - 1);
        };

        Controls.Add(textHolder);
        Controls.Add(bar);
        ApplyStyle();
        ApplyFold();
        if (style.Folded) Height = FoldedH;
        // After a move or a resize (WM_EXITSIZEMOVE), not on every pixel.
        ResizeEnd += (_, _) =>
        {
            if (!style.Folded) fullHeight = Height;
            store?.Edited(id, frame: SavedFrame);
        };
        hover.Tick += (_, _) => SyncControls();
        hover.Start();
        SyncControls(force: true);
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

    [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int value, int size);

    protected override void OnHandleCreated(EventArgs e)
    {
        base.OnHandleCreated(e);
        // Windows 11: small rounded corners (DWMWA_WINDOW_CORNER_PREFERENCE = DWMWCP_ROUNDSMALL).
        var pref = 3;
        try { DwmSetWindowAttribute(Handle, 33, ref pref, sizeof(int)); } catch { }
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing) hover.Dispose();
        base.Dispose(disposing);
    }

    public void FocusText()
    {
        if (style.Folded) SetFolded(false);
        text.Focus();
        text.SelectionStart = text.TextLength;
    }

    static string FirstLine(string s) => s.Split('\n').Select(l => l.Trim()).FirstOrDefault(l => l.Length > 0) ?? "";

    void Paint2()
    {
        // Handmade: a slightly warmer paper and no darker strip.
        var c = style.Handmade ? Handmade.Warm(NoteColor.Of(colorHex)) : NoteColor.Of(colorHex);
        BackColor = c;
        bar.BackColor = style.Handmade ? c : NoteColor.Darker(c, 0.045);
        textHolder.BackColor = c;
        text.BackColor = c;
        text.Ruling = NoteColor.Darker(c, style.Paper == "lined" ? 0.13 : 0.09);
        grip.Ink = NoteColor.Darker(c, 0.35);
        var cur = NoteColor.IndexOf(colorHex);
        for (var i = 0; i < swatches.Count; i++) swatches[i].Picked = i == cur;
        // See-through: the whole note at about 85%.
        Opacity = style.See ? 0.85 : 1;
        bar.Invalidate();
        text.Invalidate();
    }

    void ApplyStyle()
    {
        float pt = style.Size == "s" ? 9.75f : style.Size == "l" ? 13.5f : 11.25f;
        var family = style.Font switch { "hand" => "Segoe Print", "serif" => "Georgia", "mono" => "Consolas", _ => "Segoe UI" };
        if (style.Font == "mono") pt -= 0.75f;
        if (style.Font == "hand") pt -= 0.75f;
        text.Font = new Font(family, pt);
        text.Paper = style.Paper;
        title.Font = new Font(family, Math.Min(pt, 10.5f));
        title.Text = FirstLine(text.Text);
        Paint2();
    }

    void SetStyle(Action<NoteStyle> change)
    {
        change(style);
        ApplyStyle();
        store?.Edited(id, style: style);
    }

    void SetFolded(bool on)
    {
        if (on == style.Folded) return;
        if (on) { fullHeight = Height; if (text.Focused) bar.Focus(); }
        style.min = on ? true : null;
        ApplyFold();
        Height = on ? FoldedH : fullHeight;
        store?.Edited(id, style: style, frame: SavedFrame);
    }

    void ApplyFold()
    {
        textHolder.Visible = !style.Folded;
        MinimumSize = style.Folded ? new Size(160, FoldedH) : new Size(160, 120);
        MaximumSize = style.Folded ? new Size(10000, FoldedH) : Size.Empty;
        fold.Mark = style.Folded ? BarButton.Kind.FoldDown : BarButton.Kind.FoldUp;
        fold.AccessibleName = style.Folded ? L("Unfold") : L("Fold");
        new ToolTip().SetToolTip(fold, fold.AccessibleName);
        title.Text = FirstLine(text.Text);
        SyncControls(force: true);
    }

    /// Folded, the saved frame keeps the unfolded height.
    Rectangle SavedFrame => style.Folded ? new Rectangle(Left, Top, Width, fullHeight) : Bounds;

    /// At rest the note is just paper (a folded one shows its first line).
    void SyncControls(bool force = false)
    {
        if (IsDisposed) return;
        var on = Visible && (Bounds.Contains(Cursor.Position) || text.Focused);
        if (on == controlsOn && !force) return;
        controlsOn = on;
        left.Visible = on;
        tools.Visible = on;
        title.Visible = style.Folded;
        grip.Visible = on && !style.Folded;
        bar.Invalidate();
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
        var next = (n.style ?? new NoteStyle()).Copy();
        if (!next.Same(style))
        {
            var wasFolded = style.Folded;
            if (next.Folded && !wasFolded) fullHeight = Height;
            style = next;
            ApplyStyle();
            if (next.Folded != wasFolded) { ApplyFold(); Height = next.Folded ? FoldedH : fullHeight; }
        }
    }

    static readonly (string Key, string Word)[] Looks = { ("clean", "Clean"), ("paper", "Handmade") };
    static readonly (string Key, string Word)[] Holders = { ("tape", "Washi tape"), ("pin", "Pin"), ("none", "None") };
    static readonly (string Key, string Word)[] Stickers = { ("none", "None"), ("heart", "Heart"), ("star", "Star"), ("flower", "Flower"), ("smile", "Smiley") };
    static readonly (string Key, string Word)[] Papers = { ("plain", "Plain"), ("lined", "Lined"), ("grid", "Grid") };
    static readonly (string Key, string Word)[] Fonts = { ("rounded", "Rounded"), ("hand", "Handwriting"), ("serif", "Serif"), ("mono", "Mono") };
    static readonly (string Key, string Word)[] Sizes = { ("s", "Small"), ("m", "Medium"), ("l", "Large") };

    void ShowMenu(Control at)
    {
        var m = new ContextMenuStrip();
        ToolStripMenuItem Sub(string word, (string Key, string Word)[] items, string current, string dflt, Action<NoteStyle, string?> set)
        {
            var s = new ToolStripMenuItem(L(word));
            foreach (var (key, w) in items)
            {
                var i = new ToolStripMenuItem(L(w)) { Checked = key == current };
                i.Click += (_, _) => SetStyle(st => set(st, key == dflt ? null : key));
                s.DropDownItems.Add(i);
            }
            return s;
        }
        m.Items.Add(Sub("Look", Looks, style.Handmade ? "paper" : "clean", "clean", (st, v) => st.look = v));
        if (style.Handmade)
        {
            m.Items.Add(Sub("Holder", Holders, style.Holder, "tape", (st, v) => st.holder = v));
            m.Items.Add(Sub("Sticker", Stickers, style.Sticker ?? "none", "none", (st, v) => st.sticker = v));
        }
        m.Items.Add(new ToolStripSeparator());
        m.Items.Add(Sub("Paper", Papers, style.Paper, "plain", (st, v) => st.paper = v));
        // A picked font is stored as picked: Handmade's own default is Handwriting.
        m.Items.Add(Sub("Font", Fonts, style.Font, "", (st, v) => st.font = v));
        m.Items.Add(Sub("Text size", Sizes, style.Size, "m", (st, v) => st.size = v));
        var see = new ToolStripMenuItem(L("See-through")) { Checked = style.See };
        see.Click += (_, _) => SetStyle(st => st.see = st.See ? null : true);
        m.Items.Add(see);
        m.Items.Add(new ToolStripSeparator());
        var def = new ToolStripMenuItem(L("Use as default for new notes"));
        def.Click += (_, _) => store?.MakeDefault(id);
        m.Items.Add(def);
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

    /// The strip drags the note; a double-click folds it.
    void StripMouseDown(object? sender, MouseEventArgs e)
    {
        if (e.Button != MouseButtons.Left) return;
        if (e.Clicks == 2) { SetFolded(!style.Folded); return; }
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
        // Folded: only the width changes.
        if (style.Folded) { t = false; b = false; }
        if (t && l) m.Result = 13; else if (t && r) m.Result = 14;
        else if (b && l) m.Result = 16; else if (b && r) m.Result = 17;
        else if (l) m.Result = 10; else if (r) m.Result = 11;
        else if (t) m.Result = 12; else if (b) m.Result = 15;
    }
}

/// The note's text box. On lined or grid paper it draws the ruling over its
/// own paint, one line under every line of text, in a darker shade of the paper.
internal sealed class NoteTextBox : TextBox
{
    public string Paper = "plain";
    public Color Ruling = Color.Gray;

    [DllImport("user32.dll")] static extern IntPtr SendMessage(IntPtr h, int msg, IntPtr w, IntPtr l);

    public NoteTextBox()
    {
        // Typing repaints only its own line: the ruling is drawn again after.
        TextChanged += (_, _) => { if (Paper != "plain") Invalidate(); };
    }

    protected override void WndProc(ref Message m)
    {
        base.WndProc(ref m);
        const int WM_PAINT = 0x0F, WM_VSCROLL = 0x115, WM_MOUSEWHEEL = 0x20A, WM_KEYUP = 0x101;
        if (m.Msg is WM_VSCROLL or WM_MOUSEWHEEL or WM_KEYUP && Paper != "plain") Invalidate();
        if (m.Msg != WM_PAINT || Paper == "plain" || !IsHandleCreated) return;
        using var g = CreateGraphics();
        using var pen = new Pen(Ruling);
        var lh = Math.Max(8, TextRenderer.MeasureText(g, "Ag", Font, new Size(1000, 1000), TextFormatFlags.NoPadding).Height);
        // The first line's top (EM_POSFROMCHAR of the first visible line).
        var first = (int)SendMessage(Handle, 0xCE /* EM_GETFIRSTVISIBLELINE */, IntPtr.Zero, IntPtr.Zero);
        var ch = (int)SendMessage(Handle, 0xBB /* EM_LINEINDEX */, new IntPtr(first), IntPtr.Zero);
        var pos = ch >= 0 && TextLength > 0 ? (int)SendMessage(Handle, 0xD6 /* EM_POSFROMCHAR */, new IntPtr(ch), IntPtr.Zero) : 0;
        var top = pos == -1 ? 0 : (short)((pos >> 16) & 0xFFFF);
        for (var y = top + lh - 1; y < ClientSize.Height; y += lh) g.DrawLine(pen, 0, y, ClientSize.Width, y);
        if (Paper == "grid")
            for (var x = 0; x < ClientSize.Width; x += lh) g.DrawLine(pen, x, 0, x, ClientSize.Height);
    }
}

/// The bottom-right corner: three short diagonal lines; a drag there resizes.
internal sealed class GripBox : Control
{
    public Color Ink = Color.Gray;

    public GripBox()
    {
        Size = new Size(12, 12);
        Cursor = Cursors.SizeNWSE;
        SetStyle(ControlStyles.SupportsTransparentBackColor | ControlStyles.OptimizedDoubleBuffer | ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint, true);
        BackColor = Color.Transparent;
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        var g = e.Graphics;
        g.SmoothingMode = System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
        using var p = new Pen(Ink, 1f);
        foreach (var k in new[] { 3, 6, 9 }) g.DrawLine(p, Width - 2, Height - 2 - k, Width - 2 - k, Height - 2);
    }
}

/// One colour in a note's strip: a small round dot, ringed when it is the note's.
internal sealed class Swatch : Control
{
    readonly Color dot;
    bool picked;
    public bool Picked { get => picked; set { picked = value; Invalidate(); } }

    public Swatch(Color c)
    {
        dot = c;
        Size = new Size(14, 14);
        Cursor = Cursors.Hand;
        SetStyle(ControlStyles.Selectable | ControlStyles.SupportsTransparentBackColor | ControlStyles.OptimizedDoubleBuffer | ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint, true);
        BackColor = Color.Transparent;
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        var g = e.Graphics;
        g.SmoothingMode = System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
        using var b = new SolidBrush(dot);
        g.FillEllipse(b, 2.5f, 2.5f, Width - 5, Height - 5);
        using var edge = new Pen(Color.FromArgb(72, 0, 0, 0), 0.8f);
        g.DrawEllipse(edge, 2.5f, 2.5f, Width - 5, Height - 5);
        if (picked)
        {
            using var ring = new Pen(Color.FromArgb(180, NoteColor.Ink), 1f);
            g.DrawEllipse(ring, 0.5f, 0.5f, Width - 2, Height - 2);
        }
    }
}

/// The strip's marks, drawn: three dots (More), the close cross and the fold chevron.
internal sealed class BarButton : Control
{
    public enum Kind { More, Close, FoldUp, FoldDown }
    Kind kind;
    public Kind Mark { get => kind; set { kind = value; Invalidate(); } }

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
        var ink = Color.FromArgb(150, NoteColor.Ink);
        using var p = new Pen(ink, 1.5f) { StartCap = System.Drawing.Drawing2D.LineCap.Round, EndCap = System.Drawing.Drawing2D.LineCap.Round };
        float cx = Width / 2f, cy = Height / 2f;
        switch (kind)
        {
            case Kind.More:
                using (var b = new SolidBrush(ink)) for (var i = -1; i <= 1; i++) g.FillEllipse(b, cx + i * 4.5f - 1.4f, cy - 1.4f, 2.8f, 2.8f);
                break;
            case Kind.Close:
                g.DrawLine(p, cx - 3.5f, cy - 3.5f, cx + 3.5f, cy + 3.5f);
                g.DrawLine(p, cx + 3.5f, cy - 3.5f, cx - 3.5f, cy + 3.5f);
                break;
            case Kind.FoldUp:
                g.DrawLines(p, new[] { new PointF(cx - 4, cy + 2), new PointF(cx, cy - 2), new PointF(cx + 4, cy + 2) });
                break;
            case Kind.FoldDown:
                g.DrawLines(p, new[] { new PointF(cx - 4, cy - 2), new PointF(cx, cy + 2), new PointF(cx + 4, cy - 2) });
                break;
        }
    }
}

/// The Handmade look as far as a Windows window goes (no tilt): the strip
/// carries the holder (washi tape or a pin) in its middle and the sticker at
/// its left while the controls are away. The same choices per note as the
/// Mac and the site (NoteLook there).
internal static class Handmade
{
    public static uint Seed(string id)
    {
        uint h = 2166136261;
        foreach (var b in System.Text.Encoding.UTF8.GetBytes(id)) { h ^= b; h *= 16777619; }
        return h;
    }

    static readonly string[] tapes = { "#F59AB5", "#8FD3C1", "#F5A3B8", "#F6CF5F", "#9CD9C4", "#F2A48E" };

    public static Color Warm(Color c) => Color.FromArgb((int)(c.R * 0.93 + 237 * 0.07), (int)(c.G * 0.93 + 209 * 0.07), (int)(c.B * 0.93 + 158 * 0.07));

    public static void DrawStrip(Graphics g, Rectangle r, string id, Color paper, NoteStyle st, bool controls)
    {
        g.SmoothingMode = System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
        var s = Seed(id);
        if (st.Holder == "tape")
        {
            var idx = Math.Max(0, Array.FindIndex(NoteColor.All, c => NoteColor.Of(c.Hex).ToArgb() == paper.ToArgb()));
            var tape = Color.FromArgb(170, NoteColor.Of(tapes[idx]));
            float w = Math.Min(78, r.Width * 0.42f), h = r.Height - 3;
            var state = g.Save();
            g.TranslateTransform(r.Width / 2f, r.Height / 2f);
            var tilt = (float)((s >> 13) % 5 + 2) * ((s % 1001) / 1000.0 * 5 - 2.5 > 0 ? -1 : 1);
            g.RotateTransform(tilt);
            using (var b = new SolidBrush(tape)) g.FillRectangle(b, -w / 2, -h / 2, w, h);
            using (var white = new SolidBrush(Color.FromArgb(120, 255, 255, 255)))
            {
                switch ((s >> 10) % 3)
                {
                    case 0:
                        for (var x = -w / 2; x < w / 2 - 3; x += 9) g.FillRectangle(white, x, -h / 2, 3.5f, h);
                        break;
                    case 1:
                        for (var y = -h / 2 + 3; y < h / 2; y += 6)
                            for (var x = -w / 2 + 3; x < w / 2 - 2; x += 9) g.FillEllipse(white, x - 1.6f, y - 1.6f, 3.2f, 3.2f);
                        break;
                    default:
                        using (var soft = new SolidBrush(Color.FromArgb(80, 255, 255, 255)))
                        {
                            for (var x = -w / 2; x < w / 2; x += 7) g.FillRectangle(soft, x, -h / 2, 3.5f, h);
                            for (var y = -h / 2; y < h / 2; y += 7) g.FillRectangle(soft, -w / 2, y, w, 3.5f);
                        }
                        break;
                }
            }
            g.Restore(state);
        }
        else if (st.Holder == "pin")
        {
            float cx = r.Width / 2f, cy = r.Height / 2f;
            using (var sh = new SolidBrush(Color.FromArgb(70, 0, 0, 0))) g.FillEllipse(sh, cx - 5, cy - 4, 13, 13);
            using (var red = new SolidBrush(Color.FromArgb(0xE0, 0x4E, 0x54))) g.FillEllipse(red, cx - 6.5f, cy - 6.5f, 13, 13);
            using (var hi = new SolidBrush(Color.FromArgb(200, 255, 255, 255))) g.FillEllipse(hi, cx - 3.6f, cy - 3.6f, 3.2f, 2.4f);
        }
        if (st.Sticker is string k && !controls) DrawSticker(g, k, new PointF(14, r.Height / 2f), 16, ((s >> 17) % 31) - 15f);
    }

    /// Our own small drawings (no emoji): a white edge, then the colour.
    public static void DrawSticker(Graphics g, string kind, PointF c, float size, float turn)
    {
        var state = g.Save();
        g.TranslateTransform(c.X, c.Y);
        g.RotateTransform(turn);
        using var path = new System.Drawing.Drawing2D.GraphicsPath();
        float k = size / 24f;
        Color fill;
        switch (kind)
        {
            case "heart":
                path.AddBezier(0, 8 * k, -6 * k, 3 * k, -10 * k, 0, -10 * k, -4 * k);
                path.AddBezier(-10 * k, -4 * k, -10 * k, -9 * k, -2 * k, -10 * k, 0, -5 * k);
                path.AddBezier(0, -5 * k, 2 * k, -10 * k, 10 * k, -9 * k, 10 * k, -4 * k);
                path.AddBezier(10 * k, -4 * k, 10 * k, 0, 6 * k, 3 * k, 0, 8 * k);
                fill = Color.FromArgb(0xF2, 0x6B, 0x8C);
                break;
            case "star":
                var pts = new PointF[10];
                for (var i = 0; i < 10; i++)
                {
                    var a = (i * 36 - 90) * Math.PI / 180; var rr = (i % 2 == 0 ? 10 : 4.8) * k;
                    pts[i] = new PointF((float)(Math.Cos(a) * rr), (float)(Math.Sin(a) * rr));
                }
                path.AddPolygon(pts);
                fill = Color.FromArgb(0xF9, 0xBC, 0x40);
                break;
            case "flower":
                for (var i = 0; i < 5; i++)
                {
                    var a = (i * 72 - 90) * Math.PI / 180;
                    path.AddEllipse((float)(Math.Cos(a) * 5.6 * k) - 4 * k, (float)(Math.Sin(a) * 5.6 * k) - 4 * k, 8 * k, 8 * k);
                }
                fill = Color.FromArgb(0xFA, 0x9E, 0xBC);
                break;
            default:
                path.AddEllipse(-10 * k, -10 * k, 20 * k, 20 * k);
                fill = Color.FromArgb(0xFF, 0xD6, 0x4D);
                break;
        }
        path.FillMode = System.Drawing.Drawing2D.FillMode.Winding;
        using (var edge = new Pen(Color.White, 3.5f) { LineJoin = System.Drawing.Drawing2D.LineJoin.Round }) g.DrawPath(edge, path);
        using (var b = new SolidBrush(fill)) g.FillPath(b, path);
        var ink = Color.FromArgb(0x4D, 0x33, 0x29);
        if (kind == "flower") using (var y = new SolidBrush(Color.FromArgb(0xFF, 0xD9, 0x5A))) g.FillEllipse(y, -3 * k, -3 * k, 6 * k, 6 * k);
        if (kind == "smile")
        {
            using var e = new SolidBrush(ink);
            g.FillEllipse(e, -4.5f * k, -3.5f * k, 2.2f * k, 3.2f * k);
            g.FillEllipse(e, 2.3f * k, -3.5f * k, 2.2f * k, 3.2f * k);
            using var m = new Pen(ink, 1.4f) { StartCap = System.Drawing.Drawing2D.LineCap.Round, EndCap = System.Drawing.Drawing2D.LineCap.Round };
            g.DrawArc(m, -4.5f * k, -3f * k, 9 * k, 7.5f * k, 30, 120);
        }
        g.Restore(state);
    }
}
