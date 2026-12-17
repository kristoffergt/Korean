namespace Desk;

/// The app's own small message at the bottom of the main screen, with one
/// action (Undo), gone after five seconds. As the Mac's Toast.
internal sealed class Toast : Form
{
    static Toast? current;
    Action? action;
    readonly System.Windows.Forms.Timer timer = new() { Interval = 5000 };

    Toast(string message, string actionTitle, Action onAction)
    {
        action = onAction;
        FormBorderStyle = FormBorderStyle.None;
        ShowInTaskbar = false;
        TopMost = true;
        StartPosition = FormStartPosition.Manual;
        BackColor = Color.FromArgb(0x2B, 0x2D, 0x2C);
        ForeColor = Color.White;
        AutoSize = true;
        AutoSizeMode = AutoSizeMode.GrowAndShrink;
        Padding = new Padding(16, 10, 10, 10);
        Font = SystemFonts.MessageBoxFont ?? Font;
        var row = new FlowLayoutPanel { AutoSize = true, WrapContents = false, BackColor = BackColor };
        row.Controls.Add(new Label { Text = message, AutoSize = true, ForeColor = Color.White, Padding = new Padding(0, 7, 12, 0), Font = new Font(Font, FontStyle.Bold) });
        var b = new Button { Text = actionTitle, AutoSize = true, FlatStyle = FlatStyle.Flat, ForeColor = Color.White, BackColor = Color.FromArgb(0x44, 0x47, 0x45) };
        b.FlatAppearance.BorderSize = 0;
        b.Click += (_, _) => { var a = action; action = null; Close(); a?.Invoke(); };
        row.Controls.Add(b);
        Controls.Add(row);
        timer.Tick += (_, _) => Close();
    }

    protected override bool ShowWithoutActivation => true;

    protected override CreateParams CreateParams
    {
        get
        {
            var cp = base.CreateParams;
            cp.ExStyle |= (int)(Native.WS_EX_TOOLWINDOW | Native.WS_EX_NOACTIVATE);
            return cp;
        }
    }

    public static void Show(string message, string actionTitle, Action onAction) => Show(message, actionTitle, onAction, false, 5000);

    /// corner: above the tray at the bottom right (the Set up message);
    /// ms: how long it stays.
    public static void Show(string message, string actionTitle, Action onAction, bool corner, int ms)
    {
        Dismiss();
        var t = new Toast(message, actionTitle, onAction);
        current = t;
        t.timer.Interval = ms;
        t.Location = new Point(-32000, -32000);
        t.Show();
        var area = Screen.PrimaryScreen!.WorkingArea;
        t.Location = corner
            ? new Point(area.Right - t.Width - 16, area.Bottom - t.Height - 16)
            : new Point(area.Left + (area.Width - t.Width) / 2, area.Bottom - t.Height - 40);
        t.timer.Start();
    }

    /// --selftest: made and thrown away.
    public static void SelfTest()
    {
        using var t = new Toast("Desk", "Undo", () => { });
        _ = t.Handle;
    }

    public static void Dismiss()
    {
        current?.Close();
        current = null;
    }

    protected override void OnFormClosed(FormClosedEventArgs e)
    {
        timer.Stop();
        if (current == this) current = null;
        base.OnFormClosed(e);
    }
}
