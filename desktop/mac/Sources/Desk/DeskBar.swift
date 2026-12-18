import AppKit

/// The calendar's three buttons (Settings, Widgets, New sticky note) as a
/// small bar at the top middle of the desktop, for when the calendar is not
/// showing (his ask, 18 Dec: "can the other things, like settings, sticky
/// notes, etc. still show up? Maybe in the top middle?"). Same layer as the
/// calendar's click spots: over the icons, under every app window. A press
/// goes to the same handler as the calendar's buttons.
@MainActor
final class DeskBar {
    private let panel = BarPanel()
    private var buttons: [(id: String, button: NSButton)] = []
    /// A press: the button's id, the view and the button's rectangle in it.
    var onAction: ((String, NSView, NSRect) -> Void)?

    init() {
        let glass = NSVisualEffectView()
        glass.material = .hudWindow
        glass.blendingMode = .behindWindow
        glass.state = .active
        glass.wantsLayer = true
        glass.layer?.cornerRadius = 19
        glass.layer?.masksToBounds = true
        let items: [(String, String, String)] = [
            ("settings", "gearshape", L("Settings")),
            ("widgets", "square.grid.2x2", L("Widgets")),
            ("note", "note.text.badge.plus", L("New sticky note")),
            ("notes", "list.bullet.rectangle", L("All notes")),
            // Back on the desktop (18 Dec) now that it hides the folders too.
            ("desktop", "monitor", L("Show desktop")),
        ]
        let cfg = NSImage.SymbolConfiguration(pointSize: 15, weight: .regular)
        var views: [NSView] = []
        for (id, symbol, label) in items {
            let b = NSButton(frame: NSRect(x: 0, y: 0, width: 34, height: 30))
            b.isBordered = false
            b.bezelStyle = .regularSquare
            b.image = symbol == "monitor" ? Self.monitorIcon(18) : NSImage(systemSymbolName: symbol, accessibilityDescription: label)?.withSymbolConfiguration(cfg)
            b.imagePosition = .imageOnly
            b.contentTintColor = .labelColor
            b.toolTip = label
            b.setAccessibilityLabel(label)
            b.target = self
            b.action = #selector(pressed(_:))
            b.widthAnchor.constraint(equalToConstant: 34).isActive = true
            b.heightAnchor.constraint(equalToConstant: 30).isActive = true
            buttons.append((id, b))
            views.append(b)
        }
        let row = NSStackView(views: views)
        row.spacing = 4
        row.edgeInsets = NSEdgeInsets(top: 4, left: 8, bottom: 4, right: 8)
        row.translatesAutoresizingMaskIntoConstraints = false
        glass.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: glass.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: glass.trailingAnchor),
            row.topAnchor.constraint(equalTo: glass.topAnchor),
            row.bottomAnchor.constraint(equalTo: glass.bottomAnchor),
        ])
        panel.contentView = glass
        glass.layoutSubtreeIfNeeded()
        panel.setContentSize(row.fittingSize)
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.place() }
        }
    }

    /// Show desktop's mark: a monitor on its stand, drawn as the site's
    /// line icons (24-unit grid, 2-unit round strokes). SF Symbols' monitor
    /// ("display") is filled, unlike the other marks.
    static func monitorIcon(_ size: CGFloat) -> NSImage {
        let img = NSImage(size: NSSize(width: size, height: size), flipped: true) { r in
            let k = r.width / 24
            NSColor.black.setStroke()
            let screen = NSBezierPath(roundedRect: NSRect(x: 3 * k, y: 4 * k, width: 18 * k, height: 12 * k), xRadius: 2 * k, yRadius: 2 * k)
            let stand = NSBezierPath()
            stand.move(to: NSPoint(x: 12 * k, y: 16 * k)); stand.line(to: NSPoint(x: 12 * k, y: 20 * k))
            stand.move(to: NSPoint(x: 8 * k, y: 20 * k)); stand.line(to: NSPoint(x: 16 * k, y: 20 * k))
            for p in [screen, stand] { p.lineWidth = 1.5 * r.width / 18; p.lineCapStyle = .round; p.lineJoinStyle = .round; p.stroke() }
            return true
        }
        img.isTemplate = true
        return img
    }

    /// Show desktop is on: its mark in the site's "on" green (the calendar's
    /// today colour, lighter on a dark bar), as the page lights its button.
    static let onGreen = NSColor(name: nil) { a in
        a.bestMatch(from: [.darkAqua, .vibrantDark]) != nil
            ? NSColor(srgbRed: 0x8f / 255, green: 0xc4 / 255, blue: 0xaa / 255, alpha: 1)
            : NSColor(srgbRed: 0x4f / 255, green: 0x75 / 255, blue: 0x63 / 255, alpha: 1)
    }

    func setDesktopShown(_ on: Bool) {
        guard let b = buttons.first(where: { $0.id == "desktop" })?.button else { return }
        b.contentTintColor = on ? Self.onGreen : .labelColor
        b.setAccessibilityValue(on ? "on" : "off")
    }

    /// Shown while the calendar is not, unless everything is hidden.
    func sync(calendarShown: Bool) {
        let want = !calendarShown && !Prefs.allHidden
        if want {
            place()
            panel.orderFrontRegardless()
        } else {
            panel.orderOut(nil)
        }
    }

    private func place() {
        guard let screen = NSScreen.main else { return }
        let area = screen.visibleFrame
        let s = panel.frame.size
        panel.setFrameOrigin(NSPoint(x: area.midX - s.width / 2, y: area.maxY - s.height - 10))
    }

    @objc private func pressed(_ sender: NSButton) {
        guard let id = buttons.first(where: { $0.button === sender })?.id, let v = panel.contentView else { return }
        onAction?(id, v, sender.convert(sender.bounds, to: v))
    }

    /// Testing: the bar drawn to a file.
    func draw(to url: URL) {
        guard let v = panel.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}

final class BarPanel: NSPanel {
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 140, height: 38),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovable = false
        level = DesktopCover.level(Self.baseLevel)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        NotificationCenter.default.addObserver(self, selector: #selector(coverChanged), name: .deskDesktopShown, object: nil)
    }

    static let baseLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
    @objc private func coverChanged() { level = DesktopCover.level(Self.baseLevel) }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
