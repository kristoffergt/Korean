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

/// A file dropped on a note, kept where it is (the Mac's NoteFile): its
/// name, its path on the computer it was dropped on (d = that computer's
/// Prefs.DeviceId) and, from a Mac, a bookmark (b) this PC cannot read.
internal sealed class NoteFile
{
    public string n { get; set; } = "";
    public string? p { get; set; }
    public string? b { get; set; }
    public string? d { get; set; }
    /// The path when the file was dropped on this PC and is still there.
    public string? Here => d == Prefs.DeviceId && p != null && (File.Exists(p) || Directory.Exists(p)) ? p : null;
    public JsonObject Json()
    {
        var x = new JsonObject { ["n"] = n };
        if (p != null) x["p"] = p;
        if (b != null) x["b"] = b;
        if (d != null) x["d"] = d;
        return x;
    }
}

/// A note's look, the sticky_notes.style column (the Mac's NoteStyle): paper
/// plain|lined|grid, font rounded|hand|serif|mono, size s|m|l, clear (how
/// see-through, 0 to MaxClear; older notes have see: true = 0.15, still
/// written beside clear for older copies of Desk), min (folded to its strip),
/// look, holder, tape (the tape's colour), sticker, files. A missing key is
/// the default.
internal sealed class NoteStyle
{
    public string? paper { get; set; }
    public string? font { get; set; }
    public string? size { get; set; }
    public bool? see { get; set; }
    public double? clear { get; set; }
    public bool? min { get; set; }
    /// "paper" = the Handmade look (warm paper, a holder, a sticker); null = Clean.
    public string? look { get; set; }
    /// Handmade only: "tape" (washi, its pattern from the note's id), "stripes",
    /// "dots", "check", "plain", "masking", "corners", "pin" or "none".
    public string? holder { get; set; }
    /// Handmade tape's colour (#RRGGBB); null = the one that suits the paper.
    public string? tape { get; set; }
    public List<NoteFile>? files { get; set; }
    /// Handmade only: "heart", "star", "flower", "smile"; null = none.
    public string? sticker { get; set; }
    /// Formatting over parts of the text, made on a Mac ([{s, l, f, z, b, i, u}]:
    /// UTF-16 offsets into the body). Windows draws the note in its own font
    /// and keeps these as they are, moved along when the text changes here.
    public JsonArray? rich { get; set; }
    /// Checklist lines linked to to-dos (NoteLinks.cs); null = none.
    public List<TodoLink>? todos { get; set; }

    public bool Handmade => look == "paper";
    public static readonly string[] HolderKinds = { "tape", "stripes", "dots", "check", "plain", "masking", "corners", "pin", "none" };
    public string Holder => holder != null && HolderKinds.Contains(holder) ? holder : "tape";
    public bool IsTape => Holder is not ("pin" or "none");
    public string? Sticker => sticker is "heart" or "star" or "flower" or "smile" ? sticker : null;

    public string Paper => paper is "lined" or "grid" ? paper : "plain";
    /// A Handmade note writes by hand unless another font was picked.
    public string Font => font is "rounded" or "hand" or "serif" or "mono" ? font : Handmade ? "hand" : "rounded";
    public string Size => size is "s" or "l" ? size : "m";
    public const double MaxClear = 0.75;
    /// How see-through, 0 (solid) to MaxClear.
    public double Clearness => clear is double c ? Math.Clamp(c, 0, MaxClear) : see == true ? 0.15 : 0;
    public void SetClear(double v)
    {
        var c = Math.Round(Math.Clamp(v, 0, MaxClear) * 100) / 100;
        clear = c > 0 ? c : null;
        see = c > 0 ? true : null;
    }
    public bool Folded => min == true;

    public NoteStyle Copy() => new() { paper = paper, font = font, size = size, see = see, clear = clear, min = min, look = look, holder = holder, tape = tape,
        sticker = sticker, files = files?.Select(f => new NoteFile { n = f.n, p = f.p, b = f.b, d = f.d }).ToList(), rich = rich?.DeepClone() as JsonArray,
        todos = todos?.Select(l => l.With(l.n, l.d)).ToList() };
    static string FilesKey(List<NoteFile>? l) => l == null ? "" : string.Join("|", l.Select(f => f.n + "\u0001" + f.p + "\u0001" + f.d));
    public bool Same(NoteStyle? o) => o != null && o.paper == paper && o.font == font && o.size == size && o.see == see && o.clear == clear && o.min == min
        && o.look == look && o.holder == holder && o.tape == tape && o.sticker == sticker && FilesKey(o.files) == FilesKey(files)
        && (o.rich?.ToJsonString() ?? "") == (rich?.ToJsonString() ?? "") && TodoLink.Key(o.todos) == TodoLink.Key(todos);

    public JsonObject Json()
    {
        var d = new JsonObject();
        if (paper != null) d["paper"] = paper;
        if (font != null) d["font"] = font;
        if (size != null) d["size"] = size;
        if (see != null) d["see"] = see;
        if (clear != null) d["clear"] = clear;
        if (min != null) d["min"] = min;
        if (look != null) d["look"] = look;
        if (holder != null) d["holder"] = holder;
        if (tape != null) d["tape"] = tape;
        if (sticker != null) d["sticker"] = sticker;
        if (files is { Count: > 0 }) d["files"] = new JsonArray(files.Select(f => (JsonNode)f.Json()).ToArray());
        if (rich is { Count: > 0 }) d["rich"] = rich.DeepClone();
        if (todos is { Count: > 0 }) d["todos"] = new JsonArray(todos.Select(l => (JsonNode)l.Json()).ToArray());
        return d;
    }

    public static NoteStyle From(JsonObject? d)
    {
        static string? S(JsonNode? n) => n is JsonValue v && v.TryGetValue<string>(out var s) ? s : null;
        static bool? B(JsonNode? n) => n is JsonValue v && v.TryGetValue<bool>(out var b) ? b : null;
        static double? D(JsonNode? n) => n is JsonValue v && v.TryGetValue<double>(out var x) ? x : null;
        var files = (d?["files"] as JsonArray)?.OfType<JsonObject>().Select(f => new NoteFile { n = S(f["n"]) ?? "", p = S(f["p"]), b = S(f["b"]), d = S(f["d"]) })
            .Where(f => f.n.Length > 0).ToList();
        var tape = S(d?["tape"]);
        return new NoteStyle { paper = S(d?["paper"]), font = S(d?["font"]), size = S(d?["size"]), see = B(d?["see"]), clear = D(d?["clear"]), min = B(d?["min"]),
            look = S(d?["look"]), holder = S(d?["holder"]), tape = tape != null && NoteColor.IsHex(tape) ? NoteColor.Paper(tape) : null, sticker = S(d?["sticker"]),
            files = files is { Count: > 0 } ? files : null, rich = d?["rich"] is JsonArray ra && ra.Count > 0 ? (JsonArray)ra.DeepClone() : null,
            todos = TodoLink.List(d?["todos"]) };
    }
}

/// style.rich kept in step with text typed on this PC.
internal static class RichRuns
{
    static int? I(JsonNode? n) => n is JsonValue v && v.TryGetValue<int>(out var x) ? x : n is JsonValue w && w.TryGetValue<double>(out var y) ? (int)y : null;

    /// The runs after the text went from `before` to `after` (bodies with
    /// \n line ends): a run before the change stays, one after it moves by
    /// the change's length, one around it grows or shrinks with it, and the
    /// part of a run that was replaced loses its formatting.
    public static JsonArray? Shift(JsonArray? runs, string before, string after)
    {
        if (runs == null || runs.Count == 0 || before == after) return runs;
        int max = Math.Min(before.Length, after.Length), pre = 0, suf = 0;
        while (pre < max && before[pre] == after[pre]) pre++;
        while (suf < max - pre && before[before.Length - 1 - suf] == after[after.Length - 1 - suf]) suf++;
        int oldEnd = before.Length - suf, newEnd = after.Length - suf, delta = after.Length - before.Length;
        int Map(int p, bool end) => p <= pre ? p : p >= oldEnd ? p + delta : end ? pre : newEnd;
        var outArr = new JsonArray();
        foreach (var r in runs.OfType<JsonObject>())
        {
            if (I(r["s"]) is not int s || I(r["l"]) is not int l || l <= 0) continue;
            int a = Map(s, false), e = Map(s + l, true);
            if (e <= a) continue;
            var c = (JsonObject)r.DeepClone();
            c["s"] = a; c["l"] = e - a;
            outArr.Add(c);
        }
        return outArr.Count > 0 ? outArr : null;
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

    /// The ink on a dark paper (one picked from the colour dialog): warm white.
    public static readonly Color LightInk = Color.FromArgb(0xFF, 0xF8, 0xEB);
    /// Dark or light ink, whichever reads better (the Mac's rule: relative luminance under 0.36 = light).
    public static Color InkOn(string hex) => Luminance(Of(hex)) < 0.36 ? LightInk : Ink;
    public static double Luminance(Color c)
    {
        static double Lin(int v) { var x = v / 255.0; return x <= 0.03928 ? x / 12.92 : Math.Pow((x + 0.055) / 1.055, 2.4); }
        return 0.2126 * Lin(c.R) + 0.7152 * Lin(c.G) + 0.0722 * Lin(c.B);
    }
    public static bool IsHex(string v) { var s = v.Trim().TrimStart('#'); return s.Length == 6 && int.TryParse(s, System.Globalization.NumberStyles.HexNumber, null, out _); }
    public static string Hex(Color c) => $"#{c.R:X2}{c.G:X2}{c.B:X2}";
    /// A few percent lighter (lines on a dark paper).
    public static Color Lighter(Color c, double k) => Color.FromArgb((int)(c.R + (255 - c.R) * k), (int)(c.G + (255 - c.G) * k), (int)(c.B + (255 - c.B) * k));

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
        if (style != null)
        {
            // The links count lines of the text, so they change only with it.
            var links = n.style?.todos;
            n.style = style.Copy();
            if (body == null) n.style.todos = links;
        }
        var f = n.frames.GetValueOrDefault(Device) ?? NoteFrame.From(frame ?? NextFrame());
        if (frame != null) f = NoteFrame.From(frame.Value, f.hidden);
        if (hidden != null) f.hidden = hidden;
        n.frames[Device] = f;
        n.dirty = true;
        StoreLocal();
        ScheduleSave(id);
    }

    /// ✕: the note goes away on this PC, with Undo; its name in Desk's menu brings it back.
    public void Close(string id)
    {
        if (!notes.ContainsKey(id)) return;
        if (windows.TryGetValue(id, out var w)) w.Hide();
        Edited(id, hidden: true);
        Toast.Show(L("Note closed"), L("Undo"), () => BringForward(id));
    }

    /// One note to the front, ready to type in (a hidden one shows again).
    public void BringForward(string id)
    {
        if (!notes.TryGetValue(id, out var n)) return;
        if (n.frames.GetValueOrDefault(Device)?.hidden == true) Edited(id, hidden: false);
        var w = WindowFor(id);
        w.Show();
        w.Activate();
        w.FocusText();
    }

    /// The tray menu's "Sticky notes": every note by its first line, its colour
    /// beside it, ticked while open on this PC; each has Open (or Close) and
    /// Delete note (at once, with Undo). Closing keeps the note.
    public ToolStripMenuItem? MenuItem()
    {
        if (notes.Count == 0) return null;
        var m = new ToolStripMenuItem(L("Sticky notes"));
        foreach (var n in notes.Values.OrderByDescending(n => n.updatedAt, StringComparer.Ordinal))
        {
            var first = n.body.Split('\n').Select(l => l.Trim()).FirstOrDefault(l => l.Length > 0) ?? L("Empty note");
            var bmp = new Bitmap(12, 12);
            using (var g = Graphics.FromImage(bmp))
            {
                using var b = new SolidBrush(NoteColor.Of(n.color));
                g.FillRectangle(b, 1, 1, 10, 10);
                using var e = new Pen(Color.FromArgb(50, 0, 0, 0));
                g.DrawRectangle(e, 1, 1, 9, 9);
            }
            var id = n.id;
            var open = windows.TryGetValue(id, out var w) && !w.IsDisposed && w.Visible;
            var i = new ToolStripMenuItem(first.Length > 40 ? first[..40] : first) { Image = bmp, Checked = open };
            var o = new ToolStripMenuItem(open ? L("Close") : L("Open"));
            o.Click += (_, _) => { if (open) Close(id); else BringForward(id); };
            var d = new ToolStripMenuItem(L("Delete note"));
            d.Click += (_, _) => Delete(id);
            i.DropDownItems.Add(o);
            i.DropDownItems.Add(d);
            m.DropDownItems.Add(i);
        }
        return m;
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
            // With none chosen, a new note starts Handmade (his ask, 18 Dec).
            if (d == null) st.look = "paper";
            st.min = null;
            st.rich = null;
            st.todos = null;
            var c = d?["color"] is JsonValue v && v.TryGetValue<string>(out var s) ? s : NoteColor.All[0].Hex;
            return (c, st);
        }
    }

    public void MakeDefault(string id)
    {
        if (!notes.TryGetValue(id, out var n)) return;
        var st = (n.style ?? new NoteStyle()).Copy();
        st.min = null;
        st.rich = null;
        st.todos = null;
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
        // The server keeps a style of up to 16000 characters: the formatting
        // of parts of the text goes first, then the files' bookmarks.
        var style = (n.style ?? new NoteStyle()).Json();
        if (style["rich"] != null && style.ToJsonString().Length > 15000) style.Remove("rich");
        if (style.ToJsonString().Length > 15000 && style["files"] is JsonArray fl)
            foreach (var f in fl.OfType<JsonObject>()) f.Remove("b");
        return new JsonObject { ["id"] = n.id, ["body"] = n.body, ["color"] = n.color, ["show_web"] = n.showWeb, ["style"] = style, ["frames"] = frames };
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
        // The links as they were saved: ticks passed on, gone ones left out.
        if (style.todos != null && r!["row"]?["style"] is JsonObject saved && notes.TryGetValue(id, out var now) && now.style != null)
        {
            var kept = NoteStyle.From(saved).todos ?? new List<TodoLink>();
            now.style.todos = windows.TryGetValue(id, out var w) && !w.IsDisposed ? w.LinksSaved(style.todos, kept)
                : kept.Count > 0 ? kept : null;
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
        // An older copy arriving late (both times as the server writes them).
        if (cur?.updatedAt is string was && row["updated_at"] is JsonValue nv && nv.TryGetValue<string>(out var late)
            && was.EndsWith("+00:00", StringComparison.Ordinal) && late.EndsWith("+00:00", StringComparison.Ordinal) && string.CompareOrdinal(late, was) < 0) return;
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
    readonly Swatch colorButton = new(Color.Yellow) { Margin = new Padding(1, 1, 2, 0) };
    readonly BarButton lookButton = new(BarButton.Kind.Look) { Margin = new Padding(1, 0, 1, 0) };
    readonly BarButton checkButton = new(BarButton.Kind.Check) { Margin = new Padding(1, 0, 1, 0) };
    readonly BarButton attachButton = new(BarButton.Kind.Clip) { Margin = new Padding(1, 0, 1, 0) };
    readonly HolderButton holderButton = new() { Margin = new Padding(1, 0, 1, 0) };
    readonly List<BarButton> marks = new();
    /// Files dropped on the note, as chips under the text.
    readonly FlowLayoutPanel filesBox = new() { Dock = DockStyle.Bottom, AutoSize = true, FlowDirection = FlowDirection.TopDown, WrapContents = false, BackColor = Color.Transparent };
    readonly System.Windows.Forms.Timer hover = new() { Interval = 150 };
    bool showWeb;
    string colorHex;
    NoteStyle style;
    bool applying;
    /// The text as last seen (\n line ends), to move style.rich along with a change.
    string lastBody = "";
    /// Where the linked lines are in the text (NoteLinks.cs).
    NoteLinks tracker;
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
        lastBody = note.body.Replace("\r\n", "\n");
        tracker = new NoteLinks(lastBody);
        Text = L("Sticky note");
        Icon = DeskApp.AppIcon;
        FormBorderStyle = FormBorderStyle.None;
        ShowInTaskbar = false;
        StartPosition = FormStartPosition.Manual;
        Bounds = frame;
        fullHeight = Math.Max(frame.Height, 120);
        MinimumSize = new Size(180, 120);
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
            var now = text.Text.Replace("\r\n", "\n");
            if (applying) { lastBody = now; return; }
            // Formatting made on a Mac stays with its words.
            var moved = RichRuns.Shift(style.rich, lastBody, now);
            var richChanged = (moved?.ToJsonString() ?? "") != (style.rich?.ToJsonString() ?? "");
            lastBody = now;
            if (richChanged) style.rich = moved;
            var links = tracker.Follow(now, style.todos ?? new List<TodoLink>());
            var linked = links.Count > 0 || style.todos != null;
            style.todos = links.Count > 0 ? links : null;
            store?.Edited(id, body: now, style: richChanged || linked ? style : null);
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
        textHolder.Resize += (_, _) =>
        {
            grip.Location = new Point(textHolder.Width - grip.Width, textHolder.Height - grip.Height);
            foreach (Control c in filesBox.Controls) c.Width = Math.Max(80, textHolder.ClientSize.Width - textHolder.Padding.Horizontal - LogicalToDeviceUnits(8));
        };

        // The strip: ✕ and the fold at the left, the colours and More at the right.
        left.Padding = new Padding(LogicalToDeviceUnits(2), LogicalToDeviceUnits(2), 0, 0);
        var close = new BarButton(BarButton.Kind.Close) { Margin = new Padding(0) };
        close.AccessibleName = L("Close");
        new ToolTip().SetToolTip(close, L("Close"));
        close.Click += (_, _) => store?.Close(id);
        fold.Margin = new Padding(0);
        fold.Click += (_, _) => SetFolded(!style.Folded);
        left.Controls.Add(close);
        left.Controls.Add(fold);

        tools.Padding = new Padding(0, LogicalToDeviceUnits(4), LogicalToDeviceUnits(3), 0);
        // The most used choices as buttons, each showing what it is now (his
        // ask, 18 Dec): the colour, the Handmade switch, the holder (Handmade
        // only); the rest stays in More.
        colorButton.AccessibleName = L("Colour");
        new ToolTip().SetToolTip(colorButton, L("Colour"));
        colorButton.Click += (_, _) => ShowColors(colorButton);
        lookButton.AccessibleName = L("Handmade");
        lookButton.AccessibleRole = AccessibleRole.CheckButton;
        new ToolTip().SetToolTip(lookButton, L("Handmade"));
        lookButton.Click += (_, _) => SetStyle(st => st.look = st.Handmade ? null : "paper");
        holderButton.AccessibleName = L("Holder");
        new ToolTip().SetToolTip(holderButton, L("Holder"));
        holderButton.Seed = Handmade.Seed(id);
        holderButton.Click += (_, _) => ShowHolders(holderButton);
        checkButton.AccessibleName = L("Checklist");
        new ToolTip().SetToolTip(checkButton, L("Checklist"));
        checkButton.Click += (_, _) => { if (style.Folded) SetFolded(false); text.ToggleChecklist(); };
        tools.Controls.Add(checkButton);
        attachButton.AccessibleName = L("Attach files");
        new ToolTip().SetToolTip(attachButton, L("Attach files"));
        attachButton.Click += (_, _) =>
        {
            using var d = new OpenFileDialog { Multiselect = true, Title = L("Attach files") };
            if (d.ShowDialog(this) == DialogResult.OK) AddFiles(d.FileNames);
        };
        tools.Controls.Add(attachButton);
        text.FilesPasted += AddFiles;
        text.ImagePasted += img =>
        {
            // A pasted picture has no file: Desk keeps it in its own folder.
            try
            {
                var dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Desk", "Pasted");
                Directory.CreateDirectory(dir);
                var path = Path.Combine(dir, $"Image {DateTime.Now:yyyy-MM-dd HH.mm.ss}.png");
                img.Save(path, System.Drawing.Imaging.ImageFormat.Png);
                AddFiles(new[] { path });
            }
            catch (Exception ex) { Log.Write("note: a pasted picture was not kept, " + ex.Message); }
        };
        tools.Controls.Add(colorButton);
        tools.Controls.Add(lookButton);
        tools.Controls.Add(holderButton);
        var more = new BarButton(BarButton.Kind.More) { Margin = new Padding(4, 0, 0, 0) };
        more.AccessibleName = L("More");
        new ToolTip().SetToolTip(more, L("More"));
        more.Click += (_, _) => ShowMenu(more);
        tools.Controls.Add(more);
        marks.AddRange(new[] { close, fold, lookButton, more, checkButton, attachButton });

        // Files dropped on the note become chips (the file stays where it is).
        filesBox.Padding = new Padding(0, LogicalToDeviceUnits(2), 0, 0);
        textHolder.Controls.Add(filesBox);
        AllowDrop = true;
        text.AllowDrop = true;
        foreach (Control c in new Control[] { this, text, textHolder, bar })
        {
            c.AllowDrop = true;
            c.DragEnter += (_, e) => { if (e.Data?.GetDataPresent(DataFormats.FileDrop) == true) e.Effect = DragDropEffects.Link; };
            c.DragDrop += (_, e) => { if (e.Data?.GetData(DataFormats.FileDrop) is string[] paths) AddFiles(paths); };
        }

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
        // Handmade: no darker strip.
        var c = NoteColor.Of(colorHex); // the same colour in both looks (his 19 Dec)
        BackColor = c;
        bar.BackColor = style.Handmade ? c : NoteColor.Darker(c, 0.045);
        textHolder.BackColor = c;
        text.BackColor = c;
        var ink = NoteColor.InkOn(colorHex);
        var dark = ink == NoteColor.LightInk;
        text.ForeColor = ink;
        text.Ink = ink;
        title.ForeColor = Color.FromArgb(0xD9, ink);
        text.Ruling = dark ? NoteColor.Lighter(c, style.Paper == "lined" ? 0.16 : 0.12) : NoteColor.Darker(c, style.Paper == "lined" ? 0.13 : 0.09);
        grip.Ink = dark ? NoteColor.Lighter(c, 0.4) : NoteColor.Darker(c, 0.35);
        foreach (var m in marks) m.Ink = ink;
        colorButton.Dot = NoteColor.Of(colorHex);
        colorButton.Ink = ink;
        colorButton.Edge = true;
        lookButton.On = style.Handmade;
        holderButton.Style = style;
        holderButton.Tape = Handmade.TapeColor(style, NoteColor.Of(colorHex));
        holderButton.Ink = ink;
        holderButton.Visible = style.Handmade;
        // See-through: a Windows window fades as a whole, text and all, so the
        // slider's far end stops at 44% to keep the words readable.
        Opacity = 1 - style.Clearness * 0.75;
        RenderFiles(ink);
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
        MinimumSize = style.Folded ? new Size(180, FoldedH) : new Size(180, 120);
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
        // A note being typed in keeps the formatting that goes with its text.
        if (ContainsFocus && text.Focused)
        {
            next.rich = style.rich?.DeepClone() as JsonArray;
            next.todos = LinksTyping(next.todos);
        }
        else tracker = new NoteLinks(n.body.Replace("\r\n", "\n"));
        if (!next.Same(style))
        {
            var wasFolded = style.Folded;
            if (next.Folded && !wasFolded) fullHeight = Height;
            style = next;
            ApplyStyle();
            if (next.Folded != wasFolded) { ApplyFold(); Height = next.Folded ? FoldedH : fullHeight; }
        }
    }

    // Lines linked to to-dos

    /// A save's answer: each link's tick as it was passed on, and without the
    /// ones whose to-do is gone. A line ticked again since then stays.
    public List<TodoLink>? LinksSaved(List<TodoLink> sent, List<TodoLink> kept)
    {
        var next = new List<TodoLink>();
        foreach (var l in style.todos ?? new List<TodoLink>())
        {
            if (kept.Find(k => k.t == l.t) is { } k2) next.Add(l.With(l.n, k2.d));
            else if (!sent.Exists(s => s.t == l.t)) next.Add(l);
        }
        style.todos = next.Count > 0 ? next : null;
        return style.Copy().todos;
    }

    /// A change from elsewhere under someone typing: their text stays, only
    /// the boxes of lines ticked elsewhere follow.
    List<TodoLink>? LinksTyping(List<TodoLink>? remote)
    {
        var next = new List<TodoLink>();
        foreach (var l in style.todos ?? new List<TodoLink>())
        {
            var r = remote?.Find(x => x.t == l.t);
            if (r == null || r.d == l.d) { next.Add(l); continue; }
            if (l.n < tracker.Lines.Length && NoteLinks.Tick(tracker.Lines[l.n]) == l.d) SetTick(l.n, r.d == 1);
            next.Add(l.With(l.n, r.d));
        }
        return next.Count > 0 ? next : null;
    }

    void SetTick(int line, bool on)
    {
        // The box holds \r\n line ends, the tracker's lines have none.
        var at = tracker.Lines.Take(line).Sum(x => x.Length + 2) + 1;
        if (at >= text.TextLength) return;
        int start = text.SelectionStart, len = text.SelectionLength;
        applying = true;
        text.Select(at, 1);
        text.SelectedText = on ? "x" : " ";
        text.Select(start, len);
        applying = false;
        tracker.Follow(text.Text.Replace("\r\n", "\n"), style.todos ?? new List<TodoLink>());
    }

    static readonly Dictionary<string, string> HolderWords = new()
    {
        ["tape"] = "Washi tape", ["stripes"] = "Stripes", ["dots"] = "Dots", ["check"] = "Checks", ["plain"] = "Plain",
        ["masking"] = "Masking tape", ["corners"] = "Corners", ["pin"] = "Pin", ["none"] = "None",
    };

    // Files

    void AddFiles(string[] paths)
    {
        var list = style.files?.ToList() ?? new List<NoteFile>();
        foreach (var p in paths)
        {
            if (list.Any(f => f.p == p && f.d == Prefs.DeviceId)) continue;
            list.Add(new NoteFile { n = Path.GetFileName(p.TrimEnd('\\')), p = p, d = Prefs.DeviceId });
        }
        SetStyle(st => st.files = list.TakeLast(20).ToList());
        Log.Write($"note: files dropped {paths.Length}, on the note now {list.Count}");
    }

    void RenderFiles(Color ink)
    {
        filesBox.SuspendLayout();
        foreach (Control c in filesBox.Controls.Cast<Control>().ToList()) { filesBox.Controls.Remove(c); c.Dispose(); }
        var files = style.files ?? new List<NoteFile>();
        for (var i = 0; i < files.Count; i++)
        {
            var f = files[i];
            var idx = i;
            var chip = new FileChip(f, ink, textHolder.ClientSize.Width - textHolder.Padding.Horizontal - LogicalToDeviceUnits(8));
            chip.Remove += () => SetStyle(st =>
            {
                var l = st.files ?? new List<NoteFile>();
                if (idx < l.Count) l.RemoveAt(idx);
                st.files = l.Count > 0 ? l : null;
            });
            filesBox.Controls.Add(chip);
        }
        filesBox.Visible = files.Count > 0;
        filesBox.ResumeLayout();
    }

    // Fold-outs: a menu under the button (closes on a pick, Escape or a click outside).

    static Bitmap SwatchImage(Color? c)
    {
        var bmp = new Bitmap(16, 16);
        using var g = Graphics.FromImage(bmp);
        g.SmoothingMode = System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
        Swatch.DrawDot(g, new RectangleF(1, 1, 14, 14), c);
        return bmp;
    }

    /// The colour button's fold-out: the papers and the colour picker.
    void ShowColors(Control at)
    {
        var m = new ContextMenuStrip();
        var cur = NoteColor.IndexOf(colorHex);
        foreach (var (hex, name) in NoteColor.All)
        {
            var h = hex;
            var i = new ToolStripMenuItem(L(name)) { Image = SwatchImage(NoteColor.Of(hex)), Checked = NoteColor.IndexOf(h) == cur };
            i.Click += (_, _) => SetColor(h);
            m.Items.Add(i);
        }
        var wheel = new ToolStripMenuItem(L("Colour wheel")) { Image = SwatchImage(null), Checked = cur < 0 };
        wheel.Click += (_, _) => { if (PickColor(NoteColor.Of(colorHex)) is Color c) SetColor(NoteColor.Hex(c)); };
        m.Items.Add(wheel);
        MenuLook.Style(m);
        m.Show(at, new Point(0, at.Height + 2));
    }

    /// The holder button's fold-out: each holder drawn, then the tape's colours.
    void ShowHolders(Control at)
    {
        var m = new ContextMenuStrip { ImageScalingSize = new Size(46, 22) };
        var paper = NoteColor.Of(colorHex);
        foreach (var kind in NoteStyle.HolderKinds)
        {
            var k = kind;
            var st = style.Copy(); st.holder = kind;
            var i = new ToolStripMenuItem(L(HolderWords[kind])) { Image = HolderButton.Picture(st, Handmade.TapeColor(st, NoteColor.Of(colorHex)), paper, Handmade.Seed(id)), Checked = style.Holder == kind };
            i.Click += (_, _) => SetStyle(s2 => s2.holder = k == "tape" ? null : k);
            m.Items.Add(i);
        }
        if (style.IsTape)
        {
            m.Items.Add(MenuLook.Header(L("Tape colour")));
            foreach (var (hex, name) in Handmade.TapeChoices)
            {
                var h = hex;
                var i = new ToolStripMenuItem(L(name)) { Image = SwatchImage(NoteColor.Of(hex)), Checked = style.tape == h };
                i.Click += (_, _) => SetStyle(s2 => s2.tape = h);
                m.Items.Add(i);
            }
            var wheel = new ToolStripMenuItem(L("Colour wheel")) { Image = SwatchImage(null), Checked = style.tape != null && !Handmade.TapeChoices.Any(t => t.Hex == style.tape) };
            wheel.Click += (_, _) => { if (PickColor(Handmade.TapeColor(style, NoteColor.Of(colorHex))) is Color c) SetStyle(s2 => s2.tape = NoteColor.Hex(c)); };
            m.Items.Add(wheel);
        }
        MenuLook.Style(m);
        m.Show(at, new Point(0, at.Height + 2));
    }

    /// Windows' own colour dialog, opened at its full picker.
    Color? PickColor(Color current)
    {
        using var d = new ColorDialog { Color = current, FullOpen = true, AnyColor = true };
        return d.ShowDialog(this) == DialogResult.OK ? d.Color : null;
    }

    void SetColor(string hex)
    {
        colorHex = hex;
        Paint2();
        store?.Edited(id, color: hex);
    }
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
        if (style.Handmade)
        {
            m.Items.Add(Sub("Sticker", Stickers, style.Sticker ?? "none", "none", (st, v) => st.sticker = v));
            m.Items.Add(new ToolStripSeparator());
        }
        var bul = new ToolStripMenuItem(L("Bulleted list"));
        bul.Click += (_, _) => { if (style.Folded) SetFolded(false); text.ToggleList(false); };
        var num = new ToolStripMenuItem(L("Numbered list"));
        num.Click += (_, _) => { if (style.Folded) SetFolded(false); text.ToggleList(true); };
        m.Items.Add(bul);
        m.Items.Add(num);
        m.Items.Add(new ToolStripSeparator());
        m.Items.Add(Sub("Paper", Papers, style.Paper, "plain", (st, v) => st.paper = v));
        // A picked font is stored as picked: Handmade's own default is Handwriting.
        m.Items.Add(Sub("Font", Fonts, style.Font, "", (st, v) => st.font = v));
        m.Items.Add(Sub("Text size", Sizes, style.Size, "m", (st, v) => st.size = v));
        // See-through: a slider, solid at the left, clear at the right.
        m.Items.Add(new ToolStripLabel(L("See-through")));
        var bar2 = new TrackBar { Minimum = 0, Maximum = 100, TickStyle = TickStyle.None, Width = LogicalToDeviceUnits(180), Value = (int)Math.Round(style.Clearness / NoteStyle.MaxClear * 100), AccessibleName = L("See-through") };
        bar2.ValueChanged += (_, _) => { style.SetClear(bar2.Value / 100.0 * NoteStyle.MaxClear); Opacity = 1 - style.Clearness * 0.75; };
        bar2.MouseUp += (_, _) => store?.Edited(id, style: style);
        bar2.KeyUp += (_, _) => store?.Edited(id, style: style);
        m.Items.Add(new ToolStripControlHost(bar2) { AutoSize = false, Size = new Size(LogicalToDeviceUnits(190), LogicalToDeviceUnits(30)) });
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
/// A line starting "[ ] " or "[x] " is a checklist item (the Mac's and the
/// site's text): its marker is painted over as a box, a ticked one has a line
/// through it; a press on the box ticks it; Enter on an item starts the next,
/// on an empty item ends the list; "[] " or "- [ ] " typed at a line's start
/// begins one.
internal sealed class NoteTextBox : TextBox
{
    public string Paper = "plain";
    public Color Ruling = Color.Gray;
    public Color Ink = NoteColor.Ink;
    bool fixing;

    [DllImport("user32.dll")] static extern IntPtr SendMessage(IntPtr h, int msg, IntPtr w, IntPtr l);

    public NoteTextBox()
    {
        // Typing repaints only its own line: the ruling and boxes are drawn again after.
        TextChanged += (_, _) => { Shortcut(); Invalidate(); };
    }

    static bool IsItem(string t, int at, out bool on)
    {
        on = false;
        if (at + 4 > t.Length || t[at] != '[' || t[at + 2] != ']' || t[at + 3] != ' ') return false;
        if (at > 0 && t[at - 1] != '\n') return false;
        if (t[at + 1] == ' ') return true;
        if (t[at + 1] is 'x' or 'X') { on = true; return true; }
        return false;
    }

    int LineStart(int i) => i <= 0 ? 0 : Text.LastIndexOf('\n', Math.Min(i, TextLength) - 1) + 1;
    string LineAt(int ls) { var e = Text.IndexOf('\r', ls); if (e < 0) e = Text.IndexOf('\n', ls); if (e < 0) e = TextLength; return Text[ls..e]; }

    /// A list line's start (the Mac's listPrefix): "[ ] ", "[x] ", an
    /// indent and "\u2022 ", or an indent and "3. "; and the next line's marker.
    public static (string Prefix, string Next)? ListPrefix(string line)
    {
        if (line.StartsWith("[ ] ") || line.StartsWith("[x] ") || line.StartsWith("[X] ")) return (line[..4], "[ ] ");
        var ind = line.Length - line.TrimStart(' ').Length;
        var indent = new string(' ', ind);
        var rest = line[ind..];
        if (rest.StartsWith("\u2022 ")) return (indent + "\u2022 ", indent + "\u2022 ");
        var dl = 0; while (dl < rest.Length && dl < 4 && char.IsAsciiDigit(rest[dl])) dl++;
        if (dl is > 0 and <= 3 && rest[dl..].StartsWith(". ") && int.TryParse(rest[..dl], out var n)) return (indent + rest[..dl] + ". ", indent + (n + 1) + ". ");
        return null;
    }

    /// A pasted checklist or list keeps its items (the Mac's checklist(fromPaste:)).
    public static string? FromPaste(string text)
    {
        var lines = text.Replace("\r\n", "\n").Replace('\r', '\n').Split('\n');
        var any = false;
        var bracket = new System.Text.RegularExpressions.Regex(@"^\s*(?:[-*+\u2022]\s*)?\[([ xX\u2713\u2714]?)\]\s*(.*)$");
        var mark = new System.Text.RegularExpressions.Regex(@"^\s*([\u2610\u2611\u2612\u25A1\u25FB\u2B1C\u2705\u2713\u2714])\s*(.*)$");
        var bullet = new System.Text.RegularExpressions.Regex(@"^([ \t]*)[-*+\u2022\u25E6\u25AA\u2023\u2043]\s+(.*)$");
        var outLines = lines.Select(line =>
        {
            var m = bracket.Match(line);
            if (m.Success) { any = true; return (m.Groups[1].Value.Trim().Length > 0 ? "[x] " : "[ ] ") + m.Groups[2].Value; }
            m = mark.Match(line);
            if (m.Success) { any = true; return ("\u2610\u25A1\u25FB\u2B1C".Contains(m.Groups[1].Value) ? "[ ] " : "[x] ") + m.Groups[2].Value; }
            m = bullet.Match(line);
            if (m.Success) { any = true; var lead = m.Groups[1].Value.Replace("\t", "  "); return new string(' ', Math.Min(4, lead.Length / 2) * 4) + "\u2022 " + m.Groups[2].Value; }
            return line;
        }).ToList();
        return any ? string.Join("\r\n", outLines) : null;
    }

    /// A copy with list items, as other apps read one: "- [ ] " and "- " lines.
    public static string? ToCopy(string text)
    {
        var lines = text.Replace("\r\n", "\n").Split('\n');
        if (!lines.Any(l => ListPrefix(l) != null)) return null;
        return string.Join("\r\n", lines.Select(l =>
        {
            if (l.StartsWith("[ ] ")) return "- [ ] " + l[4..];
            if (l.StartsWith("[x] ") || l.StartsWith("[X] ")) return "- [x] " + l[4..];
            if (ListPrefix(l) is { } p && p.Prefix.Contains('\u2022')) return new string(' ', (p.Prefix.Length - 2) / 4 * 2) + "- " + l[p.Prefix.Length..];
            return l;
        }));
    }

    /// A pasted picture with no file (a screenshot) or files copied in Explorer.
    public event Action<System.Drawing.Image>? ImagePasted;
    public event Action<string[]>? FilesPasted;

    public void ToggleList(bool numbered)
    {
        var a = LineStart(SelectionStart);
        var endSel = SelectionStart + SelectionLength;
        var b = Text.IndexOf('\n', Math.Max(a, endSel - (SelectionLength > 0 ? 1 : 0)));
        if (b < 0) b = TextLength; else if (b > 0 && Text[b - 1] == '\r') b--;
        var lines = Text.Substring(a, b - a).Split("\r\n");
        string? Kind(string l) => ListPrefix(l) is { } p ? p.Prefix.StartsWith('[') ? "check" : p.Prefix.Contains('\u2022') ? "bullet" : "number" : null;
        var want = numbered ? "number" : "bullet";
        var all = lines.All(l => Kind(l) == want);
        var n = 0;
        var joined = string.Join("\r\n", lines.Select(l =>
        {
            var body = ListPrefix(l) is { } p ? l[p.Prefix.Length..] : l;
            if (all) return body;
            n++;
            return (numbered ? n + ". " : "\u2022 ") + body;
        }));
        Select(a, b - a);
        SelectedText = joined;
        Focus();
    }

    protected override bool IsInputKey(Keys keyData)
    {
        // Tab moves a bullet or numbered item a level in or out.
        if ((keyData & Keys.KeyCode) == Keys.Tab && ListPrefix(LineAt(LineStart(SelectionStart))) is { } p && !p.Prefix.StartsWith('[')) return true;
        return base.IsInputKey(keyData);
    }

    void Shortcut()
    {
        if (fixing || SelectionLength != 0) return;
        var c = SelectionStart;
        var ls = LineStart(c);
        var upTo = Text.Substring(ls, c - ls);
        foreach (var start in new[] { "[] ", "- [ ] ", "- [] ", "* [ ] " })
        {
            if (upTo != start) continue;
            fixing = true;
            Select(ls, start.Length);
            SelectedText = "[ ] ";
            fixing = false;
            return;
        }
        // "- " or "* " (after any indent) starts a bullet.
        var ind = upTo.Length - upTo.TrimStart(' ').Length;
        if (upTo[ind..] is "- " or "* ")
        {
            fixing = true;
            Select(ls + ind, 2);
            SelectedText = "\u2022 ";
            fixing = false;
        }
    }

    /// The checklist button: the selected lines become items, or stop being ones.
    public void ToggleChecklist()
    {
        var a = LineStart(SelectionStart);
        var endSel = SelectionStart + SelectionLength;
        var b = Text.IndexOf('\n', Math.Max(a, endSel - (SelectionLength > 0 ? 1 : 0)));
        if (b < 0) b = TextLength; else if (b > 0 && Text[b - 1] == '\r') b--;
        var lines = Text.Substring(a, b - a).Split("\r\n");
        static bool Item(string l) => l.StartsWith("[ ] ") || l.StartsWith("[x] ") || l.StartsWith("[X] ");
        var all = lines.All(Item);
        var joined = string.Join("\r\n", lines.Select(l => all ? l[4..] : Item(l) ? l : "[ ] " + l));
        Select(a, b - a);
        SelectedText = joined;
        Focus();
    }

    protected override void OnMouseDown(MouseEventArgs e)
    {
        if (e.Button == MouseButtons.Left)
        {
            var idx = GetCharIndexFromPosition(e.Location);
            var ls = LineStart(idx);
            if (IsItem(Text, ls, out var on))
            {
                var p = GetPositionFromCharIndex(ls);
                var box = BoxSize();
                if (e.X >= p.X - 2 && e.X <= p.X + box + 4)
                {
                    var keep = SelectionStart;
                    Select(ls + 1, 1);
                    SelectedText = on ? " " : "x";
                    Select(keep, 0);
                    return;
                }
            }
        }
        base.OnMouseDown(e);
    }

    protected override void OnKeyDown(KeyEventArgs e)
    {
        // Backspace after a box (or Delete before one) takes the whole "[ ] "
        // marker, never one of its characters (his ask, 18 Dec).
        if ((e.KeyCode == Keys.Back || e.KeyCode == Keys.Delete) && SelectionLength == 0)
        {
            var at = SelectionStart;
            var ls = LineStart(at);
            var hit = e.KeyCode == Keys.Back ? at > ls && at <= ls + 4 : at >= ls && at < ls + 4;
            if (hit && IsItem(Text, ls, out _))
            {
                e.SuppressKeyPress = true; e.Handled = true;
                Select(ls, 4); SelectedText = "";
                Select(ls, 0);
                return;
            }
        }
        if (e.KeyCode == Keys.Enter && !e.Shift && SelectionLength == 0)
        {
            var ls = LineStart(SelectionStart);
            var line = LineAt(ls);
            if (ListPrefix(line) is { } p)
            {
                e.SuppressKeyPress = true; e.Handled = true;
                if (line.Length <= p.Prefix.Length) { Select(ls, line.Length); SelectedText = ""; }
                else SelectedText = "\r\n" + p.Next;
                return;
            }
        }
        if (e.KeyCode == Keys.Tab && ListPrefix(LineAt(LineStart(SelectionStart))) is { } q && !q.Prefix.StartsWith('['))
        {
            e.SuppressKeyPress = true; e.Handled = true;
            var ls = LineStart(SelectionStart);
            var keep = SelectionStart;
            if (e.Shift)
            {
                var n = Math.Min(4, q.Prefix.Length - q.Prefix.TrimStart(' ').Length);
                if (n > 0) { Select(ls, n); SelectedText = ""; Select(Math.Max(ls, keep - n), 0); }
            }
            else { Select(ls, 0); SelectedText = "    "; Select(keep + 4, 0); }
            return;
        }
        base.OnKeyDown(e);
    }

    int BoxSize() => Math.Max(10, (int)(Font.Height * 0.62));

    protected override void WndProc(ref Message m)
    {
        const int WM_PASTE = 0x302, WM_COPY = 0x301, WM_CUT = 0x300;
        if (m.Msg == WM_PASTE)
        {
            try
            {
                if (Clipboard.ContainsFileDropList() && FilesPasted != null) { FilesPasted(Clipboard.GetFileDropList().Cast<string>().ToArray()); return; }
                if (!Clipboard.ContainsText() && Clipboard.ContainsImage() && ImagePasted != null && Clipboard.GetImage() is { } img) { ImagePasted(img); return; }
                if (Clipboard.ContainsText() && FromPaste(Clipboard.GetText()) is { } list) { SelectedText = list; return; }
            }
            catch { }
        }
        if ((m.Msg == WM_COPY || m.Msg == WM_CUT) && SelectionLength > 0 && ToCopy(SelectedText) is { } copy)
        {
            try { Clipboard.SetText(copy); if (m.Msg == WM_CUT) SelectedText = ""; return; } catch { }
        }
        base.WndProc(ref m);
        const int WM_PAINT = 0x0F, WM_VSCROLL = 0x115, WM_MOUSEWHEEL = 0x20A, WM_KEYUP = 0x101;
        if (m.Msg is WM_VSCROLL or WM_MOUSEWHEEL or WM_KEYUP) Invalidate();
        if (m.Msg != WM_PAINT || !IsHandleCreated) return;
        using var g = CreateGraphics();
        var lh = Math.Max(8, TextRenderer.MeasureText(g, "Ag", Font, new Size(1000, 1000), TextFormatFlags.NoPadding).Height);
        if (Paper != "plain")
        {
            using var pen = new Pen(Ruling);
            // The first line's top (EM_POSFROMCHAR of the first visible line).
            var first = (int)SendMessage(Handle, 0xCE /* EM_GETFIRSTVISIBLELINE */, IntPtr.Zero, IntPtr.Zero);
            var ch = (int)SendMessage(Handle, 0xBB /* EM_LINEINDEX */, new IntPtr(first), IntPtr.Zero);
            var pos = ch >= 0 && TextLength > 0 ? (int)SendMessage(Handle, 0xD6 /* EM_POSFROMCHAR */, new IntPtr(ch), IntPtr.Zero) : 0;
            var top = pos == -1 ? 0 : (short)((pos >> 16) & 0xFFFF);
            for (var y = top + lh - 1; y < ClientSize.Height; y += lh) g.DrawLine(pen, 0, y, ClientSize.Width, y);
            if (Paper == "grid")
                for (var x = 0; x < ClientSize.Width; x += lh) g.DrawLine(pen, x, 0, x, ClientSize.Height);
        }
        // The checklist boxes over their markers.
        var t = Text;
        if (t.IndexOf('[') < 0) return;
        g.SmoothingMode = System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
        var markW = TextRenderer.MeasureText(g, "[x] ", Font, new Size(1000, 1000), TextFormatFlags.NoPadding).Width;
        var box = BoxSize();
        using var bg = new SolidBrush(BackColor);
        for (var ls = 0; ls < t.Length; ls = t.IndexOf('\n', ls) is var n && n < 0 ? t.Length : n + 1)
        {
            if (!IsItem(t, ls, out var on)) continue;
            var p = GetPositionFromCharIndex(ls);
            if (p.Y > ClientSize.Height || p.Y + lh < 0) continue;
            g.FillRectangle(bg, p.X, p.Y, markW, lh);
            var r = new RectangleF(p.X + 1, p.Y + (lh - box) / 2f, box, box);
            using var pen = new Pen(Color.FromArgb(on ? 130 : 180, Ink), 1.3f) { StartCap = System.Drawing.Drawing2D.LineCap.Round, EndCap = System.Drawing.Drawing2D.LineCap.Round };
            g.DrawRectangle(pen, r.X, r.Y, r.Width, r.Height);
            if (!on) continue;
            g.DrawLines(pen, new[] { new PointF(r.X + r.Width * 0.22f, r.Y + r.Height * 0.52f), new PointF(r.X + r.Width * 0.43f, r.Y + r.Height * 0.74f), new PointF(r.X + r.Width * 0.8f, r.Y + r.Height * 0.28f) });
            // A ticked item: a line through its words.
            var end = t.IndexOf('\r', ls); if (end < 0) end = t.IndexOf('\n', ls); if (end < 0) end = t.Length;
            if (end - ls > 4)
            {
                var a = GetPositionFromCharIndex(ls + 4);
                var bEnd = end < t.Length ? GetPositionFromCharIndex(end) : new Point(a.X + TextRenderer.MeasureText(g, t.Substring(ls + 4, end - ls - 4), Font, new Size(10000, 1000), TextFormatFlags.NoPadding).Width, a.Y);
                if (bEnd.Y == a.Y) g.DrawLine(pen, a.X, a.Y + lh / 2f, bEnd.X, a.Y + lh / 2f);
            }
        }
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

/// The colour button on a note's strip: a round dot of the note's colour
/// with a clear edge; it folds out the other colours. DrawDot also draws the
/// fold-out's marks (null = the colour wheel: hue wedges, white in the middle).
internal sealed class Swatch : Control
{
    Color dot;
    public Color Dot { get => dot; set { dot = value; Invalidate(); } }
    public Color Ink = NoteColor.Ink;
    public bool Edge;

    public Swatch(Color c)
    {
        dot = c;
        Size = new Size(16, 16);
        Cursor = Cursors.Hand;
        SetStyle(ControlStyles.Selectable | ControlStyles.SupportsTransparentBackColor | ControlStyles.OptimizedDoubleBuffer | ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint, true);
        BackColor = Color.Transparent;
    }

    public static void DrawDot(Graphics g, RectangleF r, Color? c)
    {
        if (c is Color fill)
        {
            using var b = new SolidBrush(fill);
            g.FillEllipse(b, r);
        }
        else
        {
            for (var i = 0; i < 12; i++)
            {
                using var b = new SolidBrush(FromHsv(i * 30, 0.75, 1));
                g.FillPie(b, r.X, r.Y, r.Width, r.Height, i * 30 - 1, 31.5f);
            }
            using var path = new System.Drawing.Drawing2D.GraphicsPath();
            path.AddEllipse(r);
            using var pb = new System.Drawing.Drawing2D.PathGradientBrush(path) { CenterColor = Color.FromArgb(230, 255, 255, 255), SurroundColors = new[] { Color.FromArgb(0, 255, 255, 255) } };
            g.FillEllipse(pb, r);
        }
        using var edge = new Pen(Color.FromArgb(72, 0, 0, 0), 0.8f);
        g.DrawEllipse(edge, r);
    }

    static Color FromHsv(double h, double s, double v)
    {
        var c = v * s; var x = c * (1 - Math.Abs(h / 60 % 2 - 1)); var m = v - c;
        var (r, g, b) = h < 60 ? (c, x, 0.0) : h < 120 ? (x, c, 0.0) : h < 180 ? (0.0, c, x) : h < 240 ? (0.0, x, c) : h < 300 ? (x, 0.0, c) : (c, 0.0, x);
        return Color.FromArgb((int)((r + m) * 255), (int)((g + m) * 255), (int)((b + m) * 255));
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        var g = e.Graphics;
        g.SmoothingMode = System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
        // A ring of colours round the note's own colour (his note, 18 Dec: a
        // dot in the paper's own colour did not read as a colour button).
        var o = new RectangleF(1f, 1f, Width - 2, Height - 2);
        for (var i = 0; i < 12; i++)
        {
            using var wb = new SolidBrush(FromHsv(i * 30, 0.7, 0.95));
            g.FillPie(wb, o.X, o.Y, o.Width, o.Height, i * 30 - 90 - 1, 31.5f);
        }
        var r = RectangleF.Inflate(o, -3.2f, -3.2f);
        using var b = new SolidBrush(dot);
        g.FillEllipse(b, r);
        using var edge = new Pen(Color.FromArgb(110, Ink), 0.8f);
        g.DrawEllipse(edge, r);
    }
}

/// The strip's marks, drawn: three dots (More), the close cross, the fold
/// chevron and the Handmade switch (a sheet, tilted with tape when on).
internal sealed class BarButton : Control
{
    public enum Kind { More, Close, FoldUp, FoldDown, Look, Check, Clip }
    Kind kind;
    bool on;
    Color ink = NoteColor.Ink;
    public Kind Mark { get => kind; set { kind = value; Invalidate(); } }
    public bool On { get => on; set { on = value; Invalidate(); } }
    public Color Ink { get => ink; set { ink = value; Invalidate(); } }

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
        var c = Color.FromArgb(150, ink);
        using var p = new Pen(c, 1.5f) { StartCap = System.Drawing.Drawing2D.LineCap.Round, EndCap = System.Drawing.Drawing2D.LineCap.Round };
        float cx = Width / 2f, cy = Height / 2f;
        switch (kind)
        {
            case Kind.More:
                using (var b = new SolidBrush(c)) for (var i = -1; i <= 1; i++) g.FillEllipse(b, cx + i * 4.5f - 1.4f, cy - 1.4f, 2.8f, 2.8f);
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
            case Kind.Clip:
                // A paperclip: two nested rounded loops.
                using (var thin = new Pen(c, 1.3f) { StartCap = System.Drawing.Drawing2D.LineCap.Round, EndCap = System.Drawing.Drawing2D.LineCap.Round })
                {
                    var st2 = g.Save();
                    g.TranslateTransform(cx, cy);
                    g.RotateTransform(40);
                    g.DrawLines(thin, new[] { new PointF(1.5f, -3), new PointF(1.5f, 4) });
                    g.DrawArc(thin, -2, 2.5f, 3.5f, 3.5f, 0, 180);
                    g.DrawLines(thin, new[] { new PointF(-2, 4.2f), new PointF(-2, -4) });
                    g.DrawArc(thin, -2, -6.5f, 5.5f, 5.5f, 180, 180);
                    g.DrawLines(thin, new[] { new PointF(3.5f, -3.8f), new PointF(3.5f, 4) });
                    g.Restore(st2);
                }
                break;
            case Kind.Check:
                // A ticked box and two lines beside it.
                using (var thin = new Pen(c, 1.2f) { StartCap = System.Drawing.Drawing2D.LineCap.Round, EndCap = System.Drawing.Drawing2D.LineCap.Round })
                {
                    g.DrawRectangle(thin, cx - 6, cy - 4.5f, 5, 5);
                    g.DrawLines(thin, new[] { new PointF(cx - 5, cy - 2), new PointF(cx - 3.8f, cy - 0.8f), new PointF(cx - 1.6f, cy - 3.6f) });
                    g.DrawLine(thin, cx + 1.5f, cy - 2, cx + 6, cy - 2);
                    g.DrawLine(thin, cx - 6, cy + 3.5f, cx + 6, cy + 3.5f);
                }
                break;
            case Kind.Look:
                var st = g.Save();
                g.TranslateTransform(cx, cy + 0.5f);
                if (on) g.RotateTransform(9);
                using (var thin = new Pen(c, 1.2f)) g.DrawRectangle(thin, -5, -5, 10, 10.5f);
                if (on) using (var b = new SolidBrush(c)) { g.RotateTransform(-14); g.FillRectangle(b, -3.2f, -6.6f, 6.4f, 3.2f); }
                g.Restore(st);
                break;
        }
    }
}

/// The holder button (Handmade only): the note's holder drawn small; it
/// folds out the other holders and the tape's colours.
internal sealed class HolderButton : Control
{
    NoteStyle style = new();
    public NoteStyle Style { get => style; set { style = value; Invalidate(); } }
    public Color Tape = Color.HotPink;
    public Color Ink = NoteColor.Ink;
    public uint Seed;

    public HolderButton()
    {
        Size = new Size(24, 18);
        Cursor = Cursors.Hand;
        SetStyle(ControlStyles.SupportsTransparentBackColor | ControlStyles.OptimizedDoubleBuffer | ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint, true);
        BackColor = Color.Transparent;
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        var g = e.Graphics;
        g.SmoothingMode = System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
        if (style.Holder == "none")
        {
            using var p = new Pen(Color.FromArgb(150, Ink), 1.2f);
            float cx = Width / 2f, cy = Height / 2f;
            g.DrawEllipse(p, cx - 5, cy - 5, 10, 10);
            g.DrawLine(p, cx - 3.5f, cy - 3.5f, cx + 3.5f, cy + 3.5f);
            return;
        }
        DrawSmall(g, new RectangleF(0, 0, Width, Height), style, Tape, Seed, null);
    }

    /// The holder at a small scale on a paper whose top edge crosses `b`.
    public static void DrawSmall(Graphics g, RectangleF b, NoteStyle st, Color tape, uint seed, Color? paper)
    {
        var k = st.Holder == "pin" ? 0.75f : 0.4f;
        var state = g.Save();
        g.TranslateTransform(b.X + b.Width / 2, b.Y + b.Height / 2 + (st.Holder == "pin" ? 0 : 3));
        g.ScaleTransform(k, k);
        var w = b.Width / k;
        var top = st.Holder == "pin" ? -9f : -6f;
        if (paper is Color pc) using (var pb = new SolidBrush(pc)) g.FillRectangle(pb, -w / 2, top, w, 60);
        Handmade.DrawHolder(g, new RectangleF(-w / 2, top, w, 60), st, tape, seed);
        g.Restore(state);
    }

    public static Bitmap Picture(NoteStyle st, Color tape, Color paper, uint seed)
    {
        var bmp = new Bitmap(46, 22);
        using var g = Graphics.FromImage(bmp);
        g.SmoothingMode = System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
        g.SetClip(new Rectangle(1, 1, 44, 20));
        DrawSmall(g, new RectangleF(0, 0, 46, 22), st, tape, seed, paper);
        g.ResetClip();
        using var e = new Pen(Color.FromArgb(40, 0, 0, 0));
        g.DrawRectangle(e, 1, 1, 43, 19);
        return bmp;
    }
}

/// A file dropped on a note: its icon and name. A click opens it (on the PC
/// it was dropped on; elsewhere the name shows greyed and does nothing); ✕
/// on hover takes it off the note (the file stays where it is).
internal sealed class FileChip : Control
{
    readonly NoteFile file;
    readonly string? path;
    readonly Color ink;
    readonly Icon? icon;
    readonly Image? picture;
    bool hover;
    public event Action? Remove;
    Rectangle XRect => new(Width - 16, Height - 22 + 5, 12, 12);

    public FileChip(NoteFile f, Color ink, int width)
    {
        file = f;
        path = f.Here;
        this.ink = ink;
        try { if (path != null && File.Exists(path)) icon = Icon.ExtractAssociatedIcon(path); } catch { }
        // A picture on this PC shows small above its name.
        var ext = Path.GetExtension(f.n).TrimStart('.').ToLowerInvariant();
        if (path != null && ext is "jpg" or "jpeg" or "png" or "gif" or "bmp" or "tif" or "tiff")
            try
            {
                using var full = Image.FromFile(path);
                var k = Math.Min(160.0 / full.Width, 60.0 / full.Height);
                picture = new Bitmap(full, Math.Max(1, (int)(full.Width * k)), Math.Max(1, (int)(full.Height * k)));
            }
            catch { }
        Size = new Size(Math.Max(80, width), 22 + (picture != null ? 64 : 0));
        Margin = new Padding(0);
        Cursor = path != null ? Cursors.Hand : Cursors.Default;
        AccessibleName = f.n;
        AccessibleRole = AccessibleRole.PushButton;
        SetStyle(ControlStyles.SupportsTransparentBackColor | ControlStyles.OptimizedDoubleBuffer | ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint, true);
        BackColor = Color.Transparent;
        new ToolTip().SetToolTip(this, path ?? L("On another computer"));
    }

    protected override void OnMouseEnter(EventArgs e) { hover = true; Invalidate(); base.OnMouseEnter(e); }
    protected override void OnMouseLeave(EventArgs e) { hover = false; Invalidate(); base.OnMouseLeave(e); }
    protected override void OnMouseClick(MouseEventArgs e)
    {
        base.OnMouseClick(e);
        if (e.Button != MouseButtons.Left) return;
        if (hover && XRect.Contains(e.Location)) { Remove?.Invoke(); return; }
        if (file.Here is string p)
            try { System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(p) { UseShellExecute = true }); } catch (Exception ex) { Log.Write("note: could not open a file, " + ex.Message); }
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        var g = e.Graphics;
        g.SmoothingMode = System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
        if (hover && path != null) using (var b = new SolidBrush(Color.FromArgb(18, 0, 0, 0))) g.FillRectangle(b, ClientRectangle);
        var faded = path == null;
        if (picture != null) g.DrawImage(picture, 3, 2, picture.Width, picture.Height);
        var top = Height - 22;
        if (icon != null) g.DrawIcon(icon, new Rectangle(3, top + 3, 16, 16));
        else
        {
            // A plain page: the file is not on this PC.
            using var p = new Pen(Color.FromArgb(faded ? 90 : 150, ink), 1.2f);
            g.DrawPolygon(p, new[] { new PointF(6, top + 4), new PointF(13, top + 4), new PointF(16, top + 7), new PointF(16, top + 18), new PointF(6, top + 18) });
        }
        var tr = new Rectangle(23, top, Width - 23 - (hover ? 18 : 2), 22);
        TextRenderer.DrawText(g, file.n, Font, tr, Color.FromArgb(faded ? 110 : 230, ink), TextFormatFlags.VerticalCenter | TextFormatFlags.PathEllipsis | TextFormatFlags.NoPrefix);
        if (hover)
        {
            using var p = new Pen(Color.FromArgb(150, ink), 1.3f);
            var r = XRect;
            g.DrawLine(p, r.Left + 3, r.Top + 3, r.Right - 3, r.Bottom - 3);
            g.DrawLine(p, r.Right - 3, r.Top + 3, r.Left + 3, r.Bottom - 3);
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

    /// The tape colours offered in the holder's fold-out (named as the papers are).
    public static readonly (string Hex, string Name)[] TapeChoices =
    {
        ("#F59AB5", "Pink"), ("#8FD3C1", "Green"), ("#F6CF5F", "Yellow"), ("#8FB5EE", "Blue"), ("#C3A6EE", "Purple"), ("#B9B2A5", "Grey"),
    };
    const string Masking = "#E6D8B5";

    /// The holder's colour: the picked one, else masking's own, else the one that suits the paper.
    public static Color TapeColor(NoteStyle st, Color paper)
    {
        if (st.tape != null) return NoteColor.Of(st.tape);
        if (st.Holder == "masking") return NoteColor.Of(Masking);
        var idx = Math.Max(0, Array.FindIndex(NoteColor.All, c => NoteColor.Of(c.Hex).ToArgb() == paper.ToArgb()));
        return NoteColor.Of(tapes[idx]);
    }

    public static void DrawStrip(Graphics g, Rectangle r, string id, Color paper, NoteStyle st, bool controls)
    {
        g.SmoothingMode = System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
        var s = Seed(id);
        // The strip stands for the paper's top edge: the holder sits across its middle.
        DrawHolder(g, new RectangleF(0, r.Height / 2f, r.Width, r.Height * 4), st, TapeColor(st, paper), s, controls ? 80 : 255);
        if (st.Sticker is string k && !controls) DrawSticker(g, k, new PointF(14, r.Height / 2f), 16, ((s >> 17) % 31) - 15f);
    }

    /// The holder for a paper whose rectangle is `r` (top edge at r.Top): the
    /// same kinds as the Mac (NoteHolderArt) and the site.
    public static void DrawHolder(Graphics g, RectangleF r, NoteStyle st, Color tape, uint s, int alpha = 255)
    {
        var tilt = (float)((s >> 13) % 5 + 2) * ((s % 1001) / 1000.0 * 5 - 2.5 > 0 ? -1 : 1);
        int pattern = st.Holder switch { "stripes" => 0, "dots" => 1, "check" => 2, "plain" => -1, _ => (int)((s >> 10) % 3) };
        float cx = r.X + r.Width / 2f, top = r.Y;
        switch (st.Holder)
        {
            case "pin":
                using (var sh = new SolidBrush(Color.FromArgb(alpha * 70 / 255, 0, 0, 0))) g.FillEllipse(sh, cx - 5, top - 4 + 9 - 9, 13, 13);
                var head = st.tape != null ? tape : Color.FromArgb(0xE0, 0x4E, 0x54);
                using (var red = new SolidBrush(Color.FromArgb(alpha, head))) g.FillEllipse(red, cx - 6.5f, top - 6.5f, 13, 13);
                using (var hi = new SolidBrush(Color.FromArgb(alpha * 200 / 255, 255, 255, 255))) g.FillEllipse(hi, cx - 3.6f, top - 3.6f, 3.2f, 2.4f);
                break;
            case "none": break;
            case "masking":
                Strip(g, cx, top, Math.Min(56, r.Width * 0.32f), 15, tilt, Color.FromArgb(alpha * 220 / 255, tape), 9, alpha);
                break;
            case "corners":
                var w = Math.Min(54, r.Width * 0.3f);
                Strip(g, r.X + 9, top + 9, w, 15, -42, Color.FromArgb(alpha * 160 / 255, tape), pattern, alpha);
                Strip(g, r.Right - 9, top + 9, w, 15, 42, Color.FromArgb(alpha * 160 / 255, tape), pattern, alpha);
                break;
            default:
                Strip(g, cx, top, Math.Min(78, r.Width * 0.42f), 17, tilt, Color.FromArgb(alpha * 170 / 255, tape), pattern, alpha);
                break;
        }
    }

    static void Strip(Graphics g, float x, float y, float w, float h, float angle, Color fill, int pattern, int alpha)
    {
        var state = g.Save();
        g.TranslateTransform(x, y);
        g.RotateTransform(angle);
        using (var b = new SolidBrush(fill)) g.FillRectangle(b, -w / 2, -h / 2, w, h);
        g.SetClip(new RectangleF(-w / 2, -h / 2, w, h), System.Drawing.Drawing2D.CombineMode.Intersect);
        using (var white = new SolidBrush(Color.FromArgb(alpha * 120 / 255, 255, 255, 255)))
        using (var soft = new SolidBrush(Color.FromArgb(alpha * 80 / 255, 255, 255, 255)))
        using (var fibre = new SolidBrush(Color.FromArgb(alpha * 18 / 255, 0, 0, 0)))
        {
            switch (pattern)
            {
                case 0:
                    for (var px = -w / 2 - h; px < w / 2 + h; px += 9)
                        g.FillPolygon(white, new[] { new PointF(px, h / 2), new PointF(px + 3.5f, h / 2), new PointF(px + 3.5f + h, -h / 2), new PointF(px + h, -h / 2) });
                    break;
                case 1:
                    for (var py = -h / 2 + 3; py < h / 2; py += 6)
                        for (var px = -w / 2 + 3; px < w / 2 - 2; px += 9) g.FillEllipse(white, px - 1.6f, py - 1.6f, 3.2f, 3.2f);
                    break;
                case 2:
                    for (var px = -w / 2; px < w / 2; px += 7) g.FillRectangle(soft, px, -h / 2, 3.5f, h);
                    for (var py = -h / 2; py < h / 2; py += 7) g.FillRectangle(soft, -w / 2, py, w, 3.5f);
                    break;
                case 9:
                    for (var py = -h / 2 + 2.5f; py < h / 2; py += 3.2f) g.FillRectangle(fibre, -w / 2 + 4, py, w * 0.7f, 0.6f);
                    break;
            }
        }
        g.Restore(state);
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
