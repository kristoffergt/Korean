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
    /// An entry was dragged to another date: the page's answer
    /// ({ok, text, undo}), for the toast.
    var onMoved: (([String: Any]?) -> Void)?
    /// The wheel over a click window (0.30): the page scrolls the week's
    /// hours (points, more = later) at a screen point.
    var onScroll: ((CGFloat, NSPoint) -> Void)?
    /// While an entry is dragged the panels stay as they are (the one being
    /// dragged from keeps the pointer until it is let go).
    private var dragging = false
    private var moveBusy = false
    private var movePending: CGPoint?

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
        if dragging { return }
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
            p.spotView.onDrag = { [weak self] phase, id, at in self?.drag(phase, id, at) }
            p.spotView.onScroll = { [weak self] dy in self?.onScroll?(dy, NSEvent.mouseLocation) }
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

    /// Desk 0.27 (his ask, 19 Dec: "Make it possible to drag around stuff in
    /// the calendar"): a press on an entry that moves a few points becomes a
    /// drag. The panel it began in keeps the pointer until it is let go (as
    /// any window keeps a press of its own), so the drag goes on across the
    /// desktop; the page draws the ghost and the date under it, and moves the
    /// entry on release. Only entries take a drag; nothing reaches Finder,
    /// so no icon moves.
    private func drag(_ phase: SpotView.DragPhase, _ id: String, _ screen: NSPoint) {
        let p = calendar.pagePoint(screen)
        switch phase {
        case .start:
            dragging = true
            movePending = nil
            Log.write("calendar: drag \(id.prefix(40))")
            calendar.call("return typeof deskDragStart === 'function' ? deskDragStart(id) : null", ["id": id]) { v in
                let r = v as? [String: Any]
                if r?["ok"] as? Bool != true { Log.write("calendar: drag refused (\(r?["reason"] as? String ?? "no answer"))") }
            }
            sendMove(p)
        case .move:
            sendMove(p)
        case .end:
            movePending = nil
            calendar.call("return typeof deskDragEnd === 'function' ? await deskDragEnd(x, y) : null", ["x": p.x, "y": p.y]) { [weak self] v in
                guard let self else { return }
                self.dragging = false
                self.place()
                let r = v as? [String: Any]
                Log.write("calendar: drop at page \(Int(p.x)),\(Int(p.y)) \(r?["ok"] as? Bool == true ? "moved" : "nothing moved (\(r?["reason"] as? String ?? "?"))")")
                self.onMoved?(r)
            }
        }
    }

    /// Testing: a drag from one screen point to another, as the pointer
    /// would send it; the page's answer comes back.
    func testDrag(_ id: String, from: NSPoint, to: NSPoint, done: @escaping ([String: Any]?) -> Void) {
        let keep = onMoved
        onMoved = { [weak self] r in self?.onMoved = keep; done(r) }
        drag(.start, id, from)
        drag(.move, id, NSPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.drag(.end, id, to) }
    }

    /// One point at a time: a point that comes while the page is still
    /// drawing the last waits, and only the newest is sent.
    private func sendMove(_ p: CGPoint) {
        guard !moveBusy else { movePending = p; return }
        moveBusy = true
        calendar.call("return typeof deskDragMove === 'function' ? deskDragMove(x, y) : false", ["x": p.x, "y": p.y]) { [weak self] _ in
            guard let self else { return }
            self.moveBusy = false
            if let next = self.movePending, self.dragging { self.movePending = nil; self.sendMove(next) }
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
    enum DragPhase { case start, move, end }
    /// A drag from an entry (ids "item:..."), with the pointer on screen.
    var onDrag: ((DragPhase, String, NSPoint) -> Void)?
    var onScroll: ((CGFloat) -> Void)?
    private var pressed: String?
    private var downAt: NSPoint?
    private var dragging = false
    private var tracking: NSTrackingArea?

    override func draw(_ dirtyRect: NSRect) {
        // Invisible to the eye, but not empty: the window server sends
        // clicks to a see-through window only where it has drawn something.
        NSColor(white: 0.5, alpha: 0.015).setFill()
        bounds.fill()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func scrollWheel(with event: NSEvent) { onScroll?(DoubleClickWatcher.pageDelta(event)) }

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
    override func mouseExited(with event: NSEvent) {
        if dragging { return }
        pressed = nil
        onHover?(nil, false)
    }

    override func mouseDown(with event: NSEvent) {
        pressed = region(at: local(event))?.id
        downAt = NSEvent.mouseLocation
        dragging = false
        onHover?(pressed, pressed != nil)
    }

    override func mouseDragged(with event: NSEvent) {
        // Four points away from where it was pressed, an entry starts to move.
        if let id = pressed, id.hasPrefix("item:"), let d = downAt, onDrag != nil {
            let p = NSEvent.mouseLocation
            if !dragging && hypot(p.x - d.x, p.y - d.y) >= 4 {
                dragging = true
                onHover?(nil, false)
                onDrag?(.start, id, d)
            }
            if dragging { onDrag?(.move, id, p); return }
        }
        let id = region(at: local(event))?.id
        onHover?(id, id != nil && id == pressed)
    }

    override func mouseUp(with event: NSEvent) {
        if dragging {
            dragging = false
            let id = pressed
            pressed = nil
            downAt = nil
            if let id { onDrag?(.end, id, NSEvent.mouseLocation) }
            return
        }
        downAt = nil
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
