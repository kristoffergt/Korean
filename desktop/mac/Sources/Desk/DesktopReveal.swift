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
    /// button or key brings them all back where they were. The holders'
    /// count above is left alone.
    static func userToggle(_ why: String) {
        guard send != nil else { Log.write("show desktop (\(why)): not available on this Mac"); return }
        toggle()
        Log.write("show desktop (\(why))")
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
