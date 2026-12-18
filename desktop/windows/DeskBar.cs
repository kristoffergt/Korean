using static Desk.Native;
using static Desk.Strings;

namespace Desk;

/// The calendar's three buttons (Settings, Widgets, New sticky note) as a
/// small bar at the top middle of the desktop while the calendar is off (his
/// ask, 18 Dec: "can the other things, like settings, sticky notes, etc.
/// still show up? Maybe in the top middle?"). Owned by the desktop and kept
/// at the bottom of the windows like the calendar's click spots: over the
/// icons, under every program. A press goes to the calendar buttons' handler.
internal sealed class DeskBarForm : Form
{
    public Action<string, Control, Rectangle>? Pressed;

    public DeskBarForm()
    {
        FormBorderStyle = FormBorderStyle.None;
        ShowInTaskbar = false;
        StartPosition = FormStartPosition.Manual;
        BackColor = Color.FromArgb(0xF4, 0xF5, 0xF3);
        Padding = new Padding(6, 4, 6, 4);
        AutoSize = true;
        AutoSizeMode = AutoSizeMode.GrowAndShrink;
        Text = "Desk";
        var row = new FlowLayoutPanel { AutoSize = true, WrapContents = false, BackColor = BackColor, Margin = new Padding(0) };
        var tips = new ToolTip();
        foreach (var (id, icon, label) in new[] { ("settings", "gear", L("Settings")), ("widgets", "widgets", L("Widgets")), ("note", "noteAdd", L("New sticky note")), ("desktop", "desktop", L("Show desktop")) })
        {
            var b = new Button { Image = MenuLook.Icon(icon), Width = 34, Height = 30, FlatStyle = FlatStyle.Flat, BackColor = BackColor, Margin = new Padding(2), AccessibleName = label, TabStop = false };
            b.FlatAppearance.BorderSize = 0;
            b.FlatAppearance.MouseOverBackColor = Color.FromArgb(0xE2, 0xE8, 0xE4);
            tips.SetToolTip(b, label);
            var bid = id;
            b.Click += (_, _) => Pressed?.Invoke(bid, this, RectangleToClient(b.RectangleToScreen(b.ClientRectangle)));
            row.Controls.Add(b);
            if (id == "desktop") desktopButton = b;
        }
        Controls.Add(row);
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

    protected override void OnHandleCreated(EventArgs e)
    {
        base.OnHandleCreated(e);
        // Rounded corners on Windows 11 (DWMWA_WINDOW_CORNER_PREFERENCE = 33, round = 2).
        try { int round = 2; DwmSetWindowAttribute(Handle, 33, ref round, sizeof(int)); } catch { }
    }

    [System.Runtime.InteropServices.DllImport("dwmapi.dll")]
    static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int value, int size);

    Button? desktopButton;

    /// Show desktop is on: its button sits on the site's "on" green, as pressed.
    public void SetDesktopShown(bool on)
    {
        if (desktopButton == null) return;
        desktopButton.BackColor = on ? Color.FromArgb(0xC9, 0xDD, 0xD2) : BackColor;
        desktopButton.AccessibleDescription = on ? "on" : null;
    }

    /// Shown while the calendar is not, unless everything is hidden.
    public void Sync(bool calendarShown)
    {
        if (calendarShown || Prefs.AllHidden) { if (Visible) Hide(); return; }
        if (!IsHandleCreated) CreateHandle();
        SetWindowLongPtr(Handle, -8 /* GWLP_HWNDPARENT */, FindWindow("Progman", null));
        if (!Visible) Show();
        var area = Screen.PrimaryScreen!.WorkingArea;
        var r = new Rectangle(area.Left + (area.Width - Width) / 2, area.Top + 10, Width, Height);
        SetWindowPos(Handle, HWND_BOTTOM, r.X, r.Y, r.Width, r.Height, SWP_NOACTIVATE | SWP_SHOWWINDOW);
    }

    protected override void WndProc(ref Message m)
    {
        const int WM_WINDOWPOSCHANGING = 0x0046, WM_MOUSEACTIVATE = 0x0021, MA_NOACTIVATE = 3;
        if (m.Msg == WM_MOUSEACTIVATE) { m.Result = new IntPtr(MA_NOACTIVATE); return; }
        if (m.Msg == WM_WINDOWPOSCHANGING)
        {
            var wp = System.Runtime.InteropServices.Marshal.PtrToStructure<WINDOWPOS>(m.LParam);
            wp.hwndInsertAfter = HWND_BOTTOM;
            wp.flags &= ~SWP_NOZORDER;
            System.Runtime.InteropServices.Marshal.StructureToPtr(wp, m.LParam, false);
        }
        base.WndProc(ref m);
    }

    [System.Runtime.InteropServices.StructLayout(System.Runtime.InteropServices.LayoutKind.Sequential)]
    struct WINDOWPOS { public IntPtr hwnd, hwndInsertAfter; public int x, y, cx, cy; public uint flags; }

    /// --selftest: made and thrown away.
    public static void SelfTest()
    {
        using var f = new DeskBarForm();
        _ = f.Handle;
    }
}
