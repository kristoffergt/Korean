using System.Text.Json.Nodes;
using static Desk.Strings;

namespace Desk;

/// Desk in the notification area: no main window and no taskbar button, as
/// the Mac's menu bar app. The tray menu matches the Mac's menu (without Mac
/// calendars).
internal sealed class DeskApp : ApplicationContext
{
    public static readonly Icon AppIcon = LoadIcon("Desk.App.ico", SystemIcons.Application);
    static readonly Icon TrayIcon = LoadIcon("Desk.Tray.ico", AppIcon);
    /// The tray icon while everything is hidden: the same, faded (Desk still runs).
    static readonly Icon TrayIconHidden = Faded(TrayIcon);

    readonly NotifyIcon tray = new();
    readonly ContextMenuStrip menu = new();
    readonly CalendarController calendar = new();
    readonly NotesStore notes;
    readonly FileDates files;
    readonly DoubleClickWatcher clicks;
    readonly SiteWindow site;
    readonly WidgetStore widgets;
    readonly SpotStore spots;
    readonly DeskBarForm bar;
    readonly Updater updater;
    bool quitting;

    static Icon LoadIcon(string name, Icon fallback)
    {
        try
        {
            using var s = typeof(DeskApp).Assembly.GetManifestResourceStream(name);
            if (s != null) return new Icon(s);
        }
        catch { }
        return fallback;
    }

    static Icon Faded(Icon icon)
    {
        try
        {
            using var src = icon.ToBitmap();
            using var bmp = new Bitmap(src.Width, src.Height, System.Drawing.Imaging.PixelFormat.Format32bppArgb);
            using (var g = Graphics.FromImage(bmp))
            {
                var m = new System.Drawing.Imaging.ColorMatrix { Matrix33 = 0.4f };
                using var a = new System.Drawing.Imaging.ImageAttributes();
                a.SetColorMatrix(m);
                g.DrawImage(src, new Rectangle(0, 0, bmp.Width, bmp.Height), 0, 0, src.Width, src.Height, GraphicsUnit.Pixel, a);
            }
            return Icon.FromHandle(bmp.GetHicon());
        }
        catch { return icon; }
    }

    HotKeys? hotKeys;
    DateTime lastLeftClick;

    public DeskApp(bool selfTest)
    {
        // Every Desk menu in the site's look (MenuLook.cs).
        ToolStripManager.Renderer = new MenuLook();
        tray.Icon = TrayIcon;
        tray.Text = "Desk";
        tray.ContextMenuStrip = menu;
        menu.Opening += (_, _) => BuildMenu();
        // A left click hides or shows everything; the right button opens the menu.
        tray.MouseClick += (_, e) =>
        {
            if (e.Button != MouseButtons.Left) return;
            // The second click of a double-click undoes nothing.
            var now = DateTime.UtcNow;
            if ((now - lastLeftClick).TotalMilliseconds < SystemInformation.DoubleClickTime) return;
            lastLeftClick = now;
            SetAllHidden(!Prefs.AllHidden, "tray click");
        };

        notes = new NotesStore(calendar);
        files = new FileDates(calendar) { Notify = (t, s) => tray.ShowBalloonTip(6000, t, s, ToolTipIcon.None) };
        site = new SiteWindow();
        site.StateChanged += (s, changed) =>
        {
            SetupForm.SignedInChanged(s);
            if (changed || s != calendar.SignedIn) calendar.Load();
        };
        site.Closed += () => calendar.Load();
        widgets = new WidgetStore(calendar, go => site.Open(go));
        widgets.WantShown = () => SetAllHidden(false, "widget switch");
        calendar.SnapshotArrived += widgets.Receive;
        clicks = new DoubleClickWatcher(calendar, OpenEntry) { OnDrop = p => files.Dropped(p) };
        calendar.StateChanged += s =>
        {
            notes.PageState(s);
            widgets.PageState(s);
            files.Sync();
            SetupForm.SignedInChanged(s);
        };
        calendar.NotesChanged += notes.RemoteChange;
        // The calendar's buttons and its sign-in box: click windows over them.
        spots = new SpotStore(calendar) { Shown = Prefs.CalendarShown, Pressed = SpotPressed, Moved = EntryMoved };
        bar = new DeskBarForm { Pressed = SpotPressed };
        SetupForm.OnPreview = Preview;
        SetupForm.OnRevert = () => { Preview(Prefs.CalendarOn, Prefs.NotesOn); calendar.Send("look", Prefs.CalendarLook.Json()); };
        SetupForm.OnLook = look => calendar.Send("look", look.Json());
        // Desk 0.31: the calendar's place, and the frame to place it by hand.
        SetupForm.OnPlacePreview = p => calendar.Preview(p);
        SetupForm.OnPlace = () => { if (Prefs.CalendarShown) calendar.SetPlacing(true); };
        calendar.PlacingChanged += on =>
        {
            spots.Shown = !on && Prefs.CalendarShown;
            if (on) clicks.Stop(); else if (Prefs.CalendarShown) clicks.Start();
        };
        SetupForm.OnRecording = rec => { if (rec) hotKeys?.PauseAll(); else hotKeys?.ResumeAll(); };
        SetupForm.IsFree = (c, quick) => hotKeys?.IsFree(c, quick ? QuickAddKeyId : ShowDesktopKeyId) ?? true;
        calendar.SpotsArrived += spots.Update;
        calendar.Loading += spots.Clear;
        calendar.Moved += spots.Place;
        updater = new Updater(Quit) { Busy = () => SetupForm.IsOpen || Application.OpenForms.OfType<EntryWebForm>().Any(f => f.Visible) };

        if (selfTest)
        {
            // Every window and the tray, made and thrown away: nothing on the
            // desktop, no web page, no network.
            calendar.MakeOnly();
            BuildMenu();
            SetupForm.SelfTest();
            NotesStore.SelfTest();
            NoteLinks.SelfTest();
            QuickAddForm.SelfTest(calendar);
            EntryForm.SelfTest(calendar);
            EntryWebForm.SelfTest();
            Toast.SelfTest();
            OpenCard.SelfTest();
            DeskBarForm.SelfTest();
            Updater.SelfTest();
            WidgetStore.SelfTest(calendar);
            SpotStore.SelfTest(calendar);
            foreach (var n in new[] { "eye", "eyeOff", "calendar", "note", "noteAdd", "plus", "front", "widgets", "doc", "user", "globe", "gear", "power", "update", "desktop" })
                MenuLook.Icon(n)?.Dispose();
            site.MakeOnly();
            using var pop = new Popup();
            _ = pop.Handle;
            return;
        }

        DesktopReveal.RestoreIcons("start");
        DesktopReveal.UserShownChanged += on =>
        {
            calendar.Send("desktopShown", new JsonObject { ["on"] = on });
            bar.SetDesktopShown(on);
        };
        tray.Visible = true;
        calendar.Start();
        widgets.Start();
        LoginItem.Launch();
        updater.Start();
        if (Prefs.CalendarShown) clicks.Start();
        if (Prefs.NotesShown) notes.ShowVisible();
        bar.Sync(Prefs.CalendarShown);
        SyncTrayIcon();
        hotKeys = new HotKeys();
        hotKeys.Register(1, 'C', ToggleCalendar);
        hotKeys.Register(2, 'N', ToggleNotes);
        hotKeys.Register(3, 'D', ToggleAll);
        RegisterShowDesktopKey();
        RegisterQuickAddKey();
        Log.Write($"launch: Desk {Updater.Current}, site {Prefs.BaseUrl.Host}, everything {(Prefs.AllHidden ? "hidden" : "shown")}, calendar {(Prefs.CalendarOn ? "on" : "off")}, sticky notes {(Prefs.NotesOn ? "on" : "off")} ({notes.Count} on this PC), snap files {(Prefs.FilesOn ? "on" : "off")}, open at login {(LoginItem.IsOn ? "on" : "off")}, Windows {Environment.OSVersion.Version}");
        // Desk has no window, so a start showed nothing: a bubble says it runs.
        var t = new System.Windows.Forms.Timer { Interval = 800 };
        t.Tick += (_, _) =>
        {
            t.Dispose();
            if (!Program.AtLogin || !Prefs.SetupDone) ShowRunning(opened: !Program.AtLogin);
        };
        t.Start();
    }

    /// Before setup: "Set it up now!" with a Set up button above the tray
    /// (his ask, 17 Dec), staying 30 seconds; the tray menu's Settings... is
    /// there after. Once set up: the old "Desk is running" bubble.
    /// Opening Desk (his ask, 17 Dec: "most people wont even know wtf it's
    /// doing"): the other windows step aside so the desktop shows, and a
    /// card above the tray says what is there. Not set up: "Set it up now!"
    /// and Set up. Everything hidden: Show everything. Otherwise Settings
    /// and Done. opened: the person started Desk (not Windows at login).
    public void ShowRunning(bool opened)
    {
        bool held = opened && !Prefs.AllHidden;
        if (held) DesktopReveal.Begin("open");
        Action? closed = held ? () => DesktopReveal.End("open") : null;
        if (!Prefs.SetupDone && !SetupForm.IsOpen)
            OpenCard.Show(L("Set it up now!"), null, new (string, Action, bool)[] { (L("Set up"), () => ShowSetup(true), true) }, closed);
        else if (Prefs.AllHidden)
            OpenCard.Show(L("Everything is hidden"), null, new (string, Action, bool)[] { (L("Show everything"), ToggleAll, true) }, closed);
        else
            OpenCard.Show(L("Desk is open"), L("Your calendar, sticky notes, and widgets are on the desktop."),
                new (string, Action, bool)[] { (L("Settings"), () => ShowSetup(false), false), (L("OK"), () => { }, true) }, closed);
    }

    /// The tray menu, as the Mac's: a line icon per item, the items grouped
    /// under a header instead of a separator between each, drawn by MenuLook.
    void BuildMenu()
    {
        menu.Items.Clear();
        ToolStripMenuItem Item(string title, Action act, string icon = "", bool? on = null, string keys = "", bool shows = false)
        {
            var i = new ToolStripMenuItem(title) { Image = MenuLook.Icon(icon) };
            i.Click += (_, _) => act();
            // A show switch that is on but put away by Hide everything: a dash, not a tick.
            if (on != null) i.CheckState = on.Value ? (shows && Prefs.AllHidden ? CheckState.Indeterminate : CheckState.Checked) : CheckState.Unchecked;
            if (keys.Length > 0) i.ShortcutKeyDisplayString = keys;
            menu.Items.Add(i);
            return i;
        }
        // Hide everything first, with its shortcut (HotKeys: from anywhere).
        Item(Prefs.AllHidden ? L("Show everything") : L("Hide everything"), ToggleAll, Prefs.AllHidden ? "eye" : "eyeOff", keys: "Ctrl+Alt+D");
        Item(L("Show desktop"), () => ShowDesktop("menu"), "desktop",
            keys: Prefs.ShowDesktopKeyOn && !Prefs.ShowDesktopKeyTaken ? HotKeys.Label(Prefs.ShowDesktopKey) : "");
        Item(L("Quick add"), QuickAdd, "plus", keys: Prefs.QuickAddKeyOn && !Prefs.QuickAddKeyTaken ? HotKeys.Label(Prefs.QuickAddKey) : "");
        menu.Items.Add(MenuLook.Header(L("On the desktop")));
        Item(L("Show calendar on desktop"), ToggleCalendar, "calendar", Prefs.CalendarOn, "Ctrl+Alt+C", true);
        Item(L("Show sticky notes"), ToggleNotes, "note", Prefs.NotesOn, "Ctrl+Alt+N", true);
        Item(L("New sticky note"), NewNote, "noteAdd");
        if (notes.MenuItem() is { } list) { list.Image = MenuLook.Icon("note"); menu.Items.Add(list); }
        var w = widgets.MenuItem();
        w.Image = MenuLook.Icon("widgets");
        menu.Items.Add(w);
        Item(L("Snap files to dates"), ToggleFiles, "doc", Prefs.FilesOn).Enabled = Prefs.CalendarShown;
        menu.Items.Add(new ToolStripSeparator());
        Item(calendar.SignedIn ? L("Open the site") : L("Sign in"), OpenSite, calendar.SignedIn ? "globe" : "user");
        Item(L("Settings..."), () => ShowSetup(false), "gear");
        Item(L("Open at login"), ToggleLogin, "power", LoginItem.IsOn);
        Item(L("Check for updates..."), () => _ = updater.Check(userAsked: true), "update");
        Item(L("Install updates automatically"), () => Updater.Automatic = !Updater.Automatic, "update", Updater.Automatic);
        menu.Items.Add(new ToolStripSeparator());
        Item(L("Quit Desk"), Quit);
        MenuLook.Style(menu);
    }

    /// A double-click on a date: add there, or edit the entry under the point.
    void OpenEntry(string date, JsonObject? entry, string? time, Point p)
    {
        // A file's or a folder's name in the date: it opens.
        if (entry?["kind"]?.GetValue<string>() == "file" && entry["id"]?.GetValue<string>() is string key) { _ = OpenFile(key); return; }
        if (OpenCourse(entry)) return;
        var payload = new JsonObject { ["mode"] = entry == null ? "add" : "edit", ["date"] = date, ["signedIn"] = calendar.SignedIn };
        if (entry != null) payload["entry"] = entry.DeepClone();
        // A double-click on the week's hours (0.30): the new entry starts at that time.
        else if (time != null) payload["time"] = time;
        EntryWebForm.Open(payload, p, calendar, OpenSite, () => EntryForm.Show(date, entry, p, calendar, OpenSite));
    }

    /// A file's or a folder's name in a date was clicked: it opens straight
    /// away (26 Dec). A second press right after is the same double-click.
    /// False when it is gone: the date's list opens instead.
    (string Key, DateTime At) fileOpened;
    async Task<bool> OpenFile(string key)
    {
        if (fileOpened.Key == key && (DateTime.UtcNow - fileOpened.At).TotalSeconds < 1) return true;
        fileOpened = (key, DateTime.UtcNow);
        Log.Write($"calendar: open {key}");
        try { return (await files.Act(new JsonObject { ["action"] = "fileOpen", ["key"] = key }))["ok"]?.GetValue<bool>() == true; }
        catch (Exception e) { Log.Write($"calendar: open failed, {e.Message}"); return false; }
    }

    /// The class's own folder (Desk 0.37), when the page says it has one.
    bool OpenCourse(JsonObject? entry)
    {
        if (entry?["course"] is not JsonObject c || c["id"]?.GetValue<string>() is not string id || id == "") return false;
        if (fileOpened.Key == "course:" + id && (DateTime.UtcNow - fileOpened.At).TotalSeconds < 1) return true;
        fileOpened = ("course:" + id, DateTime.UtcNow);
        return DeskStore.OpenCourse(id, c["title"]?.GetValue<string>() ?? "");
    }

    /// The key of the file a "more:<date>:<key>" region names, or null.
    static string? FileKey(string id)
    {
        var p = id.Split(':', 3);
        return p.Length == 3 && p[0] == "more" && p[2] != "" ? Uri.UnescapeDataString(p[2]) : null;
    }

    /// An entry on the calendar opens for editing; a date's "+3" or count opens its list.
    async void OpenFromSpot(string id, Control at, Rectangle r)
    {
        var p = at.PointToScreen(new Point(r.Left, r.Bottom));
        if (FileKey(id) is string file && await OpenFile(file)) return;
        var v = await calendar.Call("return typeof deskEntryOpenFor === 'function' ? deskEntryOpenFor(id) : null", new JsonObject { ["id"] = id });
        if (v is not JsonObject payload) return;
        var date = payload["date"]?.GetValue<string>() ?? "";
        var entry = payload["entry"] as JsonObject;
        // A class's words open its course's folder; the dots after them its window.
        if (id.StartsWith("item:") && OpenCourse(entry)) return;
        var isEdit = payload["mode"]?.GetValue<string>() == "edit";
        EntryWebForm.Open(payload, p, calendar, OpenSite, () => { if (isEdit) EntryForm.Show(date, (JsonObject?)entry?.DeepClone(), p, calendar, OpenSite); });
    }

    /// A press on one of the calendar's buttons or on its sign-in box.
    void SpotPressed(string id, Control at, Rectangle r)
    {
        Log.Write($"calendar button: {id}");
        if (id.StartsWith("item:") || id.StartsWith("more:") || id.StartsWith("badge:")) { OpenFromSpot(id, at, r); return; }
        if (id.StartsWith("nav:") || id.StartsWith("view:"))
        {
            // The arrows, Today and Month | Week by the title: the page's own.
            _ = calendar.Call("return typeof deskSpotAct === 'function' ? deskSpotAct(id) : false", new JsonObject { ["id"] = id });
            return;
        }
        switch (id)
        {
            case "signin": OpenSite(); break;
            case "signinClose":
                Prefs.SignInBoxHidden = true;
                calendar.Send("signinHidden", new JsonObject { ["hidden"] = true });
                break;
            case "settings": ShowSetup(false); break;
            case "note": NewNote(); break;
            case "desktop": ShowDesktop("calendar button"); break;
            case "notes":
                {
                    // Every note in one list (bridge version 5's All notes button).
                    if (notes.MenuItem() is not { } list) break;
                    var pop = new ContextMenuStrip();
                    pop.Items.Add(MenuLook.Header(L("Sticky notes")));
                    foreach (var i in list.DropDownItems.Cast<ToolStripItem>().ToList()) pop.Items.Add(i);
                    MenuLook.Style(pop);
                    pop.Closed += (_, _) => BeginDispose(pop);
                    pop.Show(at, new Point(r.Left, r.Bottom + 4));
                    break;
                }
            case "widgets":
                {
                    // The tray's Widgets list (a tick per kind, then each open
                    // one's settings), opened under the button.
                    var src = widgets.MenuItem();
                    var pop = new ContextMenuStrip();
                    pop.Items.Add(MenuLook.Header(L("Widgets")));
                    foreach (var i in src.DropDownItems.Cast<ToolStripItem>().ToList()) pop.Items.Add(i);
                    MenuLook.Style(pop);
                    pop.Closed += (_, _) => BeginDispose(pop);
                    pop.Show(at, new Point(r.Left, r.Bottom + 4));
                    break;
                }
        }
    }

    /// An entry dragged to another date: the page's words, with Undo.
    void EntryMoved(JsonObject? r)
    {
        if (r?["text"] is not JsonValue tv || !tv.TryGetValue<string>(out var text) || string.IsNullOrEmpty(text)) return;
        var undo = r["undo"] is JsonValue uv && uv.TryGetValue<bool>(out var u) && u;
        if (!undo) { Toast.Show(text, L("OK"), () => { }); return; }
        var warn = r["warn"] is JsonValue wv && wv.TryGetValue<string>(out var w) ? w : null;
        Toast.Show(text, warn, L("Undo"), async () =>
        {
            try { await calendar.Call("return typeof deskMoveUndo === 'function' ? await deskMoveUndo() : null"); } catch { }
            Log.Write("calendar: move undone");
        });
    }

    /// After the menu's own click is done.
    static void BeginDispose(ToolStrip t)
    {
        var timer = new System.Windows.Forms.Timer { Interval = 500 };
        timer.Tick += (_, _) => { timer.Dispose(); t.Dispose(); };
        timer.Start();
    }

    void ToggleAll() => SetAllHidden(!Prefs.AllHidden, "menu");

    /// Puts the calendar, every note and every widget away at once (or brings
    /// back what was showing). Their own switches stay as they are.
    void SetAllHidden(bool on, string reason)
    {
        if (on == Prefs.AllHidden) return;
        Prefs.AllHidden = on;
        Log.Write($"{reason}: everything {(on ? "hidden" : "shown")}");
        calendar.SetShown(Prefs.CalendarShown);
        spots.Shown = Prefs.CalendarShown;
        bar.Sync(Prefs.CalendarShown);
        if (Prefs.CalendarShown) clicks.Start(); else clicks.Stop();
        if (on) notes.SetShown(false); else if (Prefs.NotesOn) notes.ShowVisible();
        widgets.SetSuspended(on);
        files.Sync();
        SyncTrayIcon();
    }

    /// The tray icon fades while everything is hidden, and says so.
    void SyncTrayIcon()
    {
        tray.Icon = Prefs.AllHidden ? TrayIconHidden : TrayIcon;
        tray.Text = Prefs.AllHidden ? "Desk\n" + L("Everything is hidden") : "Desk";
    }

    void ToggleCalendar()
    {
        // While everything is hidden the switch brings everything back, the
        // calendar with it (turned on if it was off).
        if (Prefs.AllHidden)
        {
            Prefs.CalendarOn = true;
            SetAllHidden(false, "calendar switch");
            return;
        }
        Prefs.CalendarOn = !Prefs.CalendarOn;
        Log.Write($"menu: calendar {(Prefs.CalendarOn ? "on" : "off")}");
        calendar.SetShown(Prefs.CalendarOn);
        spots.Shown = Prefs.CalendarShown;
        bar.Sync(Prefs.CalendarShown);
        if (Prefs.CalendarOn) clicks.Start(); else clicks.Stop();
        files.Sync();
    }

    void ToggleFiles()
    {
        if (Prefs.FilesOn)
        {
            Prefs.FilesOn = false;
            Prefs.FileDates = new();
            files.Sync();
            return;
        }
        var r = MessageBox.Show(L("When you drop a file on a date, Desk moves it to a free spot there and adds its name to the date. It only moves icons you drop on a date."),
            L("Snap files to dates"), MessageBoxButtons.OKCancel, MessageBoxIcon.None);
        if (r != DialogResult.OK) return;
        Prefs.FilesOn = true;
        files.Sync();
    }

    void ToggleNotes()
    {
        if (Prefs.AllHidden)
        {
            var was = Prefs.NotesOn;
            Prefs.NotesOn = true;
            SetAllHidden(false, "sticky notes switch");
            if (!was) notes.SetShown(true);
            return;
        }
        Prefs.NotesOn = !Prefs.NotesOn;
        Log.Write($"menu: sticky notes {(Prefs.NotesOn ? "on" : "off")}");
        notes.SetShown(Prefs.NotesOn);
    }

    void NewNote()
    {
        if (Prefs.AllHidden) { Prefs.NotesOn = true; SetAllHidden(false, "new note"); }
        if (!Prefs.NotesOn) { Prefs.NotesOn = true; notes.SetShown(true); }
        notes.Create();
    }

    void OpenSite() => site.Open();

    void ToggleLogin()
    {
        Prefs.OpenAtLogin = !LoginItem.IsOn;
        Log.Write($"menu: open at login {(Prefs.OpenAtLogin ? "on" : "off")}");
        LoginItem.Apply(Prefs.OpenAtLogin, "menu");
    }

    /// The settings window's switches, shown before Save (his ask, 18 Dec:
    /// "can it show a preview of what would happen?"): the calendar (with
    /// its buttons, or the top bar in its place) and the notes.
    void Preview(bool cal, bool on)
    {
        var show = cal && !Prefs.AllHidden;
        calendar.SetShown(show);
        spots.Shown = show;
        bar.Sync(show);
        if (show) clicks.Start(); else clicks.Stop();
        if (on && !Prefs.AllHidden) notes.ShowVisible(); else notes.SetShown(false);
    }

    void ShowSetup(bool first) => SetupForm.ShowSetup(first, calendar.SignedIn, OpenSite, ApplySetup);

    /// Continue in the setup window: each switch as chosen.
    void ApplySetup(SetupForm.Choice c)
    {
        if (c.Calendar != Prefs.CalendarOn)
        {
            Prefs.CalendarOn = c.Calendar;
            calendar.SetShown(Prefs.CalendarShown);
            spots.Shown = Prefs.CalendarShown;
        bar.Sync(Prefs.CalendarShown);
            if (Prefs.CalendarShown) clicks.Start(); else clicks.Stop();
        }
        if (c.Notes != Prefs.NotesOn)
        {
            Prefs.NotesOn = c.Notes;
            notes.SetShown(Prefs.NotesShown);
        }
        if (c.Files != Prefs.FilesOn)
        {
            Prefs.FilesOn = c.Files;
            if (!c.Files) Prefs.FileDates = new();
        }
        files.Sync();
        // The person just chose what shows.
        SetAllHidden(false, "setup");
        if (c.Login != Prefs.OpenAtLogin)
        {
            Prefs.OpenAtLogin = c.Login;
            LoginItem.Apply(c.Login, "setup");
        }
        // Registered again even when unchanged: keys another program held may be free now.
        // The old keys let go first: the two may have changed places.
        hotKeys?.Unregister(QuickAddKeyId);
        Prefs.ShowDesktopKeyOn = c.DesktopKeyOn;
        Prefs.ShowDesktopKey = c.DesktopKey;
        RegisterShowDesktopKey();
        Prefs.QuickAddKeyOn = c.QuickKeyOn;
        Prefs.QuickAddKey = c.QuickKey;
        RegisterQuickAddKey();
    }

    /// The Show desktop shortcut's hot key id (1-3: calendar, notes, hide everything).
    const int ShowDesktopKeyId = 4;

    /// The shortcut as chosen in settings; a refusal (another program holds
    /// the keys) is logged by HotKeys and noted for the settings window.
    void RegisterShowDesktopKey()
    {
        if (hotKeys == null) return;
        if (!Prefs.ShowDesktopKeyOn)
        {
            hotKeys.Unregister(ShowDesktopKeyId);
            Prefs.ShowDesktopKeyTaken = false;
            return;
        }
        var k = Prefs.ShowDesktopKey;
        var ok = hotKeys.Register(ShowDesktopKeyId, k, () => ShowDesktop("shortcut"));
        Prefs.ShowDesktopKeyTaken = !ok;
        Log.Write($"show desktop shortcut: {HotKeys.Label(k)} {(ok ? "on" : "taken")}");
    }

    const int QuickAddKeyId = 5;

    void RegisterQuickAddKey()
    {
        if (hotKeys == null) return;
        if (!Prefs.QuickAddKeyOn)
        {
            hotKeys.Unregister(QuickAddKeyId);
            Prefs.QuickAddKeyTaken = false;
            return;
        }
        var k = Prefs.QuickAddKey;
        var ok = hotKeys.Register(QuickAddKeyId, k, QuickAdd);
        Prefs.QuickAddKeyTaken = !ok;
        Log.Write($"quick add shortcut: {HotKeys.Label(k)} {(ok ? "on" : "taken")}");
    }

    void QuickAdd() => QuickAddForm.Toggle(calendar, OpenSite);

    static void ShowDesktop(string why) => DesktopReveal.UserToggle(why);

    /// A delete still waiting for its Undo goes now, before the page closes
    /// (at most two seconds).
    async void Quit()
    {
        if (quitting) return;
        quitting = true;
        notes.FinishUndo();
        clicks.Stop();
        DesktopReveal.RestoreIcons("quit");
        await Task.WhenAny(calendar.Call("return typeof deskFlush === 'function' ? await deskFlush() : true"), Task.Delay(2000));
        tray.Visible = false;
        calendar.Detach();
        ExitThread();
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing) { tray.Dispose(); menu.Dispose(); }
        base.Dispose(disposing);
    }
}

/// The site in a normal window, for signing in. Signed in or out here, the
/// calendar reads the session again.
internal sealed class SiteWindow
{
    Form? form;
    DeskWeb? web;
    bool? signedIn;
    public event Action<bool, bool>? StateChanged;
    public event Action? Closed;

    /// go: a widget's link (go=todos, go=tab&top=jobs...), opened by the page's appGo.
    public async void Open(string? go = null)
    {
        if (form != null)
        {
            form.Activate();
            if (!string.IsNullOrEmpty(go) && web != null)
                try { await web.Call("if (typeof appGo === 'function') appGo(q)", new JsonObject { ["q"] = go }); } catch { }
            return;
        }
        var w = new DeskWeb();
        var f = new Form
        {
            Text = "kristoffergt.com",
            Icon = DeskApp.AppIcon,
            StartPosition = FormStartPosition.CenterScreen,
            Size = new Size(1100, 780),
        };
        w.View.Dock = DockStyle.Fill;
        f.Controls.Add(w.View);
        form = f;
        web = w;
        signedIn = null;
        f.FormClosed += (_, _) =>
        {
            form = null;
            web = null;
            Closed?.Invoke();
        };
        f.Show();
        w.Message += (type, data) =>
        {
            if (type != "state") return;
            var s = data["signedIn"] is JsonValue v && v.TryGetValue<bool>(out var b) && b;
            var changed = signedIn != null && signedIn != s;
            signedIn = s;
            StateChanged?.Invoke(s, changed);
        };
        try
        {
            await w.InitAsync(transparent: false);
            w.Navigate(string.IsNullOrEmpty(go) ? Prefs.BaseUrl : new Uri(Prefs.BaseUrl, "?" + go));
        }
        catch (Exception e)
        {
            Log.Write("site window: " + e.Message);
        }
    }

    /// --selftest: the window's parts, made and thrown away.
    public void MakeOnly()
    {
        using var f = new Form();
        var w = new DeskWeb();
        f.Controls.Add(w.View);
        _ = f.Handle;
    }
}
