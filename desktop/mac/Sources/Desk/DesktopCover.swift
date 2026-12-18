import AppKit

extension Notification.Name {
    /// Show desktop or its cover changed: Desk's own windows set their level
    /// (DesktopCover.level) and sticky notes their Show Desktop behaviour.
    static let deskDesktopShown = Notification.Name("deskDesktopShown")
}

/// Show desktop hides the desktop's folders too (his words, 18 Dec: a Show
/// desktop button on the desktop makes sense only if "this one specifically
/// hides all folders while you have it clicked"): one window per screen
/// just over Finder's icons that draws that screen's own wallpaper, so the
/// icons vanish at once and come back with the next press. Nothing restarts.
/// A dynamic or moving wallpaper gets no cover (it would turn still); see
/// Wallpaper.movingReason. Clicks go through it. Desk's own windows that
/// sit at or under it (calendar, click spots, top bar, widgets, notes behind
/// the icons) go up by the same step while it is up, so their order holds.
@MainActor
enum DesktopCover {
    private(set) static var isUp = false
    private static var panels: [CoverPanel] = []
    /// A newer show or hide makes an older picture load land nowhere.
    private static var token = 0
    private static var watching = false

    private static let desktopLevel = Int(CGWindowLevelForKey(.desktopWindow))
    private static let iconLevel = Int(CGWindowLevelForKey(.desktopIconWindow))
    static var coverLevel: NSWindow.Level { NSWindow.Level(rawValue: iconLevel + 1) }

    /// One of Desk's own window levels, lifted over the cover while it is up:
    /// everything from the calendar (desktop + 1) to the icons + 1 moves up
    /// by the same step, so the calendar lands just over the cover.
    static func level(_ base: NSWindow.Level) -> NSWindow.Level {
        guard isUp, base.rawValue <= iconLevel + 1 else { return base }
        return NSWindow.Level(rawValue: base.rawValue + (iconLevel + 1 - desktopLevel))
    }

    static func show(_ why: String) {
        watch()
        token += 1
        let t = token
        let jobs = Handoff(NSScreen.screens.map { s in
            (screen: s, url: NSWorkspace.shared.desktopImageURL(for: s), options: NSWorkspace.shared.desktopImageOptions(for: s) ?? [:],
             size: s.frame.size, scale: s.backingScaleFactor)
        })
        // Decoded off the main thread (a phone photo takes a moment).
        DispatchQueue.global(qos: .userInteractive).async {
            let pics = Handoff(jobs.value.map { j in (j.screen, Wallpaper.load(url: j.url, options: j.options, size: j.size, scale: j.scale)) })
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard t == token else { return }
                    var made: [CoverPanel] = []
                    for (screen, r) in pics.value {
                        Log.write("cover (\(why)): \(screen.localizedName): \(r.wallpaper == nil ? "none, " : "")\(r.why)")
                        if let w = r.wallpaper { made.append(CoverPanel(screen: screen, wallpaper: w)) }
                    }
                    for p in panels { p.orderOut(nil) }
                    panels = made
                    let was = isUp
                    isUp = !made.isEmpty
                    // Desk's windows go up first, then the cover slides in under them.
                    if isUp != was { NotificationCenter.default.post(name: .deskDesktopShown, object: nil) }
                    for p in made { p.orderFrontRegardless() }
                }
            }
        }
    }

    static func hide(_ why: String) {
        token += 1
        guard isUp || !panels.isEmpty else { return }
        for p in panels { p.orderOut(nil) }
        panels = []
        isUp = false
        Log.write("cover: gone (\(why))")
        NotificationCenter.default.post(name: .deskDesktopShown, object: nil)
    }

    /// Another space or a screen change: each screen's picture again.
    private static func watch() {
        guard !watching else { return }
        watching = true
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { if isUp { show("another space") } }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { if isUp { show("screens changed") } }
        }
    }
}

/// Hands a value to the picture thread and back (read by one side at a time).
private final class Handoff<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}

/// The cover on one screen: borderless, never key, never activating Desk,
/// clicks pass through, on every space, left alone by Show Desktop.
final class CoverPanel: NSPanel {
    init(screen: NSScreen, wallpaper: Wallpaper) {
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        isOpaque = true
        backgroundColor = wallpaper.fill
        hasShadow = false
        // Catches clicks, so a click on the covered desktop never reaches a
        // hidden folder underneath (a double-click there would open it unseen).
        ignoresMouseEvents = false
        isMovable = false
        animationBehavior = .none
        level = DesktopCover.coverLevel
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        let v = CoverView(frame: NSRect(origin: .zero, size: screen.frame.size))
        v.wallpaper = wallpaper
        contentView = v
        setFrame(screen.frame, display: false)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class CoverView: NSView {
    var wallpaper: Wallpaper?
    override var isOpaque: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let w = wallpaper, let ctx = NSGraphicsContext.current?.cgContext else { return }
        w.draw(in: ctx, size: bounds.size)
    }
}
