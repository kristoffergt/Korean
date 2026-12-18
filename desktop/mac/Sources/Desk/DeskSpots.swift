import AppKit

/// The calendar's clickable parts: the small buttons after the month's name
/// (Desk settings, widgets, a new sticky note) and the sign-in box with its ✕.
///
/// The calendar window takes no clicks at all, so Finder's icons and the
/// empty desktop under it keep working (and DoubleClick.swift hears the
/// double-clicks from outside). Rather than let that window take clicks, the
/// page draws the buttons and tells the app where they are (message
/// "spots": groups of regions, in the page's points), and the app lays a
/// small borderless panel of its own over each group, just above Finder's
/// icons (desktop icon level + 1, the widgets' "In front of icons") and
/// under every app window. Only those few rectangles take clicks; the rest
/// of the desktop is untouched. A click in one of Desk's own windows never
/// reaches the double-click watcher (a global monitor hears other apps' events
/// only), so pressing a button cannot also add an entry.
///
/// The panel draws nothing the eye can see (a 1.5 % fill, so the window
/// server routes clicks to it); the pointer's place goes back to the page
/// (deskSpotHover), which draws the hover and the press in its own look.
@MainActor
final class DeskSpots {
    struct Region { let id: String; let label: String; let rect: CGRect }
    struct Group { let id: String; let rect: CGRect; let regions: [Region] }

    private let calendar: CalendarController
    private var panels: [String: SpotPanel] = [:]
    private var groups: [Group] = []
    /// While the calendar is not shown, nothing takes clicks.
    var shown = true { didSet { if shown != oldValue { place() } } }
    /// A press on a region: its id, the view and the region's rectangle in it.
    var onAction: ((String, NSView, NSRect) -> Void)?

    /// Where the desktop's icons are (page points), or nil when Desk does not
    /// know. An entry or a "+3" takes a click only where no icon can be: with
    /// the icons unknown, none does (a double-click still edits it).
    var icons: () -> [CGRect]? = { nil }

    init(calendar: CalendarController) { self.calendar = calendar }

    /// Groups that may sit where an icon is: kept only clear of every known icon.
    private func clearOfIcons(_ all: [Group]) -> [Group] {
        let known = icons()
        return all.filter { g in
            guard g.id.hasPrefix("item:") || g.id.hasPrefix("more:") else { return true }
            guard let known else { return false }
            return !known.contains { $0.intersects(g.rect) }
        }
    }

    /// The page's "spots" message.
    func update(_ data: [String: Any]) {
        func rect(_ d: [String: Any]) -> CGRect? {
            guard let l = (d["l"] as? NSNumber)?.doubleValue, let t = (d["t"] as? NSNumber)?.doubleValue,
                  let w = (d["w"] as? NSNumber)?.doubleValue, let h = (d["h"] as? NSNumber)?.doubleValue, w > 0, h > 0 else { return nil }
            return CGRect(x: l, y: t, width: w, height: h)
        }
        groups = (data["groups"] as? [[String: Any]] ?? []).compactMap { g in
            guard let id = g["id"] as? String, let r = rect(g) else { return nil }
            let regions = (g["regions"] as? [[String: Any]] ?? []).compactMap { x -> Region? in
                guard let rid = x["id"] as? String, let rr = rect(x) else { return nil }
                return Region(id: rid, label: x["label"] as? String ?? "", rect: rr)
            }
            return Group(id: id, rect: r, regions: regions)
        }
        place()
    }

    /// The calendar reloads: what the old page said no longer holds.
    func clear() { groups = []; place() }

    /// The calendar window moved (another screen, the Dock): the same page
    /// points are somewhere else on screen.
    func place() {
        let live = shown ? clearOfIcons(groups) : []
        let ids = Set(live.map(\.id))
        for (id, p) in panels where !ids.contains(id) { p.orderOut(nil); panels[id] = nil }
        let frame = calendar.window.frame
        for g in live {
            let screen = NSRect(x: frame.minX + g.rect.minX, y: frame.maxY - g.rect.maxY, width: g.rect.width, height: g.rect.height)
            let p = panels[g.id] ?? SpotPanel()
            panels[g.id] = p
            p.spotView.onHover = { [weak self] id, press in self?.hover(id, press) }
            p.spotView.onPress = { [weak self] id, view, r in self?.onAction?(id, view, r) }
            // Regions in the panel's own coordinates (bottom-left origin).
            p.spotView.regions = g.regions.map { r in
                Region(id: r.id, label: r.label,
                       rect: CGRect(x: r.rect.minX - g.rect.minX, y: g.rect.maxY - r.rect.maxY, width: r.rect.width, height: r.rect.height))
            }
            p.setFrame(screen, display: true)
            p.setAccessibilityLabel(g.regions.first?.label)
            p.orderFront(nil)
        }
    }

    private var lastHover = ""
    private func hover(_ id: String?, _ press: Bool) {
        let key = "\(id ?? "")|\(press)"
        guard key != lastHover else { return }
        lastHover = key
        calendar.call("return typeof deskSpotHover === 'function' ? deskSpotHover(id, press) : false", ["id": id ?? "", "press": press]) { _ in }
    }

    /// Testing: the panels' rectangles on screen, by group.
    var frames: [String: [Double]] {
        panels.mapValues { [$0.frame.minX, $0.frame.minY, $0.frame.width, $0.frame.height].map(Double.init) }
    }
}

/// One click window: borderless, never key, never activating Desk.
@MainActor
final class SpotPanel: NSPanel {
    let spotView = SpotView()

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = false
        isMovable = false
        level = DesktopCover.level(Self.baseLevel)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        contentView = spotView
        NotificationCenter.default.addObserver(self, selector: #selector(coverChanged), name: .deskDesktopShown, object: nil)
    }

    static let baseLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
    @objc private func coverChanged() { level = DesktopCover.level(Self.baseLevel) }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Finds the region under the pointer (the last one listed wins: the page
/// lists the outer box first, the ✕ inside it after).
@MainActor
final class SpotView: NSView {
    var regions: [DeskSpots.Region] = [] { didSet { rebuildAccessibility() } }
    var onHover: ((String?, Bool) -> Void)?
    var onPress: ((String, NSView, NSRect) -> Void)?
    private var pressed: String?
    private var tracking: NSTrackingArea?

    override func draw(_ dirtyRect: NSRect) {
        // Invisible to the eye, but not empty: the window server sends
        // clicks to a see-through window only where it has drawn something.
        NSColor(white: 0.5, alpha: 0.015).setFill()
        bounds.fill()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(t)
        tracking = t
    }

    private func region(at p: NSPoint) -> DeskSpots.Region? { regions.last { $0.rect.contains(p) } }
    private func local(_ e: NSEvent) -> NSPoint { convert(e.locationInWindow, from: nil) }

    override func mouseEntered(with event: NSEvent) { onHover?(region(at: local(event))?.id, false) }
    override func mouseMoved(with event: NSEvent) { onHover?(region(at: local(event))?.id, pressed != nil) }
    override func mouseExited(with event: NSEvent) { pressed = nil; onHover?(nil, false) }

    override func mouseDown(with event: NSEvent) {
        pressed = region(at: local(event))?.id
        onHover?(pressed, pressed != nil)
    }

    override func mouseDragged(with event: NSEvent) {
        let id = region(at: local(event))?.id
        onHover?(id, id != nil && id == pressed)
    }

    override func mouseUp(with event: NSEvent) {
        let r = region(at: local(event))
        let was = pressed
        pressed = nil
        onHover?(r?.id, false)
        guard let r, r.id == was else { return }
        onPress?(r.id, self, r.rect)
    }

    // VoiceOver: each region is a button with the page's own label.
    private func rebuildAccessibility() {
        let els: [NSAccessibilityElement] = regions.map { r in
            let e = SpotAccessibility(region: r) { [weak self] in
                guard let self else { return }
                self.onPress?(r.id, self, r.rect)
            }
            e.setAccessibilityParent(self)
            e.setAccessibilityFrameInParentSpace(r.rect)
            return e
        }
        setAccessibilityChildren(els)
    }
    override func isAccessibilityElement() -> Bool { false }
}

final class SpotAccessibility: NSAccessibilityElement {
    private let press: () -> Void
    init(region: DeskSpots.Region, press: @escaping () -> Void) {
        self.press = press
        super.init()
        setAccessibilityRole(.button)
        setAccessibilityLabel(region.label)
    }
    override func accessibilityPerformPress() -> Bool { press(); return true }
}
