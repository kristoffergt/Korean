import AppKit
import WebKit

/// The page's way to the app, on every page before its own scripts run. The
/// page posts with `trackerDesk.post(type, data)`; the app calls the page's
/// own functions (deskSetGrid, deskAdd, deskNoteSave ...) with
/// callAsyncJavaScript, or sends `trackerDeskShell.receive({type, data})`.
/// The iPhone app's bridge (`trackerNative`) is a different object, so
/// nothing on the page that asks IN_APP changes on a Mac.
enum Bridge {
    static let handlerName = "desk"
    /// 2: the calendar page's buttons and sign-in box take clicks (DeskSpots).
    /// 3: the calendar's Show desktop button.
    /// 4: entries, a date's "+3" and a full date's count take a click (EntryWeb).
    /// 5: the calendar's All notes button.
    /// 6: entries are dragged to another date (DeskSpots), the calendar steps
    ///    month to month or week to week, and switches Month | Week.
    /// 7: a class moves one date at a time with a notice (its red part in
    ///    'warn'), one date of a class is deleted or marked Cancelled, files
    ///    and folders move into dates, the calendar is placed on screen.
    /// 8: a file's or a folder's name in a date opens it (0.35).
    static let version = 8
    static var source: String {
        """
        (function () {
          if (window.trackerDesk) return;
          var h = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.\(handlerName);
          if (!h) return;
          function post(type, data) {
            try { h.postMessage({ type: String(type), data: data == null ? {} : JSON.parse(JSON.stringify(data)) }); } catch (e) {}
          }
          Object.defineProperty(window, 'trackerDesk', {
            value: Object.freeze({ platform: 'mac', version: \(version), post: post }),
            configurable: false, writable: false
          });
        })();
        """
    }
}

/// A web view's messages, without the content controller holding the owner.
/// Only the site's own pages are heard: the sign-in window also shows
/// Google's and Apple's pages (and any link the person follows), and those
/// get the bridge script too, so a message from any other origin or from a
/// frame inside the page is dropped.
final class BridgeProxy: NSObject, WKScriptMessageHandler {
    let onMessage: (String, [String: Any]) -> Void
    let origin: (scheme: String, host: String, port: Int)
    init(origin: (scheme: String, host: String, port: Int), _ onMessage: @escaping (String, [String: Any]) -> Void) {
        self.origin = origin
        self.onMessage = onMessage
    }
    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        let from = message.frameInfo.securityOrigin
        guard message.frameInfo.isMainFrame, from.protocol == origin.scheme, from.host == origin.host, from.port == origin.port else { return }
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        onMessage(type, body["data"] as? [String: Any] ?? [:])
    }
}

@MainActor
enum Web {
    /// Both web views share the default (persistent) store, so a sign-in in
    /// the normal window is the calendar's sign-in too, and it stays after a quit.
    static func make(onMessage: @escaping (String, [String: Any]) -> Void) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()
        let ucc = WKUserContentController()
        ucc.addUserScript(WKUserScript(source: Bridge.source, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let site = Prefs.baseURL
        let scheme = site.scheme ?? "https"
        // WebKit gives 0 for a scheme's default port.
        let port = site.port ?? 0
        ucc.add(BridgeProxy(origin: (scheme, site.host ?? "", port == 443 && scheme == "https" ? 0 : port), onMessage), name: Bridge.handlerName)
        cfg.userContentController = ucc
        cfg.preferences.javaScriptCanOpenWindowsAutomatically = true
        let web = WKWebView(frame: .zero, configuration: cfg)
        // Sign-in pages (Google, Apple) refuse what looks like an embedded view.
        web.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
        web.uiDelegate = WebUI.shared
        return web
    }
}

/// alert/confirm and pop-up windows (Apple's and Google's sign-in) for every web view.
@MainActor
final class WebUI: NSObject, WKUIDelegate, NSWindowDelegate {
    static let shared = WebUI()
    private var popups: [NSWindow] = []

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        let pop = WKWebView(frame: NSRect(x: 0, y: 0, width: 520, height: 680), configuration: configuration)
        pop.customUserAgent = webView.customUserAgent
        pop.uiDelegate = self
        let w = NSWindow(contentRect: pop.frame, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentView = pop
        w.delegate = self
        w.center()
        w.makeKeyAndOrderFront(nil)
        popups.append(w)
        return pop
    }
    func webViewDidClose(_ webView: WKWebView) {
        webView.window?.close()
    }
    func windowWillClose(_ notification: Notification) {
        if let w = notification.object as? NSWindow { popups.removeAll { $0 === w } }
    }
    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let a = NSAlert()
        a.messageText = message
        NSApp.activate()
        a.runEsc()
        completionHandler()
    }
    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let a = NSAlert()
        a.messageText = message
        a.addButton(withTitle: L("OK"))
        a.addButton(withTitle: L("Cancel"))
        NSApp.activate()
        completionHandler(a.runEsc() == .alertFirstButtonReturn)
    }
}

extension NSAlert {
    /// runModal that Escape closes whatever the buttons say (AppKit gives
    /// Escape only to a button called Cancel). Escape answers .cancel, which
    /// is never the first button.
    @discardableResult
    func runEsc() -> NSApplication.ModalResponse {
        var out = false
        let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard e.keyCode == 53, let w = self?.window, e.window === w || w.isKeyWindow else { return e }
            out = true
            NSApp.stopModal(withCode: .cancel)
            return nil
        }
        defer { if let m { NSEvent.removeMonitor(m) } }
        let r = runModal()
        if out { window.orderOut(nil) }
        return out ? .cancel : r
    }
}
