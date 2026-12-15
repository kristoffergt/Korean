using System.Globalization;
using System.Text.Json.Nodes;
using static Desk.Native;

namespace Desk;

/// "Snap files to dates", off until switched on. Every few seconds while
/// the calendar shows, Explorer's icon list is read: each icon is matched
/// to the date under it, the date shows the file's name, and on the morning
/// of a date with files a bubble says so. An icon that was just moved (or is
/// new) and landed on a date, or close to one, is put into the nearest free
/// slot of that date. Icons outside every date are never moved, and the
/// files themselves are never touched or opened. Every move goes to Desk.log.
/// The same rules as the Mac's FileDates.swift.
internal sealed class FileDates
{
    readonly CalendarController calendar;
    readonly System.Windows.Forms.Timer timer = new() { Interval = 4000 };
    readonly System.Windows.Forms.Timer morning = new() { Interval = 60_000 };
    bool running, haveBaseline, warnedArrange;
    Dictionary<string, PointF> last = new();
    readonly Dictionary<string, PointF> placed = new();
    string loggedLattice = "";
    string mornedOn = "";
    /// A bubble from the tray icon (title, text).
    public Action<string, string>? Notify;
    /// How far outside a date an icon may land and still be taken into it.
    const double Reach = 28;

    record Icon(DesktopIcon Raw, PointF Centre, RectangleF Bounds);

    public FileDates(CalendarController calendar)
    {
        this.calendar = calendar;
        timer.Tick += (_, _) => Read();
        morning.Tick += (_, _) => Morning();
    }

    public void Sync()
    {
        var on = Prefs.FilesOn && Prefs.CalendarShown;
        if (on && !timer.Enabled)
        {
            haveBaseline = false;
            last = new();
            timer.Start();
            morning.Start();
            Read();
        }
        else if (!on && timer.Enabled)
        {
            timer.Stop();
            morning.Stop();
            last = new(); placed.Clear(); haveBaseline = false;
            calendar.Send("files", new JsonArray());
        }
    }

    async void Read()
    {
        if (running || !calendar.PageReady) return;
        running = true;
        try { await ReadOnce(); }
        catch (Exception e) { Log.Write("files: read failed, " + e.Message); }
        finally { running = false; }
    }

    static double Dist(PointF a, PointF b) => Math.Sqrt((a.X - b.X) * (a.X - b.X) + (a.Y - b.Y) * (a.Y - b.Y));

    async Task ReadOnce()
    {
        string why = "";
        bool arrange = false;
        var raw = await Task.Run(() =>
        {
            using var list = IconList.Open(out why);
            if (list == null) return null;
            arrange = list.AutoArrange;
            return list.Items();
        });
        if (raw == null) { Log.Write("files: " + why); return; }
        var icons = raw.Select(r =>
        {
            var c = calendar.PagePoint(new Point(r.Icon.Left + r.Icon.Width / 2, r.Icon.Top + r.Icon.Height / 2));
            var tl = calendar.PagePoint(r.Bounds.Location);
            var s = calendar.Scale;
            return new Icon(r, c, new RectangleF(tl.X, tl.Y, (float)(r.Bounds.Width / s), (float)(r.Bounds.Height / s)));
        }).ToList();
        LogLattice(icons);
        Calibrate(icons);

        var moved = new List<Icon>();
        foreach (var i in icons)
        {
            if (placed.TryGetValue(i.Raw.Name, out var p) && Dist(p, i.Centre) < 3) { placed.Remove(i.Raw.Name); continue; }
            if (last.TryGetValue(i.Raw.Name, out var was)) { if (Dist(was, i.Centre) > 3) moved.Add(i); }
            else if (haveBaseline) moved.Add(i);
        }
        last = new();
        foreach (var i in icons) last.TryAdd(i.Raw.Name, i.Centre);
        if (!haveBaseline) Log.Write($"files: first read, {icons.Count} icons, nothing moved");
        haveBaseline = true;

        var cellsNode = await calendar.Call("return typeof deskCells === 'function' ? deskCells() : null") as JsonArray;
        var cells = (cellsNode ?? new JsonArray()).OfType<JsonObject>().Select(Cell.From).OfType<Cell>().ToList();
        var final = new Dictionary<string, PointF>();
        foreach (var i in icons) final.TryAdd(i.Raw.Name, i.Centre);
        var moves = new List<(Icon icon, PointF to, string date)>();
        if (!Prefs.SnapOff && moved.Count > 0)
        {
            if (arrange)
            {
                if (!warnedArrange) { warnedArrange = true; Log.Write("snap: Auto arrange icons is on, Explorer puts icons back itself; nothing moved"); Notify?.Invoke(Strings.L("Snap files to dates"), Strings.L("Snapping needs Auto arrange icons switched off on the desktop.")); }
            }
            else
            {
                foreach (var i in moved)
                {
                    var t = Target(i, cells, final);
                    if (t == null) continue;
                    final[i.Raw.Name] = t.Value.to;
                    moves.Add((i, t.Value.to, t.Value.date));
                }
            }
        }
        if (moves.Count > 0) await Move(moves);

        var points = new JsonArray(final.Select(kv => (JsonNode)new JsonObject { ["name"] = kv.Key, ["x"] = kv.Value.X, ["y"] = kv.Value.Y }).ToArray());
        var res = await calendar.Call("""
            if (typeof deskDatesAt !== 'function') return null;
            const list = deskDatesAt(points).filter(p => p.date);
            deskSetFiles(list);
            return list;
            """, new JsonObject { ["points"] = points }) as JsonArray;
        if (res == null) return;
        var map = new Dictionary<string, string>();
        foreach (var f in res.OfType<JsonObject>())
            if (f["name"]?.GetValue<string>() is string n && f["date"]?.GetValue<string>() is string d) map[n] = d;
        var old = Prefs.FileDates;
        if (map.Count != old.Count || map.Any(kv => !old.TryGetValue(kv.Key, out var v) || v != kv.Value)) Prefs.FileDates = map;
    }

    record Cell(string Date, RectangleF Rect)
    {
        public static Cell? From(JsonObject d)
        {
            try
            {
                return new Cell(d["date"]!.GetValue<string>(), new RectangleF((float)d["l"]!.GetValue<double>(), (float)d["t"]!.GetValue<double>(),
                    (float)d["w"]!.GetValue<double>(), (float)d["h"]!.GetValue<double>()));
            }
            catch { return null; }
        }
    }

    static PointF Centre(RectangleF r) => new(r.X + r.Width / 2, r.Y + r.Height / 2);

    /// The slot an icon that landed at its point should go to (where its
    /// icon's centre should be), or null to leave it.
    (PointF to, string date)? Target(Icon i, List<Cell> cells, Dictionary<string, PointF> icons)
    {
        var p = i.Centre;
        var cell = cells.FirstOrDefault(c => c.Rect.Contains(p))
            ?? cells.Where(c => RectangleF.Inflate(c.Rect, (float)Reach, (float)Reach).Contains(p)).OrderBy(c => Dist(Centre(c.Rect), p)).FirstOrDefault();
        if (cell == null) return null;
        var g = calendar.Grid;
        var cols = Math.Max(1, (int)Math.Round(cell.Rect.Width / g.sw));
        var rows = Math.Max(1, (int)Math.Round(cell.Rect.Height / g.sh));
        var slots = new List<RectangleF>();
        for (var r = 0; r < rows; r++)
            for (var c = 0; c < cols; c++)
                slots.Add(new RectangleF((float)(cell.Rect.X + c * g.sw), (float)(cell.Rect.Y + r * g.sh), (float)g.sw, (float)g.sh));
        var others = icons.Where(kv => kv.Key != i.Raw.Name).Select(kv => kv.Value).ToList();
        var free = slots.Where(s => !others.Any(o => s.Contains(o))).ToList();
        if (free.Count == 0)
        {
            Log.Write($"snap: {i.Raw.Name} landed on {cell.Date}, no free slot there, left at {i.Raw.Anchor.X},{i.Raw.Anchor.Y}");
            return null;
        }
        var best = free.OrderBy(s => Dist(Centre(s), p)).First();
        // The icon's centre keeps its own height inside the slot.
        var to = new PointF(best.X + best.Width / 2, best.Y + (i.Centre.Y - i.Bounds.Y));
        if (Dist(to, p) < 3) return null;
        return (to, cell.Date);
    }

    async Task Move(List<(Icon icon, PointF to, string date)> moves)
    {
        var plan = new List<(int index, POINT anchor, string line)>();
        foreach (var (i, to, date) in moves)
        {
            var now = calendar.ScreenPoint(i.Centre);
            var want = calendar.ScreenPoint(to);
            var a = new POINT(i.Raw.Anchor.X + want.X - now.X, i.Raw.Anchor.Y + want.Y - now.Y);
            placed[i.Raw.Name] = to;
            last[i.Raw.Name] = to;
            plan.Add((i.Raw.Index, a, $"snap: {i.Raw.Name} on {date}: from {i.Raw.Anchor.X},{i.Raw.Anchor.Y} to {a.X},{a.Y} (list view coordinates)"));
        }
        await Task.Run(() =>
        {
            using var list = IconList.Open(out var why);
            if (list == null) { Log.Write("snap: " + why); return; }
            foreach (var (index, anchor, line) in plan) { list.Move(index, anchor); Log.Write(line); }
        });
    }

    /// Once per change: where the icons sit and the work area, so the next
    /// look at a problem can tell whether the grid is read right.
    void LogLattice(List<Icon> icons)
    {
        if (icons.Count == 0) return;
        var work = Screen.PrimaryScreen!.WorkingArea;
        var line = string.Format(CultureInfo.InvariantCulture,
            "lattice: {0} icons, icon centres x {1:0}...{2:0}, y {3:0}...{4:0} (page units); work area {5}x{6} at {7},{8}; scale {9}; spacing {10}x{11} px ({12})",
            icons.Count, icons.Min(i => i.Centre.X), icons.Max(i => i.Centre.X), icons.Min(i => i.Centre.Y), icons.Max(i => i.Centre.Y),
            work.Width, work.Height, work.Left, work.Top, calendar.Scale, calendar.Icons.SpacingX, calendar.Icons.SpacingY, calendar.Icons.Source);
        if (line != loggedLattice) { loggedLattice = line; Log.Write(line); }
    }

    /// Icons on the grid sit on one lattice: where they sit fixes where it
    /// starts (the spacing is the list view's own), in the page's units.
    void Calibrate(List<Icon> icons)
    {
        if (icons.Count < 2) return;
        double sw = calendar.Icons.SpacingX / calendar.Scale, sh = calendar.Icons.SpacingY / calendar.Scale;
        static double Phase(IEnumerable<double> v, double pitch)
        {
            var votes = new Dictionary<int, int>();
            foreach (var x in v)
            {
                var m = (int)Math.Round(((x % pitch) + pitch) % pitch);
                votes[m] = votes.GetValueOrDefault(m) + 1;
            }
            return votes.OrderByDescending(kv => kv.Value).ThenBy(kv => kv.Key).First().Key;
        }
        var x = Phase(icons.Select(i => (double)i.Centre.X - sw / 2), sw) % sw;
        var y = Phase(icons.Select(i => (double)i.Bounds.Y), sh) % sh;
        var cal = new Dictionary<string, double> { ["sw"] = sw, ["sh"] = sh, ["x"] = x, ["y"] = y };
        var old = Prefs.GridCalibration;
        if (old != null && old.All(kv => Math.Abs(kv.Value - cal.GetValueOrDefault(kv.Key)) < 2)) return;
        Log.Write(string.Format(CultureInfo.InvariantCulture, "calibrate: slot {0:0.#}x{1:0.#}, lattice starts at page x {2:0} y {3:0}", sw, sh, x, y));
        Prefs.GridCalibration = cal;
        calendar.Recalibrated();
    }

    /// At 8 in the morning: a bubble naming today's files.
    void Morning()
    {
        var now = DateTime.Now;
        var today = now.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);
        if (now.Hour < 8 || mornedOn == today) return;
        mornedOn = today;
        var names = Prefs.FileDates.Where(kv => kv.Value == today).Select(kv => kv.Key).OrderBy(n => n, StringComparer.CurrentCulture).ToList();
        if (names.Count > 0) Notify?.Invoke(Strings.L("Due today"), string.Join(" | ", names));
    }
}
