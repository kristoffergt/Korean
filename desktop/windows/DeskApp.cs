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
        clicks = new DoubleClickWatcher(calendar, (date, entry, p) => EntryForm.Show(date, entry, p, calendar, OpenSite));
        calendar.StateChanged += s =>
        {
            notes.PageState(s);
            widgets.PageState(s);
            files.Sync();
            SetupForm.SignedInChanged(s);
        };
        calendar.NotesChanged += notes.RemoteChange;
        updater = new Updater(Quit);

        if (selfTest)
        {
            // Every window and the tray, made and thrown away: nothing on the
            // desktop, no web page, no network.
            calendar.MakeOnly();
            BuildMenu();
            SetupForm.SelfTest();
            NotesStore.SelfTest();
            EntryForm.SelfTest(calendar);
            Toast.SelfTest();
            Updater.SelfTest();
            WidgetStore.SelfTest(calendar);
            site.MakeOnly();
            using var pop = new Popup();
            _ = pop.Handle;
            return;
        }

        tray.Visible = true;
        calendar.Start();
        widgets.Start();
        LoginItem.Launch();
        updater.Start();
        if (Prefs.CalendarShown) clicks.Start();
        if (Prefs.NotesShown) notes.ShowVisible();
        SyncTrayIcon();
        hotKeys = new HotKeys();
        hotKeys.Register(1, 'C', ToggleCalendar);
        hotKeys.Register(2, 'N', ToggleNotes);
        hotKeys.Register(3, 'D', ToggleAll);
        Log.Write($"launch: Desk {Updater.Current}, site {Prefs.BaseUrl.Host}, everything {(Prefs.AllHidden ? "hidden" : "shown")}, calendar {(Prefs.CalendarOn ? "on" : "off")}, sticky notes {(Prefs.NotesOn ? "on" : "off")} ({notes.Count} on this PC), snap files {(Prefs.FilesOn ? "on" : "off")}, open at login {(LoginItem.IsOn ? "on" : "off")}, Windows {Environment.OSVersion.Version}");
        // Desk has no window, so a start showed nothing: a bubble says it runs.
        var t = new System.Windows.Forms.Timer { Interval = 800 };
        t.Tick += (_, _) =>
        {
            t.Dispose();
            ShowRunning();
        };
        t.Start();
    }

    /// Before setup: "Set it up now!" with a Set up button above the tray
    /// (his ask, 17 Dec), staying 30 seconds; the tray menu's Setup... is
    /// there after. Once set up: the old "Desk is running" bubble.
    public void ShowRunning()
    {
        if (!Prefs.SetupDone && !SetupForm.IsOpen)
            Toast.Show(L("Set it up now!"), L("Set up"), () => ShowSetup(true), corner: true, ms: 30000);
        else
            tray.ShowBalloonTip(4000, "Desk", L("Desk is running"), ToolTipIcon.None);
    }

    void BuildMenu()
    {
        menu.Items.Clear();
        ToolStripMenuItem Item(string title, Action act, bool? on = null, string keys = "", bool shows = false)
        {
            var i = new ToolStripMenuItem(title);
            i.Click += (_, _) => act();
            // A show switch that is on but put away by Hide everything: half filled, not ticked.
            if (on != null) i.CheckState = on.Value ? (shows && Prefs.AllHidden ? CheckState.Indeterminate : CheckState.Checked) : CheckState.Unchecked;
            if (keys.Length > 0) i.ShortcutKeyDisplayString = keys;
            menu.Items.Add(i);
            return i;
        }
        // Hide everything first, then the two switches, with their shortcuts (HotKeys: from anywhere).
        Item(Prefs.AllHidden ? L("Show everything") : L("Hide everything"), ToggleAll, keys: "Ctrl+Alt+D");
        menu.Items.Add(new ToolStripSeparator());
        Item(L("Show calendar on desktop"), ToggleCalendar, Prefs.CalendarOn, "Ctrl+Alt+C", true);
        Item(L("Show sticky notes"), ToggleNotes, Prefs.NotesOn, "Ctrl+Alt+N", true);
        Item(L("New sticky note"), NewNote);
        menu.Items.Add(new ToolStripSeparator());
        Item(L("Snap files to dates"), ToggleFiles, Prefs.FilesOn).Enabled = Prefs.CalendarShown;
        menu.Items.Add(new ToolStripSeparator());
        // Desktop widgets and Open at login (their own block).
        menu.Items.Add(widgets.MenuItem());
        menu.Items.Add(new ToolStripSeparator());
        Item(calendar.SignedIn ? L("Open the site") : L("Sign in"), OpenSite);
        Item(L("Setup..."), () => ShowSetup(false));
        Item(L("Open at login"), ToggleLogin, LoginItem.IsOn);
        Item(L("Check for updates..."), () => _ = updater.Check(userAsked: true));
        menu.Items.Add(new ToolStripSeparator());
        Item(L("Quit Desk"), Quit);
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
        var r = MessageBox.Show(L("A file you drop on a date moves into a free spot of that date, and the date shows its name. Desk moves only icons dropped on a date."),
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

    void ShowSetup(bool first) => SetupForm.ShowSetup(first, calendar.SignedIn, OpenSite, ApplySetup);

    /// Continue in the setup window: each switch as chosen.
    void ApplySetup(SetupForm.Choice c)
    {
        if (c.Calendar != Prefs.CalendarOn)
        {
            Prefs.CalendarOn = c.Calendar;
            calendar.SetShown(Prefs.CalendarShown);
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
    }

    /// A delete still waiting for its Undo goes now, before the page closes
    /// (at most two seconds).
    async void Quit()
    {
        if (quitting) return;
        quitting = true;
        notes.FinishUndo();
        clicks.Stop();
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
