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
    /// Icons already on the dates get them once, when the switch goes on for
    /// the first time; after that only a moved icon does.
    static bool FirstLink => !Prefs.Flag("filesFirstLinked");
    Dictionary<string, PointF> last = new();
    readonly Dictionary<string, PointF> placed = new();
    string loggedLattice = "";
    string mornedOn = Prefs.Text("fileMorned"), evenedOn = Prefs.Text("fileEvened");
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
            if (FirstLink && (links.Count > 0 || Prefs.FileHidden.Count > 0)) Prefs.SetFlag("filesFirstLinked", true);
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
        // Files kept before 0.37 have today as the day they were added, written once.
        if (!Prefs.Flag("filesAdded"))
        {
            DeskStore.Migrate();
            Prefs.FileLinks = links;
            Prefs.SetFlag("filesAdded", true);
        }
        if (on && timer.Enabled) _ = Push();
    }

    async void Read()
    {
        if (running || !calendar.PageReady) return;
        running = true;
        sawMove = false;
        try { await ReadOnce(); }
        catch (Exception e) { Log.Write("files: read failed, " + e.Message); }
        finally { running = false; }
        if (quick <= 0) return;
        quick = sawMove ? 0 : quick - 1;
        if (quick > 0) { await Task.Delay(200); Read(); }
    }

    /// Reads left to make right after a drop, until one finds an icon moved.
    int quick;
    bool sawMove;
    /// Where the pointer let go, in the page (a class there takes the file).
    PointF? dropPoint;
    DateTime dropAt;

    /// The mouse was let go after a drag over the desktop: look now, not at
    /// the next 4-second read.
    public async void Dropped(Point at)
    {
        if (!timer.Enabled) return;
        dropPoint = calendar.PagePoint(at);
        dropAt = DateTime.UtcNow;
        quick = 3;
        await Task.Delay(80);
        Read();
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
        sawMove = moved.Count > 0;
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
        (string id, string title)? course = null;
        if (moved.Count > 0 && dropPoint is { } dp && (DateTime.UtcNow - dropAt).TotalSeconds < 5)
        {
            dropPoint = null;
            if (await calendar.Call("return typeof deskClassAt === 'function' ? deskClassAt(x, y) : null", new JsonObject { ["x"] = dp.X, ["y"] = dp.Y }) is JsonObject c
                && c["id"]?.GetValue<string>() is string cid) course = (cid, c["title"]?.GetValue<string>() ?? "");
        }
        Reconcile(dated, moved.Select(m => m.Raw.Name).ToHashSet(), beside, final, course);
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
    // Desk 0.31: dropped on a date, waiting for "Put it into the date?".
    readonly HashSet<string> asking = new();
    readonly Queue<(string name, string date, (string id, string title)? course)> waiting = new();
    bool askOpen;

    void Reconcile(Dictionary<string, string> dated, HashSet<string> dropped, Dictionary<string, string> beside, Dictionary<string, PointF> present, (string id, string title)? course = null)
    {
        // A file or folder just dropped on a date may go INTO it (asked
        // first unless "Don't ask again" kept an answer); until then it is
        // neither linked nor moved.
        dated = new(dated); beside = new(beside);
        if (course != null)
            foreach (var name in dropped)
            {
                if (asking.Contains(name) || PathFor(name) == null) continue;
                asking.Add(name);
                waiting.Enqueue((name, beside.TryGetValue(name, out var d) || dated.TryGetValue(name, out d) ? d : "", course));
            }
        else if (Prefs.FileIntoChoice != "link")
            foreach (var name in dropped)
            {
                if (!(beside.TryGetValue(name, out var d) || dated.TryGetValue(name, out d)) || asking.Contains(name)) continue;
                if (links.FirstOrDefault(x => x.Name == name) is { } l0 && l0.Date == d) continue;
                if (PathFor(name) == null) continue;
                asking.Add(name);
                waiting.Enqueue((name, d, null));
            }
        foreach (var name in asking) { dated.Remove(name); beside.Remove(name); }
        // After this read is done (the question is a modal dialog).
        if (waiting.Count > 0) { var ctx = SynchronizationContext.Current; if (ctx != null) ctx.Post(_ => AskNext(), null); else AskNext(); }
        var before = Sig(links);
        var hidden = Prefs.FileHidden.ToHashSet();
        var hiddenCount = hidden.Count;
        void Link(string name, string date)
        {
            var l = links.FirstOrDefault(x => x.Name == name);
            if (l != null)
            {
                if (l.Date != date) { Log.Write($"files: {name} moves from {l.Date} to {date}"); l.Date = date; l.Label = null; l.Done = false; l.Added = DeskStore.Today; }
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
        // Only an icon the person moved gets another date: turning to another
        // month changes what is under every icon. The first read links the
        // ones that have no date yet.
        var known = links.Select(l => l.Name).ToHashSet();
        foreach (var (name, date) in dated)
            if ((dropped.Contains(name) || (FirstLink && !known.Contains(name))) && !hidden.Contains(date + "|" + name)) Link(name, date);
        if (FirstLink) Prefs.SetFlag("filesFirstLinked", true);
        foreach (var (name, date) in beside) Link(name, date);
        foreach (var l in links) Check(l);
        if (hidden.Count != hiddenCount) Prefs.FileHidden = hidden.OrderBy(h => h, StringComparer.Ordinal).ToList();
        if (Sig(links) != before) Save();
    }

    /// One question at a time; the answer moves the item in or links it.
    async void AskNext()
    {
        if (askOpen || waiting.Count == 0) return;
        var (name, date, course) = waiting.Dequeue();
        askOpen = true;
        var choice = course is { } k ? DeskStore.AskCourse(name, k.id, k.title) : DeskStore.Ask(name, date);
        askOpen = false;
        asking.Remove(name);
        var path = PathFor(name);
        if (choice == "course" && path != null && course is { } c)
        {
            if (DeskStore.MoveToCourse(path, c.id, c.title) is string at)
            {
                links.RemoveAll(x => x.Name == name);
                last.Remove(name);
                lastPoints.Remove(name);
                Save();
                Toast.Show(Strings.F("Moved to the course folder: {0}", name.Length > 40 ? name[..39] + "\u2026" : name), Strings.L("Undo"), () => { if (DeskStore.MoveFromCourse(at)) haveBaseline = false; });
            }
            else Toast.Show(Strings.L("Desk could not move it. It stays on the desktop."), Strings.L("OK"), () => { });
        }
        else if (choice == "none")
        {
            // Its icon stays where it was put; a date it had goes.
            if (links.RemoveAll(x => x.Name == name) > 0) Save();
            Log.Write($"files: {name} left off the calendar");
        }
        else if (date == "") { }
        else if (choice == "move" && path != null)
        {
            if (DeskStore.MoveIn(path, date) != null)
            {
                links.RemoveAll(x => x.Name == name);
                last.Remove(name);
                lastPoints.Remove(name);
                Save();
            }
            else Toast.Show(Strings.L("Desk could not move it. It stays on the desktop."), Strings.L("OK"), () => { });
        }
        else if (path != null)
        {
            Prefs.FileHidden = Prefs.FileHidden.Where(h => !h.EndsWith("|" + name)).ToList();
            var l = links.FirstOrDefault(x => x.Name == name);
            if (l != null) { l.Date = date; l.Label = null; l.Done = false; l.Added = DeskStore.Today; }
            else { l = new FileLink { Id = Guid.NewGuid().ToString(), Name = name, Path = path, Date = date }; Check(l); links.Add(l); }
            Log.Write($"files: {name} linked to {date} (kept on the desktop)");
            Save();
        }
        await Push();
        AskNext();
    }

    /// The links to the calendar page, with where each icon is; the page
    /// answers with the keys it has no picture for.
    public async Task Push()
    {
        if (!timer.Enabled) return;
        DeskStore.Check();
        var list = new JsonArray(links.Select(l =>
        {
            var o = new JsonObject { ["key"] = l.Id, ["name"] = l.Name, ["date"] = l.Date, ["dir"] = l.Dir, ["missing"] = l.Missing, ["done"] = l.Done, ["added"] = l.Added };
            if (l.Label != null) o["label"] = l.Label;
            if (lastPoints.TryGetValue(l.Name, out var p)) { o["x"] = p.X; o["y"] = p.Y; }
            return (JsonNode)o;
        }).ToArray());
        // Items moved into dates (Desk 0.31): no icon on the desktop any more.
        foreach (var it in DeskStore.Items.Where(x => x.Date != "shelf"))
        {
            var o = new JsonObject { ["key"] = "s:" + it.Id, ["name"] = it.Name, ["date"] = it.Date, ["dir"] = it.Dir, ["missing"] = it.Missing, ["stored"] = true, ["done"] = it.Done, ["added"] = it.Added };
            if (it.Label != null) o["label"] = it.Label;
            list.Add(o);
        }
        var icons = new JsonArray(lastPoints.Values.Select(p => (JsonNode)new JsonObject { ["x"] = p.X, ["y"] = p.Y }).ToArray());
        var want = await calendar.Call("if (typeof deskSetFiles !== 'function') return null; return deskSetFiles(list, icons, {courses: true});",
            new JsonObject { ["list"] = list, ["icons"] = icons }) as JsonArray;
        if (want == null || want.Count == 0) return;
        var m = new JsonObject();
        foreach (var k in want.OfType<JsonValue>().Select(v => v.TryGetValue<string>(out var s) ? s : "").Where(s => s != ""))
        {
            var l = links.FirstOrDefault(x => x.Id == k);
            if (l != null) m[k] = l.Missing || l.Dir ? "" : IconData(l.Path);
            else if (k.StartsWith("s:") && DeskStore.Items.FirstOrDefault(x => "s:" + x.Id == k) is { } it) m[k] = it.Missing || it.Dir ? "" : IconData(DeskStore.PathOf(it));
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
        if (a["action"]?.GetValue<string>() == "fileCourse")
            return new JsonObject { ["ok"] = a["course"]?["id"]?.GetValue<string>() is string cid && cid != "" && DeskStore.OpenCourse(cid, a["course"]?["title"]?.GetValue<string>() ?? "") };
        // An item moved into the date (Desk 0.31): it lives in Desk's folder.
        if (key.StartsWith("s:"))
        {
            var id = key[2..];
            var it = DeskStore.Items.FirstOrDefault(x => x.Id == id);
            if (it == null) return new JsonObject { ["ok"] = false, ["reason"] = "gone" };
            switch (a["action"]?.GetValue<string>())
            {
                case "fileOpen": return new JsonObject { ["ok"] = DeskStore.Open(id) };
                case "fileTick":
                    DeskStore.SetDone(id, a["done"]?.GetValue<bool>() == true);
                    await Push();
                    return new JsonObject { ["ok"] = true };
                case "fileReveal": return new JsonObject { ["ok"] = DeskStore.Reveal(id) };
                case "fileLabel":
                    var lb = (a["label"]?.GetValue<string>() ?? "").Trim();
                    if (lb.Length > 200) lb = lb[..200];
                    DeskStore.SetLabel(id, lb == "" || lb == it.Name ? null : lb);
                    await Push();
                    return new JsonObject { ["ok"] = true };
                case "fileBack":
                case "fileRemove":
                    var ok = DeskStore.MoveBack(id);
                    if (ok) haveBaseline = false;
                    await Push();
                    return new JsonObject { ["ok"] = ok, ["title"] = it.Label ?? it.Name };
            }
            return new JsonObject { ["ok"] = false };
        }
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
            case "fileTick":
                l.Done = a["done"]?.GetValue<bool>() == true;
                Log.Write($"files: {l.Name} on {l.Date} {(l.Done ? "done" : "open again")}");
                Save();
                await Push();
                return new JsonObject { ["ok"] = true };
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
        // Counted round the circle (Desk 0.31, the Mac's fix of 18 Dec): a
        // lattice at 0 and one at pitch - 1 are the same lattice. Counted as
        // two answers (and exact pixels voted apart at 125% or 150% scale)
        // the calendar jumped a row or a column between reads.
        static double Phase(List<double> v, double pitch)
        {
            var ms = v.Select(x => ((x % pitch) + pitch) % pitch).ToList();
            double D(double a, double b) { var d = Math.Abs(a - b) % pitch; return Math.Min(d, pitch - d); }
            double best = 0; var bestN = -1;
            foreach (var c in ms) { var n = ms.Count(m => D(m, c) <= 3); if (n > bestN) { bestN = n; best = c; } }
            var near = ms.Where(m => D(m, best) <= 3).ToList();
            double sum = 0;
            foreach (var m in near) { var d = m - best; if (d > pitch / 2) d -= pitch; else if (d < -pitch / 2) d += pitch; sum += d; }
            var r = Math.Round(best + sum / Math.Max(1, near.Count));
            r = ((r % pitch) + pitch) % pitch;
            return r >= pitch - 3 ? r - pitch : r;
        }
        var x = Phase(icons.Select(i => (double)i.Centre.X - sw / 2).ToList(), sw);
        var y = Phase(icons.Select(i => (double)i.Bounds.Y).ToList(), sh);
        var cal = new Dictionary<string, double> { ["sw"] = sw, ["sh"] = sh, ["x"] = x, ["y"] = y };
        var old = Prefs.GridCalibration;
        bool Same(string k, double a, double b)
        {
            var p = k == "x" ? sw : k == "y" ? sh : 0;
            if (p <= 0) return Math.Abs(a - b) < 2;
            var d = Math.Abs(a - b) % p;
            return Math.Min(d, p - d) < 3;
        }
        if (old != null && old.All(kv => Same(kv.Key, kv.Value, cal.GetValueOrDefault(kv.Key)))) return;
        Log.Write(string.Format(CultureInfo.InvariantCulture, "calibrate: slot {0:0.#}x{1:0.#}, lattice starts at page x {2:0} y {3:0}", sw, sh, x, y));
        Prefs.GridCalibration = cal;
        calendar.Recalibrated();
    }

    /// What is still to do on a date: ticked, gone and shelved files are not.
    List<string> OpenOn(string date) => links.Where(l => l.Date == date && !l.Missing && !l.Done).Select(l => l.Label ?? l.Name)
        .Concat(DeskStore.Items.Where(i => i.Date == date && !i.Missing && !i.Done).Select(i => i.Label ?? i.Name))
        .OrderBy(n => n, StringComparer.CurrentCulture).ToList();

    /// From 8 in the morning: a bubble naming today's files; from 18:00 one
    /// naming tomorrow's (Desk 0.37). Once a day each, also after a restart.
    void Morning()
    {
        var now = DateTime.Now;
        var today = now.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);
        if (now.Hour >= 18 && evenedOn != today)
        {
            evenedOn = today;
            Prefs.SetText("fileEvened", today);
            var next = OpenOn(now.AddDays(1).ToString("yyyy-MM-dd", CultureInfo.InvariantCulture));
            if (next.Count > 0) { Notify?.Invoke(Strings.L("Due tomorrow"), string.Join(" | ", next)); return; }
        }
        if (now.Hour < 8 || mornedOn == today) return;
        mornedOn = today;
        Prefs.SetText("fileMorned", today);
        var names = OpenOn(today);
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
    /// As StoredItem's (Desk 0.37).
    public bool Done { get; set; }
    public string Added { get; set; } = DeskStore.Today;
}
