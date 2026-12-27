import AppKit
import WebKit

/// The window over a date, drawn by the site itself (index.html?desk=entry),
/// so it looks like the website (his ask, 18 Dec: "can't you make it so this
/// UI looks a lot better and more like the website?"). It adds a to-do or an
/// event, edits one (click or double-click an entry on the calendar), or
/// lists a day's entries (a date's count or its "+3"), where a to-do ticks
/// off and any row opens.
///
/// The page in it holds no session and no data: what to show comes from the
/// calendar page (deskEntryOpenFor, deskHitAt) and every read or write the
/// page asks for (message "entryAct") is passed to the calendar page's
/// deskEntryAct, whose answer goes back as "entryResult". So the writes are
/// the calendar's own, as before.
///
/// Made on first use and kept (one web view). A site too old to draw it
/// (no "entryReady") leaves the native EntryPanel in its place.
///
/// The panel is non-activating, as EntryPanel was (15 Dec): a double-click
/// on the desktop leaves Finder in front, and a panel that hid when Desk was
/// not active vanished at once. It still becomes key, so typing goes to it.
@MainActor
final class EntryWeb: NSObject, NSWindowDelegate, WKNavigationDelegate {
    private static var shared: EntryWeb?
    private let panel: EntryWebPanel
    /// The window is on screen (perhaps with words typed in it).
    static var isOpen: Bool { shared?.panel.isVisible == true }
    private var web: WKWebView!
    private let calendar: CalendarController
    private let onSignIn: () -> Void
    private var ready = false
    /// The page loaded but never said it can draw the window: an old site.
    private var unsupported = false
    private var pending: ([String: Any], NSPoint, () -> Void)?
    private var anchor = NSPoint.zero
    private var waitingSize = false
    static let width: CGFloat = 360

    private init(calendar: CalendarController, onSignIn: @escaping () -> Void) {
        self.calendar = calendar
        self.onSignIn = onSignIn
        panel = EntryWebPanel(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 300),
                              styleMask: [.titled, .closable, .fullSizeContentView, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init()
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        panel.isMovableByWindowBackground = true
        // The page draws its own ✕.
        [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].forEach { panel.standardWindowButton($0)?.isHidden = true }
        panel.delegate = self
        web = Web.make { [weak self] type, data in
            MainActor.assumeIsolated { self?.message(type, data) }
        }
        web.navigationDelegate = self
        panel.contentView = web
        load()
    }

    private func load() {
        ready = false
        unsupported = false
        var c = URLComponents(url: Prefs.baseURL.appendingPathComponent("index.html"), resolvingAgainstBaseURL: false)!
        c.queryItems = [URLQueryItem(name: "desk", value: "entry"), URLQueryItem(name: "lang", value: Lang.code)]
        web.load(URLRequest(url: c.url!))
    }

    /// Shows `payload` ({mode: add|edit|day, date, entry, items, signedIn})
    /// near the screen point `p`. `fallback` runs instead when the site
    /// cannot draw the window.
    static func open(_ payload: [String: Any], at p: NSPoint, calendar: CalendarController, onSignIn: @escaping () -> Void, fallback: @escaping () -> Void) {
        let w = shared ?? EntryWeb(calendar: calendar, onSignIn: onSignIn)
        shared = w
        w.open(payload, at: p, fallback: fallback)
    }

    /// Testing (-snapshotDir): the window's picture, if it is up.
    /// Testing: the window put away.
    static func closeAll() { shared?.close() }
    static func draw(to url: URL, done: @escaping () -> Void) {
        guard let w = shared, w.panel.isVisible else { done(); return }
        w.web.takeSnapshot(with: nil) { img, _ in
            if let img, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
               let png = rep.representation(using: .png, properties: [:]) { try? png.write(to: url) }
            done()
        }
    }

    /// Testing: whether the page has the keyboard (document.hasFocus and the focused field).
    static func focusReport(_ done: @escaping (String) -> Void) {
        guard let w = shared else { done("no window"); return }
        w.web.evaluateJavaScript("JSON.stringify({focus: document.hasFocus(), active: document.activeElement && document.activeElement.id})") { v, _ in
            done("key \(w.panel.isKeyWindow), \(v as? String ?? "?")")
        }
    }

    private func open(_ payload: [String: Any], at p: NSPoint, fallback: @escaping () -> Void) {
        if unsupported { fallback(); return }
        guard ready else {
            pending = (payload, p, fallback)
            // A site that never answers: the native window after all.
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
                guard let self, !self.ready, let pend = self.pending else { return }
                self.pending = nil
                Log.write("entry window: the site did not answer, the plain window instead")
                pend.2()
            }
            return
        }
        anchor = p
        waitingSize = true
        send("entryOpen", payload)
        Log.write("entry window: \(payload["mode"] ?? "?") \(payload["date"] ?? "")")
        // Shown when the page says how tall it is (or after a moment anyway).
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self, self.waitingSize else { return }
            self.waitingSize = false
            self.present()
        }
    }

    private func send(_ type: String, _ data: Any) {
        guard let json = try? JSONSerialization.data(withJSONObject: ["type": type, "data": data]),
              let s = String(data: json, encoding: .utf8) else { return }
        web.evaluateJavaScript("window.trackerDeskShell && window.trackerDeskShell.receive(\(s))")
    }

    /// Below and to the right of the point, kept on its screen.
    private func present() {
        let size = panel.frame.size
        let screen = NSScreen.screens.first(where: { $0.frame.contains(anchor) })?.visibleFrame ?? NSScreen.main!.visibleFrame
        var origin = NSPoint(x: anchor.x + 8, y: anchor.y - size.height - 8)
        origin.x = min(max(origin.x, screen.minX + 8), screen.maxX - size.width - 8)
        origin.y = min(max(origin.y, screen.minY + 8), screen.maxY - size.height - 8)
        panel.setFrameOrigin(origin)
        panel.orderFrontRegardless()
        panel.makeKey()
        panel.makeFirstResponder(web)
    }

    /// The page's height: the window follows it, its top edge staying put.
    private func fit(_ h: CGFloat) {
        let height = min(max(h, 80), 640)
        var f = panel.frame
        let content = NSRect(x: 0, y: 0, width: Self.width, height: height)
        let frame = panel.frameRect(forContentRect: content)
        f.origin.y += f.height - frame.height
        f.size = frame.size
        panel.setFrame(f, display: true)
    }

    func close() { panel.orderOut(nil) }

    private func message(_ type: String, _ data: [String: Any]) {
        switch type {
        case "entryReady":
            ready = true
            if let pend = pending {
                pending = nil
                open(pend.0, at: pend.1, fallback: pend.2)
            }
        case "entrySize":
            guard let h = (data["h"] as? NSNumber)?.doubleValue else { return }
            fit(CGFloat(h))
            if waitingSize { waitingSize = false; present() }
        case "entryAct":
            let req = data["req"] ?? 0
            let a = data["a"] as? [String: Any] ?? [:]
            // A file linked to a date (Desk 0.19): opened, named or taken off
            // here, from Desk's own record of the links.
            if let what = a["action"] as? String, what.hasPrefix("file") {
                guard let files = FileDates.shared else { send("entryResult", ["req": req, "r": ["ok": false]]); return }
                files.act(a) { [weak self] r in
                    self?.send("entryResult", ["req": req, "r": r])
                    guard what == "fileRemove", r["ok"] as? Bool == true, (a["key"] as? String)?.hasPrefix("s:") != true else { return }
                    let name = r["title"] as? String ?? ""
                    let shown = name.count > 40 ? String(name.prefix(39)) + "\u{2026}" : name
                    Toast.show(String(format: L("Removed \"%@\" from this day"), shown), action: L("Undo")) { [weak self] in
                        FileDates.shared?.undoRemove { self?.send("entryRefresh", [String: Any]()) }
                    }
                }
                return
            }
            calendar.call("return typeof deskEntryAct === 'function' ? await deskEntryAct(a) : null", ["a": a]) { [weak self] v in
                self?.send("entryResult", ["req": req, "r": v ?? NSNull()])
            }
            if let what = a["action"] as? String, what != "day", what != "info" { Log.write("entry window: \(what)") }
        case "entryClose":
            close()
        case "entrySite":
            close()
            onSignIn()
        case "entryDeleted":
            let name = data["title"] as? String ?? ""
            let shown = name.count > 40 ? String(name.prefix(39)) + "\u{2026}" : name
            let calendar = self.calendar
            Toast.show(String(format: L("Deleted \"%@\""), shown), action: L("Undo")) { [weak self] in
                calendar.call("return typeof deskEntryUndo === 'function' ? deskEntryUndo() : false") { _ in
                    self?.send("entryRefresh", [String: Any]())
                }
                Log.write("entry window: delete undone")
            }
        default: break
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // A page that cannot draw the window never says entryReady.
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            guard let self, !self.ready else { return }
            self.unsupported = true
            if let pend = self.pending { self.pending = nil; pend.2() }
            Log.write("entry window: this site has no entry window, the plain one instead")
        }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        panel.orderOut(nil)
        load()
    }
}

/// Takes the keyboard without bringing Desk to the front.
final class EntryWebPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}
