namespace Desk;

/// Shows the whole desktop: other programs' windows are minimized while at
/// least one holder wants it (the card that opening Desk shows, the
/// settings window), and the windows minimized here come back when the last
/// holder lets go. As the Mac's DesktopReveal. Desk's own windows stay.
internal static class DesktopReveal
{
    static int holders;
    static readonly List<IntPtr> minimized = new();

    /// The "Show desktop" button, menu item and shortcut (his ask, 18 Dec:
    /// "simply show the desktop on windows"): the shell's own Show desktop,
    /// as Win+D and the taskbar's corner do. The same button or keys bring
    /// the windows back. The holders' count above is left alone.
    public static void UserToggle(string why)
    {
        object? shell = null;
        try
        {
            var t = Type.GetTypeFromProgID("Shell.Application") ?? throw new InvalidOperationException("no Shell.Application");
            shell = Activator.CreateInstance(t);
            t.InvokeMember("ToggleDesktop", System.Reflection.BindingFlags.InvokeMethod, null, shell, null);
            Log.Write($"show desktop ({why})");
        }
        catch (Exception e) { Log.Write($"show desktop ({why}): failed, {e.Message}"); }
        finally { if (shell != null && System.Runtime.InteropServices.Marshal.IsComObject(shell)) System.Runtime.InteropServices.Marshal.FinalReleaseComObject(shell); }
    }

    public static void Begin(string why)
    {
        holders++;
        uint me = (uint)Environment.ProcessId;
        var more = new List<IntPtr>();
        Native.EnumWindows((h, _) =>
        {
            if (!Native.IsWindowVisible(h) || Native.IsIconic(h)) return true;
            Native.GetWindowThreadProcessId(h, out var pid);
            if (pid == me) return true;
            if ((Native.Style(h, Native.GWL_STYLE) & Native.WS_MINIMIZEBOX) == 0) return true;
            if ((Native.Style(h, Native.GWL_EXSTYLE) & Native.WS_EX_TOOLWINDOW) != 0) return true;
            more.Add(h);
            return true;
        }, IntPtr.Zero);
        foreach (var h in more) Native.ShowWindowAsync(h, Native.SW_MINIMIZE);
        minimized.AddRange(more);
        Log.Write($"desktop: {why} minimized {more.Count} windows");
    }

    public static void End(string why)
    {
        if (holders == 0) return;
        if (--holders > 0) return;
        foreach (var h in minimized)
            if (Native.IsWindow(h) && Native.IsIconic(h)) Native.ShowWindowAsync(h, Native.SW_RESTORE);
        Log.Write($"desktop: {why} brought back {minimized.Count} windows");
        minimized.Clear();
    }
}

/// The card above the tray that opening Desk shows (his ask, 17 Dec: "most
/// people wont even know wtf it's doing"): a title, a line under it and up
/// to two buttons. It closes when a button is pressed or another window is
/// clicked, and then calls onClosed.
internal sealed class OpenCard : Form
{
    static OpenCard? current;
    readonly Action? onClosed;

    OpenCard(string title, string? sub, (string text, Action act, bool main)[] buttons, Action? onClosed)
    {
        this.onClosed = onClosed;
        FormBorderStyle = FormBorderStyle.None;
        ShowInTaskbar = false;
        TopMost = true;
        StartPosition = FormStartPosition.Manual;
        BackColor = Color.FromArgb(0x2B, 0x2D, 0x2C);
        ForeColor = Color.White;
        AutoSize = true;
        AutoSizeMode = AutoSizeMode.GrowAndShrink;
        Padding = new Padding(16, 12, 14, 12);
        Font = SystemFonts.MessageBoxFont ?? Font;
        var stack = new FlowLayoutPanel { FlowDirection = FlowDirection.TopDown, AutoSize = true, WrapContents = false, BackColor = BackColor };
        stack.Controls.Add(new Label { Text = title, AutoSize = true, ForeColor = Color.White, Font = new Font(Font, FontStyle.Bold), Margin = new Padding(0, 0, 0, 4) });
        if (sub != null)
            stack.Controls.Add(new Label { Text = sub, AutoSize = true, MaximumSize = new Size(280, 0), ForeColor = Color.FromArgb(0xC8, 0xCC, 0xC9), Margin = new Padding(0, 0, 0, 10) });
        var row = new FlowLayoutPanel { AutoSize = true, WrapContents = false, BackColor = BackColor, Anchor = AnchorStyles.Right, Margin = new Padding(0) };
        foreach (var (text, act, main) in buttons)
        {
            var b = new Button { Text = text, AutoSize = true, FlatStyle = FlatStyle.Flat, ForeColor = Color.White, Padding = new Padding(8, 2, 8, 2),
                BackColor = main ? Color.FromArgb(0x4F, 0x75, 0x63) : Color.FromArgb(0x44, 0x47, 0x45) };
            b.FlatAppearance.BorderSize = 0;
            var a = act;
            b.Click += (_, _) => { a(); Close(); };
            row.Controls.Add(b);
            if (main) AcceptButton = b;
        }
        stack.Controls.Add(row);
        Controls.Add(stack);
    }

    protected override CreateParams CreateParams
    {
        get
        {
            var cp = base.CreateParams;
            cp.ExStyle |= (int)Native.WS_EX_TOOLWINDOW;
            return cp;
        }
    }

    protected override void OnDeactivate(EventArgs e)
    {
        base.OnDeactivate(e);
        if (!IsDisposed) BeginInvoke(new Action(Close));
    }

    protected override void OnFormClosed(FormClosedEventArgs e)
    {
        if (current == this) current = null;
        base.OnFormClosed(e);
        onClosed?.Invoke();
    }

    public static void Show(string title, string? sub, (string, Action, bool)[] buttons, Action? onClosed)
    {
        current?.Close();
        var c = new OpenCard(title, sub, buttons, onClosed);
        current = c;
        c.Location = new Point(-32000, -32000);
        c.Show();
        var area = Screen.PrimaryScreen!.WorkingArea;
        c.Location = new Point(area.Right - c.Width - 16, area.Bottom - c.Height - 16);
        c.Activate();
    }

    /// --selftest: made and thrown away.
    public static void SelfTest()
    {
        using var c = new OpenCard("Desk", "Desk", new (string, Action, bool)[] { ("OK", () => { }, true) }, null);
        _ = c.Handle;
    }
}
