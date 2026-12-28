using static Desk.Strings;

namespace Desk;

/// The first-run window, as the Mac's SetupPanel: sign in, and the switches
/// with the recommended ones on. Shown once, the first time Desk opens;
/// "Settings..." in the tray menu brings it back. Continue (Enter) applies the
/// switches; closing keeps the settings as they are. Windows asks for no
/// permission here, so nothing waits on one.
internal sealed class SetupForm : Form
{
    public sealed record Choice(bool Calendar, bool Notes, bool Files, bool Login)
    {
        public bool DesktopKeyOn { get; init; } = Prefs.ShowDesktopKeyOn;
        public HotKeys.Combo DesktopKey { get; init; } = Prefs.ShowDesktopKey;
        public bool QuickKeyOn { get; init; } = Prefs.QuickAddKeyOn;
        public HotKeys.Combo QuickKey { get; init; } = Prefs.QuickAddKey;
    }

    static SetupForm? open;
    readonly Button signIn = new() { Text = L("Sign in"), AutoSize = true, Padding = new Padding(8, 2, 8, 2) };
    readonly Label signedIn = new() { Text = L("Signed in"), AutoSize = true, ForeColor = Color.FromArgb(0x2E, 0x7D, 0x32), Padding = new Padding(0, 6, 0, 0) };
    readonly CheckBox calendar, notes, files, login, desktopKeyOn, quickKeyOn;
    /// The Show desktop shortcut: a box, and a button that shows the keys
    /// and records new ones when pressed.
    readonly Button keyButton = new() { AutoSize = true, Padding = new Padding(8, 2, 8, 2), Margin = new Padding(18, 0, 8, 4) };
    readonly Label keyNote = new() { Text = L("This shortcut is taken. Try another."), AutoSize = true, MaximumSize = new Size(362, 0), ForeColor = Color.FromArgb(0xC6, 0x28, 0x28), Margin = new Padding(18, 0, 0, 4) };
    /// The quick add shortcut, the same way.
    readonly Button quickButton = new() { AutoSize = true, Padding = new Padding(8, 2, 8, 2), Margin = new Padding(18, 0, 8, 4) };
    readonly Label quickNote = new() { Text = L("This shortcut is taken. Try another."), AutoSize = true, MaximumSize = new Size(362, 0), ForeColor = Color.FromArgb(0xC6, 0x28, 0x28), Margin = new Padding(18, 0, 0, 4) };
    HotKeys.Combo desktopKey, quickKey;
    bool recording;
    /// The keys being recorded are quick add's, not Show desktop's.
    bool recordingQuick;
    readonly Action<Choice> onContinue;
    bool continued;

    public static bool IsOpen => open != null;
    /// Live preview of the calendar and notes boxes; closing without Save
    /// puts back what was there.
    public static Action<bool, bool>? OnPreview;
    public static Action? OnRevert;
    /// The calendar's look while it changes (layout tiles, opacity, appearance).
    public static Action<Prefs.Look>? OnLook;
    /// The look on screen while the window is open (a page reload keeps it).
    public static Prefs.Look? PreviewLook => open?.look;
    Prefs.Look look = Prefs.CalendarLook;
    static readonly string[] Layouts = { "glass", "lines", "minimal" };
    static readonly string[] Themes = { "auto", "light", "dark" };
    readonly List<Button> tiles = new();
    readonly List<RadioButton> themeButtons = new();
    static readonly string[] Modes = { "month", "week" };
    readonly List<RadioButton> modeButtons = new();

    /// Month or Week was switched on the calendar itself while this is open.
    public static void ModeChanged(string m)
    {
        if (open == null) return;
        open.look = open.look with { Mode = m };
        for (int i = 0; i < open.modeButtons.Count; i++) open.modeButtons[i].Checked = Modes[i] == m;
    }
    TrackBar? opacity;
    /// Where the calendar sits (Desk 0.31): Position, Date size, Place on screen.
    Prefs.Place place = Prefs.CalendarPlace;
    readonly ComboBox sideBox = new() { DropDownStyle = ComboBoxStyle.DropDownList, Width = 180 };
    readonly ComboBox sizeBox = new() { DropDownStyle = ComboBoxStyle.DropDownList, Width = 180 };
    readonly ComboBox intoBox = new() { DropDownStyle = ComboBoxStyle.DropDownList, Width = 200, Margin = new Padding(18, 0, 0, 8) };
    static readonly string[] Sides = { "centre", "left", "right", "custom" };
    static readonly (int c, int r)[] Sizes = { (0, 0), (1, 1), (2, 1), (3, 1), (1, 2), (2, 2), (3, 2) };
    static readonly string?[] Intos = { null, "move", "link", "none" };
    /// Position and Date size while they change; null puts back what is saved.
    public static Action<Prefs.Place?>? OnPlacePreview;
    /// Place on screen pressed: settings saved and closed, then the frame.
    public static Action? OnPlace;
    /// The calendar was placed by hand while this is open.
    public static void PlaceChanged()
    {
        if (open == null) return;
        open.place = Prefs.CalendarPlace;
        open.SyncPlace();
    }
    /// Recording a shortcut: Desk's own keys pause (true) and come back (false).
    public static Action<bool>? OnRecording;
    /// Whether a combination is free for the Show desktop shortcut.
    public static Func<HotKeys.Combo, bool, bool>? IsFree;

    public static void ShowSetup(bool first, bool isSignedIn, Action onSignIn, Action<Choice> onContinue)
    {
        if (open != null) { open.SetSignedIn(isSignedIn); open.Activate(); return; }
        var c = first ? new Choice(true, true, true, true) : new Choice(Prefs.CalendarOn, Prefs.NotesOn, Prefs.FilesOn, LoginItem.IsOn);
        open = new SetupForm(c, first, onSignIn, onContinue);
        open.SetSignedIn(isSignedIn);
        open.ClearDesktop();
        open.Location = new Point(-32000, -32000);
        open.Show();
        open.PlaceBesideDesktop();
        open.Activate();
        Log.Write($"setup: shown ({(first ? "first run" : "from the menu")})");
    }

    public static void SignedInChanged(bool s) => open?.SetSignedIn(s);

    /// Other programs' windows are minimized while setup is open, so the
    /// whole desktop shows behind it (his ask, 17 Dec).
    void ClearDesktop() => DesktopReveal.Begin("settings");
    void RestoreWindows() => DesktopReveal.End("settings");

    /// Off to the right of the screen, so the calendar and the icons (which
    /// Windows lines up from the left) stay in view while the boxes change.
    void PlaceBesideDesktop()
    {
        var area = Screen.PrimaryScreen!.WorkingArea;
        int x = area.Right - Width - Math.Min(64, Math.Max(16, (area.Width - Width) / 2));
        int y = area.Top + Math.Max(0, (area.Height - Height) / 2);
        Location = new Point(x, y);
    }

    /// The first run says "Set up Desk" and Continue; later (the tray's
    /// Settings..., the calendar's cog) the same switches are Desk's settings.
    static string Title(bool first) => first ? L("Set up Desk") : L("Desk settings");

    SetupForm(Choice c, bool first, Action onSignIn, Action<Choice> onContinue)
    {
        this.onContinue = onContinue;
        Text = Title(first);
        Icon = DeskApp.AppIcon;
        FormBorderStyle = FormBorderStyle.FixedDialog;
        MaximizeBox = false;
        MinimizeBox = false;
        StartPosition = FormStartPosition.Manual;
        AutoSize = true;
        AutoSizeMode = AutoSizeMode.GrowAndShrink;
        Font = SystemFonts.MessageBoxFont ?? Font;
        AutoScaleMode = AutoScaleMode.Dpi;

        var stack = new FlowLayoutPanel { FlowDirection = FlowDirection.TopDown, AutoSize = true, WrapContents = false, Padding = new Padding(20, 16, 20, 16) };
        stack.Controls.Add(new Label { Text = Title(first), AutoSize = true, Font = new Font(Font.FontFamily, 14f, FontStyle.Bold), Margin = new Padding(0, 0, 0, 10) });
        var account = new FlowLayoutPanel { AutoSize = true, WrapContents = false, Margin = new Padding(0, 0, 0, 12) };
        signIn.Click += (_, _) => onSignIn();
        account.Controls.Add(signIn);
        account.Controls.Add(signedIn);
        stack.Controls.Add(account);

        calendar = Row(stack, L("Show calendar on desktop"), L("This month's dates under your desktop icons."), c.Calendar);
        notes = Row(stack, L("Show sticky notes"), L("Notes on the desktop, saved to your account."), c.Notes);
        files = Row(stack, L("Snap files to dates"), L("A file dropped on a date moves into it."), c.Files);
        var intoLabel = new Label { Text = L("A file dropped on a date"), AutoSize = true, ForeColor = SystemColors.GrayText, Margin = new Padding(18, 0, 0, 2) };
        stack.Controls.Add(intoLabel);
        intoBox.Items.AddRange(new object[] { L("Ask each time"), L("Put it in the date"), L("Keep it on the desktop"), L("Don't add it to the calendar") });
        intoBox.SelectedIndex = Math.Max(0, Array.IndexOf(Intos, Prefs.FileIntoChoice));
        intoBox.AccessibleName = L("A file dropped on a date");
        stack.Controls.Add(intoBox);
        calendar.CheckedChanged += (_, _) => OnPreview?.Invoke(calendar.Checked, notes.Checked);
        notes.CheckedChanged += (_, _) => OnPreview?.Invoke(calendar.Checked, notes.Checked);
        login = Row(stack, L("Open at login"), L("Desk starts when you sign in to Windows."), c.Login);
        desktopKeyOn = Row(stack, L("Show desktop shortcut"), L("Moves your windows aside and back again."), c.DesktopKeyOn);
        desktopKey = c.DesktopKey;
        keyButton.Text = HotKeys.Label(desktopKey);
        keyButton.AccessibleName = L("Show desktop shortcut");
        keyButton.Click += (_, _) => RecordPressed(false);
        stack.Controls.Add(keyButton);
        stack.Controls.Add(keyNote);
        keyButton.Visible = c.DesktopKeyOn;
        keyNote.Visible = c.DesktopKeyOn && Prefs.ShowDesktopKeyTaken;
        desktopKeyOn.CheckedChanged += (_, _) =>
        {
            if (!desktopKeyOn.Checked) StopRecording();
            keyButton.Visible = desktopKeyOn.Checked;
            keyNote.Visible = false;
        };
        quickKeyOn = Row(stack, L("Quick add shortcut"), L("Add a to-do or event from any app."), c.QuickKeyOn);
        quickKey = c.QuickKey;
        quickButton.Text = HotKeys.Label(quickKey);
        quickButton.AccessibleName = L("Quick add shortcut");
        quickButton.Click += (_, _) => RecordPressed(true);
        stack.Controls.Add(quickButton);
        stack.Controls.Add(quickNote);
        quickButton.Visible = c.QuickKeyOn;
        quickNote.Visible = c.QuickKeyOn && Prefs.QuickAddKeyTaken;
        quickKeyOn.CheckedChanged += (_, _) =>
        {
            if (!quickKeyOn.Checked) StopRecording();
            quickButton.Visible = quickKeyOn.Checked;
            quickNote.Visible = false;
        };

        LookSection(stack);

        var cont = new Button { Text = first ? L("Continue") : L("Save"), AutoSize = true, Padding = new Padding(14, 3, 14, 3), Anchor = AnchorStyles.Right,
            BackColor = Color.FromArgb(0x2E, 0x7D, 0x32), ForeColor = Color.White, FlatStyle = FlatStyle.Flat };
        cont.FlatAppearance.BorderSize = 0;
        cont.Click += (_, _) => Continue();
        var buttons = new TableLayoutPanel { AutoSize = true, ColumnCount = 2, Width = 380, Margin = new Padding(0, 14, 0, 0) };
        buttons.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
        buttons.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
        buttons.Controls.Add(new Label { AutoSize = true }, 0, 0);
        buttons.Controls.Add(cont, 1, 0);
        stack.Controls.Add(buttons);
        Controls.Add(stack);
        AcceptButton = cont;
    }

    /// "Calendar look" (his picks, 19 Dec): three drawn tiles for the layout,
    /// the opacity slider, Automatic | Light | Dark. Each change shows on the
    /// desktop at once (OnLook); Save keeps it, closing puts it back.
    void LookSection(FlowLayoutPanel stack)
    {
        stack.Controls.Add(new Label { Text = L("Calendar look"), AutoSize = true, Font = new Font(Font, FontStyle.Bold), Margin = new Padding(0, 12, 0, 6) });
        var row = new FlowLayoutPanel { AutoSize = true, WrapContents = false, Margin = new Padding(0, 0, 0, 8) };
        var names = new[] { L("Glass boxes"), L("Thin lines"), L("Minimal") };
        for (int i = 0; i < 3; i++)
        {
            int idx = i;
            var b = new Button
            {
                Text = names[i], Image = TileImage(Layouts[i]), TextImageRelation = TextImageRelation.ImageAboveText,
                Size = new Size(118, 106), Margin = new Padding(0, 0, 13, 0), FlatStyle = FlatStyle.Flat, AccessibleName = names[i],
            };
            b.Click += (_, _) => { look = look with { Layout = Layouts[idx] }; SyncTiles(); OnLook?.Invoke(look); };
            tiles.Add(b);
            row.Controls.Add(b);
        }
        stack.Controls.Add(row);
        SyncTiles();

        var orow = new FlowLayoutPanel { AutoSize = true, WrapContents = false, Margin = new Padding(0, 0, 0, 4) };
        orow.Controls.Add(new Label { Text = L("Opacity"), AutoSize = true, Font = new Font(Font, FontStyle.Bold), Margin = new Padding(0, 8, 12, 0) });
        opacity = new TrackBar { Minimum = 5, Maximum = 100, TickStyle = TickStyle.None, Width = 260, Value = (int)Math.Round(look.Opacity * 100), AccessibleName = L("Opacity") };
        opacity.ValueChanged += (_, _) => { look = look with { Opacity = opacity.Value / 100.0 }; OnLook?.Invoke(look); };
        orow.Controls.Add(opacity);
        stack.Controls.Add(orow);

        var trow = new FlowLayoutPanel { AutoSize = true, WrapContents = false, Margin = new Padding(0, 0, 0, 4) };
        trow.Controls.Add(new Label { Text = L("Appearance"), AutoSize = true, Font = new Font(Font, FontStyle.Bold), Margin = new Padding(0, 6, 12, 0) });
        var tnames = new[] { L("Automatic"), L("Light"), L("Dark") };
        for (int i = 0; i < 3; i++)
        {
            int idx = i;
            var r = new RadioButton { Text = tnames[i], Appearance = Appearance.Button, AutoSize = true, Checked = look.Theme == Themes[i], Padding = new Padding(8, 1, 8, 1), Margin = new Padding(0, 0, 4, 0) };
            r.CheckedChanged += (_, _) => { if (!r.Checked) return; look = look with { Theme = Themes[idx] }; OnLook?.Invoke(look); };
            themeButtons.Add(r);
            trow.Controls.Add(r);
        }
        stack.Controls.Add(trow);

        var vrow = new FlowLayoutPanel { AutoSize = true, WrapContents = false, Margin = new Padding(0, 0, 0, 4) };
        vrow.Controls.Add(new Label { Text = L("View"), AutoSize = true, Font = new Font(Font, FontStyle.Bold), Margin = new Padding(0, 6, 12, 0) });
        var vnames = new[] { L("Month"), L("Week") };
        for (int i = 0; i < 2; i++)
        {
            int idx = i;
            var r = new RadioButton { Text = vnames[i], Appearance = Appearance.Button, AutoSize = true, Checked = look.Mode == Modes[i], Padding = new Padding(8, 1, 8, 1), Margin = new Padding(0, 0, 4, 0) };
            r.CheckedChanged += (_, _) => { if (!r.Checked || look.Mode == Modes[idx]) return; look = look with { Mode = Modes[idx] }; OnLook?.Invoke(look); };
            modeButtons.Add(r);
            vrow.Controls.Add(r);
        }
        stack.Controls.Add(vrow);

        // Where it sits and how big a date is, in the icon grid's slots (Desk 0.31).
        ComboRow(stack, L("Position"), sideBox);
        ComboRow(stack, L("Date size"), sizeBox);
        sideBox.Items.AddRange(new object[] { L("Centre"), L("Left edge"), L("Right edge"), L("Where you put it") });
        sizeBox.Items.Add(L("Automatic"));
        foreach (var (cc, rr) in Sizes.Skip(1)) sizeBox.Items.Add($"{cc} x {rr}");
        SyncPlace();
        sideBox.SelectedIndexChanged += (_, _) => PlacePicked();
        sizeBox.SelectedIndexChanged += (_, _) => PlacePicked();
        var placeButton = new Button { Text = L("Place on screen"), AutoSize = true, Padding = new Padding(8, 2, 8, 2), Margin = new Padding(0, 6, 0, 4) };
        placeButton.Click += (_, _) => { Continue(); OnPlace?.Invoke(); };
        stack.Controls.Add(placeButton);
        stack.Controls.Add(new Label { Text = L("Dates line up with the desktop's icon grid."), AutoSize = true, MaximumSize = new Size(380, 0), ForeColor = SystemColors.GrayText, Margin = new Padding(0, 0, 0, 6) });
    }

    bool syncingPlace;
    void SyncPlace()
    {
        syncingPlace = true;
        // "Where you put it" only once the calendar was placed by hand.
        while (sideBox.Items.Count > 3 && place.Side != "custom") sideBox.Items.RemoveAt(3);
        if (place.Side == "custom" && sideBox.Items.Count == 3) sideBox.Items.Add(L("Where you put it"));
        sideBox.SelectedIndex = Math.Min(sideBox.Items.Count - 1, Math.Max(0, Array.IndexOf(Sides, place.Side)));
        sizeBox.SelectedIndex = Math.Max(0, Array.FindIndex(Sizes, z => z.c == place.Cols && z.r == place.Rows));
        syncingPlace = false;
    }

    void PlacePicked()
    {
        if (syncingPlace) return;
        var z = Sizes[Math.Max(0, sizeBox.SelectedIndex)];
        place = place with { Side = Sides[Math.Max(0, sideBox.SelectedIndex)], Cols = z.c, Rows = z.r };
        OnPlacePreview?.Invoke(place);
    }

    static void ComboRow(FlowLayoutPanel stack, string name, ComboBox box)
    {
        var row = new FlowLayoutPanel { AutoSize = true, WrapContents = false, Margin = new Padding(0, 4, 0, 0) };
        row.Controls.Add(new Label { Text = name, AutoSize = true, Font = new Font(SystemFonts.MessageBoxFont ?? Control.DefaultFont, FontStyle.Bold), Margin = new Padding(0, 6, 12, 0) });
        box.AccessibleName = name;
        row.Controls.Add(box);
        stack.Controls.Add(row);
    }

    void SyncTiles()
    {
        for (int i = 0; i < tiles.Count; i++)
        {
            bool on = look.Layout == Layouts[i];
            tiles[i].FlatAppearance.BorderSize = on ? 2 : 1;
            tiles[i].FlatAppearance.BorderColor = on ? SystemColors.Highlight : SystemColors.ControlDark;
            tiles[i].BackColor = on ? Color.FromArgb(24, SystemColors.Highlight) : SystemColors.Control;
            tiles[i].Font = new Font(Font, on ? FontStyle.Bold : FontStyle.Regular);
        }
    }

    /// A small month over a wallpaper, drawn in the layout's own way.
    static Bitmap TileImage(string layout)
    {
        var bmp = new Bitmap(96, 56);
        using var g = Graphics.FromImage(bmp);
        g.SmoothingMode = System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
        using (var bg = new System.Drawing.Drawing2D.LinearGradientBrush(new Rectangle(0, 0, 96, 56), Color.FromArgb(92, 140, 158), Color.FromArgb(140, 120, 158), 35f))
            g.FillRectangle(bg, 0, 0, 96, 56);
        const int cols = 4, rows = 3; const float pad = 6;
        float cw = (96 - pad * 2) / cols, ch = (56 - pad * 2) / rows;
        var ink = Color.FromArgb(217, 30, 30, 30);
        using var glass = new SolidBrush(Color.FromArgb(158, 255, 255, 255));
        using var num = new SolidBrush(layout == "minimal" ? Color.White : ink);
        using var item = new SolidBrush(layout == "minimal" ? Color.FromArgb(217, 255, 255, 255) : Color.FromArgb(140, 30, 30, 30));
        for (int r = 0; r < rows; r++)
            for (int c = 0; c < cols; c++)
            {
                float x = pad + c * cw, y = pad + r * ch;
                if (layout == "glass") g.FillRectangle(glass, x + 1.2f, y + 1.2f, cw - 2.4f, ch - 2.4f);
                g.FillRectangle(num, x + 3.5f, y + 3, 4, 2.6f);
                if ((r * cols + c) % 3 == 1) g.FillRectangle(item, x + 3.5f, y + 8, cw - 8, 2);
            }
        if (layout == "lines")
        {
            using var pen = new Pen(Color.FromArgb(217, 255, 255, 255), 0.8f);
            for (int c = 0; c <= cols; c++) g.DrawLine(pen, pad + c * cw, pad, pad + c * cw, 56 - pad);
            for (int r = 0; r <= rows; r++) g.DrawLine(pen, pad, pad + r * ch, 96 - pad, pad + r * ch);
        }
        return bmp;
    }

    /// A switch: its name as a check box, a one-line hint under it.
    static CheckBox Row(FlowLayoutPanel stack, string title, string hint, bool on)
    {
        var box = new CheckBox { Text = title, Checked = on, AutoSize = true, Margin = new Padding(0, 4, 0, 0) };
        box.Font = new Font(box.Font, FontStyle.Bold);
        stack.Controls.Add(box);
        stack.Controls.Add(new Label { Text = hint, AutoSize = true, MaximumSize = new Size(380, 0), ForeColor = SystemColors.GrayText, Margin = new Padding(18, 0, 0, 8) });
        return box;
    }

    /// Pressed: the next key press with Ctrl, Alt or Win becomes the
    /// shortcut. Escape (or a press of the button again) keeps the old one.
    void RecordPressed(bool quick)
    {
        var same = recording && recordingQuick == quick;
        StopRecording();
        if (!same) StartRecording(quick);
    }

    void StartRecording(bool quick)
    {
        recording = true;
        recordingQuick = quick;
        (quick ? quickNote : keyNote).Visible = false;
        (quick ? quickButton : keyButton).Text = L("Type the new shortcut");
        OnRecording?.Invoke(true);
    }

    void StopRecording()
    {
        if (!recording) return;
        recording = false;
        OnRecording?.Invoke(false);
        keyButton.Text = HotKeys.Label(desktopKey);
        quickButton.Text = HotKeys.Label(quickKey);
    }

    [System.Runtime.InteropServices.DllImport("user32.dll")] static extern short GetKeyState(int vk);

    protected override bool ProcessCmdKey(ref Message msg, Keys keyData)
    {
        // Escape closes the window as its cross does.
        if (!recording && keyData == Keys.Escape) { Close(); return true; }
        if (!recording) return base.ProcessCmdKey(ref msg, keyData);
        var key = keyData & Keys.KeyCode;
        if (key == Keys.Escape) { StopRecording(); return true; }
        // A modifier by itself: still waiting for the key.
        if (key is Keys.ControlKey or Keys.ShiftKey or Keys.Menu or Keys.LWin or Keys.RWin or Keys.None) return true;
        uint mods = 0;
        if ((keyData & Keys.Control) != 0) mods |= HotKeys.MOD_CONTROL;
        if ((keyData & Keys.Alt) != 0) mods |= HotKeys.MOD_ALT;
        if ((keyData & Keys.Shift) != 0) mods |= HotKeys.MOD_SHIFT;
        if ((GetKeyState(0x5B) & 0x8000) != 0 || (GetKeyState(0x5C) & 0x8000) != 0) mods |= HotKeys.MOD_WIN;
        // Shift alone would take a capital letter from every text box.
        if ((mods & (HotKeys.MOD_CONTROL | HotKeys.MOD_ALT | HotKeys.MOD_WIN)) == 0) { System.Media.SystemSounds.Beep.Play(); return true; }
        var c = new HotKeys.Combo(mods, (uint)key);
        // Not the other one's in this window either, though not saved yet.
        var other = recordingQuick ? desktopKeyOn.Checked && desktopKey == c : quickKeyOn.Checked && quickKey == c;
        if (!other && (IsFree?.Invoke(c, recordingQuick) ?? true)) { if (recordingQuick) quickKey = c; else desktopKey = c; }
        else { (recordingQuick ? quickNote : keyNote).Visible = true; Log.Write($"setup: shortcut {HotKeys.Label(c)} is taken"); }
        StopRecording();
        return true;
    }

    protected override void OnDeactivate(EventArgs e)
    {
        StopRecording();
        base.OnDeactivate(e);
    }

    void SetSignedIn(bool s)
    {
        signIn.Visible = !s;
        signedIn.Visible = s;
    }

    void Continue()
    {
        continued = true;
        Prefs.SetupDone = true;
        Prefs.CalendarLook = look;
        Prefs.CalendarPlace = place;
        OnPlacePreview?.Invoke(null);
        Prefs.FileIntoChoice = Intos[Math.Max(0, intoBox.SelectedIndex)];
        StopRecording();
        var c = new Choice(calendar.Checked, notes.Checked, files.Checked, login.Checked) { DesktopKeyOn = desktopKeyOn.Checked, DesktopKey = desktopKey, QuickKeyOn = quickKeyOn.Checked, QuickKey = quickKey };
        Log.Write($"setup: continue (calendar {c.Calendar}, notes {c.Notes}, snap files {c.Files}, open at login {c.Login}, show desktop key {(c.DesktopKeyOn ? HotKeys.Label(c.DesktopKey) : "off")})");
        Close();
        onContinue(c);
    }

    protected override void OnFormClosed(FormClosedEventArgs e)
    {
        StopRecording();
        if (!continued) { OnRevert?.Invoke(); OnPlacePreview?.Invoke(null); }
        if (!continued && !Prefs.SetupDone) { Prefs.SetupDone = true; Log.Write("setup: closed, settings kept"); }
        RestoreWindows();
        if (open == this) open = null;
        base.OnFormClosed(e);
    }

    /// --selftest: made and thrown away.
    public static void SelfTest()
    {
        using var f = new SetupForm(new Choice(true, true, true, true), true, () => { }, _ => { });
        _ = f.Handle;
    }
}
