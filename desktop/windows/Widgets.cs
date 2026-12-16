using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Drawing.Text;
using System.Globalization;
using System.Runtime.InteropServices;
using System.Text.Json.Nodes;
using Microsoft.Win32;
using static Desk.Native;
using static Desk.Strings;

namespace Desk;

// Desk's desktop widgets on Windows, the Mac's DeskWidgets.swift kept
// simple: the calendar page sends the same snapshot the iPhone's widgets get
// (message "snapshot"), and each widget is a small layered window drawn here
// with GDI+ (no web view per widget). Each draws a title and rows.

internal enum WKind { Todo, UpNext, Day, Week, Study, Classes, Jobs, Closing, Reading, Trip }
internal enum WSize { Small, Medium, Large }
internal enum WLayer { BehindIcons, InFront, Above }
internal enum WLook { Glass, Paper, Minimal }

internal sealed class WidgetConfig
{
    public WKind Kind;
    public WSize Size = WSize.Medium;
    public WLayer Layer = WLayer.InFront;
    public WLook Look = WLook.Glass;
    /// How much of the background shows; never the words.
    public double Alpha = 1;
    /// Its top-left corner per screen (screen key -> x, y in pixels).
    public Dictionary<string, Point> Places = new();

    public static WSize[] SizesOf(WKind k) => k switch
    {
        WKind.Study => new[] { WSize.Small },
        WKind.Day or WKind.Week => new[] { WSize.Medium, WSize.Large },
        WKind.UpNext or WKind.Closing or WKind.Reading => new[] { WSize.Small, WSize.Medium },
        _ => new[] { WSize.Small, WSize.Medium, WSize.Large },
    };

    public JsonObject Json()
    {
        var places = new JsonObject();
        foreach (var kv in Places) places[kv.Key] = new JsonArray(kv.Value.X, kv.Value.Y);
        return new JsonObject { ["kind"] = Kind.ToString(), ["size"] = Size.ToString(), ["layer"] = Layer.ToString(), ["look"] = Look.ToString(), ["alpha"] = Alpha, ["places"] = places };
    }

    public static WidgetConfig? From(JsonNode? n)
    {
        if (n is not JsonObject o || !Enum.TryParse<WKind>(o["kind"]?.ToString(), out var kind)) return null;
        var c = new WidgetConfig { Kind = kind };
        if (Enum.TryParse<WSize>(o["size"]?.ToString(), out var s) && SizesOf(kind).Contains(s)) c.Size = s; else c.Size = SizesOf(kind).Contains(WSize.Medium) ? WSize.Medium : SizesOf(kind)[0];
        if (Enum.TryParse<WLayer>(o["layer"]?.ToString(), out var l)) c.Layer = l;
        if (Enum.TryParse<WLook>(o["look"]?.ToString(), out var lk)) c.Look = lk;
        if (o["alpha"] is JsonValue a && a.TryGetValue<double>(out var av)) c.Alpha = av;
        if (o["places"] is JsonObject p)
            foreach (var kv in p)
                if (kv.Value is JsonArray xy && xy.Count == 2) c.Places[kv.Key] = new Point(xy[0]!.GetValue<int>(), xy[1]!.GetValue<int>());
        return c;
    }

    public static WidgetConfig New(WKind k) => new() { Kind = k, Size = SizesOf(k).Contains(WSize.Medium) ? WSize.Medium : SizesOf(k)[0] };
}

/// What a widget draws: a title, an optional count, rows, or a line when empty.
internal sealed record WRow(string Text, string? Right, bool Box, bool Done, Color? Dot, string? TodoId);
internal sealed record WCard(string Title, string? Badge, List<WRow> Rows, string? Empty, string Go);

internal sealed class WidgetStore
{
    readonly CalendarController calendar;
    readonly Action<string> open;
    readonly List<WidgetConfig> configs = new();
    readonly Dictionary<WKind, WidgetForm> forms = new();
    readonly System.Windows.Forms.Timer clock = new() { Interval = 60_000 };
    public JsonObject? Snapshot { get; private set; }
    /// Hide everything: no widget window, the list kept as it is.
    public bool Suspended { get; private set; } = Prefs.AllHidden;
    /// A widget turned on while everything is hidden: the app ends the hidden state.
    public Action? WantShown;
    public string Lang => Snapshot?["lang"]?.ToString() ?? "en";

    public WidgetStore(CalendarController calendar, Action<string> open)
    {
        this.calendar = calendar;
        this.open = open;
        foreach (var n in Prefs.Widgets) if (WidgetConfig.From(n) is { } c && configs.All(x => x.Kind != c.Kind)) configs.Add(c);
        clock.Tick += (_, _) => RedrawAll();
    }

    public string Name(WKind k) => WidgetWords.T(k switch
    {
        WKind.Todo => "wTodoName",
        WKind.UpNext => "wUpNextName",
        WKind.Day => "wDayName",
        WKind.Week => "wWeekName",
        WKind.Study => "wStudyName",
        WKind.Classes => "wClassesName",
        WKind.Jobs => "wJobsName",
        WKind.Closing => "boardTitle",
        WKind.Reading => "wReadingName",
        _ => "wTripName",
    }, Lang);

    public void Start()
    {
        if (!Prefs.WidgetsSeeded)
        {
            Prefs.WidgetsSeeded = true;
            configs.Clear();
            configs.Add(WidgetConfig.New(WKind.Todo));
            configs.Add(WidgetConfig.New(WKind.UpNext));
            Save();
            Log.Write("widgets: first run, To-do and Up next put out");
        }
        foreach (var c in configs) Show(c);
        clock.Start();
        Log.Write($"widgets: {configs.Count} open ({string.Join(", ", configs.Select(c => c.Kind))})");
    }

    public void Receive(JsonObject data)
    {
        data["made"] = 0;
        if (Snapshot != null && JsonNode.DeepEquals(Snapshot, data)) return;
        Snapshot = data;
        RedrawAll();
    }

    public void PageState(bool signedIn)
    {
        if (!signedIn) { Snapshot = new JsonObject { ["signedIn"] = false }; RedrawAll(); }
        if (configs.Count > 0) _ = calendar.Call("return typeof deskWidgetsResend === 'function' ? deskWidgetsResend() : false");
    }

    void RedrawAll() { foreach (var f in forms.Values) f.Redraw(); }
    void Save() => Prefs.Widgets = new JsonArray(configs.Select(c => (JsonNode)c.Json()).ToArray());
    public bool IsOpen(WKind k) => configs.Any(c => c.Kind == k);
    WidgetConfig? Config(WKind k) => configs.FirstOrDefault(c => c.Kind == k);

    public void Toggle(WKind k)
    {
        if (Config(k) is { } c)
        {
            configs.Remove(c);
            if (forms.Remove(k, out var f)) f.Close();
            Log.Write($"widgets: {k} hidden");
        }
        else
        {
            var n = WidgetConfig.New(k);
            configs.Add(n);
            Show(n);
            Log.Write($"widgets: {k} shown");
            _ = calendar.Call("return typeof deskWidgetsResend === 'function' ? deskWidgetsResend() : false");
            if (Suspended) WantShown?.Invoke();
        }
        Save();
    }

    /// Hide everything (the windows go) / Show everything (made again in place).
    public void SetSuspended(bool on)
    {
        Suspended = on;
        if (on)
        {
            foreach (var f in forms.Values) f.Close();
            forms.Clear();
        }
        else foreach (var c in configs) if (!forms.ContainsKey(c.Kind)) Show(c);
    }

    void Change(WKind k, Action<WidgetConfig> edit)
    {
        if (Config(k) is not { } c) return;
        edit(c);
        Save();
        Log.Write($"widgets: {k} set to {c.Size}, {c.Layer}, {c.Look}, {(int)(c.Alpha * 100)}%");
        // Another layer is another kind of window: made again.
        if (forms.Remove(k, out var f)) f.Close();
        Show(c);
    }

    void Show(WidgetConfig c)
    {
        if (Suspended) return;
        var f = new WidgetForm(this, c);
        forms[c.Kind] = f;
        f.Place(Origin(c));
        f.Redraw();
    }

    public static string ScreenKey(Screen s) => $"{s.DeviceName} {s.Bounds.Width}x{s.Bounds.Height}";

    /// The saved corner on the main screen, or the right side under the others.
    Point Origin(WidgetConfig c)
    {
        var screen = Screen.PrimaryScreen!;
        var work = screen.WorkingArea;
        var size = WidgetForm.PixelSize(c.Size);
        if (c.Places.TryGetValue(ScreenKey(screen), out var p) && work.IntersectsWith(new Rectangle(p, size))) return p;
        var top = work.Top + 20;
        foreach (var other in configs)
        {
            if (other == c || !forms.TryGetValue(other.Kind, out var f) || f.ScreenBounds.Left < work.Right - 460) continue;
            top = Math.Max(top, f.ScreenBounds.Bottom + 14);
        }
        if (top + size.Height > work.Bottom) top = work.Top + 20;
        return new Point(work.Right - size.Width - 20, top);
    }

    public void Moved(WKind k, Rectangle r)
    {
        if (Config(k) is not { } c) return;
        c.Places[ScreenKey(Screen.FromRectangle(r))] = r.Location;
        Save();
    }

    public void OpenGo(string go) => open(go);

    public async void Tick(string id, bool done)
    {
        if (Snapshot?["todos"] is JsonArray todos)
            foreach (var t in todos.OfType<JsonObject>())
                if (t["id"]?.ToString() == id) { t["x"] = done; t["xd"] = done ? DateTime.Now.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture) : null; }
        RedrawAll();
        Log.Write($"widgets: to-do {(done ? "ticked" : "unticked")}");
        var v = await calendar.Call("return typeof deskTodoTick === 'function' ? await deskTodoTick(id, done) : false", new JsonObject { ["id"] = id, ["done"] = done });
        if (v is JsonValue b && b.TryGetValue<bool>(out var ok) && ok) return;
        Log.Write("widgets: the page did not take the tick");
        _ = calendar.Call("return typeof deskWidgetsResend === 'function' ? deskWidgetsResend() : false");
    }

    // ---- menus

    /// The tray's Widgets submenu: a checkmark per kind, then each open
    /// widget's own settings.
    public ToolStripMenuItem MenuItem()
    {
        var root = new ToolStripMenuItem(L("Widgets"));
        foreach (var k in Enum.GetValues<WKind>())
        {
            var i = new ToolStripMenuItem(Name(k)) { Checked = IsOpen(k) };
            var kind = k;
            i.Click += (_, _) => Toggle(kind);
            root.DropDownItems.Add(i);
        }
        if (configs.Count > 0) root.DropDownItems.Add(new ToolStripSeparator());
        foreach (var c in configs)
        {
            var i = new ToolStripMenuItem(Name(c.Kind));
            Options(c.Kind, i.DropDownItems);
            root.DropDownItems.Add(i);
        }
        return root;
    }

    /// One widget's settings: its right-click menu and its entry in Widgets.
    public void Options(WKind k, ToolStripItemCollection items)
    {
        if (Config(k) is not { } c) return;
        void Group(string title, IEnumerable<(string, bool, Action<WidgetConfig>)> choices)
        {
            var g = new ToolStripMenuItem(title);
            foreach (var (name, on, act) in choices)
            {
                var i = new ToolStripMenuItem(name) { Checked = on };
                i.Click += (_, _) => Change(k, act);
                g.DropDownItems.Add(i);
            }
            items.Add(g);
        }
        var sizes = WidgetConfig.SizesOf(k);
        if (sizes.Length > 1)
            Group(L("Size"), sizes.Select(s => (L(s.ToString()), c.Size == s, (Action<WidgetConfig>)(x => x.Size = s))));
        Group(L("Where it sits"), new[] { (L("Behind icons"), WLayer.BehindIcons), (L("In front of icons"), WLayer.InFront), (L("Above windows"), WLayer.Above) }
            .Select(t => (t.Item1, c.Layer == t.Item2, (Action<WidgetConfig>)(x => x.Layer = t.Item2))));
        Group(L("Look"), new[] { (L("Glass"), WLook.Glass), (L("Paper"), WLook.Paper), (L("Minimal"), WLook.Minimal) }
            .Select(t => (t.Item1, c.Look == t.Item2, (Action<WidgetConfig>)(x => x.Look = t.Item2))));
        // Minimal has no background to see through.
        if (c.Look != WLook.Minimal)
            Group(L("See-through"), new[] { 1.0, 0.85, 0.7, 0.5 }
                .Select(a => (a.ToString("P0", CultureInfo.CurrentUICulture), Math.Abs(c.Alpha - a) < 0.01, (Action<WidgetConfig>)(x => x.Alpha = a))));
        items.Add(new ToolStripSeparator());
        var hide = new ToolStripMenuItem(L("Hide this widget"));
        hide.Click += (_, _) => Toggle(k);
        items.Add(hide);
    }

    // ---- what each kind shows (the iPhone widgets' choices, as rows)

    public WCard Card(WKind kind)
    {
        var s = Snapshot;
        var lang = Lang;
        string W(string key) => WidgetWords.T(key, lang);
        var title = Name(kind);
        if (s == null) return new WCard(title, null, new(), null, "");
        if (!(s["signedIn"] is JsonValue sv && sv.TryGetValue<bool>(out var si) && si))
            return new WCard(title, null, new(), L("Sign in from the taskbar."), "");
        var now = DateTime.Now;
        var today = Day(now);
        var events = (s["events"] as JsonArray ?? new()).OfType<JsonObject>().ToList();
        var todos = (s["todos"] as JsonArray ?? new()).OfType<JsonObject>().ToList();
        string Str(JsonObject o, string k) => o[k]?.ToString() ?? "";
        bool Done(JsonObject o) => o["x"] is JsonValue v && v.TryGetValue<bool>(out var b) && b;
        bool IsDay(JsonObject o) => (o["sc"]?.ToString() ?? "day") == "day";
        int Span(JsonObject o) => o["n"] is JsonValue v && v.TryGetValue<int>(out var n) ? n : 0;
        bool Covers(JsonObject e, string day) => string.CompareOrdinal(Str(e, "d"), day) <= 0 && string.CompareOrdinal(Add(Str(e, "d"), Span(e)), day) >= 0;
        string When(string day, string time)
        {
            var d = day == today ? W("today") : day == Add(today, 1) ? W("tomorrow") : Short(day);
            return time.Length > 0 ? d + " " + time : d;
        }
        Color? Css(JsonObject o) => ColorFrom(o["c"]?.ToString());

        switch (kind)
        {
            case WKind.Todo:
            {
                var open = todos.Where(t => !Done(t) && IsDay(t) && string.CompareOrdinal(Str(t, "d").Length > 0 ? Str(t, "d") : "~", today) <= 0)
                    .OrderBy(t => Str(t, "d"), StringComparer.Ordinal).ThenBy(t => Str(t, "s").Length > 0 ? Str(t, "s") : "99", StringComparer.Ordinal)
                    .Select(t => new WRow(Str(t, "t"), Str(t, "d") != today ? Short(Str(t, "d")) : Str(t, "s").Length > 0 ? Str(t, "s") : null, true, false, null, Str(t, "id"))).ToList();
                var done = todos.Where(t => Done(t) && IsDay(t) && (Str(t, "d") == today || Str(t, "xd") == today))
                    .Select(t => new WRow(Str(t, "t"), null, true, true, null, Str(t, "id")));
                return new WCard(WidgetWords.T("listToday", lang), open.Count > 0 ? open.Count.ToString(CultureInfo.InvariantCulture) : null, open.Concat(done).ToList(), W("allDone"), "go=todos");
            }
            case WKind.UpNext:
            {
                var hm = now.ToString("HH:mm", CultureInfo.InvariantCulture);
                var rows = new List<(string key, WRow row)>();
                for (var i = 0; i < 14; i++)
                {
                    var day = Add(today, i);
                    foreach (var e in events.Where(e => Covers(e, day)))
                    {
                        var st = Str(e, "s");
                        if (i == 0 && st.Length > 0 && string.CompareOrdinal(st, hm) < 0) continue;
                        if (Str(e, "d") != day && i > 0) continue;
                        rows.Add((day + (st.Length > 0 ? st : "00"), new WRow(Str(e, "t"), When(day, st), false, false, Css(e) ?? Color.FromArgb(0x4F, 0x75, 0x63), null)));
                    }
                }
                foreach (var t in todos.Where(t => !Done(t) && IsDay(t) && string.CompareOrdinal(Str(t, "d"), today) >= 0 && string.CompareOrdinal(Str(t, "d"), Add(today, 14)) <= 0))
                    rows.Add((Str(t, "d") + (Str(t, "s").Length > 0 ? Str(t, "s") : "99"), new WRow(Str(t, "t"), When(Str(t, "d"), Str(t, "s")), true, false, null, Str(t, "id"))));
                return new WCard(title, null, rows.OrderBy(r => r.key, StringComparer.Ordinal).Select(r => r.row).ToList(), W("nothingNext"), "go=todos");
            }
            case WKind.Day:
            {
                var rows = events.Where(e => Covers(e, today)).OrderBy(e => Str(e, "s"), StringComparer.Ordinal)
                    .Select(e => new WRow(Str(e, "t"), Str(e, "s").Length > 0 ? Str(e, "s") : W("allDay"), false, false, Css(e) ?? Color.FromArgb(0x4F, 0x75, 0x63), null)).ToList();
                rows.AddRange(todos.Where(t => IsDay(t) && (Str(t, "d") == today || (Done(t) && Str(t, "xd") == today)))
                    .Select(t => new WRow(Str(t, "t"), Str(t, "s").Length > 0 ? Str(t, "s") : null, true, Done(t), null, Str(t, "id"))));
                return new WCard(Long(today), null, rows, W("nothingToday"), "go=calendar&date=" + today);
            }
            case WKind.Week:
            {
                var start = (s["weekStart"] is JsonValue ws && ws.TryGetValue<int>(out var w) ? w : 0) == 1
                    ? now.AddDays(-(((int)now.DayOfWeek + 6) % 7)) : now.AddDays(-(int)now.DayOfWeek);
                var rows = new List<WRow>();
                for (var i = 0; i < 7; i++)
                {
                    var day = Day(start.AddDays(i));
                    var names = events.Where(e => Covers(e, day)).OrderBy(e => Str(e, "s"), StringComparer.Ordinal).Select(e => Str(e, "t")).ToList();
                    var dayTodos = todos.Where(t => IsDay(t) && Str(t, "d") == day).ToList();
                    var label = Short(day, weekday: true) + (names.Count > 0 ? "   " + string.Join(" | ", names) : "");
                    rows.Add(new WRow(label, dayTodos.Count > 0 ? $"{dayTodos.Count(Done)}/{dayTodos.Count}" : null, false, string.CompareOrdinal(day, today) < 0,
                        day == today ? Color.FromArgb(0x4F, 0x75, 0x63) : null, null));
                }
                return new WCard(title, null, rows, null, "go=calendar&view=week&date=" + today);
            }
            case WKind.Study:
            {
                var h = s["study"]?[today] is JsonValue hv && hv.TryGetValue<double>(out var hd) ? hd : 0;
                var goal = s["goal"] is JsonValue gv && gv.TryGetValue<double>(out var gd) ? gd : 0;
                var rows = new List<WRow> { new(W("studied"), Hours(h) + (goal > 0 ? " " + W("goalOf").Replace("{g}", Hours(goal)) : ""), false, goal > 0 && h >= goal, Color.FromArgb(0x4F, 0x75, 0x63), null) };
                rows.AddRange(todos.Where(t => !Done(t) && IsDay(t) && Str(t, "d") == today).Select(t => new WRow(Str(t, "t"), null, true, false, null, Str(t, "id"))));
                return new WCard(title, null, rows, null, "go=todos");
            }
            case WKind.Classes:
            {
                var rows = new List<(string key, WRow row)>();
                foreach (var c in (s["classes"] as JsonArray ?? new()).OfType<JsonObject>())
                    foreach (var m in (c["m"] as JsonArray ?? new()).OfType<JsonObject>())
                        for (var i = 0; i < 7; i++)
                        {
                            var date = now.AddDays(i);
                            var day = Day(date);
                            if (m["w"] is not JsonValue wv || !wv.TryGetValue<int>(out var wd) || wd != (int)date.DayOfWeek) continue;
                            if ((Str(c, "a").Length > 0 && string.CompareOrdinal(day, Str(c, "a")) < 0) || (Str(c, "b").Length > 0 && string.CompareOrdinal(day, Str(c, "b")) > 0)) continue;
                            if (i == 0 && string.CompareOrdinal(Str(m, "f"), now.ToString("HH:mm", CultureInfo.InvariantCulture)) < 0) continue;
                            rows.Add((day + Str(m, "s"), new WRow(Str(c, "t") + (Str(c, "r").Length > 0 ? " | " + Str(c, "r") : ""), When(day, Str(m, "s") + " - " + Str(m, "f")), false, false, Color.FromArgb(0x6E, 0x8F, 0xB0), null)));
                        }
                return new WCard(title, null, rows.OrderBy(r => r.key, StringComparer.Ordinal).Select(r => r.row).ToList(), W("classesNone"), "go=tab&top=yonsei&view=courses");
            }
            case WKind.Jobs:
            {
                var jobs = s["jobs"] as JsonObject;
                var rows = (jobs?["l"] as JsonArray ?? new()).OfType<JsonObject>().Select(a => new WRow(Str(a, "co") + (Str(a, "r").Length > 0 ? " | " + Str(a, "r") : ""),
                    Str(a, "s") switch { "interview" => W("jobInterview"), "withdrawn" => W("jobAssignment"), "offer" => W("jobOffer"), _ => W("jobApplied") }, false, false,
                    Str(a, "s") == "offer" ? Color.FromArgb(0x4F, 0x75, 0x63) : null, null)).ToList();
                return new WCard(title, rows.Count > 0 ? rows.Count.ToString(CultureInfo.InvariantCulture) : null, rows, W("jobsNone"), "go=tab&top=jobs&view=applications");
            }
            case WKind.Closing:
            {
                var rows = (s["board"] as JsonArray ?? new()).OfType<JsonObject>().Select(p =>
                {
                    var n = DaysBetween(today, Str(p, "d"));
                    var right = n <= 0 ? W("closesToday") : n == 1 ? W("closesTomorrow") : W("closesIn").Replace("{n}", n.ToString(CultureInfo.InvariantCulture));
                    return new WRow(Str(p, "t") + (Str(p, "co").Length > 0 ? " | " + Str(p, "co") : ""), right, false, false, n <= 1 ? Color.FromArgb(0xB3, 0x4B, 0x3F) : null, null);
                }).ToList();
                return new WCard(title, null, rows, W("boardNone"), "go=tab&top=jobs&view=jobboard");
            }
            case WKind.Reading:
            {
                var rows = ((s["books"] as JsonObject)?["l"] as JsonArray ?? new()).OfType<JsonObject>().Select(b =>
                {
                    int I(string k) => b[k] is JsonValue v && v.TryGetValue<int>(out var x) ? x : 0;
                    var right = I("n") > 0 ? W("pageOf").Replace("{p}", I("p").ToString(CultureInfo.InvariantCulture)).Replace("{n}", I("n").ToString(CultureInfo.InvariantCulture))
                        : I("p") > 0 ? W("pageAt").Replace("{p}", I("p").ToString(CultureInfo.InvariantCulture)) : null;
                    return new WRow(Str(b, "t"), right, false, false, null, null);
                }).ToList();
                return new WCard(title, null, rows, W("readingNone"), "go=tab&top=reading&view=books");
            }
            default:
            {
                if (s["trip"] is not JsonObject trip) return new WCard(title, null, new(), W("tripNone"), "go=trip");
                var d0 = Str(trip, "d0");
                var d1 = Str(trip, "d1");
                string? badge = null;
                var until = DaysBetween(today, d0);
                if (until > 1) badge = W("tripStartsIn").Replace("{n}", until.ToString(CultureInfo.InvariantCulture));
                else if (until == 1) badge = W("tripStartsInOne");
                else if (string.CompareOrdinal(today, d1) <= 0)
                    badge = W("tripDayOf").Replace("{n}", (1 - until).ToString(CultureInfo.InvariantCulture)).Replace("{total}", (DaysBetween(d0, d1) + 1).ToString(CultureInfo.InvariantCulture));
                var rows = (trip["stops"] as JsonArray ?? new()).OfType<JsonObject>().Where(st => Str(st, "d") == today)
                    .Select(st => new WRow(Str(st, "t"), Str(st, "s").Length > 0 ? Str(st, "s") : null, false, st["v"] is JsonValue v && v.TryGetValue<bool>(out var b) && b, Color.FromArgb(0xB3, 0x7B, 0x4F), null)).ToList();
                return new WCard(Str(trip, "t"), badge, rows, W("tripNothingToday"), "go=trip&trip=" + Uri.EscapeDataString(Str(trip, "id")));
            }
        }
    }

    static string Day(DateTime d) => d.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);
    static DateTime? Parse(string key) => DateTime.TryParseExact(key, "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.None, out var d) ? d : null;
    static string Add(string key, int days) => Parse(key) is { } d ? Day(d.AddDays(days)) : key;
    static int DaysBetween(string a, string b) => Parse(a) is { } x && Parse(b) is { } y ? (int)Math.Round((y - x).TotalDays) : 0;
    CultureInfo Culture => Lang.ToLowerInvariant() switch
    {
        "zh-hans" => new CultureInfo("zh-CN"),
        "zh-hant" => new CultureInfo("zh-TW"),
        var l when l.Length == 2 => TryCulture(l),
        _ => CultureInfo.CurrentUICulture,
    };
    static CultureInfo TryCulture(string l) { try { return new CultureInfo(l); } catch { return CultureInfo.CurrentUICulture; } }
    string Short(string key, bool weekday = false)
    {
        if (Parse(key) is not { } d) return key;
        var c = Culture;
        var md = c.DateTimeFormat.MonthDayPattern.Replace("MMMM", "MMM");
        return weekday ? d.ToString("ddd ", c) + d.ToString("%d", c) : d.ToString(md, c);
    }
    string Long(string key) => Parse(key) is { } d ? d.ToString("dddd ", Culture) + d.ToString(Culture.DateTimeFormat.MonthDayPattern, Culture) : key;
    static string Hours(double h) => h.ToString("0.#", CultureInfo.CurrentCulture) + "h";

    static Color? ColorFrom(string? css)
    {
        if (string.IsNullOrEmpty(css) || css[0] != '#' || css.Length != 7) return null;
        try { return ColorTranslator.FromHtml(css); } catch { return null; }
    }

    /// --selftest: a widget of each look made and thrown away.
    public static void SelfTest(CalendarController calendar)
    {
        var store = new WidgetStore(calendar, _ => { });
        foreach (var look in Enum.GetValues<WLook>())
        {
            using var f = new WidgetForm(store, new WidgetConfig { Kind = WKind.Todo, Look = look, Layer = WLayer.Above });
            _ = f.Handle;
            f.Redraw();
            f.ForceClose = true;
            f.Redraw();
        }
    }
}

/// One widget: a layered window drawn with per-pixel alpha, so the
/// see-through applies to the background only.
internal sealed class WidgetForm : Form
{
    readonly WidgetStore store;
    readonly WidgetConfig config;
    readonly ContextMenuStrip menu = new();
    readonly List<(RectangleF box, string id, bool done)> boxes = new();
    Point downAt;
    bool down;
    IntPtr worker;
    /// The ✕ at the top-left while the pointer is over the widget (as a
    /// sticky note's): it hides this widget, as the menu's Hide this widget.
    readonly System.Windows.Forms.Timer hover = new() { Interval = 150 };
    bool hovering, pressClose;
    RectangleF closeBox;
    /// --selftest: the ✕ drawn without a pointer.
    public bool ForceClose;

    public static Size PixelSize(WSize s)
    {
        var k = DesktopWindows.PrimaryScale();
        var (w, h) = s switch { WSize.Small => (170, 170), WSize.Medium => (364, 170), _ => (364, 382) };
        return new Size((int)Math.Round(w * k), (int)Math.Round(h * k));
    }

    public WidgetForm(WidgetStore store, WidgetConfig config)
    {
        this.store = store;
        this.config = config;
        FormBorderStyle = FormBorderStyle.None;
        ShowInTaskbar = false;
        StartPosition = FormStartPosition.Manual;
        Size = PixelSize(config.Size);
        TopMost = config.Layer == WLayer.Above;
        menu.Opening += (_, e) =>
        {
            menu.Items.Clear();
            store.Options(config.Kind, menu.Items);
            e.Cancel = menu.Items.Count == 0;
        };
        AccessibleName = store.Name(config.Kind);
        // Under the icons the clicks are the icons': no ✕ there.
        if (config.Layer != WLayer.BehindIcons)
        {
            hover.Tick += (_, _) =>
            {
                var on = Visible && ScreenBounds.Contains(Cursor.Position);
                if (on == hovering) return;
                hovering = on;
                Redraw();
            };
            hover.Start();
        }
    }

    protected override CreateParams CreateParams
    {
        get
        {
            var cp = base.CreateParams;
            cp.ExStyle |= 0x80000 /* WS_EX_LAYERED */ | (int)WS_EX_TOOLWINDOW | (int)WS_EX_NOACTIVATE;
            // Form's own constructor asks for CreateParams before this
            // constructor has set config (null then); the real window is made
            // later, when config is there.
            if (config?.Layer == WLayer.BehindIcons) cp.ExStyle |= (int)WS_EX_TRANSPARENT;
            return cp;
        }
    }

    protected override bool ShowWithoutActivation => true;

    /// The screen rectangle it covers (also as a WorkerW child).
    public Rectangle ScreenBounds { get; private set; }

    public void Place(Point p)
    {
        ScreenBounds = new Rectangle(p, Size);
        if (!IsHandleCreated) CreateHandle();
        var h = Handle;
        switch (config.Layer)
        {
            case WLayer.BehindIcons:
                // In the wallpaper's WorkerW with the calendar, over it: under the icons.
                worker = DesktopWindows.WallpaperWorker(out _);
                var style = Style(h, GWL_STYLE);
                SetWindowLongPtr(h, GWL_STYLE, new IntPtr((style & ~WS_POPUP) | WS_CHILD));
                SetParent(h, worker);
                var pt = new POINT(p.X, p.Y);
                MapWindowPoints(IntPtr.Zero, worker, ref pt, 1);
                SetWindowPos(h, IntPtr.Zero /* HWND_TOP */, pt.X, pt.Y, Width, Height, SWP_NOACTIVATE | SWP_SHOWWINDOW);
                break;
            case WLayer.InFront:
                // Owned by the desktop: above it and its icons, under every window.
                SetWindowLongPtr(h, -8 /* GWLP_HWNDPARENT */, FindWindow("Progman", null));
                Location = p;
                Show();
                SetWindowPos(h, HWND_BOTTOM, p.X, p.Y, Width, Height, SWP_NOACTIVATE | SWP_SHOWWINDOW);
                break;
            default:
                Location = p;
                Show();
                break;
        }
    }

    protected override void WndProc(ref Message m)
    {
        const int WM_WINDOWPOSCHANGING = 0x0046, WM_EXITSIZEMOVE = 0x0232;
        if (m.Msg == WM_WINDOWPOSCHANGING && config.Layer == WLayer.InFront)
        {
            // Stays at the bottom of the windows: hwndInsertAfter is the struct's second field.
            var wp = Marshal.PtrToStructure<WINDOWPOS>(m.LParam);
            wp.hwndInsertAfter = HWND_BOTTOM;
            wp.flags &= ~SWP_NOZORDER;
            Marshal.StructureToPtr(wp, m.LParam, false);
        }
        base.WndProc(ref m);
        if (m.Msg == WM_EXITSIZEMOVE)
        {
            ScreenBounds = Bounds;
            store.Moved(config.Kind, Bounds);
        }
    }

    [StructLayout(LayoutKind.Sequential)]
    struct WINDOWPOS { public IntPtr hwnd, hwndInsertAfter; public int x, y, cx, cy; public uint flags; }

    protected override void OnMouseDown(MouseEventArgs e)
    {
        base.OnMouseDown(e);
        if (e.Button != MouseButtons.Left) return;
        if (hovering && closeBox.Contains(e.Location)) { pressClose = true; return; }
        down = true;
        downAt = e.Location;
    }

    protected override void OnMouseMove(MouseEventArgs e)
    {
        base.OnMouseMove(e);
        if (!down || config.Layer == WLayer.BehindIcons) return;
        if (Math.Abs(e.X - downAt.X) + Math.Abs(e.Y - downAt.Y) < 5) return;
        // The system moves it from here (and sends WM_EXITSIZEMOVE at the end).
        down = false;
        ReleaseCapture();
        SendMessage(Handle, 0xA1 /* WM_NCLBUTTONDOWN */, new IntPtr(2 /* HTCAPTION */), IntPtr.Zero);
    }

    protected override void OnMouseUp(MouseEventArgs e)
    {
        base.OnMouseUp(e);
        if (e.Button == MouseButtons.Right) { menu.Show(this, e.Location); return; }
        if (pressClose)
        {
            pressClose = false;
            // After this click is done: the window closes with it.
            if (closeBox.Contains(e.Location)) BeginInvoke(() => store.Toggle(config.Kind));
            return;
        }
        if (!down) return;
        down = false;
        foreach (var (box, id, done) in boxes)
            if (box.Contains(e.Location)) { store.Tick(id, !done); return; }
        var go = store.Card(config.Kind).Go;
        store.OpenGo(go);
    }

    [DllImport("user32.dll")] static extern bool ReleaseCapture();

    static bool DarkApps()
    {
        try
        {
            using var k = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize");
            return k?.GetValue("AppsUseLightTheme") is int v && v == 0;
        }
        catch { return false; }
    }

    /// Draws the card and hands it to the window (UpdateLayeredWindow).
    public void Redraw()
    {
        if (IsDisposed) return;
        var k = (float)DesktopWindows.PrimaryScale();
        var card = store.Card(config.Kind);
        var dark = config.Look == WLook.Minimal || DarkApps();
        var ink = dark ? Color.FromArgb(0xED, 0xED, 0xEF) : Color.FromArgb(0x1E, 0x1F, 0x22);
        var soft = dark ? Color.FromArgb(0x9A, 0x9C, 0xA1) : Color.FromArgb(0x6B, 0x6D, 0x72);
        var on = dark ? Color.FromArgb(0x86, 0xB4, 0x9F) : Color.FromArgb(0x4F, 0x75, 0x63);
        using var bmp = new Bitmap(Width, Height, PixelFormat.Format32bppPArgb);
        using (var g = Graphics.FromImage(bmp))
        {
            g.SmoothingMode = SmoothingMode.AntiAlias;
            g.TextRenderingHint = TextRenderingHint.AntiAliasGridFit;
            g.Clear(Color.Transparent);
            using var shape = Rounded(new RectangleF(0.5f, 0.5f, Width - 1, Height - 1), 22 * k);
            var a = (int)Math.Round(255 * Math.Clamp(config.Alpha, 0, 1));
            switch (config.Look)
            {
                case WLook.Glass:
                    using (var b = new SolidBrush(Color.FromArgb((int)(a * 0.72), dark ? Color.FromArgb(0x26, 0x27, 0x2B) : Color.FromArgb(0xF7, 0xF7, 0xF8)))) g.FillPath(b, shape);
                    using (var p = new Pen(Color.FromArgb((int)(a * 0.35), Color.White), 1)) g.DrawPath(p, shape);
                    break;
                case WLook.Paper:
                    using (var b = new SolidBrush(Color.FromArgb(a, dark ? Color.FromArgb(0x23, 0x24, 0x27) : Color.FromArgb(0xEA, 0xEA, 0xEC)))) g.FillPath(b, shape);
                    break;
                default:
                    // Nearly clear, but still takes the clicks.
                    using (var b = new SolidBrush(Color.FromArgb(1, Color.Black))) g.FillPath(b, shape);
                    break;
            }
            var shadow = config.Look == WLook.Minimal;
            void Draw(string s, Font f, Color c, RectangleF r, StringAlignment align = StringAlignment.Near)
            {
                using var fmt = new StringFormat(StringFormatFlags.NoWrap) { Trimming = StringTrimming.EllipsisCharacter, Alignment = align, LineAlignment = StringAlignment.Center };
                if (shadow) using (var sb = new SolidBrush(Color.FromArgb(170, 0, 0, 0))) g.DrawString(s, f, sb, new RectangleF(r.X, r.Y + 1.2f * k, r.Width, r.Height), fmt);
                using var b = new SolidBrush(c);
                g.DrawString(s, f, b, r, fmt);
            }
            var pad = 13 * k;
            using var head = new Font("Segoe UI Semibold", 14 * k, GraphicsUnit.Pixel);
            using var body = new Font("Segoe UI", 13 * k, GraphicsUnit.Pixel);
            using var small = new Font("Segoe UI", 10.5f * k, GraphicsUnit.Pixel);
            var w = Width - 2 * pad;
            var badgeW = 0f;
            if (card.Badge != null)
            {
                badgeW = g.MeasureString(card.Badge, small).Width + 10 * k;
                var pill = new RectangleF(Width - pad - badgeW, pad + 3 * k, badgeW, 16 * k);
                using (var pp = Rounded(pill, 8 * k)) using (var pb = new SolidBrush(on)) g.FillPath(pb, pp);
                Draw(card.Badge, small, dark ? Color.FromArgb(0x18, 0x19, 0x1B) : Color.White, pill, StringAlignment.Center);
            }
            Draw(card.Title, head, ink, new RectangleF(pad, pad, w - badgeW - 6 * k, 22 * k));
            var y = pad + 26 * k;
            var rowH = 20 * k;
            boxes.Clear();
            if (store.Snapshot == null)
            {
                // Waiting for the page: grey shapes of rows.
                using var sk = new SolidBrush(Color.FromArgb(46, soft));
                for (var i = 0; y + rowH <= Height - pad; i++, y += rowH)
                    using (var sp = Rounded(new RectangleF(pad, y + 5 * k, w * new[] { 0.8f, 0.6f, 0.7f, 0.5f }[i % 4], 10 * k), 4 * k)) g.FillPath(sk, sp);
            }
            else if (card.Rows.Count == 0 && card.Empty != null)
            {
                Draw(card.Empty, body, soft, new RectangleF(pad, y, w, Height - y - pad), StringAlignment.Center);
            }
            else
            {
                var fit = Math.Max(1, (int)((Height - y - pad) / rowH));
                var shown = card.Rows.Count > fit ? card.Rows.Take(fit - 1).ToList() : card.Rows;
                foreach (var r in shown)
                {
                    var x = pad;
                    if (r.Box)
                    {
                        var box = new RectangleF(x, y + (rowH - 13 * k) / 2, 13 * k, 13 * k);
                        using (var bp = Rounded(box, 4 * k))
                        {
                            if (r.Done) using (var fb = new SolidBrush(on)) g.FillPath(fb, bp);
                            using (var pen = new Pen(r.Done ? on : soft, 1.5f * k)) g.DrawPath(pen, bp);
                        }
                        if (r.Done)
                            using (var cp = new Pen(dark ? Color.FromArgb(0x18, 0x19, 0x1B) : Color.White, 1.6f * k) { StartCap = LineCap.Round, EndCap = LineCap.Round })
                                g.DrawLines(cp, new[] { new PointF(box.X + 3.4f * k, box.Y + 6.8f * k), new PointF(box.X + 5.6f * k, box.Y + 9 * k), new PointF(box.X + 9.8f * k, box.Y + 4.3f * k) });
                        if (r.TodoId != null) boxes.Add((RectangleF.Inflate(box, 4 * k, 4 * k), r.TodoId, r.Done));
                        x += 20 * k;
                    }
                    else if (r.Dot is { } dot)
                    {
                        using (var db = new SolidBrush(dot)) g.FillEllipse(db, x + 2 * k, y + (rowH - 8 * k) / 2, 8 * k, 8 * k);
                        x += 16 * k;
                    }
                    var rightW = 0f;
                    if (r.Right != null && !(config.Size == WSize.Small && r.Text.Length >= 12))
                    {
                        rightW = Math.Min(w * 0.45f, g.MeasureString(r.Right, small).Width + 2 * k);
                        Draw(r.Right, small, soft, new RectangleF(Width - pad - rightW, y, rightW, rowH), StringAlignment.Far);
                    }
                    using (var f = r.Done ? new Font(body, FontStyle.Strikeout) : (Font)body.Clone())
                        Draw(r.Text, f, r.Done ? soft : ink, new RectangleF(x, y, Width - pad - x - rightW - 4 * k, rowH));
                    y += rowH;
                }
                if (card.Rows.Count > shown.Count)
                    Draw(WidgetWords.T("more", store.Lang).Replace("{n}", (card.Rows.Count - shown.Count).ToString(CultureInfo.InvariantCulture)), small, soft, new RectangleF(pad + 20 * k, y, w, rowH));
            }
            // The ✕: the note's cross (1.5 px, ink at 60%) on a small round of
            // the widget's own background, so it reads over the title.
            closeBox = new RectangleF(7 * k, 7 * k, 18 * k, 18 * k);
            if (hovering || ForceClose)
            {
                var back = config.Look == WLook.Minimal ? Color.FromArgb(90, 0, 0, 0)
                    : Color.FromArgb(217, dark ? Color.FromArgb(0x26, 0x27, 0x2B) : Color.FromArgb(0xF7, 0xF7, 0xF8));
                using (var bb = new SolidBrush(back)) g.FillEllipse(bb, closeBox);
                using var xp = new Pen(Color.FromArgb(config.Look == WLook.Minimal ? 217 : 150, ink), 1.5f * k) { StartCap = LineCap.Round, EndCap = LineCap.Round };
                float cx = closeBox.X + closeBox.Width / 2, cy = closeBox.Y + closeBox.Height / 2, r = 3.5f * k;
                g.DrawLine(xp, cx - r, cy - r, cx + r, cy + r);
                g.DrawLine(xp, cx + r, cy - r, cx - r, cy + r);
            }
        }
        Push(bmp);
    }

    static GraphicsPath Rounded(RectangleF r, float radius)
    {
        var p = new GraphicsPath();
        var d = Math.Min(radius * 2, Math.Min(r.Width, r.Height));
        p.AddArc(r.X, r.Y, d, d, 180, 90);
        p.AddArc(r.Right - d, r.Y, d, d, 270, 90);
        p.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
        p.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
        p.CloseFigure();
        return p;
    }

    [StructLayout(LayoutKind.Sequential)] struct SIZE { public int cx, cy; }
    [StructLayout(LayoutKind.Sequential, Pack = 1)] struct BLENDFUNCTION { public byte op, flags, alpha, format; }
    [DllImport("user32.dll", SetLastError = true)]
    static extern bool UpdateLayeredWindow(IntPtr hwnd, IntPtr hdcDst, IntPtr pptDst, ref SIZE psize, IntPtr hdcSrc, ref POINT pptSrc, int crKey, ref BLENDFUNCTION pblend, int flags);
    [DllImport("user32.dll")] static extern IntPtr GetDC(IntPtr h);
    [DllImport("user32.dll")] static extern int ReleaseDC(IntPtr h, IntPtr dc);
    [DllImport("gdi32.dll")] static extern IntPtr CreateCompatibleDC(IntPtr dc);
    [DllImport("gdi32.dll")] static extern bool DeleteDC(IntPtr dc);
    [DllImport("gdi32.dll")] static extern IntPtr SelectObject(IntPtr dc, IntPtr obj);
    [DllImport("gdi32.dll")] static extern bool DeleteObject(IntPtr obj);

    void Push(Bitmap bmp)
    {
        if (!IsHandleCreated) return;
        var screen = GetDC(IntPtr.Zero);
        var mem = CreateCompatibleDC(screen);
        var hbmp = bmp.GetHbitmap(Color.FromArgb(0));
        var old = SelectObject(mem, hbmp);
        try
        {
            var size = new SIZE { cx = bmp.Width, cy = bmp.Height };
            var src = new POINT(0, 0);
            var blend = new BLENDFUNCTION { op = 0, flags = 0, alpha = 255, format = 1 /* AC_SRC_ALPHA */ };
            UpdateLayeredWindow(Handle, screen, IntPtr.Zero, ref size, mem, ref src, 0, ref blend, 2 /* ULW_ALPHA */);
        }
        finally
        {
            SelectObject(mem, old);
            DeleteObject(hbmp);
            DeleteDC(mem);
            ReleaseDC(IntPtr.Zero, screen);
        }
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing) { menu.Dispose(); hover.Dispose(); }
        base.Dispose(disposing);
    }
}
