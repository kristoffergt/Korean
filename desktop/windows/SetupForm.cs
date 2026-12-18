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
    }

    static SetupForm? open;
    readonly Button signIn = new() { Text = L("Sign in"), AutoSize = true, Padding = new Padding(8, 2, 8, 2) };
    readonly Label signedIn = new() { Text = L("Signed in"), AutoSize = true, ForeColor = Color.FromArgb(0x2E, 0x7D, 0x32), Padding = new Padding(0, 6, 0, 0) };
    readonly CheckBox calendar, notes, files, login, desktopKeyOn;
    /// The Show desktop shortcut: a box, and a button that shows the keys
    /// and records new ones when pressed.
    readonly Button keyButton = new() { AutoSize = true, Padding = new Padding(8, 2, 8, 2), Margin = new Padding(18, 0, 8, 4) };
    readonly Label keyNote = new() { Text = L("This shortcut is taken. Try another."), AutoSize = true, MaximumSize = new Size(362, 0), ForeColor = Color.FromArgb(0xC6, 0x28, 0x28), Margin = new Padding(18, 0, 0, 4) };
    HotKeys.Combo desktopKey;
    bool recording;
    readonly Action<Choice> onContinue;
    bool continued;

    public static bool IsOpen => open != null;
    /// Live preview of the calendar and notes boxes; closing without Save
    /// puts back what was there.
    public static Action<bool, bool>? OnPreview;
    public static Action? OnRevert;
    /// Recording a shortcut: Desk's own keys pause (true) and come back (false).
    public static Action<bool>? OnRecording;
    /// Whether a combination is free for the Show desktop shortcut.
    public static Func<HotKeys.Combo, bool>? IsFree;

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
        calendar.CheckedChanged += (_, _) => OnPreview?.Invoke(calendar.Checked, notes.Checked);
        notes.CheckedChanged += (_, _) => OnPreview?.Invoke(calendar.Checked, notes.Checked);
        login = Row(stack, L("Open at login"), L("Desk starts when you sign in to Windows."), c.Login);
        desktopKeyOn = Row(stack, L("Show desktop shortcut"), L("Moves your windows aside and back again."), c.DesktopKeyOn);
        desktopKey = c.DesktopKey;
        keyButton.Text = HotKeys.Label(desktopKey);
        keyButton.AccessibleName = L("Show desktop shortcut");
        keyButton.Click += (_, _) => { if (recording) StopRecording(); else StartRecording(); };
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
    void StartRecording()
    {
        recording = true;
        keyNote.Visible = false;
        keyButton.Text = L("Type the new shortcut");
        OnRecording?.Invoke(true);
    }

    void StopRecording()
    {
        if (!recording) return;
        recording = false;
        OnRecording?.Invoke(false);
        keyButton.Text = HotKeys.Label(desktopKey);
    }

    [System.Runtime.InteropServices.DllImport("user32.dll")] static extern short GetKeyState(int vk);

    protected override bool ProcessCmdKey(ref Message msg, Keys keyData)
    {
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
        if (IsFree?.Invoke(c) ?? true) desktopKey = c;
        else { keyNote.Visible = true; Log.Write($"setup: shortcut {HotKeys.Label(c)} is taken"); }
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
        StopRecording();
        var c = new Choice(calendar.Checked, notes.Checked, files.Checked, login.Checked) { DesktopKeyOn = desktopKeyOn.Checked, DesktopKey = desktopKey };
        Log.Write($"setup: continue (calendar {c.Calendar}, notes {c.Notes}, snap files {c.Files}, open at login {c.Login}, show desktop key {(c.DesktopKeyOn ? HotKeys.Label(c.DesktopKey) : "off")})");
        Close();
        onContinue(c);
    }

    protected override void OnFormClosed(FormClosedEventArgs e)
    {
        StopRecording();
        if (!continued) OnRevert?.Invoke();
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
