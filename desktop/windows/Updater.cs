using System.Diagnostics;
using System.Net.Http;
using System.Reflection;
using System.Security.Cryptography;
using System.Text.Json.Nodes;
using static Desk.Strings;

namespace Desk;

/// Updates without a new download from the site. The release desk-latest
/// carries desk-windows.json ({ version, sha256, url }) beside Desk-Windows.exe
/// (written by .github/workflows/desk.yml). Desk reads it 20 seconds after it
/// starts, then once a day, and from "Check for updates..." in the menu. A
/// newer version is downloaded to %LOCALAPPDATA%\Desk\update\, checked against
/// its sha256 and, once nobody has used the PC for five minutes, installed (Desk
/// 0.37; with "Install updates automatically" off, or after a check from the
/// menu, it is offered in a small window first). Installing renames the
/// running Desk.exe to Desk.old.exe (Windows allows that for a running exe),
/// moves the new one into its place, starts it and quits; the new one waits
/// for the old one to end, then deletes Desk.old.exe. The exe keeps its path,
/// so the Open at login value stays right. When Desk's folder cannot be
/// written, the window opens the download page instead.
/// "updateFeedURL" in settings.json points Desk at another feed (testing).
internal sealed class Updater
{
    public const string FeedUrl = "https://github.com/kristoffergt/Korean/releases/download/desk-latest/desk-windows.json";
    public const string PageUrl = "https://github.com/kristoffergt/Korean/releases/tag/desk-latest";
    const string OldName = "Desk.old.exe";

    public sealed record Release(Version Version, string Sha256, Uri Url);

    static readonly string Folder = Path.Combine(Prefs.Folder, "update");
    readonly System.Windows.Forms.Timer timer = new();
    readonly Action quit;
    bool busy;
    /// Something of Desk's is open that a restart would close.
    public Func<bool> Busy = () => false;
    readonly System.Windows.Forms.Timer idleTimer = new() { Interval = 30_000 };
    (string File, Release Rel)? waiting;

    /// "Install updates automatically" (Desk 0.37): on unless switched off.
    public static bool Automatic
    {
        get => !Prefs.Flag("updatesAsk");
        set { Prefs.SetFlag("updatesAsk", !value); Log.Write($"updates: install by themselves {(value ? "on" : "off")}"); }
    }

    [System.Runtime.InteropServices.StructLayout(System.Runtime.InteropServices.LayoutKind.Sequential)]
    struct LastInput { public uint Size, Time; }
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    static extern bool GetLastInputInfo(ref LastInput i);

    /// Seconds since the last key, click or move on this PC.
    static double IdleSeconds()
    {
        var i = new LastInput { Size = 8 };
        return GetLastInputInfo(ref i) ? unchecked((uint)Environment.TickCount - i.Time) / 1000.0 : 0;
    }
    Form? prompt;

    public Updater(Action quit)
    {
        this.quit = quit;
        idleTimer.Tick += (_, _) =>
        {
            if (waiting is not { } w || !Automatic || !Prefs.SetupDone || Busy() || IdleSeconds() < 300) return;
            idleTimer.Stop();
            waiting = null;
            Log.Write($"updates: nobody has used the PC for five minutes, installing {w.Rel.Version}");
            Install(w.File, w.Rel, quiet: true);
        };
    }

    /// The running version as three numbers (Desk.csproj's Version).
    public static Version Current => Norm(Assembly.GetExecutingAssembly().GetName().Version ?? new Version(0, 0));

    /// "0.5" and "0.5.0" are the same version: missing parts count as 0.
    public static Version Norm(Version v) => new(v.Major, v.Minor, Math.Max(v.Build, 0));

    public static bool IsNewer(Version remote, Version local) => Norm(remote) > Norm(local);

    /// desk-windows.json, or null when anything in it is missing or odd.
    public static Release? Parse(string json)
    {
        try
        {
            if (JsonNode.Parse(json) is not JsonObject o) return null;
            var vs = o["version"]?.GetValue<string>();
            var sha = o["sha256"]?.GetValue<string>()?.Trim().ToLowerInvariant();
            var url = o["url"]?.GetValue<string>();
            if (vs == null || !Version.TryParse(vs.Trim().TrimStart('v'), out var v)) return null;
            if (sha == null || sha.Length != 64 || !sha.All(Uri.IsHexDigit)) return null;
            if (url == null || !Uri.TryCreate(url, UriKind.Absolute, out var u) || u.Scheme != "https") return null;
            return new Release(Norm(v), sha, u);
        }
        catch { return null; }
    }

    public void Start()
    {
        Cleanup();
        timer.Interval = 20_000;
        timer.Tick += (_, _) =>
        {
            timer.Interval = 24 * 60 * 60 * 1000;
            _ = Check(userAsked: false);
        };
        timer.Start();
    }

    static Uri Feed => Prefs.UpdateFeedUrl ?? new Uri(FeedUrl);

    public async Task Check(bool userAsked)
    {
        if (busy) { if (userAsked) prompt?.Activate(); return; }
        busy = true;
        try
        {
            Log.Write($"updates: checking {Feed} ({(userAsked ? "menu" : "scheduled")}), running {Current}");
            using var http = new HttpClient { Timeout = TimeSpan.FromSeconds(30) };
            http.DefaultRequestHeaders.UserAgent.ParseAdd("Desk/" + Current);
            var rel = Parse(await http.GetStringAsync(Feed));
            if (rel == null)
            {
                Log.Write("updates: the feed could not be read");
                if (userAsked) Tell(L("Desk could not check for updates. Try again later."));
                return;
            }
            if (!IsNewer(rel.Version, Current))
            {
                Log.Write($"updates: {rel.Version} is not newer");
                if (userAsked) Tell(L("Desk is up to date"));
                return;
            }
            Log.Write($"updates: found {rel.Version}");
            if (!CanReplace())
            {
                Log.Write($"updates: {Path.GetDirectoryName(Environment.ProcessPath)} cannot be written, offering the download page");
                if (userAsked || !Automatic) Offer(rel, null);
                return;
            }
            var file = await Download(http, rel);
            if (file == null)
            {
                if (userAsked) Tell(L("Desk could not check for updates. Try again later."));
                return;
            }
            if (!userAsked && Automatic)
            {
                Log.Write($"updates: {rel.Version} installs when the PC is not in use");
                waiting = (file, rel);
                idleTimer.Start();
                return;
            }
            Offer(rel, file);
        }
        catch (Exception e)
        {
            Log.Write("updates: check failed, " + e.Message);
            if (userAsked) Tell(L("Desk could not check for updates. Try again later."));
        }
        finally { busy = false; }
    }

    static void Tell(string text) => MessageBox.Show(text, "Desk", MessageBoxButtons.OK, MessageBoxIcon.None);

    /// Desk's folder takes a new file (and so a rename of Desk.exe).
    static bool CanReplace()
    {
        var dir = Path.GetDirectoryName(Environment.ProcessPath);
        if (dir == null) return false;
        try
        {
            var probe = Path.Combine(dir, ".desk-write-" + Guid.NewGuid().ToString("N"));
            File.WriteAllText(probe, "");
            File.Delete(probe);
            return true;
        }
        catch { return false; }
    }

    static string Sha256Of(string path)
    {
        using var s = File.OpenRead(path);
        return Convert.ToHexString(SHA256.HashData(s)).ToLowerInvariant();
    }

    /// The new exe in update\, its sha256 checked; null when it fails.
    static async Task<string?> Download(HttpClient http, Release rel)
    {
        Directory.CreateDirectory(Folder);
        var file = Path.Combine(Folder, $"Desk-{rel.Version}.exe");
        if (File.Exists(file) && Sha256Of(file) == rel.Sha256)
        {
            Log.Write($"updates: {rel.Version} already downloaded");
            return file;
        }
        var part = file + ".part";
        Log.Write($"updates: downloading {rel.Url}");
        using (var http2 = new HttpClient { Timeout = TimeSpan.FromMinutes(10) })
        {
            http2.DefaultRequestHeaders.UserAgent.ParseAdd("Desk/" + Current);
            using var res = await http2.GetAsync(rel.Url, HttpCompletionOption.ResponseHeadersRead);
            res.EnsureSuccessStatusCode();
            await using var src = await res.Content.ReadAsStreamAsync();
            await using var dst = File.Create(part);
            await src.CopyToAsync(dst);
        }
        var got = Sha256Of(part);
        if (got != rel.Sha256)
        {
            Log.Write($"updates: sha256 mismatch ({got}), download thrown away");
            File.Delete(part);
            return null;
        }
        File.Move(part, file, true);
        Log.Write($"updates: {rel.Version} downloaded and verified ({new FileInfo(file).Length} bytes)");
        return file;
    }

    /// The small window: file = ready to install, null = only the page.
    void Offer(Release rel, string? file)
    {
        prompt?.Close();
        var f = new Form
        {
            Text = "Desk",
            Icon = DeskApp.AppIcon,
            FormBorderStyle = FormBorderStyle.FixedDialog,
            MaximizeBox = false,
            MinimizeBox = false,
            StartPosition = FormStartPosition.CenterScreen,
            AutoSize = true,
            AutoSizeMode = AutoSizeMode.GrowAndShrink,
            Padding = new Padding(18),
            TopMost = true,
            Font = SystemFonts.MessageBoxFont ?? Control.DefaultFont,
        };
        var col = new FlowLayoutPanel { FlowDirection = FlowDirection.TopDown, AutoSize = true, WrapContents = false };
        col.Controls.Add(new Label { Text = L("A new version of Desk is ready"), AutoSize = true, Font = new Font(f.Font.FontFamily, f.Font.Size + 2, FontStyle.Bold), Margin = new Padding(0, 0, 0, 6) });
        col.Controls.Add(new Label { Text = F("Desk {0} is ready to install.", rel.Version.ToString()), AutoSize = true, MaximumSize = new Size(380, 0), Margin = new Padding(0, 0, 0, 14) });
        var row = new FlowLayoutPanel { FlowDirection = FlowDirection.RightToLeft, AutoSize = true, Dock = DockStyle.Fill, WrapContents = false };
        var go = new Button { Text = file != null ? L("Restart to update") : L("Download"), AutoSize = true, Padding = new Padding(8, 2, 8, 2) };
        var later = new Button { Text = L("Later"), AutoSize = true, Padding = new Padding(8, 2, 8, 2) };
        go.Click += (_, _) =>
        {
            f.Close();
            if (file != null) Install(file, rel);
            else OpenPage();
        };
        later.Click += (_, _) => { Log.Write("updates: later"); f.Close(); };
        row.Controls.Add(go);
        row.Controls.Add(later);
        col.Controls.Add(row);
        f.Controls.Add(col);
        f.AcceptButton = go;
        f.CancelButton = later;
        f.FormClosed += (_, _) => { if (prompt == f) prompt = null; };
        prompt = f;
        Log.Write($"updates: offering {rel.Version} ({(file != null ? "restart" : "download page")})");
        f.Show();
        f.Activate();
    }

    static void OpenPage()
    {
        try { Process.Start(new ProcessStartInfo(PageUrl) { UseShellExecute = true }); }
        catch (Exception e) { Log.Write("updates: page did not open, " + e.Message); }
    }

    void Install(string file, Release rel, bool quiet = false)
    {
        var exe = Environment.ProcessPath;
        if (exe == null) { OpenPage(); return; }
        var old = Path.Combine(Path.GetDirectoryName(exe)!, OldName);
        try
        {
            if (Sha256Of(file) != rel.Sha256) throw new InvalidOperationException("the download changed since it was checked");
            if (File.Exists(old)) File.Delete(old);
            File.Move(exe, old);
            Log.Write($"updates: {Path.GetFileName(exe)} renamed to {OldName}");
            try { File.Move(file, exe); }
            catch
            {
                File.Move(old, exe);
                Log.Write("updates: new exe not moved in, the old one put back");
                throw;
            }
            Log.Write($"updates: {rel.Version} moved into {exe}, starting it");
            var start = new ProcessStartInfo(exe) { UseShellExecute = false, ArgumentList = { "--after-update", Environment.ProcessId.ToString() } };
            if (quiet) start.ArgumentList.Add("--quiet");
            Process.Start(start);
            quit();
        }
        catch (Exception e)
        {
            Log.Write("updates: install failed, " + e.Message);
            if (!quiet) OpenPage();
        }
    }

    /// At start: the exe an update replaced, and finished downloads.
    static void Cleanup()
    {
        var exe = Environment.ProcessPath;
        if (exe == null) return;
        var old = Path.Combine(Path.GetDirectoryName(exe)!, OldName);
        for (var i = 0; i < 10 && File.Exists(old); i++)
        {
            try { File.Delete(old); Log.Write($"updates: {OldName} deleted (now {Current})"); }
            catch { Thread.Sleep(300); }
        }
        try
        {
            if (Directory.Exists(Folder))
                foreach (var f in Directory.GetFiles(Folder))
                    if (Path.GetFileName(f).Contains(Current.ToString()) || f.EndsWith(".part")) File.Delete(f);
        }
        catch { }
    }

    /// --after-update <pid>: the old Desk still holds the one-copy lock
    /// until it ends; wait for it (at most 20 seconds).
    public static void WaitForOld(string[] args)
    {
        var i = Array.IndexOf(args, "--after-update");
        if (i < 0 || i + 1 >= args.Length || !int.TryParse(args[i + 1], out var pid)) return;
        try { using var p = Process.GetProcessById(pid); p.WaitForExit(20_000); }
        catch { }
    }

    /// --selftest: the version compare and the feed's reading, no network.
    public static void SelfTest()
    {
        void Must(bool ok, string what) { if (!ok) throw new Exception("updater selftest: " + what); }
        Must(IsNewer(new Version(0, 5), new Version(0, 4, 9)), "0.5 > 0.4.9");
        Must(!IsNewer(new Version(0, 5), new Version(0, 5, 0)), "0.5 == 0.5.0");
        Must(!IsNewer(new Version(0, 5, 0, 0), new Version(0, 5, 0)), "0.5.0.0 == 0.5.0");
        Must(IsNewer(new Version(0, 10, 0), new Version(0, 9, 3)), "0.10 > 0.9.3");
        Must(!IsNewer(new Version(0, 4, 2), new Version(0, 5)), "0.4.2 < 0.5");
        Must(IsNewer(new Version(1, 0), new Version(0, 99, 99)), "1.0 > 0.99.99");
        var sha = new string('a', 63) + "F";
        var good = Parse($"{{\"version\":\"0.6.0\",\"sha256\":\"{sha}\",\"url\":\"https://github.com/kristoffergt/Korean/releases/download/desk-latest/Desk-Windows.exe\"}}");
        Must(good != null && good.Version == new Version(0, 6, 0) && good.Sha256 == new string('a', 63) + "f", "a good feed");
        Must(Parse($"{{\"version\":\"0.6\",\"sha256\":\"{sha}\",\"url\":\"http://example.com/x.exe\"}}") == null, "http refused");
        Must(Parse($"{{\"version\":\"0.6\",\"sha256\":\"abc\",\"url\":\"https://example.com/x.exe\"}}") == null, "short sha refused");
        Must(Parse($"{{\"version\":\"soon\",\"sha256\":\"{sha}\",\"url\":\"https://example.com/x.exe\"}}") == null, "bad version refused");
        Must(Parse("not json") == null, "not json");
        Must(Parse("[]") == null, "not an object");
        Must(Current >= new Version(0, 5, 0), "running version " + Current);
    }
}
