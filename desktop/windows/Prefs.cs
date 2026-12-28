using System.Globalization;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace Desk;

/// Everything Desk remembers on this PC, in %LOCALAPPDATA%\Desk\settings.json
/// (the same names as the Mac's defaults). "baseURL" in that file points Desk
/// at a local copy of the site for testing.
internal static class Prefs
{
    public static readonly string Folder = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Desk");
    static readonly string FilePath = Path.Combine(Folder, "settings.json");
    static JsonObject data = Load();
    /// --selftest: nothing is read from or written to the disk.
    public static bool Memory;

    static JsonObject Load()
    {
        try
        {
            if (File.Exists(FilePath) && JsonNode.Parse(File.ReadAllText(FilePath)) is JsonObject o) return o;
        }
        catch { }
        return new JsonObject();
    }

    public static void UseMemoryOnly() { Memory = true; data = new JsonObject(); }

    static void Save()
    {
        if (Memory) return;
        try
        {
            Directory.CreateDirectory(Folder);
            var tmp = FilePath + ".tmp";
            File.WriteAllText(tmp, data.ToJsonString(new JsonSerializerOptions { WriteIndented = true }));
            File.Move(tmp, FilePath, true);
        }
        catch (Exception e) { Log.Write("prefs: not saved, " + e.Message); }
    }

    static bool Bool(string key, bool fallback) => data[key] is JsonValue v && v.TryGetValue<bool>(out var b) ? b : fallback;
    static void Set(string key, JsonNode? value) { data[key] = value; Save(); }
    public static bool Flag(string key) => Bool(key, false);
    public static void SetFlag(string key, bool on) => Set(key, on);
    public static string Text(string key) => data[key] is JsonValue v && v.TryGetValue<string>(out var s) ? s : "";
    public static void SetText(string key, string v) => Set(key, v);

    public static Uri BaseUrl
    {
        get
        {
            if (data["baseURL"] is JsonValue v && v.TryGetValue<string>(out var s) && Uri.TryCreate(s, UriKind.Absolute, out var u)
                && (u.Scheme == "https" || u.Scheme == "http")) return u;
            return new Uri("https://kristoffergt.com/");
        }
    }

    /// "updateFeedURL": another desk-windows.json for testing (Updater).
    public static Uri? UpdateFeedUrl =>
        data["updateFeedURL"] is JsonValue v && v.TryGetValue<string>(out var s) && Uri.TryCreate(s, UriKind.Absolute, out var u)
            && (u.Scheme == "https" || u.Scheme == "http") ? u : null;

    public static bool CalendarOn { get => Bool("calendarOn", true); set => Set("calendarOn", value); }
    /// The calendar's buttons folded into the one chevron by the title (0.30).
    public static bool ToolsFolded { get => Bool("toolsFolded", false); set => Set("toolsFolded", value); }

    /// The calendar's look (Desk settings, 0.21), as the Mac's Prefs.Look:
    /// layout glass | lines | minimal, opacity 0.05 to 1 (0.62 = the glass
    /// boxes as they always were), theme auto | light | dark.
    /// Mode month | week (0.27), switched on the calendar or in Desk settings.
    public sealed record Look(string Layout, double Opacity, string Theme, string Mode = "month")
    {
        // folded (0.30): the buttons by the title folded away, a pref of its
        // own so Desk settings' copy of the look never puts it back.
        public JsonObject Json() => new() { ["layout"] = Layout, ["opacity"] = Opacity, ["theme"] = Theme, ["mode"] = Mode, ["folded"] = ToolsFolded };
    }
    public static Look CalendarLook
    {
        get
        {
            string Str(string key, string[] ok, string fallback) =>
                data[key] is JsonValue v && v.TryGetValue<string>(out var s) && ok.Contains(s) ? s : fallback;
            double o = data["calOpacity"] is JsonValue dv && dv.TryGetValue<double>(out var d) ? Math.Clamp(d, 0.05, 1) : 0.62;
            return new Look(Str("calLayout", new[] { "glass", "lines", "minimal" }, "glass"), o, Str("calTheme", new[] { "auto", "light", "dark" }, "auto"),
                Str("calView", new[] { "month", "week" }, "month"));
        }
        set
        {
            data["calLayout"] = value.Layout;
            data["calOpacity"] = value.Opacity;
            data["calTheme"] = value.Theme;
            Set("calView", value.Mode);
        }
    }
    /// "Snap files to dates": off until switched on.
    public static bool FilesOn { get => Bool("filesOn", false); set => Set("filesOn", value); }
    public static bool NotesOn { get => Bool("notesOn", true); set => Set("notesOn", value); }
    /// "Hide everything": the calendar, every note and every widget put away
    /// at once, their own switches untouched (kept across restarts).
    public static bool AllHidden { get => Bool("allHidden", false); set => Set("allHidden", value); }
    /// What shows: a switch that is on, while everything is not hidden.
    public static bool CalendarShown => CalendarOn && !AllHidden;
    public static bool NotesShown => NotesOn && !AllHidden;
    public static bool SetupDone { get => Bool("setupDone", false); set => Set("setupDone", value); }
    /// The ✕ on the calendar's "Sign in" box: it stays away on this PC (the
    /// tray menu's Sign in is still there).
    public static bool SignInBoxHidden { get => Bool("signInBoxHidden", false); set => Set("signInBoxHidden", value); }
    /// The Show desktop shortcut (Desk's settings): on by default, Ctrl+Alt+S
    /// until changed. Mods are RegisterHotKey's MOD_* bits, key a virtual-key code.
    public static bool ShowDesktopKeyOn { get => Bool("showDesktopKeyOn", true); set => Set("showDesktopKeyOn", value); }
    public static HotKeys.Combo ShowDesktopKey
    {
        get => new(Uint("showDesktopKeyMods", HotKeys.MOD_CONTROL | HotKeys.MOD_ALT), Uint("showDesktopKeyCode", 'S'));
        set { data["showDesktopKeyMods"] = value.Mods; Set("showDesktopKeyCode", value.Key); }
    }
    /// The last registration of the shortcut failed (another program holds it).
    /// Desk hid the desktop's icons (Show desktop) and has not shown them
    /// again yet: a Desk that did not quit properly shows them at start.
    public static bool IconsHiddenByDesk { get => Bool("iconsHiddenByDesk", false); set => Set("iconsHiddenByDesk", value); }
    public static bool ShowDesktopKeyTaken { get => Bool("showDesktopKeyTaken", false); set => Set("showDesktopKeyTaken", value); }
    /// The quick add shortcut, kept the same way: on by default, Ctrl+Alt+T.
    public static bool QuickAddKeyOn { get => Bool("quickAddKeyOn", true); set => Set("quickAddKeyOn", value); }
    public static HotKeys.Combo QuickAddKey
    {
        get => new(Uint("quickAddKeyMods", HotKeys.MOD_CONTROL | HotKeys.MOD_ALT), Uint("quickAddKeyCode", 'T'));
        set { data["quickAddKeyMods"] = value.Mods; Set("quickAddKeyCode", value.Key); }
    }
    public static bool QuickAddKeyTaken { get => Bool("quickAddKeyTaken", false); set => Set("quickAddKeyTaken", value); }
    static uint Uint(string key, uint fallback) => data[key] is JsonValue v && v.TryGetValue<uint>(out var n) ? n : fallback;
    /// Snapping can be stopped by hand ("snapOff": true) while files still show on their dates.
    public static bool SnapOff => Bool("snapOff", false);

    /// One id per PC, so each PC keeps its own place for every note.
    public static string DeviceId
    {
        get
        {
            if (data["deviceId"] is JsonValue v && v.TryGetValue<string>(out var s) && s.Length > 0) return s;
            var id = Guid.NewGuid().ToString().ToLowerInvariant();
            Set("deviceId", id);
            return id;
        }
    }

    /// Which file sat on which date when the icons were last read.
    public static Dictionary<string, string> FileDates
    {
        get
        {
            var map = new Dictionary<string, string>();
            if (data["fileDates"] is JsonObject o)
                foreach (var kv in o) if (kv.Value is JsonValue v && v.TryGetValue<string>(out var s)) map[kv.Key] = s;
            return map;
        }
        set
        {
            var o = new JsonObject();
            foreach (var kv in value) o[kv.Key] = kv.Value;
            Set("fileDates", o);
        }
    }
    /// Course id -> its folder's name in Documents\Desk\Courses (0.37).
    public static Dictionary<string, string> CourseFolders
    {
        get
        {
            var map = new Dictionary<string, string>();
            if (data["courseFolders"] is JsonObject o)
                foreach (var kv in o) if (kv.Value is JsonValue v && v.TryGetValue<string>(out var s)) map[kv.Key] = s;
            return map;
        }
        set
        {
            var o = new JsonObject();
            foreach (var kv in value) o[kv.Key] = kv.Value;
            Set("courseFolders", o);
        }
    }

    /// Files linked to dates (Desk 0.20): the same rules as the Mac's.
    public static List<FileLink> FileLinks
    {
        get
        {
            try { return data["fileLinks"] is JsonArray a ? System.Text.Json.JsonSerializer.Deserialize<List<FileLink>>(a.ToJsonString()) ?? new() : new(); }
            catch { return new(); }
        }
        set => Set("fileLinks", System.Text.Json.JsonSerializer.SerializeToNode(value));
    }
    /// "date|name" for a file taken off a date while its icon still sits there.
    public static List<string> FileHidden
    {
        get => data["fileHidden"] is JsonArray a ? a.Select(n => n is JsonValue v && v.TryGetValue<string>(out var s) ? s : "").Where(s => s != "").ToList() : new();
        set => Set("fileHidden", new JsonArray(value.Select(s => (JsonNode)JsonValue.Create(s)!).ToArray()));
    }

    /// A measured icon grid (slot size and where the lattice starts, in the
    /// page's own units), learned from real icon positions; null until read.
    public static Dictionary<string, double>? GridCalibration
    {
        get
        {
            if (data["gridCalibration"] is not JsonObject o) return null;
            var map = new Dictionary<string, double>();
            foreach (var kv in o) if (kv.Value is JsonValue v && v.TryGetValue<double>(out var d)) map[kv.Key] = d;
            return map.Count == 4 ? map : null;
        }
        set
        {
            if (value == null) { Set("gridCalibration", null); return; }
            var o = new JsonObject();
            foreach (var kv in value) o[kv.Key] = kv.Value;
            Set("gridCalibration", o);
        }
    }

    /// Where the calendar sits (Desk 0.31): as the Mac's Prefs.Place. Side
    /// centre | left | right | custom (C0 slots from the left), R0 slots
    /// down, Cols x Rows slots per date (0 = as big as fits).
    public sealed record Place(string Side = "centre", int C0 = 0, int R0 = 0, int Cols = 0, int Rows = 0);
    public static Place CalendarPlace
    {
        get
        {
            if (data["calPlace"] is not JsonObject o) return new Place();
            int I(string k) => o[k] is JsonValue v && v.TryGetValue<int>(out var n) ? n : 0;
            var side = o["side"] is JsonValue sv && sv.TryGetValue<string>(out var s) && s is "centre" or "left" or "right" or "custom" ? s : "centre";
            return new Place(side, I("c0"), I("r0"), I("cols"), I("rows"));
        }
        set => Set("calPlace", new JsonObject { ["side"] = value.Side, ["c0"] = value.C0, ["r0"] = value.R0, ["cols"] = value.Cols, ["rows"] = value.Rows });
    }
    /// A file or folder dropped on a date (Desk 0.31): null = ask, "move" =
    /// into Documents\Desk\<date>, "link" = linked and left on the desktop.
    public static string? FileIntoChoice
    {
        get => data["fileIntoChoice"] is JsonValue v && v.TryGetValue<string>(out var s) && s is "move" or "link" or "none" ? s : null;
        set => Set("fileIntoChoice", value == null ? null : JsonValue.Create(value));
    }
    /// Files and folders moved into dates (Desk 0.31).
    public static List<StoredItem> StoredItems
    {
        get
        {
            try { return data["storedItems"] is JsonArray a ? System.Text.Json.JsonSerializer.Deserialize<List<StoredItem>>(a.ToJsonString()) ?? new() : new(); }
            catch { return new(); }
        }
        set => Set("storedItems", System.Text.Json.JsonSerializer.SerializeToNode(value));
    }

    /// "Open at login": on unless switched off.
    public static bool OpenAtLogin { get => Bool("openAtLogin", true); set => Set("openAtLogin", value); }
    /// The desktop widgets that are open (a JSON array, Widgets.cs).
    public static JsonArray Widgets
    {
        get => data["widgets"] is JsonArray a ? (JsonArray)a.DeepClone() : new JsonArray();
        set => Set("widgets", value.DeepClone());
    }
    /// The first run's two widgets (To-do and Up next) have been put out.
    public static bool WidgetsSeeded { get => Bool("widgetsSeeded", false); set => Set("widgetsSeeded", value); }

    /// The sticky notes kept on this PC (a JSON array of note objects).
    /// The look new notes start with on this PC: {color, style}.
    public static JsonObject? NoteDefaultLook
    {
        get => data["noteDefaultLook"] is JsonObject o ? (JsonObject)o.DeepClone() : null;
        set => Set("noteDefaultLook", value?.DeepClone());
    }

    public static JsonArray Notes
    {
        get => data["notes"] is JsonArray a ? (JsonArray)a.DeepClone() : new JsonArray();
        set => Set("notes", value.DeepClone());
    }
    public static List<string> NoteDeletes
    {
        get => data["noteDeletes"] is JsonArray a ? a.Select(x => x?.GetValue<string>() ?? "").Where(x => x.Length > 0).ToList() : new List<string>();
        set => Set("noteDeletes", new JsonArray(value.Select(x => (JsonNode)JsonValue.Create(x)!).ToArray()));
    }
}

/// Desk's own record of what it did, for the next look at a problem:
/// %LOCALAPPDATA%\Desk\Desk.log. Every double-click's decision, every icon it
/// moves and every grid read go here. Kept under about a megabyte.
internal static class Log
{
    static readonly object gate = new();
    public static string FilePath => Path.Combine(Prefs.Folder, "Desk.log");

    public static void Write(string line)
    {
        if (Prefs.Memory) return;
        var text = DateTime.Now.ToString("yyyy-MM-dd'T'HH:mm:sszzz", CultureInfo.InvariantCulture) + " " + line + Environment.NewLine;
        ThreadPool.QueueUserWorkItem(_ =>
        {
            lock (gate)
            {
                try
                {
                    Directory.CreateDirectory(Prefs.Folder);
                    var fi = new FileInfo(FilePath);
                    if (fi.Exists && fi.Length > 1_000_000)
                    {
                        var all = File.ReadAllBytes(FilePath);
                        File.WriteAllBytes(FilePath, all[(all.Length / 2)..]);
                    }
                    File.AppendAllText(FilePath, text, Encoding.UTF8);
                }
                catch { }
            }
        });
    }
}
