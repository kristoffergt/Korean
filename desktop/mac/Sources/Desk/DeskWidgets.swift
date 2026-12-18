import AppKit
import SwiftUI
import WidgetKit

// Desk's desktop widgets: the iPhone app's widgets on the Mac desktop. The
// calendar's web view (already signed in, already holding the data) sends
// the same snapshot the iPhone's widgets get (page `deskWidgetsNow`, message
// "snapshot") whenever its data changes; every widget is drawn here by the
// iPhone's own SwiftUI views (ios/Shared, linked in as Shared/). No widget
// runs a web page: one panel with one hosting view each.

enum DeskWidgetKind: String, CaseIterable, Codable {
    case todo, upNext, day, week, month, year, study, classes, jobs, closing, reading, trip, countdown, overview

    /// The iPhone widget's own name (ios/Shared/L10n.swift).
    var nameKey: String {
        switch self {
        case .todo: "wTodoName"
        case .upNext: "wUpNextName"
        case .day: "wDayName"
        case .week: "wWeekName"
        case .month: "wMonthName"
        case .year: "wYearName"
        case .study: "wStudyName"
        case .classes: "wClassesName"
        case .jobs: "wJobsName"
        case .closing: "boardTitle"
        case .reading: "wReadingName"
        case .trip: "wTripName"
        case .countdown: "wCountName"
        case .overview: "wOverviewName"
        }
    }

    /// The sizes the iPhone offers for it.
    var sizes: [DeskWidgetSize] {
        switch self {
        case .todo, .classes, .jobs, .trip: [.small, .medium, .large]
        case .upNext, .year, .closing, .reading, .countdown: [.small, .medium]
        case .day, .week: [.medium, .large]
        case .month: [.large]
        case .study: [.small]
        case .overview: [.extraLarge]
        }
    }

    var defaultSize: DeskWidgetSize {
        switch self {
        case .todo, .upNext, .day, .week, .classes, .jobs, .closing, .reading, .trip, .countdown: sizes.contains(.medium) ? .medium : sizes[0]
        default: sizes[0]
        }
    }

    /// Where a click on the widget goes (the iPhone widget's widgetURL).
    func link(_ snapshot: Snapshot?, now: Date) -> URL {
        let today = DayKey.of(now)
        switch self {
        case .todo, .upNext, .study: return WidgetLink.todos()
        case .day, .month, .year, .overview: return WidgetLink.calendar(today)
        case .week: return WidgetLink.calendar(today, week: true)
        case .classes: return WidgetLink.tab("yonsei", "courses")
        case .jobs: return WidgetLink.tab("jobs", "applications")
        case .closing: return WidgetLink.tab("jobs", "jobboard")
        case .reading: return WidgetLink.tab("reading", "books")
        case .trip, .countdown: return WidgetLink.trip(snapshot?.trip?.id)
        }
    }
}

enum DeskWidgetSize: String, Codable {
    case small, medium, large, extraLarge

    /// The iPhone's home screen sizes, so the views lay out as they do there.
    var points: CGSize {
        switch self {
        case .small: CGSize(width: 170, height: 170)
        case .medium: CGSize(width: 364, height: 170)
        case .large: CGSize(width: 364, height: 382)
        case .extraLarge: CGSize(width: 364, height: 600)
        }
    }

    var family: WidgetFamily {
        switch self {
        case .small: .systemSmall
        case .medium: .systemMedium
        case .large, .extraLarge: .systemLarge
        }
    }

    var title: String {
        switch self {
        case .small: L("Small")
        case .medium: L("Medium")
        case .large, .extraLarge: L("Large")
        }
    }
}

/// Where a widget sits: under Finder's icons (like the calendar; clicks go
/// to the icons), on the desktop over the icons (behind every app window),
/// or over every window.
enum DeskWidgetLayer: String, Codable, CaseIterable {
    case behindIcons, inFront, above

    var title: String {
        switch self {
        case .behindIcons: L("Behind icons")
        case .inFront: L("In front of icons")
        case .above: L("Above windows")
        }
    }

    var level: NSWindow.Level {
        switch self {
        // Just over the calendar (desktop level + 1), under the icons.
        case .behindIcons: NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) - 1)
        case .inFront: NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        case .above: .floating
        }
    }
}

/// The widget's look: the Mac's frosted material, the site's card, or the
/// words alone with a soft shadow (reads on any wallpaper).
enum DeskWidgetLook: String, Codable, CaseIterable {
    case glass, paper, minimal

    var title: String {
        switch self {
        case .glass: L("Glass")
        case .paper: L("Paper")
        case .minimal: L("Minimal")
        }
    }
}

struct DeskWidgetConfig: Codable, Equatable {
    var kind: DeskWidgetKind
    var size: DeskWidgetSize
    var layer: DeskWidgetLayer = .inFront
    var look: DeskWidgetLook = .glass
    /// How much of the background shows (1, 0.85, 0.7, 0.5); never the words.
    var alpha: Double = 1
    /// The To-do widget's list (ListKind raw value).
    var list: String = ListKind.today.rawValue
    /// Its top-left corner per screen (screen key -> [x, y], AppKit points).
    var frames: [String: [Double]] = [:]

    init(kind: DeskWidgetKind, size: DeskWidgetSize? = nil) {
        self.kind = kind
        self.size = size ?? kind.defaultSize
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(DeskWidgetKind.self, forKey: .kind)
        size = (try? c.decodeIfPresent(DeskWidgetSize.self, forKey: .size)) ?? kind.defaultSize
        if !kind.sizes.contains(size) { size = kind.defaultSize }
        layer = (try? c.decodeIfPresent(DeskWidgetLayer.self, forKey: .layer)) ?? .inFront
        look = (try? c.decodeIfPresent(DeskWidgetLook.self, forKey: .look)) ?? .glass
        alpha = (try? c.decodeIfPresent(Double.self, forKey: .alpha)) ?? 1
        list = (try? c.decodeIfPresent(String.self, forKey: .list)) ?? ListKind.today.rawValue
        frames = (try? c.decodeIfPresent([String: [Double]].self, forKey: .frames)) ?? [:]
    }
}

extension Prefs {
    /// The widgets that are open, with their settings and places.
    static var widgets: [DeskWidgetConfig] {
        get {
            guard let data = d.data(forKey: "deskWidgets") else { return [] }
            return (try? JSONDecoder().decode([DeskWidgetConfig].self, from: data)) ?? []
        }
        set { d.set(try? JSONEncoder().encode(newValue), forKey: "deskWidgets") }
    }
    /// The first run's two widgets (To-do and Up next) have been put out.
    static var widgetsSeeded: Bool {
        get { d.bool(forKey: "widgetsSeeded") }
        set { d.set(newValue, forKey: "widgetsSeeded") }
    }
}

// MARK: - The store: the page's snapshot, the open widgets

@MainActor
final class DeskWidgetStore: ObservableObject {
    @Published private(set) var snapshot: Snapshot?
    @Published private(set) var now = Date()
    private(set) var configs: [DeskWidgetConfig]
    private var panels: [DeskWidgetKind: DeskWidgetPanel] = [:]
    private let calendar: CalendarController
    private let open: (URL) -> Void
    private var clock: Timer?
    /// A test copy fed `Snapshot.sample` keeps it (the page's are ignored).
    private var fixed = false
    /// Hide everything: the panels are put away, the list stays as it is.
    private(set) var suspended = Prefs.allHidden
    /// A widget turned on while everything is hidden: the app ends the hidden state.
    var onWantShown: (() -> Void)?
    static var isTestCopy: Bool { Bundle.main.bundleIdentifier?.hasSuffix(".test") == true }

    init(calendar: CalendarController, open: @escaping (URL) -> Void) {
        self.calendar = calendar
        self.open = open
        configs = Prefs.widgets
    }

    var lang: String { L10n.lang(snapshot?.lang) }

    func name(_ kind: DeskWidgetKind) -> String { L10n.t(kind.nameKey, lang) }

    func start() {
        // Test copies only: `-testWidgets todo,upNext,...` (or `none`) opens
        // exactly those, `-sampleSnapshot YES` draws them from the iPhone's
        // sample day.
        if Self.isTestCopy, let list = Prefs.d.string(forKey: "testWidgets") {
            configs = list == "none" ? [] : list.split(separator: ",").compactMap { DeskWidgetKind(rawValue: String($0)) }.map { DeskWidgetConfig(kind: $0) }
            Prefs.widgetsSeeded = true
        }
        if Self.isTestCopy && Prefs.d.bool(forKey: "sampleSnapshot") {
            snapshot = .sample
            fixed = true
        }
        if !Prefs.widgetsSeeded {
            Prefs.widgetsSeeded = true
            configs = [DeskWidgetConfig(kind: .todo), DeskWidgetConfig(kind: .upNext)]
            save()
            Log.write("widgets: first run, To-do and Up next put out")
        }
        for c in configs { show(c) }
        // The views read the time from `now`: a new minute moves "next" on,
        // a new day moves today.
        clock = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.now = Date() }
        }
        Log.write("widgets: \(configs.count) open (\(configs.map(\.kind.rawValue).joined(separator: ", ")))")
    }

    /// The page's snapshot (message "snapshot").
    func receive(_ data: [String: Any]) {
        guard !fixed, let json = try? JSONSerialization.data(withJSONObject: data),
              var s = try? JSONDecoder().decode(Snapshot.self, from: json) else { return }
        s.made = 0
        if s != snapshot { snapshot = s }
    }

    /// The page went to another account, or signed out: what is drawn goes.
    func pageState(signedIn: Bool) {
        if fixed { return }
        if !signedIn { snapshot = Snapshot() }
        if !configs.isEmpty { calendar.call("return typeof deskWidgetsResend === 'function' ? deskWidgetsResend() : false") { _ in } }
    }

    func isOpen(_ kind: DeskWidgetKind) -> Bool { configs.contains { $0.kind == kind } }
    func config(_ kind: DeskWidgetKind) -> DeskWidgetConfig? { configs.first { $0.kind == kind } }

    func toggle(_ kind: DeskWidgetKind) {
        if isOpen(kind) {
            configs.removeAll { $0.kind == kind }
            panels.removeValue(forKey: kind)?.close()
            Log.write("widgets: \(kind.rawValue) hidden")
        } else {
            let c = DeskWidgetConfig(kind: kind)
            configs.append(c)
            show(c)
            Log.write("widgets: \(kind.rawValue) shown")
            calendar.call("return typeof deskWidgetsResend === 'function' ? deskWidgetsResend() : false") { _ in }
            if suspended { onWantShown?() }
        }
        save()
    }

    /// Hide everything / Show everything.
    func setSuspended(_ on: Bool) {
        suspended = on
        for p in panels.values { if on { p.orderOut(nil) } else { p.orderFront(nil) } }
    }

    /// Testing: the open panels (for the hidden-state check).
    var visiblePanels: Int { panels.values.filter(\.isVisible).count }

    func change(_ kind: DeskWidgetKind, _ edit: (inout DeskWidgetConfig) -> Void) {
        guard let i = configs.firstIndex(where: { $0.kind == kind }) else { return }
        edit(&configs[i])
        save()
        panels[kind]?.apply(configs[i])
        let c = configs[i]
        Log.write("widgets: \(kind.rawValue) set to \(c.size.rawValue), \(c.layer.rawValue), \(c.look.rawValue), \(Int(c.alpha * 100))%")
    }

    private func save() { Prefs.widgets = configs }

    private func show(_ c: DeskWidgetConfig) {
        let p = DeskWidgetPanel(kind: c.kind, store: self)
        panels[c.kind] = p
        p.apply(c)
        if !suspended { p.orderFront(nil) }
    }

    /// The panel was dragged: its corner is kept for the screen it is on.
    func moved(_ kind: DeskWidgetKind, frame: NSRect) {
        guard let i = configs.firstIndex(where: { $0.kind == kind }) else { return }
        let screen = NSScreen.screens.first { $0.frame.intersects(frame) } ?? NSScreen.main
        configs[i].frames[Self.screenKey(screen)] = [frame.minX, frame.maxY]
        save()
    }

    static func screenKey(_ s: NSScreen?) -> String {
        guard let s else { return "main" }
        return "\(s.localizedName) \(Int(s.frame.width))x\(Int(s.frame.height))"
    }

    /// The saved corner on the main screen, or a place on its right side,
    /// under the widgets already there (clear of the calendar's month,
    /// which sits in the middle).
    func origin(for c: DeskWidgetConfig) -> NSPoint {
        let screen = NSScreen.main
        let vis = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = c.size.points
        if let f = c.frames[Self.screenKey(screen)], f.count == 2 {
            let p = NSPoint(x: f[0], y: f[1] - size.height)
            if vis.insetBy(dx: -size.width / 2, dy: -size.height / 2).contains(NSPoint(x: p.x + size.width / 2, y: p.y + size.height / 2)) { return p }
        }
        var top = vis.maxY - 20
        for other in configs where other.kind != c.kind {
            guard let p = panels[other.kind], p.isVisible, p.frame.minX > vis.maxX - 420 else { continue }
            top = min(top, p.frame.minY - 14)
        }
        if top - size.height < vis.minY { top = vis.maxY - 20 }
        return NSPoint(x: vis.maxX - size.width - 20, y: top - size.height)
    }

    // MARK: what a widget does

    func openLink(_ kind: DeskWidgetKind) { open(kind.link(snapshot, now: now)) }

    func openURL(_ url: URL) {
        if url.scheme == "kristoffergt" {
            if url.host == "go" { open(url) }
            return
        }
        if url.scheme == "https" { NSWorkspace.shared.open(url) }
    }

    /// A box ticked in the To-do widget: shown at once, then the page's own
    /// toggle; if the page refuses, the box goes back.
    func tick(_ id: String, done: Bool) {
        guard var s = snapshot, let i = s.todos.firstIndex(where: { $0.id == id }) else { return }
        let before = s.todos[i]
        s.todos[i].x = done
        s.todos[i].xd = done ? DayKey.of(Date()) : nil
        snapshot = s
        Log.write("widgets: to-do \(done ? "ticked" : "unticked")")
        if fixed { return }
        calendar.call("return typeof deskTodoTick === 'function' ? await deskTodoTick(id, done) : false", ["id": id, "done": done]) { [weak self] v in
            guard let self, (v as? Bool) != true, var s = self.snapshot, let j = s.todos.firstIndex(where: { $0.id == id }) else { return }
            s.todos[j] = before
            self.snapshot = s
            Log.write("widgets: the page did not take the tick")
        }
    }

    // MARK: menus

    /// The Widgets submenu of the menu bar menu: a checkmark per kind, then
    /// each open widget's own settings.
    func menuItem() -> NSMenuItem {
        let item = NSMenuItem(title: L("Widgets"), action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for kind in DeskWidgetKind.allCases {
            sub.addItem(ActionItem(name(kind), on: isOpen(kind)) { [weak self] in self?.toggle(kind) })
        }
        let open = configs.map(\.kind)
        if !open.isEmpty { sub.addItem(.separator()) }
        for kind in open {
            let i = NSMenuItem(title: name(kind), action: nil, keyEquivalent: "")
            i.submenu = optionsMenu(kind)
            sub.addItem(i)
        }
        item.submenu = sub
        return item
    }

    /// One widget's settings: its right-click menu, and its entry in Widgets.
    func optionsMenu(_ kind: DeskWidgetKind) -> NSMenu {
        let m = NSMenu()
        guard let c = config(kind) else { return m }
        func group(_ title: String, _ items: [NSMenuItem]) {
            let g = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let s = NSMenu()
            items.forEach(s.addItem)
            g.submenu = s
            m.addItem(g)
        }
        if kind.sizes.count > 1 {
            group(L("Size"), kind.sizes.map { size in ActionItem(size.title, on: c.size == size) { [weak self] in self?.change(kind) { $0.size = size } } })
        }
        if kind == .todo {
            group(L("List"), ListKind.allCases.map { list in
                ActionItem(L10n.t(list.titleKey, lang), on: c.list == list.rawValue) { [weak self] in self?.change(kind) { $0.list = list.rawValue } }
            })
        }
        group(L("Where it sits"), DeskWidgetLayer.allCases.map { layer in ActionItem(layer.title, on: c.layer == layer) { [weak self] in self?.change(kind) { $0.layer = layer } } })
        group(L("Look"), DeskWidgetLook.allCases.map { look in ActionItem(look.title, on: c.look == look) { [weak self] in self?.change(kind) { $0.look = look } } })
        // Minimal has no background to see through.
        if c.look != .minimal {
            let pct = NumberFormatter()
            pct.numberStyle = .percent
            pct.locale = L10n.locale(Locale.preferredLanguages.first.map { L10n.lang($0) } ?? "en")
            group(L("See-through"), [1.0, 0.85, 0.7, 0.5].map { a in
                ActionItem(pct.string(from: NSNumber(value: a)) ?? "\(Int(a * 100))%", on: abs(c.alpha - a) < 0.01) { [weak self] in self?.change(kind) { $0.alpha = a } }
            })
        }
        m.addItem(.separator())
        m.addItem(ActionItem(L("Hide this widget"), on: nil) { [weak self] in self?.toggle(kind) })
        return m
    }

    // MARK: pictures (testing)

    /// The open panels as on screen over a plain desktop colour, the ✕
    /// showing when `hover` (desk-panel-<kind>-hover.png).
    func drawPanels(to dir: String, hover: Bool) {
        for (kind, panel) in panels {
            panel.forceControls = hover
            guard let v = panel.contentView else { continue }
            v.layoutSubtreeIfNeeded(); v.displayIfNeeded()
            guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { continue }
            v.cacheDisplay(in: v.bounds, to: rep)
            let size = NSSize(width: v.bounds.width + 40, height: v.bounds.height + 40)
            let img = NSImage(size: size)
            img.lockFocus()
            NSColor(srgbRed: 0.42, green: 0.55, blue: 0.66, alpha: 1).setFill()
            NSRect(origin: .zero, size: size).fill()
            rep.draw(in: NSRect(x: 20, y: 20, width: v.bounds.width, height: v.bounds.height))
            img.unlockFocus()
            if let tiff = img.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("desk-panel-\(kind.rawValue)\(hover ? "-hover" : "").png"))
            }
            panel.forceControls = false
        }
    }

    /// `-snapshotDir`: every open widget as it is, then each look and the
    /// 70% see-through over a stand-in wallpaper (glass drawn as a blur of
    /// it: a material cannot be drawn off screen).
    func drawPictures(to dir: String) {
        let folder = URL(fileURLWithPath: dir)
        func write(_ view: some View, _ size: CGSize, _ name: String, dark: Bool) {
            let r = ImageRenderer(content: view.frame(width: size.width, height: size.height).environment(\.colorScheme, dark ? .dark : .light))
            r.scale = 2
            var img: NSImage?
            (NSAppearance(named: dark ? .darkAqua : .aqua) ?? NSAppearance.currentDrawing()).performAsCurrentDrawingAppearance { img = r.nsImage }
            guard let tiff = img?.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return }
            try? png.write(to: folder.appendingPathComponent(name))
        }
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        // The open panels as they are on screen (the glass material shows as
        // clear here: it is drawn by the window server).
        for (kind, panel) in panels {
            guard let v = panel.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { continue }
            v.cacheDisplay(in: v.bounds, to: rep)
            if let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: folder.appendingPathComponent("desk-panel-\(kind.rawValue).png"))
            }
        }
        for c in configs {
            let size = c.size.points
            write(DeskWidgetPicture(store: self, config: c), CGSize(width: size.width + 40, height: size.height + 40),
                  "desk-widget-\(c.kind.rawValue)-\(c.size.rawValue).png", dark: dark)
        }
        for look in DeskWidgetLook.allCases {
            for tone in [false, true] {
                var c = DeskWidgetConfig(kind: .todo)
                c.look = look
                let size = c.size.points
                write(DeskWidgetPicture(store: self, config: c), CGSize(width: size.width + 40, height: size.height + 40),
                      "desk-look-\(look.rawValue)-\(tone ? "dark" : "light").png", dark: tone)
            }
        }
        for look in [DeskWidgetLook.glass, .paper] {
            var c = DeskWidgetConfig(kind: .upNext)
            c.look = look
            c.alpha = 0.7
            let size = c.size.points
            write(DeskWidgetPicture(store: self, config: c), CGSize(width: size.width + 40, height: size.height + 40),
                  "desk-seethrough-70-\(look.rawValue).png", dark: dark)
        }
        // Every kind at every size, for a look over all of them.
        for kind in DeskWidgetKind.allCases {
            for size in kind.sizes {
                let c = DeskWidgetConfig(kind: kind, size: size)
                write(DeskWidgetPicture(store: self, config: c), CGSize(width: size.points.width + 40, height: size.points.height + 40),
                      "desk-all-\(kind.rawValue)-\(size.rawValue).png", dark: dark)
            }
        }
    }
}

/// A menu item that runs a closure.
final class ActionItem: NSMenuItem {
    private let run: () -> Void
    init(_ title: String, on: Bool?, _ run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
        if let on { state = on ? .on : .off }
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func fire() { run() }
}

// MARK: - The panel

@MainActor
final class DeskWidgetPanel: NSPanel, NSMenuDelegate {
    let kind: DeskWidgetKind
    private weak var store: DeskWidgetStore?
    private let container = DeskWidgetContainer()
    private let glass = NSVisualEffectView()
    private var host: DeskHostingView<DeskWidgetRoot>?
    private var config: DeskWidgetConfig?
    private var dragFrom: (mouse: NSPoint, origin: NSPoint)?
    /// The ✕ at the top-left, shown while the pointer is over the widget
    /// (as a sticky note's): it hides this widget, as its menu's Hide this widget.
    private let closeButton = WidgetCloseButton()
    private var hovering = false
    /// Testing: the ✕ shown as under the pointer.
    var forceControls = false { didSet { syncClose(animated: false) } }

    init(kind: DeskWidgetKind, store: DeskWidgetStore) {
        self.kind = kind
        self.store = store
        super.init(contentRect: NSRect(origin: .zero, size: kind.defaultSize.points),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        NotificationCenter.default.addObserver(self, selector: #selector(coverChanged), name: .deskDesktopShown, object: nil)
        isMovable = false
        glass.material = .popover
        glass.blendingMode = .behindWindow
        glass.state = .active
        glass.autoresizingMask = [.width, .height]
        container.wantsLayer = true
        container.layer?.cornerRadius = 22
        container.layer?.cornerCurve = .continuous
        container.layer?.masksToBounds = true
        container.addSubview(glass)
        let menu = NSMenu()
        menu.delegate = self
        container.menu = menu
        contentView = container
        closeButton.target = self
        closeButton.action = #selector(hideWidget)
        closeButton.alphaValue = 0
        closeButton.isHidden = true
        container.onHover = { [weak self] inside in self?.hovering = inside; self?.syncClose(animated: true) }
    }

    @objc private func hideWidget() {
        // After the button's own click is done: the panel closes with it.
        let kind = kind
        DispatchQueue.main.async { [weak store] in store?.toggle(kind) }
    }

    private func syncClose(animated: Bool) {
        let on = forceControls || (hovering && config?.layer != .behindIcons)
        let target: CGFloat = on ? 1 : 0
        if on { closeButton.isHidden = false }
        guard closeButton.alphaValue != target else { return }
        if animated {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = on ? 0.15 : 0.25
                closeButton.animator().alphaValue = target
            }, completionHandler: { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if self.closeButton.alphaValue == 0 { self.closeButton.isHidden = true }
                }
            })
        } else {
            closeButton.alphaValue = target
            closeButton.isHidden = !on
        }
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    @objc private func coverChanged() { if let c = config { level = DesktopCover.level(c.layer.level) } }

    func apply(_ c: DeskWidgetConfig) {
        guard let store else { return }
        let old = config
        config = c
        let size = c.size.points
        // A new size keeps the top-left corner; the first time, the saved place.
        let origin: NSPoint
        if let old {
            origin = old.size != c.size ? NSPoint(x: frame.minX, y: frame.maxY - size.height) : frame.origin
        } else {
            origin = store.origin(for: c)
        }
        setFrame(NSRect(origin: origin, size: size), display: true)
        level = DesktopCover.level(c.layer.level)
        // Under the icons the clicks are the icons': settings from the menu bar.
        ignoresMouseEvents = c.layer == .behindIcons
        hasShadow = c.look != .minimal
        glass.isHidden = c.look != .glass
        glass.alphaValue = CGFloat(c.alpha)
        glass.frame = container.bounds
        let root = DeskWidgetRoot(store: store, config: c, panel: self)
        if let host {
            host.rootView = root
        } else {
            let h = DeskHostingView(rootView: root)
            h.autoresizingMask = [.width, .height]
            container.addSubview(h)
            host = h
        }
        host?.frame = container.bounds
        // Over the widget's own view, in its top-left corner.
        closeButton.minimal = c.look == .minimal
        closeButton.frame = NSRect(x: 7, y: container.bounds.height - 7 - WidgetCloseButton.side, width: WidgetCloseButton.side, height: WidgetCloseButton.side)
        closeButton.autoresizingMask = [.maxXMargin, .minYMargin]
        container.addSubview(closeButton, positioned: .above, relativeTo: nil)
        if c.layer == .behindIcons { hovering = false }
        syncClose(animated: false)
        invalidateShadow()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard let built = store?.optionsMenu(kind) else { return }
        for item in built.items { built.removeItem(item); menu.addItem(item) }
    }

    /// The SwiftUI drag: the panel follows the pointer (screen coordinates,
    /// so moving the panel does not feed back into the gesture).
    func dragChanged() {
        let mouse = NSEvent.mouseLocation
        if dragFrom == nil { dragFrom = (mouse, frame.origin) }
        guard let from = dragFrom else { return }
        setFrameOrigin(NSPoint(x: from.origin.x + mouse.x - from.mouse.x, y: from.origin.y + mouse.y - from.mouse.y))
    }

    func dragEnded() {
        guard dragFrom != nil else { return }
        dragFrom = nil
        store?.moved(kind, frame: frame)
    }
}

/// The panel's content: a right click shows the widget's own menu; the
/// pointer coming in and going out shows and hides the ✕.
final class DeskWidgetContainer: NSView {
    var onHover: ((Bool) -> Void)?
    private var area: NSTrackingArea?

    override func rightMouseDown(with event: NSEvent) {
        if let menu { NSMenu.popUpContextMenu(menu, with: event, for: self) }
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let a = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(a)
        area = a
    }
    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }
}

/// A widget's ✕: the sticky note's (xmark, 9 pt semibold, ink at 60%) on a
/// small round of the widget's own background, so it reads over the title.
@MainActor
final class WidgetCloseButton: NSButton {
    static let side: CGFloat = 18
    var minimal = false { didSet { tint() } }

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: Self.side, height: Self.side))
        let label = L("Hide this widget")
        let cfg = NSImage.SymbolConfiguration(pointSize: 9, weight: .semibold)
        image = NSImage(systemSymbolName: "xmark", accessibilityDescription: label)?.withSymbolConfiguration(cfg)
        imagePosition = .imageOnly
        isBordered = false
        toolTip = label
        setAccessibilityLabel(label)
        wantsLayer = true
        layer?.cornerRadius = Self.side / 2
        tint()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func tint() {
        contentTintColor = minimal ? NSColor.white.withAlphaComponent(0.85) : NSColor.labelColor.withAlphaComponent(0.6)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = (minimal ? NSColor.black.withAlphaComponent(0.35) : NSColor.windowBackgroundColor.withAlphaComponent(0.85)).cgColor
        }
        needsDisplay = true
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        tint()
    }
    // Desk is never the active app: the first click is the press.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
}

/// Takes the first click (Desk is never the active app), passes right
/// clicks up to the container's menu.
final class DeskHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func rightMouseDown(with event: NSEvent) { superview?.rightMouseDown(with: event) }
    override func menu(for event: NSEvent) -> NSMenu? { superview?.menu }
}

// MARK: - What a widget draws

struct DeskWidgetRoot: View {
    @ObservedObject var store: DeskWidgetStore
    let config: DeskWidgetConfig
    weak var panel: DeskWidgetPanel?

    var body: some View {
        DeskWidgetFace(store: store, config: config)
            .contentShape(Rectangle())
            .onTapGesture { store.openLink(config.kind) }
            .simultaneousGesture(
                DragGesture(minimumDistance: 4, coordinateSpace: .global)
                    .onChanged { _ in panel?.dragChanged() }
                    .onEnded { _ in panel?.dragEnded() }
            )
            .environment(\.openURL, OpenURLAction { url in
                store.openURL(url)
                return .handled
            })
    }
}

/// The card: the look's background (see-through on the background only) and
/// the iPhone widget's view on it.
struct DeskWidgetFace: View {
    @ObservedObject var store: DeskWidgetStore
    let config: DeskWidgetConfig

    var body: some View {
        // The iPhone views' Links (a day, a list) drawn as the widget draws
        // them, not as blue link text.
        let content = DeskWidgetContent(store: store, config: config)
            .buttonStyle(.plain)
            .padding(13)
            .frame(width: config.size.points.width, height: config.size.points.height, alignment: .topLeading)
        switch config.look {
        case .glass:
            // The material itself is the panel's NSVisualEffectView, under this.
            content
        case .paper:
            content.background(Palette.paperDim.opacity(config.alpha))
        case .minimal:
            // Light words with a soft shadow, for any wallpaper.
            content
                .environment(\.colorScheme, .dark)
                .shadow(color: .black.opacity(0.85), radius: 1, x: 0, y: 1)
                .shadow(color: .black.opacity(0.5), radius: 5, x: 0, y: 1)
        }
    }
}

struct DeskWidgetContent: View {
    @ObservedObject var store: DeskWidgetStore
    let config: DeskWidgetConfig

    var body: some View {
        if let s = store.snapshot {
            if s.signedIn {
                view(s)
            } else {
                EmptyNote(text: L("Sign in from the menu bar."))
            }
        } else {
            DeskWidgetSkeleton(size: config.size)
        }
    }

    @ViewBuilder private func view(_ s: Snapshot) -> some View {
        let entry = DayEntry(date: store.now, snapshot: s)
        let fam = config.size.family
        switch config.kind {
        case .todo:
            DeskTodoList(snapshot: s, now: store.now, list: ListKind(rawValue: config.list) ?? .today, family: fam) { id, done in
                store.tick(id, done: done)
            }
        case .upNext: UpNextView(entry: entry, size: fam)
        case .day: DayView(entry: entry, size: fam)
        case .week: WeekView(entry: entry)
        case .month: MonthView(entry: entry)
        case .year: YearView(entry: entry, size: fam)
        case .study: StudyView(entry: entry, size: fam)
        case .classes: ClassesView(entry: entry, size: fam)
        case .jobs: JobsView(entry: entry, closing: false, size: fam)
        case .closing: JobsView(entry: entry, closing: true, size: fam)
        case .reading: ReadingView(entry: entry, size: fam)
        case .trip: TripTodayView(entry: entry, size: fam)
        case .countdown: TripCountdownView(entry: entry, size: fam)
        case .overview: OverviewView(entry: entry)
        }
    }
}

/// Before the page has sent anything: grey shapes of a list.
struct DeskWidgetSkeleton: View {
    let size: DeskWidgetSize

    var body: some View {
        let rows = size == .small || size == .medium ? 4 : 9
        VStack(alignment: .leading, spacing: 9) {
            RoundedRectangle(cornerRadius: 4).fill(Palette.inkSoft.opacity(0.22)).frame(width: 90, height: 14)
            ForEach(0..<rows, id: \.self) { i in
                HStack(spacing: 7) {
                    RoundedRectangle(cornerRadius: 3).fill(Palette.inkSoft.opacity(0.18)).frame(width: 13, height: 13)
                    RoundedRectangle(cornerRadius: 4).fill(Palette.inkSoft.opacity(0.18))
                        .frame(width: CGFloat([0.8, 0.6, 0.7, 0.5][i % 4]) * (size.points.width - 60), height: 11)
                }
            }
            Spacer(minLength: 0)
        }
    }
}

/// The To-do widget: the iPhone's list (TodoListView's rows), with boxes
/// that tick. A tick goes to the page, which saves it as the site does.
struct DeskTodoList: View {
    let snapshot: Snapshot
    let now: Date
    let list: ListKind
    let family: WidgetFamily
    let onTick: (String, Bool) -> Void

    var body: some View {
        let today = DayKey.of(now)
        let rows = snapshot.list(list, today: today)
        let open = rows.filter { !$0.done }.count
        GeometryReader { geo in
            let rowHeight: CGFloat = 20
            let fit = max(1, Int((geo.size.height - 30) / rowHeight))
            let shown = rows.count > fit ? Array(rows.prefix(fit - 1)) : rows
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center, spacing: 6) {
                    Text(L10n.t(list.titleKey, snapshot.lang))
                        .font(Typo.heading(14))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if open > 0 { CountPill(count: open) }
                }
                .frame(height: 22)
                .padding(.bottom, 4)
                if rows.isEmpty {
                    EmptyNote(text: L10n.t(list == .today ? "allDone" : "listEmpty", snapshot.lang))
                } else {
                    ForEach(shown) { row in
                        HStack(spacing: 7) {
                            Button { onTick(row.id, !row.done) } label: {
                                TodoBox(done: row.done, size: 13).padding(3).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .padding(-3)
                            Text(row.title)
                                .font(Typo.text(13, .medium))
                                .foregroundStyle(row.done ? Palette.inkSoft : Palette.ink)
                                .strikethrough(row.done, color: Palette.inkSoft)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            if let when = row.when, family != .systemSmall || row.title.count < 12 {
                                Text(when)
                                    .font(Typo.number(10.5))
                                    .foregroundStyle(Palette.inkSoft)
                                    .lineLimit(1)
                            }
                        }
                        .frame(height: rowHeight)
                    }
                    if rows.count > shown.count {
                        MoreLine(count: rows.count - shown.count, lang: snapshot.lang)
                            .padding(.leading, 20)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }
}

// MARK: - Pictures (testing)

/// A widget over a busy stand-in wallpaper, glass drawn as a blur of it.
struct DeskWidgetPicture: View {
    @ObservedObject var store: DeskWidgetStore
    let config: DeskWidgetConfig

    var body: some View {
        let size = config.size.points
        ZStack {
            StandInWallpaper()
            if config.look == .glass {
                StandInWallpaper()
                    .blur(radius: 24)
                    .overlay(Color(nsColor: .windowBackgroundColor).opacity(0.55))
                    .frame(width: size.width, height: size.height)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .opacity(config.alpha)
            }
            DeskWidgetFace(store: store, config: config)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .shadow(color: config.look == .minimal ? .clear : .black.opacity(0.25), radius: 10, y: 3)
        }
    }
}

/// Stripes, circles and colour: what a photo wallpaper does to a widget.
struct StandInWallpaper: View {
    var body: some View {
        GeometryReader { geo in
            ZStack {
                LinearGradient(colors: [Color(hex: 0x2B5876), Color(hex: 0xC9705A), Color(hex: 0xF2C14E)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                ForEach(0..<14, id: \.self) { i in
                    Circle()
                        .fill([Color(hex: 0x1D3557), Color(hex: 0xE9F5DB), Color(hex: 0x6A994E), Color(hex: 0xBC4749)][i % 4].opacity(0.75))
                        .frame(width: CGFloat(30 + (i * 37) % 90))
                        .position(x: CGFloat((i * 71) % 100) / 100 * geo.size.width, y: CGFloat((i * 43) % 100) / 100 * geo.size.height)
                }
                ForEach(0..<9, id: \.self) { i in
                    Rectangle().fill(Color.white.opacity(0.35))
                        .frame(width: 6, height: geo.size.height * 1.6)
                        .rotationEffect(.degrees(28))
                        .position(x: CGFloat(i) * geo.size.width / 8, y: geo.size.height / 2)
                }
            }
        }
    }
}
