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
///
/// Desk 0.20 LINKS files to dates, as the Mac does: an icon on a date links
/// it there, the link stays when the icon goes off the calendar, a drop on
/// another date moves it, a drop on a full date links it and puts the icon
/// in the nearest free slot beside the calendar. Windows has no bookmarks:
/// a file renamed or moved out of the desktop folder outside Desk shows as
/// not found (the Mac follows it).
internal sealed class FileDates
{
    public static FileDates? Shared;
    List<FileLink> links = Prefs.FileLinks;
    Dictionary<string, PointF> lastPoints = new();
    (FileLink link, string hidden)? removed;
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
        Shared = this;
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
        if (on && timer.Enabled) _ = Push();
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
        var beside = new Dictionary<string, string>();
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
                    if (t.Value.beside) beside[i.Raw.Name] = t.Value.date;
                }
            }
        }
        moves = moves.Where(m => Dist(m.icon.Centre, m.to) >= 3).ToList();
        if (moves.Count > 0) await Move(moves, beside);
        if (beside.Count > 0 && !Prefs.Flag("fileBesideTold"))
        {
            Prefs.SetFlag("fileBesideTold", true);
            var date = beside.First().Value;
            var when = DateTime.TryParseExact(date, "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.None, out var dt) ? dt.ToString("M", Strings.Culture) : date;
            Notify?.Invoke(Strings.L("Snap files to dates"), Strings.F("The file is on {0}. Its icon moved beside the calendar.", when));
        }

        var points = new JsonArray(final.Select(kv => (JsonNode)new JsonObject { ["name"] = kv.Key, ["x"] = kv.Value.X, ["y"] = kv.Value.Y }).ToArray());
        var res = await calendar.Call("return typeof deskDatesAt === 'function' ? deskDatesAt(points) : null", new JsonObject { ["points"] = points }) as JsonArray;
        if (res == null) return;
        var dated = new Dictionary<string, string>();
        foreach (var f in res.OfType<JsonObject>())
            if (f["name"]?.GetValue<string>() is string n && f["date"] is JsonValue dv && dv.TryGetValue<string>(out var d)) dated[n] = d;
        lastPoints = final;
        Reconcile(dated, moved.Select(m => m.Raw.Name).ToHashSet(), beside, final);
        await Push();
    }

    static IEnumerable<string> DesktopDirs() => new[] { Environment.SpecialFolder.DesktopDirectory, Environment.SpecialFolder.CommonDesktopDirectory }
        .Select(Environment.GetFolderPath).Where(d => d != "" && Directory.Exists(d));

    /// The file behind a desktop icon's name (Explorer may hide extensions
    /// and the .lnk of shortcuts), or null (This PC, the Recycle Bin).
    static string? PathFor(string name)
    {
        foreach (var dir in DesktopDirs())
        {
            var p = Path.Combine(dir, name);
            if (File.Exists(p) || Directory.Exists(p)) return p;
        }
        foreach (var dir in DesktopDirs())
        {
            try
            {
                var m = Directory.EnumerateFileSystemEntries(dir).Where(e => Path.GetFileNameWithoutExtension(e) == name).ToList();
                if (m.Count == 1) return m[0];
            }
            catch { }
        }
        return null;
    }

    static void Check(FileLink l)
    {
        var dir = Directory.Exists(l.Path);
        l.Missing = !(dir || File.Exists(l.Path));
        l.Dir = dir;
    }

    void Save()
    {
        Prefs.FileLinks = links;
        var map = new Dictionary<string, string>();
        foreach (var l in links.Where(l => !l.Missing)) map[l.Label ?? l.Name] = l.Date;
        var old = Prefs.FileDates;
        if (map.Count != old.Count || map.Any(kv => !old.TryGetValue(kv.Key, out var v) || v != kv.Value)) Prefs.FileDates = map;
    }

    static string Sig(List<FileLink> ls) => System.Text.Json.JsonSerializer.Serialize(ls);

    /// After a read: an icon on a date is linked to it (unless taken off that
    /// date), a dropped icon clears what was taken off, and a file put beside
    /// a full date is linked to the date it was dropped on.
    void Reconcile(Dictionary<string, string> dated, HashSet<string> dropped, Dictionary<string, string> beside, Dictionary<string, PointF> present)
    {
        var before = Sig(links);
        var hidden = Prefs.FileHidden.ToHashSet();
        var hiddenCount = hidden.Count;
        void Link(string name, string date)
        {
            var l = links.FirstOrDefault(x => x.Name == name);
            if (l != null)
            {
                if (l.Date != date) { Log.Write($"files: {name} moves from {l.Date} to {date}"); l.Date = date; l.Label = null; }
                return;
            }
            var path = PathFor(name);
            if (path == null) return;
            l = new FileLink { Id = Guid.NewGuid().ToString(), Name = name, Path = path, Date = date };
            Check(l);
            links.Add(l);
            Log.Write($"files: {name} linked to {date}");
        }
        foreach (var name in dropped.Where(n => dated.ContainsKey(n) || beside.ContainsKey(n)))
            hidden.RemoveWhere(h => h.EndsWith("|" + name));
        foreach (var (name, date) in dated) if (!hidden.Contains(date + "|" + name)) Link(name, date);
        foreach (var (name, date) in beside) Link(name, date);
        foreach (var l in links) Check(l);
        if (hidden.Count != hiddenCount) Prefs.FileHidden = hidden.OrderBy(h => h, StringComparer.Ordinal).ToList();
        if (Sig(links) != before) Save();
    }

    /// The links to the calendar page, with where each icon is; the page
    /// answers with the keys it has no picture for.
    public async Task Push()
    {
        if (!timer.Enabled) return;
        var list = new JsonArray(links.Select(l =>
        {
            var o = new JsonObject { ["key"] = l.Id, ["name"] = l.Name, ["date"] = l.Date, ["dir"] = l.Dir, ["missing"] = l.Missing };
            if (l.Label != null) o["label"] = l.Label;
            if (lastPoints.TryGetValue(l.Name, out var p)) { o["x"] = p.X; o["y"] = p.Y; }
            return (JsonNode)o;
        }).ToArray());
        var icons = new JsonArray(lastPoints.Values.Select(p => (JsonNode)new JsonObject { ["x"] = p.X, ["y"] = p.Y }).ToArray());
        var want = await calendar.Call("if (typeof deskSetFiles !== 'function') return null; return deskSetFiles(list, icons);",
            new JsonObject { ["list"] = list, ["icons"] = icons }) as JsonArray;
        if (want == null || want.Count == 0) return;
        var m = new JsonObject();
        foreach (var k in want.OfType<JsonValue>().Select(v => v.TryGetValue<string>(out var s) ? s : "").Where(s => s != ""))
        {
            var l = links.FirstOrDefault(x => x.Id == k);
            if (l != null) m[k] = l.Missing || l.Dir ? "" : IconData(l.Path);
        }
        await calendar.Call("return typeof deskSetFileIcons === 'function' ? deskSetFileIcons(m) : null", new JsonObject { ["m"] = m });
    }

    /// The file's own icon, 32 pixels, as a PNG data URL ('' when there is none).
    static string IconData(string path)
    {
        try
        {
            using var ic = System.Drawing.Icon.ExtractAssociatedIcon(path);
            if (ic == null) return "";
            using var bmp = ic.ToBitmap();
            using var ms = new MemoryStream();
            bmp.Save(ms, System.Drawing.Imaging.ImageFormat.Png);
            return "data:image/png;base64," + Convert.ToBase64String(ms.ToArray());
        }
        catch { return ""; }
    }

    /// The entry window's file rows: open the file, give it words of its own
    /// on its date (empty = its name again), take it off its date.
    public async Task<JsonObject> Act(JsonObject a)
    {
        var key = a["key"]?.GetValue<string>() ?? "";
        var l = links.FirstOrDefault(x => x.Id == key);
        if (l == null) return new JsonObject { ["ok"] = false, ["reason"] = "gone" };
        switch (a["action"]?.GetValue<string>())
        {
            case "fileOpen":
                Check(l);
                if (l.Missing) { Save(); await Push(); return new JsonObject { ["ok"] = false, ["reason"] = "gone" }; }
                try
                {
                    System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(l.Path) { UseShellExecute = true });
                    Log.Write($"files: open {l.Name}");
                    return new JsonObject { ["ok"] = true };
                }
                catch (Exception e) { Log.Write($"files: open {l.Name} failed, {e.Message}"); return new JsonObject { ["ok"] = false }; }
            case "fileLabel":
                var label = (a["label"]?.GetValue<string>() ?? "").Trim();
                if (label.Length > 200) label = label[..200];
                l.Label = label == "" || label == l.Name ? null : label;
                Log.Write($"files: {l.Name} on {l.Date} {(l.Label == null ? "shows its name" : "has words of its own")}");
                Save();
                await Push();
                return new JsonObject { ["ok"] = true };
            case "fileRemove":
                links.Remove(l);
                var h = l.Date + "|" + l.Name;
                var hidden = Prefs.FileHidden;
                if (!hidden.Contains(h)) { hidden.Add(h); Prefs.FileHidden = hidden; }
                removed = (l, h);
                Log.Write($"files: {l.Name} taken off {l.Date}");
                Save();
                await Push();
                return new JsonObject { ["ok"] = true, ["title"] = l.Label ?? l.Name };
        }
        return new JsonObject { ["ok"] = false };
    }

    /// Undo for the last file taken off a date.
    public async Task UndoRemove()
    {
        if (removed is not { } r) return;
        removed = null;
        links.RemoveAll(x => x.Name == r.link.Name);
        links.Add(r.link);
        Prefs.FileHidden = Prefs.FileHidden.Where(x => x != r.hidden).ToList();
        Log.Write($"files: {r.link.Name} back on {r.link.Date}");
        Save();
        await Push();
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
    (PointF to, string date, bool beside)? Target(Icon i, List<Cell> cells, Dictionary<string, PointF> icons)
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
            // A full date: the file is linked to it and its icon goes to the
            // nearest free slot beside the calendar.
            var out_ = Beside(i, cells, icons);
            if (out_ == null) Log.Write($"snap: {i.Raw.Name} landed on {cell.Date}, no free slot there or beside the calendar, left at {i.Raw.Anchor.X},{i.Raw.Anchor.Y}");
            return (out_ ?? p, cell.Date, true);
        }
        var best = free.OrderBy(s => Dist(Centre(s), p)).First();
        // The icon's centre keeps its own height inside the slot.
        var to = new PointF(best.X + best.Width / 2, best.Y + (i.Centre.Y - i.Bounds.Y));
        if (Dist(to, p) < 3) return null;
        return (to, cell.Date, false);
    }

    /// The free slot of the icon grid nearest the drop that is clear of the
    /// calendar (its dates and heading) and of every other icon.
    PointF? Beside(Icon i, List<Cell> cells, Dictionary<string, PointF> icons)
    {
        if (cells.Count == 0) return null;
        var g = calendar.Grid;
        var cal = Prefs.GridCalibration;
        double sw = calendar.Icons.SpacingX / calendar.Scale, sh = calendar.Icons.SpacingY / calendar.Scale;
        double px = cal?.GetValueOrDefault("x") ?? 0, py = cal?.GetValueOrDefault("y") ?? 0;
        var work = Screen.PrimaryScreen!.WorkingArea;
        double W = work.Width / calendar.Scale, H = work.Height / calendar.Scale;
        var block = cells.Select(c => c.Rect).Aggregate(RectangleF.Union);
        // The month's heading: above the dates (a short month gets a heading
        // row of its own on the page), else beside them on the left.
        block = block.Y > g.y + 1 ? RectangleF.Union(block, new RectangleF(block.X, (float)g.y, block.Width, (float)(block.Y - g.y)))
                                  : RectangleF.Union(block, new RectangleF(0, block.Y, block.X, block.Height));
        var others = icons.Where(kv => kv.Key != i.Raw.Name).Select(kv => kv.Value).ToList();
        PointF? best = null; double bestD = double.MaxValue;
        for (var y = py; y + sh <= H + 0.5; y += sh)
            for (var x = px; x + sw <= W + 0.5; x += sw)
            {
                var r = new RectangleF((float)x, (float)y, (float)sw, (float)sh);
                var inner = RectangleF.Inflate(r, -2, -2);
                if (inner.IntersectsWith(block) || others.Any(o => r.Contains(o))) continue;
                var c = new PointF((float)(x + sw / 2), (float)(y + (i.Centre.Y - i.Bounds.Y)));
                var d = Dist(c, i.Centre);
                if (d < bestD) { bestD = d; best = c; }
            }
        return best;
    }

    async Task Move(List<(Icon icon, PointF to, string date)> moves, Dictionary<string, string> beside)
    {
        var plan = new List<(int index, POINT anchor, string line)>();
        foreach (var (i, to, date) in moves)
        {
            var now = calendar.ScreenPoint(i.Centre);
            var want = calendar.ScreenPoint(to);
            var a = new POINT(i.Raw.Anchor.X + want.X - now.X, i.Raw.Anchor.Y + want.Y - now.Y);
            placed[i.Raw.Name] = to;
            last[i.Raw.Name] = to;
            plan.Add((i.Raw.Index, a, beside.ContainsKey(i.Raw.Name)
                ? $"snap: {i.Raw.Name} landed on {date}, which is full: linked there, icon from {i.Raw.Anchor.X},{i.Raw.Anchor.Y} to {a.X},{a.Y} beside the calendar"
                : $"snap: {i.Raw.Name} on {date}: from {i.Raw.Anchor.X},{i.Raw.Anchor.Y} to {a.X},{a.Y} (list view coordinates)"));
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

/// One file linked to a date (Desk 0.20).
internal sealed class FileLink
{
    public string Id { get; set; } = "";
    /// The desktop icon's name, as Explorer shows it (the icon is found by it).
    public string Name { get; set; } = "";
    public string Path { get; set; } = "";
    public string Date { get; set; } = "";
    /// The words the date shows for the file instead of its name.
    public string? Label { get; set; }
    public bool Missing { get; set; }
    public bool Dir { get; set; }
}
