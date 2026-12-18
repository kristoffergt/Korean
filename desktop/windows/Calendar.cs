using System.Globalization;
using System.Text;
using System.Text.Json.Nodes;
using Microsoft.Win32;
using static Desk.Native;

namespace Desk;

/// Where the month goes, in the page's units (CSS pixels): each date is
/// `cols` x `rows` whole slots of the icon grid. The same numbers and the
/// same sums as the Mac's DeskGrid.
internal record struct DeskGrid(double sw, double sh, double cols, double rows, double head, double slotsY, double x, double y)
{
    public JsonObject Json() => new()
    {
        ["cols"] = cols, ["head"] = head, ["rows"] = rows, ["sh"] = sh, ["slotsY"] = slotsY, ["sw"] = sw, ["x"] = x, ["y"] = y,
    };

    public static DeskGrid Layout(double width, double height, IconGrid icons, double scale)
    {
        var cal = Prefs.GridCalibration;
        double sw = cal?["sw"] ?? icons.SpacingX / scale, sh = cal?["sh"] ?? icons.SpacingY / scale;
        // Explorer's lattice starts at the top left of the work area, a couple
        // of pixels in; real icon positions, once read, replace this.
        double px = cal?["x"] ?? 2, py = cal?["y"] ?? 2;
        var slotsX = Math.Max(0, Math.Floor((width - px) / sw));
        var slotsY = Math.Max(0, Math.Floor((height - py) / sh));
        double cols, x;
        if (slotsX < 7) { cols = 1; sw = (width - 20) / 7; x = 10; }
        else { cols = Math.Min(3, Math.Floor(slotsX / 7)); x = px + Math.Floor((slotsX - 7 * cols) / 2) * sw; }
        var rows = slotsY >= 13 ? 2 : 1;
        var head = slotsY >= 6 * rows + 1 ? sh : 0;
        return new DeskGrid(sw, sh, cols, rows, head, slotsY, x, py);
    }
}

/// The window that holds the calendar page: no border, no taskbar button,
/// put inside the wallpaper's WorkerW. The page is see-through, so this
/// window paints the wallpaper itself under it.
internal sealed class CalendarForm : Form
{
    public readonly DeskWeb Web = new();
    Image? wallpaper;
    Color wallColor = SystemColors.Desktop;

    public CalendarForm()
    {
        FormBorderStyle = FormBorderStyle.None;
        ShowInTaskbar = false;
        StartPosition = FormStartPosition.Manual;
        Location = new Point(-32000, -32000);
        Size = new Size(800, 600);
        Text = "Desk calendar";
        DoubleBuffered = true;
        Web.View.Dock = DockStyle.Fill;
        Controls.Add(Web.View);
    }

    protected override CreateParams CreateParams
    {
        get
        {
            var cp = base.CreateParams;
            cp.ExStyle |= (int)(WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE);
            return cp;
        }
    }

    protected override bool ShowWithoutActivation => true;

    /// The wallpaper as Windows draws it on the main screen (Fill, Fit,
    /// Stretch, Tile, Centre or Span), so the see-through page sits on it.
    public void LoadWallpaper()
    {
        wallpaper?.Dispose();
        wallpaper = null;
        try
        {
            var sb = new StringBuilder(520);
            SystemParametersInfo(SPI_GETDESKWALLPAPER, (uint)sb.Capacity, sb, 0);
            var path = sb.ToString();
            if (!File.Exists(path))
                path = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), @"Microsoft\Windows\Themes\TranscodedWallpaper");
            if (File.Exists(path))
                using (var fs = File.OpenRead(path)) wallpaper = Image.FromStream(new MemoryStream(ReadAll(fs)));
        }
        catch (Exception e) { Log.Write("wallpaper: not read, " + e.Message); }
        var c = GetSysColor(COLOR_DESKTOP);
        wallColor = Color.FromArgb((int)(c & 0xFF), (int)((c >> 8) & 0xFF), (int)((c >> 16) & 0xFF));
        Invalidate();
    }

    static byte[] ReadAll(Stream s) { using var m = new MemoryStream(); s.CopyTo(m); return m.ToArray(); }

    protected override void OnPaintBackground(PaintEventArgs e)
    {
        var g = e.Graphics;
        g.Clear(wallColor);
        if (wallpaper == null) return;
        var screen = Screen.PrimaryScreen!.Bounds;
        // This window covers the work area; the wallpaper is laid on the whole screen.
        var origin = PointToScreen(Point.Empty);
        g.TranslateTransform(screen.Left - origin.X, screen.Top - origin.Y);
        string style = "10", tile = "0";
        try
        {
            using var k = Registry.CurrentUser.OpenSubKey(@"Control Panel\Desktop");
            style = k?.GetValue("WallpaperStyle") as string ?? style;
            tile = k?.GetValue("TileWallpaper") as string ?? tile;
        }
        catch { }
        double iw = wallpaper.Width, ih = wallpaper.Height, sw = screen.Width, sh = screen.Height;
        if (tile == "1")
        {
            using var brush = new TextureBrush(wallpaper);
            g.FillRectangle(brush, 0, 0, screen.Width, screen.Height);
            return;
        }
        RectangleF r;
        switch (style)
        {
            case "2": r = new RectangleF(0, 0, (float)sw, (float)sh); break;
            case "6":
                {
                    var k = Math.Min(sw / iw, sh / ih);
                    r = new RectangleF((float)((sw - iw * k) / 2), (float)((sh - ih * k) / 2), (float)(iw * k), (float)(ih * k));
                    break;
                }
            case "0": r = new RectangleF((float)((sw - iw) / 2), (float)((sh - ih) / 2), (float)iw, (float)ih); break;
            default:
                {
                    var k = Math.Max(sw / iw, sh / ih);
                    r = new RectangleF((float)((sw - iw * k) / 2), (float)((sh - ih * k) / 2), (float)(iw * k), (float)(ih * k));
                    break;
                }
        }
        g.InterpolationMode = System.Drawing.Drawing2D.InterpolationMode.HighQualityBicubic;
        g.DrawImage(wallpaper, r);
    }
}

/// The calendar: the site's ?desk=calendar page in a window inside the
/// wallpaper's WorkerW, over the main screen's work area. Its web view also
/// carries the sticky notes' reads and writes and the sign-in, so it stays
/// loaded while the calendar is switched off (the page then draws nothing).
internal sealed class CalendarController
{
    public CalendarForm Form { get; private set; }
    public DeskGrid Grid { get; private set; }
    public bool SignedIn { get; private set; }
    public bool PageReady { get; private set; }
    /// Screen pixels per page pixel on the main screen.
    public double Scale { get; private set; } = 1;
    /// The page's (0, 0) on the screen (the main screen's work area).
    public Point Origin { get; private set; }
    public IconGrid Icons { get; private set; }
    public event Action<bool>? StateChanged;
    public event Action<JsonObject>? NotesChanged;
    /// The desktop widgets' data (Widgets.cs).
    public event Action<JsonObject>? SnapshotArrived;
    /// Where the page's clickable parts are (Spots.cs).
    public event Action<JsonObject>? SpotsArrived;
    /// A new page is loading, or the window moved: the click windows follow.
    public event Action? Loading;
    public event Action? Moved;
    IntPtr worker, hwnd;
    bool listening;
    readonly System.Windows.Forms.Timer watch = new() { Interval = 5000 };
    bool attached;

    public CalendarController()
    {
        Form = NewForm();
        watch.Tick += (_, _) => Check();
    }

    CalendarForm NewForm()
    {
        var f = new CalendarForm();
        f.Web.Message += OnMessage;
        return f;
    }

    /// --selftest: the window and its web view are made, nothing is shown or loaded.
    public void MakeOnly() => _ = Form.Handle;

    public async void Start()
    {
        Attach();
        await Form.Web.InitAsync(transparent: true);
        Load();
        watch.Start();
        if (listening) return;
        listening = true;
        SystemEvents.UserPreferenceChanged += (_, e) =>
        {
            if (e.Category == UserPreferenceCategory.Desktop) Form.LoadWallpaper();
        };
        SystemEvents.DisplaySettingsChanged += (_, _) => Fit();
    }

    /// Puts the window into the wallpaper's WorkerW (again after Explorer restarts).
    void Attach()
    {
        worker = DesktopWindows.WallpaperWorker(out var how);
        Form.LoadWallpaper();
        if (!Form.Visible) Form.Show();
        var h = hwnd = Form.Handle;
        var style = Style(h, GWL_STYLE);
        SetWindowLongPtr(h, GWL_STYLE, new IntPtr((style & ~WS_POPUP) | WS_CHILD | WS_CLIPSIBLINGS));
        SetParent(h, worker);
        attached = worker != IntPtr.Zero;
        Log.Write($"calendar: in the desktop ({how})");
        Fit();
    }

    /// Fills the main screen's work area and lays the month on the icon grid there.
    public void Fit()
    {
        if (!attached) return;
        Scale = DesktopWindows.PrimaryScale();
        var work = Screen.PrimaryScreen!.WorkingArea;
        Origin = work.Location;
        var p = new POINT(work.Left, work.Top);
        MapWindowPoints(IntPtr.Zero, worker, ref p, 1);
        SetWindowPos(hwnd, HWND_BOTTOM, p.X, p.Y, work.Width, work.Height, SWP_NOACTIVATE | SWP_SHOWWINDOW | SWP_NOOWNERZORDER);
        Moved?.Invoke();
        Icons = IconGrid.Read(Scale);
        var g = DeskGrid.Layout(work.Width / Scale, work.Height / Scale, Icons, Scale);
        if (g != Grid)
        {
            Grid = g;
            Log.Write(string.Format(CultureInfo.InvariantCulture, "grid: slot {0:0.#}x{1:0.#} ({2}), scale {3}, work area {4}x{5} at {6},{7}, {8}x{9} slots per date",
                g.sw, g.sh, Icons.Source, Scale, work.Width, work.Height, work.Left, work.Top, g.cols, g.rows));
            Send("grid", g.Json());
        }
    }

    public void Recalibrated() => Fit();

    /// Explorer restarted (the WorkerW is gone, and the window with it), or
    /// the icon grid changed in View settings.
    void Check()
    {
        if (!IsWindow(worker) || Form.IsDisposed || !IsWindow(hwnd))
        {
            watch.Stop();
            Log.Write("calendar: the desktop was rebuilt (Explorer restarted), putting the calendar back");
            PageReady = false;
            try { Form.Dispose(); } catch { }
            Form = NewForm();
            Start();
            return;
        }
        var icons = IconGrid.Read(Scale);
        if (icons != Icons) Fit();
    }

    public void Load()
    {
        PageReady = false;
        Loading?.Invoke();
        var q = new StringBuilder("desk=calendar&lang=").Append(Uri.EscapeDataString(Strings.Lang));
        if (!Prefs.CalendarShown) q.Append("&off=1");
        if (Prefs.SignInBoxHidden) q.Append("&nosignin=1");
        foreach (var kv in Grid.Json().OrderBy(k => k.Key, StringComparer.Ordinal))
            q.Append('&').Append(kv.Key).Append('=').Append(kv.Value!.GetValue<double>().ToString(CultureInfo.InvariantCulture));
        Form.Web.Navigate(new Uri(Prefs.BaseUrl, "index.html?" + q));
    }

    /// Off: the window stays and the page draws nothing, so the sign-in,
    /// the notes' saves and their realtime go on.
    public void SetShown(bool on) => Send("shown", new JsonObject { ["on"] = on });

    /// A screen point (pixels) in the page's own coordinates.
    public PointF PagePoint(Point p) => new((float)((p.X - Origin.X) / Scale), (float)((p.Y - Origin.Y) / Scale));
    public Point ScreenPoint(PointF p) => new((int)Math.Round(p.X * Scale + Origin.X), (int)Math.Round(p.Y * Scale + Origin.Y));

    public void Send(string type, JsonNode data) { if (PageReady) Form.Web.Send(type, data); }
    public Task<JsonNode?> Call(string body, JsonObject? args = null) => PageReady ? Form.Web.Call(body, args) : Task.FromResult<JsonNode?>(null);

    /// The date under a page point and the entry drawn there, if any.
    public async Task<JsonObject?> Hit(PointF p)
    {
        var v = await Call("return typeof deskHitAt === 'function' ? deskHitAt(x, y) : (typeof deskDateAt === 'function' && deskDateAt(x, y) ? {date: deskDateAt(x, y)} : null)",
            new JsonObject { ["x"] = p.X, ["y"] = p.Y });
        return v as JsonObject;
    }

    void OnMessage(string type, JsonObject data)
    {
        switch (type)
        {
            case "state":
                PageReady = true;
                SignedIn = data["signedIn"] is JsonValue v && v.TryGetValue<bool>(out var b) && b;
                Form.Web.Send("grid", Grid.Json());
                Form.Web.Send("shown", new JsonObject { ["on"] = Prefs.CalendarShown });
                Form.Web.Send("desktopShown", new JsonObject { ["on"] = DesktopReveal.UserShown });
                Form.Web.Send("look", (SetupForm.PreviewLook ?? Prefs.CalendarLook).Json());
                StateChanged?.Invoke(SignedIn);
                break;
            case "notesChanged":
                NotesChanged?.Invoke(data);
                break;
            case "snapshot":
                SnapshotArrived?.Invoke(data);
                break;
            case "spots":
                SpotsArrived?.Invoke(data);
                break;
            case "toolsFolded":
                // The buttons by the title folded away or back: kept for this PC.
                if (data["on"] is JsonValue fv && fv.TryGetValue<bool>(out var folded))
                {
                    Prefs.ToolsFolded = folded;
                    Log.Write($"calendar: buttons {(folded ? "folded" : "shown")}");
                }
                break;
            case "calMode":
                // Month or Week, switched on the calendar: kept for this PC.
                if (data["mode"] is JsonValue mv && mv.TryGetValue<string>(out var m) && (m == "month" || m == "week"))
                {
                    Prefs.CalendarLook = Prefs.CalendarLook with { Mode = m };
                    SetupForm.ModeChanged(m);
                    Log.Write($"calendar: {m} view");
                }
                break;
        }
    }

    /// Quitting: the wallpaper WorkerW draws its own picture again.
    public void Detach()
    {
        watch.Stop();
        try { Form.Close(); Form.Dispose(); } catch { }
        try
        {
            var sb = new StringBuilder(520);
            SystemParametersInfo(SPI_GETDESKWALLPAPER, (uint)sb.Capacity, sb, 0);
            if (sb.Length > 0) SystemParametersInfo(0x0014 /* SPI_SETDESKWALLPAPER */, 0, sb, 0);
        }
        catch { }
    }
}
