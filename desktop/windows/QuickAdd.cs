using System.Runtime.InteropServices;
using System.Text.Json.Nodes;
using static Desk.Strings;

namespace Desk;

/// Quick add from anywhere, as the Mac's QuickAdd: one line over whatever
/// program is in front. The calendar page reads it (deskQuickRead, the chat
/// reminders' own reader) and what will be saved shows under it as it is
/// typed. Enter saves, Escape or a click elsewhere closes; the program that
/// was in front gets the keyboard back.
internal sealed class QuickAddForm : Form
{
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr hWnd);
    [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr hWnd, int attr, ref int value, int size);

    static QuickAddForm? open;
    readonly CalendarController calendar;
    readonly Action onSignIn;
    readonly TextBox field = new() { BorderStyle = BorderStyle.None };
    readonly Label line = new() { AutoSize = true, AutoEllipsis = true, UseMnemonic = false, Margin = new Padding(0, 4, 8, 0) };
    readonly Button signIn = new() { Text = L("Sign in"), AutoSize = true, Visible = false, Margin = new Padding(0) };
    readonly FlowLayoutPanel under = new() { AutoSize = true, WrapContents = false, Visible = false, Margin = new Padding(0, 6, 0, 0) };
    IntPtr before;
    int asked;
    bool saving;

    /// The shortcut, or the menu: opens the line, or closes the open one.
    public static void Toggle(CalendarController calendar, Action onSignIn)
    {
        if (open != null) { open.PutAway(true); return; }
        var f = new QuickAddForm(calendar, onSignIn) { before = Native.GetForegroundWindow() };
        open = f;
        var area = Screen.FromPoint(Cursor.Position).WorkingArea;
        f.Location = new Point(area.Left + (area.Width - f.Width) / 2, area.Top + (int)(area.Height * 0.2));
        f.Show();
        f.Activate();
        SetForegroundWindow(f.Handle);
        f.field.Focus();
        f.Read();
    }

    QuickAddForm(CalendarController calendar, Action onSignIn)
    {
        this.calendar = calendar;
        this.onSignIn = onSignIn;
        Text = L("Quick add");
        Icon = DeskApp.AppIcon;
        FormBorderStyle = FormBorderStyle.None;
        ShowInTaskbar = false;
        TopMost = true;
        KeyPreview = true;
        StartPosition = FormStartPosition.Manual;
        AutoSize = true;
        AutoSizeMode = AutoSizeMode.GrowAndShrink;
        BackColor = SystemColors.Window;
        ForeColor = SystemColors.WindowText;
        Font = SystemFonts.MessageBoxFont ?? Font;
        var w = LogicalToDeviceUnits(490);
        field.Width = w;
        field.Margin = new Padding(0);
        field.Font = new Font(Font.FontFamily, 15f);
        field.PlaceholderText = L("To-do or event");
        field.AccessibleName = L("Quick add");
        field.TextChanged += (_, _) => Read();
        line.MaximumSize = new Size(w, 0);
        signIn.Click += (_, _) => { PutAway(false); onSignIn(); };
        under.Controls.Add(line);
        under.Controls.Add(signIn);
        var stack = new FlowLayoutPanel { FlowDirection = FlowDirection.TopDown, AutoSize = true, WrapContents = false, Padding = new Padding(LogicalToDeviceUnits(16), LogicalToDeviceUnits(13), LogicalToDeviceUnits(16), LogicalToDeviceUnits(13)) };
        stack.Controls.Add(field);
        stack.Controls.Add(under);
        Controls.Add(stack);
    }

    protected override CreateParams CreateParams
    {
        get
        {
            var cp = base.CreateParams;
            cp.ExStyle |= (int)Native.WS_EX_TOOLWINDOW;
            cp.ClassStyle |= 0x20000; // CS_DROPSHADOW
            return cp;
        }
    }

    protected override void OnHandleCreated(EventArgs e)
    {
        base.OnHandleCreated(e);
        // Round corners on Windows 11; Windows 10 answers with an error and stays square.
        int round = 2;
        _ = DwmSetWindowAttribute(Handle, 33, ref round, sizeof(int));
    }

    /// back: the program that was in front gets the keyboard again (not after
    /// a click elsewhere, which has already chosen).
    void PutAway(bool back)
    {
        if (open != this) return;
        open = null;
        var to = before;
        Hide();
        if (back && to != IntPtr.Zero && Native.IsWindowVisible(to)) SetForegroundWindow(to);
        BeginInvoke(Close);
    }

    protected override void OnDeactivate(EventArgs e)
    {
        base.OnDeactivate(e);
        if (!saving) PutAway(false);
    }

    protected override void OnFormClosed(FormClosedEventArgs e)
    {
        if (open == this) open = null;
        base.OnFormClosed(e);
    }

    protected override bool ProcessCmdKey(ref Message msg, Keys keyData)
    {
        if (keyData == Keys.Escape) { PutAway(true); return true; }
        if (keyData == Keys.Enter && !signIn.Focused) { Save(); return true; }
        return base.ProcessCmdKey(ref msg, keyData);
    }

    static string Str(JsonNode? o, string k) => (o as JsonObject)?[k] is JsonValue v && v.TryGetValue<string>(out var s) ? s : "";
    static bool Yes(JsonNode? o, string k) => (o as JsonObject)?[k] is JsonValue v && v.TryGetValue<bool>(out var b) && b;

    static Task<JsonNode?> Act(CalendarController calendar, JsonObject a) =>
        calendar.Call("return typeof deskQuickRead === 'function' ? await deskEntryAct(a) : null", new JsonObject { ["a"] = a });

    async void Read()
    {
        var n = ++asked;
        var r = await Act(calendar, new JsonObject { ["action"] = "quickRead", ["text"] = field.Text });
        if (n != asked || saving || IsDisposed || open != this) return;
        if (r == null) { Say("", false); return; }
        if (!Yes(r, "signedIn")) { Say(Str(r, "msg"), false, true); return; }
        if (field.Text.Trim().Length == 0) { Say("", false); return; }
        // "To-do | essay draft | Friday, January 1 | 3:00 PM"; a long title
        // gives way, so the day and time stay in view.
        Say(string.Join(" | ", new[] { Str(r, "kindText"), Short(Str(r, "title"), 40), Str(r, "when") }.Where(x => x.Length > 0)), false);
    }

    static string Short(string s, int n) => s.Length > n ? s[..(n - 1)] + "\u2026" : s;

    void Say(string text, bool error, bool sign = false)
    {
        line.Text = text;
        line.ForeColor = error ? Color.Firebrick : ForeColor;
        signIn.Visible = sign;
        under.Visible = text.Length > 0 || sign;
    }

    async void Save()
    {
        var text = field.Text.Trim();
        if (saving || text.Length == 0) return;
        saving = true;
        asked++;
        var r = await Act(calendar, new JsonObject { ["action"] = "quickAdd", ["text"] = text });
        saving = false;
        if (IsDisposed) return;
        if (Yes(r, "ok"))
        {
            PutAway(ContainsFocus);
            Saved(r!, calendar);
            return;
        }
        var why = Str(r, "reason");
        Log.Write($"quick add: not saved ({(why.Length > 0 ? why : "no answer")})");
        if (why is "empty" or "signedOut") Read(); else Say(L("That could not be saved. Try again."), true);
        // Clicked away while it was saving: it stays, to be tried again.
        Activate();
        field.Focus();
    }

    static void Saved(JsonNode r, CalendarController calendar)
    {
        string id = Str(r, "id"), kind = Str(r, "kind");
        Log.Write($"quick add: saved a {kind}");
        Toast.Show(F("Added \"{0}\"", Short(Str(r, "title"), 40)) + " | " + Str(r, "when"), L("Undo"), async () =>
        {
            var u = await Act(calendar, new JsonObject { ["action"] = "quickUndo", ["kind"] = kind, ["id"] = id });
            if (!Yes(u, "ok")) { Log.Write("quick add: undo failed"); System.Media.SystemSounds.Beep.Play(); }
        });
    }

    /// --selftest: made and thrown away, with a preview and the sign-in.
    public static void SelfTest(CalendarController calendar)
    {
        using var f = new QuickAddForm(calendar, () => { });
        _ = f.Handle;
        f.Say("Desk", false, true);
        f.Say("Desk", true);
    }
}
