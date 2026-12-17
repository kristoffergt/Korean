using static Desk.Strings;

namespace Desk;

/// The first-run window, as the Mac's SetupPanel: sign in, and the switches
/// with the recommended ones on. Shown once, the first time Desk opens;
/// "Settings..." in the tray menu brings it back. Continue (Enter) applies the
/// switches; closing keeps the settings as they are. Windows asks for no
/// permission here, so nothing waits on one.
internal sealed class SetupForm : Form
{
    public sealed record Choice(bool Calendar, bool Notes, bool Files, bool Login);

    static SetupForm? open;
    readonly Button signIn = new() { Text = L("Sign in"), AutoSize = true, Padding = new Padding(8, 2, 8, 2) };
    readonly Label signedIn = new() { Text = L("Signed in"), AutoSize = true, ForeColor = Color.FromArgb(0x2E, 0x7D, 0x32), Padding = new Padding(0, 6, 0, 0) };
    readonly CheckBox calendar, notes, files, login;
    readonly Action<Choice> onContinue;
    bool continued;

    public static bool IsOpen => open != null;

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
    /// whole desktop shows behind it (his ask, 17 Dec); each one minimized
    /// here comes back when the window closes. Desk's own windows stay.
    readonly List<IntPtr> minimized = new();
    void ClearDesktop()
    {
        uint me = (uint)Environment.ProcessId;
        Native.EnumWindows((h, _) =>
        {
            if (!Native.IsWindowVisible(h) || Native.IsIconic(h)) return true;
            Native.GetWindowThreadProcessId(h, out var pid);
            if (pid == me) return true;
            if ((Native.Style(h, Native.GWL_STYLE) & Native.WS_MINIMIZEBOX) == 0) return true;
            if ((Native.Style(h, Native.GWL_EXSTYLE) & Native.WS_EX_TOOLWINDOW) != 0) return true;
            minimized.Add(h);
            return true;
        }, IntPtr.Zero);
        foreach (var h in minimized) Native.ShowWindowAsync(h, Native.SW_MINIMIZE);
        Log.Write($"setup: minimized {minimized.Count} windows to show the desktop");
    }

    void RestoreWindows()
    {
        foreach (var h in minimized)
            if (Native.IsWindow(h) && Native.IsIconic(h)) Native.ShowWindowAsync(h, Native.SW_RESTORE);
        minimized.Clear();
    }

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
        login = Row(stack, L("Open at login"), L("Desk starts when you sign in to Windows."), c.Login);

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

    void SetSignedIn(bool s)
    {
        signIn.Visible = !s;
        signedIn.Visible = s;
    }

    void Continue()
    {
        continued = true;
        Prefs.SetupDone = true;
        var c = new Choice(calendar.Checked, notes.Checked, files.Checked, login.Checked);
        Log.Write($"setup: continue (calendar {c.Calendar}, notes {c.Notes}, snap files {c.Files}, open at login {c.Login})");
        Close();
        onContinue(c);
    }

    protected override void OnFormClosed(FormClosedEventArgs e)
    {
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
