using System.Text.Json;
using System.Text.Json.Nodes;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;

namespace Desk;

/// One web view of the site with Desk's bridge, the Windows twin of the
/// Mac's Web.swift. The page posts with `trackerDesk.post(type, data)` (over
/// chrome.webview.postMessage); Desk calls the page's own desk functions
/// (deskHitAt, deskAdd, deskNoteSave ...) through Call, or sends
/// `trackerDeskShell.receive({type, data})`. Only the site's own top-level
/// page is heard: the sign-in window also shows Google's and Apple's pages,
/// and a message from any other origin is dropped.
internal sealed class DeskWeb
{
    public readonly WebView2 View = new();
    public bool Ready { get; private set; }
    public event Action<string, JsonObject>? Message;
    readonly Dictionary<int, TaskCompletionSource<JsonNode?>> pending = new();
    int seq;
    static Task<CoreWebView2Environment>? env;

    public static string Origin => Prefs.BaseUrl.GetLeftPart(UriPartial.Authority);

    /// Every web view shares one profile under %LOCALAPPDATA%\Desk, so a
    /// sign-in in the normal window is the calendar's sign-in too, and it
    /// stays after a quit.
    internal static Task<CoreWebView2Environment> SharedEnvironment()
    {
        env ??= CoreWebView2Environment.CreateAsync(null, Path.Combine(Prefs.Folder, "WebView2"),
            new CoreWebView2EnvironmentOptions());
        return env;
    }

    static string BridgeScript => $$"""
        (function () {
          if (window.top !== window || location.origin !== {{JsonSerializer.Serialize(Origin)}}) return;
          if (window.trackerDesk) return;
          var w = window.chrome && window.chrome.webview;
          if (!w) return;
          function post(type, data) {
            try { w.postMessage({ type: String(type), data: data == null ? {} : JSON.parse(JSON.stringify(data)) }); } catch (e) {}
          }
          Object.defineProperty(window, 'trackerDesk', {
            value: Object.freeze({ platform: 'windows', version: 3, post: post }),
            configurable: false, writable: false
          });
          Object.defineProperty(window, '__deskReply', {
            value: function (id, v) {
              try { w.postMessage({ type: '__reply', id: id, value: v === undefined ? null : JSON.parse(JSON.stringify(v)) }); }
              catch (e) { w.postMessage({ type: '__reply', id: id, value: null }); }
            },
            configurable: false, writable: false, enumerable: false
          });
        })();
        """;

    public async Task InitAsync(bool transparent)
    {
        if (transparent) View.DefaultBackgroundColor = Color.Transparent;
        await View.EnsureCoreWebView2Async(await SharedEnvironment());
        var core = View.CoreWebView2;
        await core.AddScriptToExecuteOnDocumentCreatedAsync(BridgeScript);
        core.Settings.AreDevToolsEnabled = false;
        core.Settings.IsStatusBarEnabled = false;
        core.WebMessageReceived += OnMessage;
        core.NewWindowRequested += (_, e) => Popup.Open(e);
        Ready = true;
    }

    public void Navigate(Uri url)
    {
        if (!Ready) return;
        foreach (var p in pending.Values) p.TrySetResult(null);
        pending.Clear();
        View.CoreWebView2.Navigate(url.ToString());
    }

    void OnMessage(object? sender, CoreWebView2WebMessageReceivedEventArgs e)
    {
        // WebMessageReceived on the CoreWebView2 is the top-level page only;
        // frames inside it have their own event, which Desk never listens to.
        if (!Uri.TryCreate(e.Source, UriKind.Absolute, out var src) || src.GetLeftPart(UriPartial.Authority) != Origin) return;
        JsonObject? body;
        try { body = JsonNode.Parse(e.WebMessageAsJson) as JsonObject; } catch { return; }
        if (body?["type"] is not JsonValue tv || !tv.TryGetValue<string>(out var type)) return;
        if (type == "__reply")
        {
            if (body["id"] is JsonValue iv && iv.TryGetValue<int>(out var id) && pending.Remove(id, out var tcs))
                tcs.TrySetResult(body["value"]?.DeepClone());
            return;
        }
        Message?.Invoke(type, body["data"] as JsonObject ?? new JsonObject());
    }

    /// Runs `body` as an async function on the page, with `args` as its
    /// named arguments, and hands back what it returned (null on no answer).
    public async Task<JsonNode?> Call(string body, JsonObject? args = null, int timeoutMs = 15000)
    {
        if (!Ready) return null;
        var id = ++seq;
        var tcs = new TaskCompletionSource<JsonNode?>();
        pending[id] = tcs;
        args ??= new JsonObject();
        var names = string.Join(", ", args.Select(kv => kv.Key));
        var script = $"(async ({{{names}}}) => {{\n{body}\n}})({args.ToJsonString()}).then(v => window.__deskReply && window.__deskReply({id}, v), () => window.__deskReply && window.__deskReply({id}, null)); 0";
        try { await View.CoreWebView2.ExecuteScriptAsync(script); }
        catch { pending.Remove(id); return null; }
        var done = await Task.WhenAny(tcs.Task, Task.Delay(timeoutMs));
        pending.Remove(id);
        return done == tcs.Task ? tcs.Task.Result : null;
    }

    public void Send(string type, JsonNode data)
    {
        if (!Ready) return;
        var m = new JsonObject { ["type"] = type, ["data"] = data.DeepClone() };
        _ = View.CoreWebView2.ExecuteScriptAsync($"window.trackerDeskShell && window.trackerDeskShell.receive({m.ToJsonString()})");
    }
}

/// A page's pop-up window (Apple's and Google's sign-in), in the same profile.
internal sealed class Popup : Form
{
    readonly WebView2 view = new() { Dock = DockStyle.Fill };

    internal Popup()
    {
        Text = "Desk";
        Icon = DeskApp.AppIcon;
        ClientSize = new Size(520, 680);
        StartPosition = FormStartPosition.CenterScreen;
        Controls.Add(view);
    }

    public static async void Open(CoreWebView2NewWindowRequestedEventArgs e)
    {
        var deferral = e.GetDeferral();
        try
        {
            var p = new Popup();
            p.Show();
            await p.view.EnsureCoreWebView2Async(await DeskWeb.SharedEnvironment());
            p.view.CoreWebView2.WindowCloseRequested += (_, _) => p.Close();
            p.view.CoreWebView2.DocumentTitleChanged += (_, _) => p.Text = p.view.CoreWebView2.DocumentTitle;
            e.NewWindow = p.view.CoreWebView2;
            e.Handled = true;
        }
        catch (Exception ex) { Log.Write("popup: " + ex.Message); }
        finally { deferral.Complete(); }
    }
}
