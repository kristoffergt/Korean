using System.Text.Json.Nodes;
using static Desk.Strings;

namespace Desk;

/// The window over a date, drawn by the site itself (index.html?desk=entry),
/// as the Mac's EntryWeb.swift: add a to-do or an event, edit one (click or
/// double-click an entry on the calendar), or a day's list (a date's count
/// or its "+3"), where a to-do ticks off and any row opens. The page holds
/// no session and no data: what to show comes from the calendar page, and
/// every read or write it asks for ("entryAct") goes to the calendar page's
/// deskEntryAct, whose answer goes back as "entryResult". Made on first use
/// and kept. A site too old to draw it (no "entryReady") leaves the plain
/// EntryForm in its place.
internal sealed class EntryWebForm : Form
{
    static EntryWebForm? shared;
    readonly DeskWeb web = new();
    readonly CalendarController calendar;
    readonly Action onSignIn;
    bool ready, unsupported, waitingSize;
    (JsonObject payload, Point at, Action fallback)? pending;
    Point anchor;
    const int W = 360;

    EntryWebForm(CalendarController calendar, Action onSignIn)
    {
        this.calendar = calendar;
        this.onSignIn = onSignIn;
        Text = "Desk";
        Icon = DeskApp.AppIcon;
        FormBorderStyle = FormBorderStyle.FixedToolWindow;
        ControlBox = false;
        ShowInTaskbar = false;
        TopMost = true;
        StartPosition = FormStartPosition.Manual;
        ClientSize = new Size(W, 300);
        web.View.Dock = DockStyle.Fill;
        Controls.Add(web.View);
        web.Message += OnMessage;
        // The page's ✕ closes it; the window is kept for the next time.
        FormClosing += (_, e) => { if (e.CloseReason == CloseReason.UserClosing) { e.Cancel = true; Hide(); } };
        Location = new Point(-32000, -32000);
        _ = Start();
    }

    async Task Start()
    {
        try
        {
            await web.InitAsync(false);
            web.View.CoreWebView2.NavigationCompleted += (_, _) =>
            {
                // A page that cannot draw the window never says entryReady.
                var t = new System.Windows.Forms.Timer { Interval = 6000 };
                t.Tick += (_, _) =>
                {
                    t.Dispose();
                    if (ready) return;
                    unsupported = true;
                    Log.Write("entry window: this site has no entry window, the plain one instead");
                    if (pending is { } p) { pending = null; p.fallback(); }
                };
                t.Start();
            };
            var lang = Strings.Lang;
            web.Navigate(new Uri(Prefs.BaseUrl, $"index.html?desk=entry&lang={Uri.EscapeDataString(lang)}"));
        }
        catch (Exception e)
        {
            Log.Write("entry window: " + e.Message);
            unsupported = true;
            if (pending is { } p) { pending = null; p.fallback(); }
        }
    }

    /// Shows `payload` ({mode: add|edit|day, date, entry, items, signedIn})
    /// near the screen point; `fallback` runs when the site cannot draw it.
    public static void Open(JsonObject payload, Point at, CalendarController calendar, Action onSignIn, Action fallback)
    {
        shared ??= new EntryWebForm(calendar, onSignIn);
        shared.OpenHere(payload, at, fallback);
    }

    void OpenHere(JsonObject payload, Point at, Action fallback)
    {
        if (unsupported) { fallback(); return; }
        if (!ready)
        {
            pending = (payload, at, fallback);
            var t = new System.Windows.Forms.Timer { Interval = 10000 };
            t.Tick += (_, _) =>
            {
                t.Dispose();
                if (ready || pending is not { } p) return;
                pending = null;
                Log.Write("entry window: the site did not answer, the plain window instead");
                p.fallback();
            };
            t.Start();
            return;
        }
        anchor = at;
        waitingSize = true;
        web.Send("entryOpen", payload);
        Log.Write($"entry window: {payload["mode"]} {payload["date"]}");
        var w = new System.Windows.Forms.Timer { Interval = 600 };
        w.Tick += (_, _) => { w.Dispose(); if (waitingSize) { waitingSize = false; Present(); } };
        w.Start();
    }

    void Present()
    {
        var area = Screen.FromPoint(anchor).WorkingArea;
        var x = Math.Min(Math.Max(anchor.X + 8, area.Left + 8), area.Right - Width - 8);
        var y = Math.Min(Math.Max(anchor.Y + 8, area.Top + 8), area.Bottom - Height - 8);
        Location = new Point(x, y);
        if (!Visible) Show();
        Activate();
        web.View.Focus();
    }

    void Fit(double h)
    {
        var scale = DeviceDpi / 96.0;
        var height = (int)Math.Round(Math.Min(Math.Max(h, 80), 640) * scale);
        ClientSize = new Size((int)Math.Round(W * scale), height);
    }

    async void OnMessage(string type, JsonObject data)
    {
        switch (type)
        {
            case "entryReady":
                ready = true;
                if (pending is { } p) { pending = null; OpenHere(p.payload, p.at, p.fallback); }
                break;
            case "entrySize":
                if (data["h"] is JsonValue hv && hv.TryGetValue<double>(out var h))
                {
                    Fit(h);
                    if (waitingSize) { waitingSize = false; Present(); }
                }
                break;
            case "entryAct":
                {
                    var req = data["req"]?.DeepClone();
                    var a = data["a"] as JsonObject ?? new JsonObject();
                    var act = a["action"]?.GetValue<string>() ?? "";
                    // A file linked to a date (Desk 0.20): opened, named or
                    // taken off here, from Desk's own record of the links.
                    if (act.StartsWith("file"))
                    {
                        var fr = FileDates.Shared == null ? new JsonObject { ["ok"] = false } : await FileDates.Shared.Act(a);
                        web.Send("entryResult", new JsonObject { ["req"] = req, ["r"] = fr.DeepClone() });
                        if (act == "fileRemove" && fr["ok"]?.GetValue<bool>() == true && !(a["key"]?.GetValue<string>() ?? "").StartsWith("s:"))
                        {
                            var nm = fr["title"]?.GetValue<string>() ?? "";
                            var sh = nm.Length > 40 ? nm[..39] + "\u2026" : nm;
                            Toast.Show(F("Removed \"{0}\" from this day", sh), L("Undo"), async () =>
                            {
                                if (FileDates.Shared != null) await FileDates.Shared.UndoRemove();
                                web.Send("entryRefresh", new JsonObject());
                            });
                        }
                        break;
                    }
                    var r = await calendar.Call("return typeof deskEntryAct === 'function' ? await deskEntryAct(a) : null", new JsonObject { ["a"] = a.DeepClone() });
                    web.Send("entryResult", new JsonObject { ["req"] = req, ["r"] = r?.DeepClone() });
                    var what = a["action"]?.GetValue<string>() ?? "";
                    if (what != "day" && what != "info") Log.Write("entry window: " + what);
                    break;
                }
            case "entryClose":
                Hide();
                break;
            case "entrySite":
                Hide();
                onSignIn();
                break;
            case "entryDeleted":
                {
                    var name = data["title"]?.GetValue<string>() ?? "";
                    var shown = name.Length > 40 ? name[..39] + "\u2026" : name;
                    var cal = calendar;
                    Toast.Show(F("Deleted \"{0}\"", shown), L("Undo"), async () =>
                    {
                        await cal.Call("return typeof deskEntryUndo === 'function' ? deskEntryUndo() : false");
                        web.Send("entryRefresh", new JsonObject());
                        Log.Write("entry window: delete undone");
                    });
                    break;
                }
        }
    }

    /// --selftest: the window made and thrown away (no page).
    public static void SelfTest()
    {
        using var f = new Form { FormBorderStyle = FormBorderStyle.FixedToolWindow, ControlBox = false, ShowInTaskbar = false };
        _ = f.Handle;
    }
}
