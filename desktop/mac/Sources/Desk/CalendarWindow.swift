import AppKit
import WebKit

/// Finder's desktop icon grid, read from its own settings
/// (`defaults read com.apple.finder DesktopViewSettings`).
struct FinderGrid: Equatable {
    var iconSize = 64.0, spacing = 54.0, textSize = 12.0
    var arrangeBy = "grid"

    static func read() -> FinderGrid {
        var g = FinderGrid()
        let v = CFPreferencesCopyAppValue("DesktopViewSettings" as CFString, "com.apple.finder" as CFString)
        guard let all = v as? [String: Any], let icon = all["IconViewSettings"] as? [String: Any] else { return g }
        func num(_ k: String) -> Double? { (icon[k] as? NSNumber)?.doubleValue }
        g.iconSize = num("iconSize") ?? g.iconSize
        g.spacing = num("gridSpacing") ?? g.spacing
        g.textSize = num("textSize") ?? g.textSize
        g.arrangeBy = icon["arrangeBy"] as? String ?? g.arrangeBy
        return g
    }

    /// One slot of the grid in points. Measured on this Mac from the icon
    /// positions Finder keeps (64 / 54 / 12 gives 112 across and 126 down: the
    /// height holds the name); other settings follow the same sums. Real icon
    /// positions, once read, replace the guess (Prefs.gridCalibration).
    var slot: CGSize { CGSize(width: iconSize + spacing - 6, height: iconSize + spacing + textSize - 4) }
}

/// Where the month goes: each date is `cols` x `rows` whole slots of Finder's grid.
struct DeskGrid: Equatable {
    var sw = 112.0, sh = 126.0, cols = 1.0, rows = 1.0, head = 126.0, slotsY = 6.0, x = 10.0, y = 0.0
    var dict: [String: Double] { ["sw": sw, "sh": sh, "cols": cols, "rows": rows, "head": head, "slotsY": slotsY, "x": x, "y": y] }
    var query: String { dict.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "&") }

    static func layout(size: CGSize, finder: FinderGrid) -> DeskGrid {
        var g = DeskGrid()
        let cal = Prefs.gridCalibration
        g.sw = cal?["sw"] ?? Double(finder.slot.width)
        g.sh = cal?["sh"] ?? Double(finder.slot.height)
        // Finder's lattice starts a little in from the left edge (10 points on
        // this Mac) and at the top of the space under the menu bar.
        let px = cal?["x"] ?? 10, py = cal?["y"] ?? 0
        let slotsX = max(0, floor((Double(size.width) - px) / g.sw))
        let slotsY = max(0, floor((Double(size.height) - py) / g.sh))
        g.slotsY = slotsY
        if slotsX < 7 {
            // A screen too narrow for seven slots: fill it, off the grid.
            g.cols = 1; g.sw = (Double(size.width) - 20) / 7; g.x = 10
        } else {
            g.cols = min(3, floor(slotsX / 7))
            g.x = px + floor((slotsX - 7 * g.cols) / 2) * g.sw
        }
        g.rows = slotsY >= 13 ? 2 : 1
        g.head = slotsY >= 6 * g.rows + 1 ? g.sh : 0
        g.y = py
        return g
    }
}

/// The calendar: a see-through window just above the wallpaper and under
/// Finder's icons, on every Space, taking no clicks, holding the site's
/// ?desk=calendar view. Its web view also carries the sticky notes' reads
/// and writes, so it stays loaded while the calendar is hidden.
@MainActor
final class CalendarController: NSObject, WKNavigationDelegate {
    let window: NSWindow
    private(set) var web: WKWebView!
    private(set) var grid = DeskGrid()
    private var finder = FinderGrid.read()
    private(set) var signedIn = false
    private(set) var pageReady = false
    var onState: ((Bool) -> Void)?
    var onNotesChanged: (([String: Any]) -> Void)?
    /// The desktop widgets' data (DeskWidgets.swift).
    var onSnapshot: (([String: Any]) -> Void)?
    /// Where the page's clickable parts are (DeskSpots.swift).
    var onSpots: (([String: Any]) -> Void)?
    /// A new page is loading (its clickable parts are not known yet).
    var onLoad: (() -> Void)?
    /// The window moved or changed size.
    var onFrame: (() -> Void)?
    private var finderTimer: Timer?

    override init() {
        let frame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        super.init()
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = DesktopCover.level(Self.baseLevel)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.alphaValue = 0
        web = Web.make { [weak self] type, data in
            MainActor.assumeIsolated { self?.message(type, data) }
        }
        web.setValue(false, forKey: "drawsBackground")
        // Covered by other windows most of the day: without this WebKit
        // treats the page as hidden and slows its timers and sockets.
        if web.responds(to: Selector(("_setWindowOcclusionDetectionEnabled:"))) {
            web.setValue(false, forKey: "windowOcclusionDetectionEnabled")
        }
        web.underPageBackgroundColor = .clear
        web.navigationDelegate = self
        window.contentView = web
        NotificationCenter.default.addObserver(self, selector: #selector(coverChanged), name: .deskDesktopShown, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        // Finder's View Options can change while the app runs.
        finderTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshFinderGrid() }
        }
    }

    func start() {
        fit()
        load()
    }

    func load() {
        pageReady = false
        onLoad?()
        var c = URLComponents(url: Prefs.baseURL.appendingPathComponent("index.html"), resolvingAgainstBaseURL: false)!
        c.queryItems = [URLQueryItem(name: "desk", value: "calendar"), URLQueryItem(name: "lang", value: Lang.code)] + (Prefs.calendarShown ? [] : [URLQueryItem(name: "off", value: "1")]) + (Prefs.signInBoxHidden ? [URLQueryItem(name: "nosignin", value: "1")] : []) + grid.dict.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: String($0.value)) }
        web.load(URLRequest(url: c.url!))
    }

    /// With the calendar switched off the window stays where it is and the
    /// page draws nothing: the page keeps running as a page on screen, so
    /// the sign-in, the sticky notes' saves and their realtime go on
    /// (an ordered-out window's page is a hidden page, which WebKit slows).
    func setShown(_ on: Bool) {
        window.orderFront(nil)
        if pageReady { window.alphaValue = 1 }
        send("shown", ["on": on])
    }

    @objc private func screensChanged() { fit() }

    private func refreshFinderGrid() {
        let f = FinderGrid.read()
        if f != finder { finder = f; fit() }
    }

    /// Fills the main screen's space between the menu bar and the Dock, and
    /// lays the month on Finder's grid there.
    func fit() {
        guard let screen = NSScreen.main else { return }
        window.setFrame(screen.visibleFrame, display: true)
        let g = DeskGrid.layout(size: screen.visibleFrame.size, finder: finder)
        if g != grid {
            grid = g
            send("grid", g.dict)
        }
        onFrame?()
    }

    func recalibrated() { fit() }

    /// A point on screen (AppKit, bottom-left origin) in the page's own
    /// coordinates (top-left of this window).
    func pagePoint(_ p: NSPoint) -> CGPoint {
        CGPoint(x: p.x - window.frame.minX, y: window.frame.maxY - p.y)
    }

    /// Just over the wallpaper, under the icons (over Show desktop's cover while it is up).
    static let baseLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)

    @objc private func coverChanged() { window.level = DesktopCover.level(Self.baseLevel) }

    func send(_ type: String, _ data: Any) {
        guard pageReady, let json = try? JSONSerialization.data(withJSONObject: ["type": type, "data": data]),
              let s = String(data: json, encoding: .utf8) else { return }
        web.evaluateJavaScript("window.trackerDeskShell && window.trackerDeskShell.receive(\(s))")
    }

    /// Calls one of the page's desk functions and hands back what it returned.
    func call(_ body: String, _ args: [String: Any] = [:], done: @escaping (Any?) -> Void) {
        guard pageReady else { done(nil); return }
        web.callAsyncJavaScript(body, arguments: args, in: nil, in: .page) { result in
            switch result {
            case .success(let v): done(v)
            case .failure: done(nil)
            }
        }
    }

    func dateAt(_ p: CGPoint, done: @escaping (String?) -> Void) {
        call("return typeof deskDateAt === 'function' ? deskDateAt(x, y) : null", ["x": p.x, "y": p.y]) { v in done(v as? String) }
    }

    /// The date under a page point and the entry drawn there, if any:
    /// {date, entry: {kind, id, title, date, time, done, editable, ...}}.
    func hit(_ p: CGPoint, done: @escaping ([String: Any]?) -> Void) {
        call("return typeof deskHitAt === 'function' ? deskHitAt(x, y) : (typeof deskDateAt === 'function' && deskDateAt(x, y) ? {date: deskDateAt(x, y)} : null)",
             ["x": p.x, "y": p.y]) { v in done(v as? [String: Any]) }
    }

    private func message(_ type: String, _ data: [String: Any]) {
        switch type {
        case "state":
            pageReady = true
            let s = data["signedIn"] as? Bool ?? false
            window.orderFront(nil)
            NSAnimationContext.runAnimationGroup { $0.duration = 0.4; window.animator().alphaValue = 1 }
            send("grid", grid.dict)
            send("shown", ["on": Prefs.calendarShown])
            send("desktopShown", ["on": DesktopReveal.userShown])
            send("look", SetupPanel.previewLook?.dict ?? Prefs.look.dict)
            signedIn = s
            onState?(s)
        case "notesChanged":
            onNotesChanged?(data)
        case "snapshot":
            onSnapshot?(data)
        case "spots":
            onSpots?(data)
        case "toolsFolded":
            // The buttons by the title folded away or back: kept for this Mac.
            guard let on = data["on"] as? Bool else { return }
            Prefs.toolsFolded = on
            Log.write("calendar: buttons \(on ? "folded" : "shown")")
        case "calMode":
            // Month or Week, switched on the calendar: kept for this Mac.
            guard let m = data["mode"] as? String, ["month", "week"].contains(m) else { return }
            var l = Prefs.look
            l.mode = m
            Prefs.look = l
            SetupPanel.modeChanged(m)
            Log.write("calendar: \(m) view")
        default: break
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { retryLater() }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { retryLater() }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { load() }

    /// Offline at start-up: try again in a minute.
    private func retryLater() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in
            guard let self, !self.pageReady else { return }
            self.load()
        }
    }
}
