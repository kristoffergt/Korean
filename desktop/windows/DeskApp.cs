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

    HotKeys? hotKeys;

    public DeskApp(bool selfTest)
    {
        tray.Icon = TrayIcon;
        tray.Text = "Desk";
        tray.ContextMenuStrip = menu;
        menu.Opening += (_, _) => BuildMenu();
        tray.MouseClick += (_, e) => { if (e.Button == MouseButtons.Left) ShowMenuAtCursor(); };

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
        if (Prefs.CalendarOn) clicks.Start();
        if (Prefs.NotesOn) notes.ShowVisible();
        hotKeys = new HotKeys();
        hotKeys.Register(1, 'C', ToggleCalendar);
        hotKeys.Register(2, 'N', ToggleNotes);
        Log.Write($"launch: Desk {Updater.Current}, site {Prefs.BaseUrl.Host}, calendar {(Prefs.CalendarOn ? "on" : "off")}, sticky notes {(Prefs.NotesOn ? "on" : "off")} ({notes.Count} on this PC), snap files {(Prefs.FilesOn ? "on" : "off")}, open at login {(LoginItem.IsOn ? "on" : "off")}, Windows {Environment.OSVersion.Version}");
        // Desk has no window, so a start showed nothing: a bubble says it runs.
        var t = new System.Windows.Forms.Timer { Interval = 800 };
        t.Tick += (_, _) =>
        {
            t.Dispose();
            ShowRunning();
            if (!Prefs.SetupDone) ShowSetup(true);
        };
        t.Start();
    }

    public void ShowRunning() => tray.ShowBalloonTip(4000, "Desk", L("Desk is running"), ToolTipIcon.None);

    void ShowMenuAtCursor()
    {
        // The left button opens the same menu as the right one.
        typeof(NotifyIcon).GetMethod("ShowContextMenu", System.Reflection.BindingFlags.Instance | System.Reflection.BindingFlags.NonPublic)?.Invoke(tray, null);
    }

    void BuildMenu()
    {
        menu.Items.Clear();
        ToolStripMenuItem Item(string title, Action act, bool? on = null, string keys = "")
        {
            var i = new ToolStripMenuItem(title);
            i.Click += (_, _) => act();
            if (on != null) i.Checked = on.Value;
            if (keys.Length > 0) i.ShortcutKeyDisplayString = keys;
            menu.Items.Add(i);
            return i;
        }
        // The two switches first, with their shortcuts (HotKeys: from anywhere).
        Item(L("Show calendar on desktop"), ToggleCalendar, Prefs.CalendarOn, "Ctrl+Alt+C");
        Item(L("Show sticky notes"), ToggleNotes, Prefs.NotesOn, "Ctrl+Alt+N");
        Item(L("New sticky note"), NewNote);
        menu.Items.Add(new ToolStripSeparator());
        Item(L("Snap files to dates"), ToggleFiles, Prefs.FilesOn).Enabled = Prefs.CalendarOn;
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

    void ToggleCalendar()
    {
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
        Prefs.NotesOn = !Prefs.NotesOn;
        Log.Write($"menu: sticky notes {(Prefs.NotesOn ? "on" : "off")}");
        notes.SetShown(Prefs.NotesOn);
    }

    void NewNote()
    {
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
            calendar.SetShown(c.Calendar);
            if (c.Calendar) clicks.Start(); else clicks.Stop();
        }
        if (c.Notes != Prefs.NotesOn)
        {
            Prefs.NotesOn = c.Notes;
            notes.SetShown(c.Notes);
        }
        if (c.Files != Prefs.FilesOn)
        {
            Prefs.FilesOn = c.Files;
            if (!c.Files) Prefs.FileDates = new();
        }
        files.Sync();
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
