using System.Globalization;
using System.Text.Json.Nodes;
using static Desk.Strings;

namespace Desk;

/// The small window over a date, as the Mac's EntryPanel. Adding: a title,
/// to-do or event, a time if wanted. Editing an entry drawn on the calendar:
/// its title, date and time, Done for a to-do, Delete (with Undo). Enter
/// saves, Escape closes. Saved through the page, which writes it the way
/// the site does.
internal sealed class EntryForm : Form
{
    static EntryForm? open;
    readonly string date;
    readonly JsonObject? entry;
    readonly CalendarController calendar;
    readonly Action onSignIn;
    readonly TextBox title = new() { Width = 268 };
    readonly RadioButton todo = new() { Text = L("To-do"), AutoSize = true, Checked = true };
    readonly RadioButton evt = new() { Text = L("Event"), AutoSize = true };
    readonly DateTimePicker datePicker = new() { Format = DateTimePickerFormat.Short, Width = 160 };
    readonly CheckBox timeBox = new() { Text = L("At a time"), AutoSize = true };
    readonly DateTimePicker timePicker = new() { Format = DateTimePickerFormat.Time, ShowUpDown = true, Width = 110 };
    readonly CheckBox doneBox = new() { Text = L("Done"), AutoSize = true };
    readonly Label message = new() { AutoSize = true, MaximumSize = new Size(268, 0), ForeColor = Color.Firebrick, Visible = false };
    readonly Button save = new() { Text = L("Save"), AutoSize = true };

    bool Editing => entry != null;
    bool Editable => entry?["editable"] is JsonValue v && v.TryGetValue<bool>(out var b) ? b : true;
    bool IsTodo => Str(entry, "kind") == "todo";
    bool Repeating => entry?["repeating"] is JsonValue v && v.TryGetValue<bool>(out var b) && b;

    static string Str(JsonObject? o, string k) => o?[k] is JsonValue v && v.TryGetValue<string>(out var s) ? s : "";

    public static void Show(string date, JsonObject? entry, Point at, CalendarController calendar, Action onSignIn)
    {
        open?.Close();
        var f = new EntryForm(date, entry, calendar, onSignIn);
        open = f;
        f.Present(at);
    }

    EntryForm(string date, JsonObject? entry, CalendarController calendar, Action onSignIn)
    {
        this.date = date;
        this.entry = entry;
        this.calendar = calendar;
        this.onSignIn = onSignIn;
        var headDate = Editing && Str(entry, "date").Length > 0 ? Str(entry, "date") : date;
        Text = DateTitle(headDate);
        Icon = DeskApp.AppIcon;
        FormBorderStyle = FormBorderStyle.FixedDialog;
        MaximizeBox = false;
        MinimizeBox = false;
        ShowInTaskbar = false;
        TopMost = true;
        StartPosition = FormStartPosition.Manual;
        AutoSize = true;
        AutoSizeMode = AutoSizeMode.GrowAndShrink;
        KeyPreview = true;
        Font = SystemFonts.MessageBoxFont ?? Font;

        var heading = new Label { Text = DateTitle(headDate), AutoSize = true, Font = new Font(Font.FontFamily, 11f, FontStyle.Bold) };
        title.PlaceholderText = L("Title");
        title.Text = Str(entry, "title");
        datePicker.Value = DateTime.TryParseExact(headDate, "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.None, out var d) ? d : DateTime.Today;
        var hm = Str(entry, "time").Split(':');
        var hasTime = hm.Length == 2 && int.TryParse(hm[0], out var hh) && int.TryParse(hm[1], out var mm);
        timePicker.Value = DateTime.Today.AddHours(hasTime ? int.Parse(hm[0], CultureInfo.InvariantCulture) : 9).AddMinutes(hasTime ? int.Parse(hm[1], CultureInfo.InvariantCulture) : 0);
        timeBox.Checked = hasTime;
        timePicker.Enabled = hasTime;
        timeBox.CheckedChanged += (_, _) => timePicker.Enabled = timeBox.Checked;
        doneBox.Checked = entry?["done"] is JsonValue dv && dv.TryGetValue<bool>(out var done) && done;

        var stack = new FlowLayoutPanel { FlowDirection = FlowDirection.TopDown, AutoSize = true, WrapContents = false, Padding = new Padding(14, 12, 14, 12) };
        stack.Controls.Add(heading);
        stack.Controls.Add(title);
        if (!Editing)
        {
            var kinds = new FlowLayoutPanel { AutoSize = true, WrapContents = false, Margin = new Padding(0, 6, 0, 0) };
            kinds.Controls.Add(todo);
            kinds.Controls.Add(evt);
            stack.Controls.Add(kinds);
        }
        // The date moves only on a one-off entry (a repeating event's dates
        // come from its pattern).
        if (Editing && !(Repeating && !IsTodo))
        {
            var row = new FlowLayoutPanel { AutoSize = true, WrapContents = false, Margin = new Padding(0, 6, 0, 0) };
            row.Controls.Add(new Label { Text = L("Date"), AutoSize = true, Padding = new Padding(0, 6, 6, 0) });
            row.Controls.Add(datePicker);
            stack.Controls.Add(row);
        }
        var timeRow = new FlowLayoutPanel { AutoSize = true, WrapContents = false, Margin = new Padding(0, 6, 0, 0) };
        timeBox.Padding = new Padding(0, 3, 6, 0);
        timeRow.Controls.Add(timeBox);
        timeRow.Controls.Add(timePicker);
        stack.Controls.Add(timeRow);
        if (Editing && IsTodo) stack.Controls.Add(doneBox);
        if (Editing && !Editable)
        {
            message.Text = L("Change this one on the site.");
            message.ForeColor = SystemColors.GrayText;
            message.Visible = true;
            foreach (Control c in new Control[] { title, datePicker, timeBox, timePicker, doneBox }) c.Enabled = false;
        }
        stack.Controls.Add(message);

        var buttons = new TableLayoutPanel { AutoSize = true, ColumnCount = 4, Width = 268, Margin = new Padding(0, 10, 0, 0) };
        buttons.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
        buttons.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
        buttons.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
        buttons.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
        var cancel = new Button { Text = Editable ? L("Cancel") : L("Close"), AutoSize = true };
        cancel.Click += (_, _) => Close();
        if (Editable) cancel.ForeColor = Color.Firebrick;
        // Delete: one entry goes at once, with Undo. A repeating event is
        // deleted on the site, which asks this one or all.
        if (Editing && Editable && !(Repeating && !IsTodo))
        {
            var del = new Button { Text = L("Delete"), AutoSize = true, BackColor = Color.FromArgb(0xC6, 0x28, 0x28), ForeColor = Color.White, FlatStyle = FlatStyle.Flat };
            del.FlatAppearance.BorderSize = 0;
            del.Click += (_, _) => DeletePressed();
            buttons.Controls.Add(del, 0, 0);
        }
        if (Editable)
        {
            save.BackColor = Color.FromArgb(0x2E, 0x7D, 0x32);
            save.ForeColor = Color.White;
            save.FlatStyle = FlatStyle.Flat;
            save.FlatAppearance.BorderSize = 0;
            save.Click += (_, _) => SavePressed();
            buttons.Controls.Add(cancel, 2, 0);
            buttons.Controls.Add(save, 3, 0);
            AcceptButton = save;
        }
        else
        {
            var site = new Button { Text = L("Open the site"), AutoSize = true };
            site.Click += (_, _) => { Close(); onSignIn(); };
            buttons.Controls.Add(site, 2, 0);
            buttons.Controls.Add(cancel, 3, 0);
        }
        CancelButton = cancel;
        stack.Controls.Add(buttons);
        Controls.Add(stack);
    }

    /// --selftest: both kinds of the window, made and thrown away.
    public static void SelfTest(CalendarController calendar)
    {
        using (var add = new EntryForm("2026-12-15", null, calendar, () => { })) _ = add.Handle;
        var e = new JsonObject { ["kind"] = "todo", ["id"] = "x", ["title"] = "Desk", ["date"] = "2026-12-15", ["time"] = "09:30", ["done"] = false, ["editable"] = true };
        using (var edit = new EntryForm("2026-12-15", e, calendar, () => { })) _ = edit.Handle;
    }

    static string DateTitle(string key) =>
        DateTime.TryParseExact(key, "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.None, out var d)
            ? d.ToString(CultureInfo.CurrentCulture.TwoLetterISOLanguageName == "ko" ? "M월 d일 dddd" : "dddd d MMMM", CultureInfo.CurrentCulture)
            : key;

    void Present(Point p)
    {
        Location = new Point(-32000, -32000);
        Show();
        var area = Screen.FromPoint(p).WorkingArea;
        var x = Math.Min(Math.Max(p.X + 8, area.Left + 8), area.Right - Width - 8);
        var y = Math.Min(Math.Max(p.Y + 8, area.Top + 8), area.Bottom - Height - 8);
        Location = new Point(x, y);
        Activate();
        if (Editable) { title.Focus(); title.SelectAll(); }
    }

    protected override void OnFormClosed(FormClosedEventArgs e)
    {
        if (open == this) open = null;
        base.OnFormClosed(e);
    }

    void Fail(JsonNode? r)
    {
        save.Enabled = true;
        message.Visible = true;
        message.ForeColor = Color.Firebrick;
        var reason = r?["reason"] is JsonValue v && v.TryGetValue<string>(out var s) ? s : "no answer from the page";
        if (reason == "signedOut") { message.Text = L("Sign in from the taskbar first."); onSignIn(); }
        else message.Text = L("That could not be saved. Try again.");
        Log.Write($"entry: not saved ({reason})");
    }

    static bool Ok(JsonNode? r) => r?["ok"] is JsonValue v && v.TryGetValue<bool>(out var b) && b;

    async void SavePressed()
    {
        if (!Editable) { Close(); return; }
        var t = title.Text.Trim();
        if (t.Length == 0) { title.Focus(); return; }
        var time = timeBox.Checked ? timePicker.Value.ToString("HH:mm", CultureInfo.InvariantCulture) : "";
        save.Enabled = false;
        if (entry != null)
        {
            var day = datePicker.Value.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);
            var e = new JsonObject { ["kind"] = Str(entry, "kind").Length > 0 ? Str(entry, "kind") : "event", ["id"] = Str(entry, "id"), ["title"] = t, ["date"] = day, ["time"] = time };
            if (IsTodo) e["done"] = doneBox.Checked;
            var r = await calendar.Call("return typeof deskEntrySave === 'function' ? await deskEntrySave(e) : {ok:false, reason:'old'}", new JsonObject { ["e"] = e });
            if (Ok(r)) { Log.Write($"entry: saved {e["kind"]} {e["id"]} on {day}"); Close(); } else Fail(r);
            return;
        }
        var add = new JsonObject { ["date"] = date, ["title"] = t, ["kind"] = evt.Checked ? "event" : "todo", ["time"] = time };
        var res = await calendar.Call("return typeof deskAdd === 'function' ? await deskAdd(e) : {ok:false, reason:'old'}", new JsonObject { ["e"] = add });
        if (Ok(res)) { Log.Write($"entry: added {add["kind"]} on {date}"); Close(); } else Fail(res);
    }

    async void DeletePressed()
    {
        if (entry == null) return;
        var name = Str(entry, "title");
        var e = new JsonObject { ["kind"] = Str(entry, "kind").Length > 0 ? Str(entry, "kind") : "event", ["id"] = Str(entry, "id") };
        var cal = calendar;
        var r = await cal.Call("return typeof deskEntryDelete === 'function' ? deskEntryDelete(e) : {ok:false, reason:'old'}", new JsonObject { ["e"] = e });
        if (!Ok(r)) { Fail(r); return; }
        Log.Write($"entry: deleted {e["kind"]} {e["id"]} (Undo for 5 s)");
        Close();
        var shown = name.Length > 40 ? name[..39] + "…" : name;
        Toast.Show(F("Deleted \"{0}\"", shown), L("Undo"), async () =>
        {
            await cal.Call("return typeof deskEntryUndo === 'function' ? deskEntryUndo() : false");
            Log.Write("entry: delete undone");
        });
    }
}
