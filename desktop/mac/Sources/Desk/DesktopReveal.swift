import AppKit

/// Shows the whole desktop while at least one holder wants it (the bubble
/// that opening Desk shows, the settings window), through macOS's own Show
/// Desktop: every window glides to the screen's edges and back, as with the
/// gesture. His asks, 17 and 18 Dec: setup "shows the whole home screen",
/// opening Desk should make you look at the desktop, and hiding the apps one
/// by one was jarring (they blinked away in turn, Finder came to the front
/// with its windows, and all of it snapped back at once).
/// Show Desktop is a toggle with no state to read, so Desk notes where the
/// other apps' windows were; when the last holder lets go it sends the
/// toggle again only while those windows are still pushed aside (a click on
/// a window or the desktop may already have brought them back). Seen on his
/// Mac 18 Dec: windows moved aside, a Desk panel opened on top without
/// ending it, the second toggle put every window back where it was.
@MainActor
enum DesktopReveal {
    private static var holders = 0
    private static var before: [Int: CGRect] = [:]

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

    static func begin(_ why: String) {
        holders += 1
        guard holders == 1 else { return }
        before = frames()
        guard !before.isEmpty, send != nil else { Log.write("desktop: \(why), nothing to move aside"); return }
        toggle()
        Log.write("desktop: \(why) moved \(before.count) windows aside")
    }

    static func end(_ why: String) {
        guard holders > 0 else { return }
        holders -= 1
        guard holders == 0, !before.isEmpty else { return }
        let now = frames()
        let aside = before.filter { n, r in now[n].map { $0.origin != r.origin } ?? false }.count
        if aside > 0 { toggle() }
        Log.write("desktop: \(why), \(aside > 0 ? "windows brought back" : "windows were already back")")
        before = [:]
    }
}
