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
/// px/py: where Finder's lattice starts; slotsX: slots across the window;
/// c0/r0: the calendar's left and top edges in slots from there (Desk 0.31).
struct DeskGrid: Equatable {
    var sw = 112.0, sh = 126.0, cols = 1.0, rows = 1.0, head = 126.0, slotsY = 6.0, x = 10.0, y = 0.0
    var px = 10.0, py = 0.0, slotsX = 7.0, c0 = 0.0, r0 = 0.0
    var dict: [String: Double] { ["sw": sw, "sh": sh, "cols": cols, "rows": rows, "head": head, "slotsY": slotsY, "x": x, "y": y,
                                  "px": px, "py": py, "slotsX": slotsX, "c0": c0, "r0": r0] }
    var query: String { dict.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "&") }

    /// The month on Finder's grid. Without a place of its own (Prefs.place,
    /// his ask 21 Dec: "decide its position") it is as big as the screen
    /// allows (up to 3 slots across and 2 down per date) and centred across,
    /// at the top. With one: the size and edges chosen, in whole slots, kept
    /// on the screen. The dates always start on a slot, so an icon dropped
    /// on a date lands inside it: Finder's grid cannot be moved by an app
    /// (its spacing and icon size are the person's View Options).
    /// rightEdge: where the screen's right edge is in the window, less
    /// Finder's 10-point margin (Desk 0.31). Finder lines its icons up from
    /// the top right, so before any icon has been read the lattice's start
    /// is counted back from there: on his Mac (Dock on the left, 51 points)
    /// that gives 35, the phase of the right column in his log of 18 Dec (x
    /// 1374 on a 1440 screen), where the old guess of 10 from the left put
    /// the dates a quarter slot off until the icons had been read.
    static func layout(size: CGSize, finder: FinderGrid, place: Prefs.Place = Prefs.place, rightEdge: Double? = nil) -> DeskGrid {
        var g = DeskGrid()
        let cal = Prefs.gridCalibration
        g.sw = cal?["sw"] ?? Double(finder.slot.width)
        g.sh = cal?["sh"] ?? Double(finder.slot.height)
        var guessX = 10.0
        if let r = rightEdge, g.sw > 0 {
            guessX = (r.truncatingRemainder(dividingBy: g.sw) + g.sw).truncatingRemainder(dividingBy: g.sw)
        }
        // Real icons, once read, say where the lattice starts (calibrate).
        let px = cal?["x"] ?? guessX, py = cal?["y"] ?? 0
        g.px = px; g.py = py
        let slotsX = max(0, floor((Double(size.width) - px) / g.sw))
        let allY = max(0, floor((Double(size.height) - py) / g.sh))
        g.slotsX = slotsX
        if slotsX < 7 {
            // A screen too narrow for seven slots: fill it, off the grid.
            g.cols = 1; g.sw = (Double(size.width) - 20) / 7; g.x = 10
        } else {
            let most = min(3, floor(slotsX / 7))
            g.cols = place.cols > 0 ? min(Double(place.cols), most) : most
            let room = slotsX - 7 * g.cols
            switch place.side {
            case "left": g.c0 = 0
            case "right": g.c0 = room
            case "custom": g.c0 = min(max(0, Double(place.c0)), room)
            default: g.c0 = floor(room / 2)
            }
            g.x = px + g.c0 * g.sw
        }
        let autoRows: Double = allY >= 13 ? 2 : 1
        g.rows = place.rows > 0 ? min(Double(place.rows), allY >= 12 ? 2 : 1) : autoRows
        // The top edge: a month of six weeks still fits under it.
        g.r0 = min(max(0, Double(place.r0)), max(0, allY - 6 * g.rows))
        g.y = py + g.r0 * g.sh
        g.slotsY = allY - g.r0
        g.head = g.slotsY >= 6 * g.rows + 1 ? g.sh : 0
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
    /// Place on screen started or ended (the click windows step aside).
    var onPlacing: ((Bool) -> Void)?
    /// While placing: the place being tried (nil = what is saved).
    private var trying: Prefs.Place?
    private(set) var placing = false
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
        let right = Double(screen.frame.maxX - screen.visibleFrame.minX) - 10
        let g = DeskGrid.layout(size: screen.visibleFrame.size, finder: finder, place: trying ?? Prefs.place, rightEdge: right)
        if g != grid {
            grid = g
            send("grid", g.dict)
        }
        onFrame?()
    }

    func recalibrated() { fit() }

    /// Place on screen (Desk 0.31): the calendar takes the pointer and sits
    /// over the windows while its frame is dragged; Done keeps the place,
    /// Cancel puts back the one before.
    /// window false (testing): the window stays as it is, under the icons.
    func setPlacing(_ on: Bool, window move: Bool = true) {
        guard on != placing else { return }
        placing = on
        trying = on ? Prefs.place : nil
        if move || !on {
            window.ignoresMouseEvents = !on || !move
            window.level = on ? .floating : DesktopCover.level(Self.baseLevel)
            if on { window.orderFrontRegardless() }
        }
        send("placeMode", ["on": on])
        onPlacing?(on)
        Log.write("calendar: place on screen \(on ? "started" : "ended")")
        fit()
    }

    /// Desk settings' Position and Date size while they change (nil: as saved).
    func preview(place: Prefs.Place?) {
        guard !placing else { return }
        trying = place
        fit()
    }

    private func placeTried(_ d: [String: Any]) {
        guard placing else { return }
        if d["auto"] as? Bool == true { trying = Prefs.Place() }
        else {
            func n(_ k: String) -> Int { Int((d[k] as? Double ?? Double(d[k] as? Int ?? 0)).rounded()) }
            trying = Prefs.Place(side: "custom", c0: max(0, n("c0")), r0: max(0, n("r0")), cols: min(3, max(1, n("cols"))), rows: min(2, max(1, n("rows"))))
        }
        fit()
    }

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
        case "placeTry":
            placeTried(data)
        case "placeDone":
            if data["save"] as? Bool == true, let t = trying {
                Prefs.place = t
                Log.write("calendar: placed at slot \(Int(grid.c0)), \(Int(grid.r0)), \(Int(grid.cols)) x \(Int(grid.rows)) per date (\(t.side))")
                SetupPanel.placeChanged()
            }
            setPlacing(false)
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
