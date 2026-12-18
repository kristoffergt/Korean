import AppKit

/// Shows the whole desktop while at least one holder wants it (the bubble
/// that opening Desk shows, the settings window), through macOS's own Show
/// Desktop: every window glides to the screen's edges and back, as with the
/// gesture. His asks, 17 and 18 Dec: setup "shows the whole home screen",
/// opening Desk should make you look at the desktop, and hiding the apps one
/// by one was jarring (they blinked away in turn, Finder came to the front
/// with its windows, and all of it snapped back at once).
/// Show Desktop is a toggle with no state to read; Desk judges it from
/// where the other apps' windows are. Seen on his Mac 18 Dec: windows moved
/// aside, a Desk panel opened on top without ending it.
@MainActor
enum DesktopReveal {
    private static var holders = 0

    private typealias Send = @convention(c) (CFString, UnsafeMutableRawPointer?) -> Void
    private static let send: Send? = {
        guard let sym = dlsym(dlopen(nil, RTLD_NOW), "CoreDockSendNotification") else { return nil }
        return unsafeBitCast(sym, to: Send.self)
    }()

    private static func toggle() { send?("com.apple.showdesktop.awake" as CFString, nil) }

    /// The other apps' ordinary windows on screen, by window number.
    private static func frames() -> [Int: CGRect] {
        let me = Int(ProcessInfo.processInfo.processIdentifier)
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        var out: [Int: CGRect] = [:]
        for w in list {
            guard (w[kCGWindowLayer as String] as? Int) == 0,
                  (w[kCGWindowOwnerPID as String] as? Int) != me,
                  let n = w[kCGWindowNumber as String] as? Int,
                  let b = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: b), r.width > 40, r.height > 40 else { continue }
            out[n] = r
        }
        return out
    }

    /// The "Show desktop" button, menu item and shortcut (his ask, 18 Dec:
    /// "a show desktop button + keyboard shortcut ... which will simply
    /// minimize everything on mac"). Minimizing every window one by one into
    /// the Dock is slow and has no single way back, so this is macOS's own
    /// Show Desktop: every window glides to the screen's edges, and the same
    /// button or key brings them all back where they were. While it is on,
    /// DesktopCover hides the folders (a still wallpaper only). The holders'
    /// count above is left alone.
    /// One state, `userShown`: the next press, or another app coming to the
    /// front (a click on a window at the edge ends macOS's Show Desktop by
    /// itself), turns it off and takes the cover away.
    private(set) static var userShown = false
    /// The state changed (the page's and the top bar's button show it).
    static var onUserShown: ((Bool) -> Void)?
    private static var pressedAt = Date.distantPast
    private static var watching = false

    static func userToggle(_ why: String) {
        guard send != nil else { Log.write("show desktop (\(why)): not available on this Mac"); return }
        watchActivation()
        pressedAt = Date()
        if userShown {
            setUserShown(false)
            DesktopCover.hide(why)
            toggle()
            Log.write("show desktop (\(why)): windows back")
            return
        }
        // Windows already aside (the settings window or the opening bubble
        // put them there): no toggle, it would bring them back.
        let ws = frames()
        let aside = ws.values.filter { onScreenShare($0) < 0.3 }.count
        let already = !ws.isEmpty && aside * 2 >= ws.count
        // Notes first: they stay where they are instead of gliding away.
        setUserShown(true)
        if !already { toggle() }
        DesktopCover.show(why)
        Log.write("show desktop (\(why)): \(already ? "windows were already aside" : "\(ws.count) windows aside")")
    }

    private static func setUserShown(_ on: Bool) {
        guard on != userShown else { return }
        userShown = on
        NotificationCenter.default.post(name: .deskDesktopShown, object: nil)
        onUserShown?(on)
        if on { startCheck() } else { check?.invalidate(); check = nil }
    }

    /// While it is on, a look every second at where the windows are: once
    /// most are back on screen (a click on one, Mission Control, a swipe),
    /// the state ends, so the tick and the lit button never stay on by
    /// themselves (his screenshot, 19 Dec: the menu still ticked it).
    private static var check: Timer?
    private static func startCheck() {
        check?.invalidate()
        check = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard userShown, Date().timeIntervalSince(pressedAt) > 1.5 else { return }
                let ws = frames()
                let aside = ws.values.filter { onScreenShare($0) < 0.3 }.count
                guard !ws.isEmpty, aside * 2 < ws.count else { return }
                setUserShown(false)
                DesktopCover.hide("windows came back")
                Log.write("show desktop: windows came back, off")
            }
        }
    }

    /// Another app (not Desk, not Finder) came to the front: macOS has
    /// ended Show Desktop, so the cover goes too. A moment after a press is
    /// left out (the press may come from a menu that hands the front back).
    private static func watchActivation() {
        guard !watching else { return }
        watching = true
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { n in
            let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let id = app?.bundleIdentifier ?? ""
            let me = app?.processIdentifier == ProcessInfo.processInfo.processIdentifier
            MainActor.assumeIsolated {
                guard userShown, !me, id != "com.apple.finder", Date().timeIntervalSince(pressedAt) > 0.8 else { return }
                setUserShown(false)
                DesktopCover.hide("\(app?.localizedName ?? id) came to the front")
            }
        }
    }

    /// Opening Desk or its settings shows the desktop and leaves it shown
    /// (his ask, 18 Dec: settings showed the desktop only after Save, and
    /// "even after save, it shouldnt go out of that desktop view. They can
    /// click themselves out of it after"). The toggle goes first and `then`
    /// shows Desk's window 0.8 s later; no toggle while the windows are
    /// already aside (a second one would bring them back). Nothing is sent
    /// when a holder lets go.
    static func begin(_ why: String, then: @escaping () -> Void = {}) {
        holders += 1
        let ws = frames()
        let aside = ws.values.filter { onScreenShare($0) < 0.3 }.count
        guard send != nil, !ws.isEmpty, aside * 2 < ws.count else {
            Log.write("desktop: \(why), \(ws.isEmpty ? "nothing to move aside" : "already shown")")
            then()
            return
        }
        // Desk's own window comes after the slide: one shown before it is
        // swept aside with the rest (his recording, 18 Dec: the bubble went
        // with the windows), and opening one right after the toggle ended it.
        toggle()
        Log.write("desktop: \(why) moved \(ws.count) windows aside")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { MainActor.assumeIsolated { then() } }
    }

    static func end(_ why: String) {
        if holders > 0 { holders -= 1 }
    }

    /// How much of a window (screen points, top-left origin) is on a display.
    private static func onScreenShare(_ r: CGRect) -> CGFloat {
        var ids = [CGDirectDisplayID](repeating: 0, count: 8)
        var n: UInt32 = 0
        CGGetActiveDisplayList(8, &ids, &n)
        let area = r.width * r.height
        guard area > 0 else { return 0 }
        var seen: CGFloat = 0
        for d in ids.prefix(Int(n)) {
            let x = r.intersection(CGDisplayBounds(d))
            if !x.isNull { seen += x.width * x.height }
        }
        return min(1, seen / area)
    }
}
