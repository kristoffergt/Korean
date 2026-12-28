import AppKit
import WebKit
import Carbon.HIToolbox

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate, NSPopoverDelegate {
    private var status: NSStatusItem!
    private var calendar: CalendarController!
    private var notes: NotesStore!
    private var files: FileDates!
    private var clicks: DoubleClickWatcher!
    private var macCals: MacCalendars!
    private var syncedOnce = false
    private var siteWindow: NSWindow?
    private var siteWeb: WKWebView?
    private var siteSignedIn: Bool?
    private var widgets: DeskWidgetStore!
    private var spots: DeskSpots!
    private lazy var bar = DeskBar()
    private let updates = Updates()

    /// Started by macOS at login (no bubble then, the desktop is already in
    /// view), or opened by the person (the desktop is shown with a bubble).
    private var openedAtLogin = false
    private var shelf: ShelfPanel?

    /// The shelf on the screen's edge (Desk 0.31), made when first wanted.
    private func setShelf(_ on: Bool) {
        if on && shelf == nil { shelf = ShelfPanel() }
        shelf?.setShown(on && !Prefs.allHidden)
        Log.write("shelf: \(on ? "on" : "off")")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let ev = NSAppleEventManager.shared().currentAppleEvent
        let lgit = ev?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        // Started again by an update that installed itself: nothing is shown.
        openedAtLogin = lgit || ProcessInfo.processInfo.systemUptime < 180 || Updates.restartedQuietly()
        NSApp.mainMenu = Self.editMenu()
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let img = NSImage(systemSymbolName: "calendar", accessibilityDescription: "Desk")
        img?.isTemplate = true
        status.button?.image = img
        status.button?.toolTip = "Desk"
        let menu = NSMenu()
        menu.delegate = self
        status.menu = menu

        calendar = CalendarController()
        notes = NotesStore(calendar: calendar)
        files = FileDates(calendar: calendar)
        files.onDenied = { [weak self] in self?.finderDenied() }
        macCals = MacCalendars(calendar: calendar)
        calendar.onState = { [weak self] signedIn in
            guard let self else { return }
            self.notes.pageState(signedIn: signedIn)
            self.widgets.pageState(signedIn: signedIn)
            SetupPanel.signedInChanged(signedIn)
            self.files.sync()
            // Signed in: the first sync of this run (later ones every 15 minutes).
            if signedIn && !self.syncedOnce && self.macCals.ready {
                self.syncedOnce = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.macCals.sync(reason: "start") }
            }
        }
        calendar.onNotesChanged = { [weak self] data in self?.notes.remoteChange(data) }
        notes.onNewNote = { [weak self] in self?.newNote() }
        // Desktop widgets: drawn here from the calendar page's snapshot.
        widgets = DeskWidgetStore(calendar: calendar) { [weak self] url in self?.openWidgetLink(url) }
        widgets.onWantShown = { [weak self] in self?.setAllHidden(false, reason: "widget switch") }
        calendar.onSnapshot = { [weak self] data in self?.widgets.receive(data) }
        // The calendar's buttons and its sign-in box: click windows over them.
        spots = DeskSpots(calendar: calendar)
        spots.shown = Prefs.calendarShown
        spots.icons = { [weak self] in
            guard let f = self?.files, f.iconsKnown else { return nil }
            return f.iconRects
        }
        files.onIcons = { [weak self] in self?.spots?.place() }
        spots.onAction = { [weak self] id, view, rect in self?.spotPressed(id, view: view, rect: rect) }
        spots.onMoved = { [weak self] r in self?.entryMoved(r) }
        bar.onAction = { [weak self] id, view, rect in self?.spotPressed(id, view: view, rect: rect) }
        bar.sync(calendarShown: Prefs.calendarShown)
        DesktopReveal.onUserShown = { [weak self] on in
            self?.calendar.send("desktopShown", ["on": on])
            self?.bar.setDesktopShown(on)
        }
        SetupPanel.onPreview = { [weak self] cal, notes in self?.preview(calendar: cal, notes: notes) }
        SetupPanel.onRevert = { [weak self] in
            self?.preview(calendar: Prefs.calendarOn, notes: Prefs.notesOn)
            self?.calendar.send("look", Prefs.look.dict)
        }
        SetupPanel.onLook = { [weak self] look in self?.calendar.send("look", look.dict) }
        // Desk 0.31: the calendar's place, the frame to place it by hand, the shelf.
        SetupPanel.onPlacePreview = { [weak self] p in self?.calendar.preview(place: p) }
        SetupPanel.onPlace = { [weak self] in
            guard let self, Prefs.calendarShown else { return }
            self.calendar.setPlacing(true)
        }
        SetupPanel.onShelf = { [weak self] on in self?.setShelf(on) }
        calendar.onPlacing = { [weak self] on in
            guard let self else { return }
            self.spots.shown = !on && Prefs.calendarShown
            if on { self.clicks.stop() } else if Prefs.calendarShown { self.clicks.start() }
        }
        DeskStore.shared.onChange = { [weak self] in self?.files?.push(); self?.shelf?.reload() }
        calendar.onSpots = { [weak self] data in self?.spots.update(data) }
        calendar.onLoad = { [weak self] in self?.spots?.clear() }
        calendar.onFrame = { [weak self] in self?.spots?.place() }
        clicks = DoubleClickWatcher(calendar: calendar, icons: { [weak self] in self?.files.iconRects ?? [] }) { [weak self] date, entry, time, p in
            guard let self else { return }
            self.openEntry(date: date, entry: entry, time: time, at: p)
        }
        clicks.onDrop = { [weak self] p in self?.files.dropped(at: p) }
        // The wheel over one of the calendar's own click windows (a block in the week).
        spots.onScroll = { [weak self] dy, p in self?.clicks.scrolled(dy, at: p, own: true) }
        // Sticky notes behind the icons: a double-click on one (not on an icon) brings it forward.
        notes.iconAt = { [weak self] p in
            guard let self else { return false }
            let pp = self.calendar.pagePoint(p)
            return self.files.iconRects.contains { $0.contains(pp) }
        }
        calendar.start()
        widgets.start()
        updates.busy = { [weak self] in NSApp.modalWindow != nil || SetupPanel.isOpen || EntryWeb.isOpen || self?.runningBubble != nil }
        updates.start()
        macCals.start()
        if Prefs.calendarShown { clicks.start() }
        if Prefs.notesShown { notes.showVisible() }
        if Prefs.shelfOn && !Prefs.allHidden { setShelf(true) }
        syncStatusIcon()
        HotKeys.register(1, keyCode: kVK_ANSI_C) { [weak self] in self?.toggleCalendar() }
        HotKeys.register(2, keyCode: kVK_ANSI_N) { [weak self] in self?.toggleNotes() }
        HotKeys.register(3, keyCode: kVK_ANSI_D) { [weak self] in self?.toggleAll() }
        registerShowDesktopKey()
        registerQuickAddKey()
        // The two switches stand alone: the calendar's web view carries the
        // sign-in and the notes' sync whether the calendar shows or not.
        let access: String
        switch MacCalendars.access {
        case .fullAccess: access = "full"
        case .notDetermined: access = "not asked"
        case .denied: access = "denied"
        case .restricted: access = "restricted"
        case .writeOnly: access = "write only"
        @unknown default: access = "unknown"
        }
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        Log.write("launch: Desk \(version), login item \(LoginItem.isTestCopy ? "test copy" : LoginItem.statusName), site \(Prefs.baseURL.host ?? "?"), everything \(Prefs.allHidden ? "hidden" : "shown"), calendar \(Prefs.calendarOn ? "on" : "off"), sticky notes \(Prefs.notesOn ? "on" : "off") (\(notes.notes.count) on this Mac), snap files \(Prefs.filesOn ? "on" : "off"), Mac calendars \(Prefs.macCalendarIds.count) chosen, calendar access \(access), Finder space \(FinderSpace.name)")
        // Testing: `open Desk.app --args -snapshotDir /some/dir` writes pictures
        // of the app's own windows there after 12 seconds (no screen recording
        // permission needed: each window draws itself).
        if let dir = Prefs.d.string(forKey: "snapshotDir") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in self?.snapshot(to: dir) }
            // The notes once more with their controls showing, as under the pointer.
            // -snapshotPeek YES: notes behind the icons brought forward first, as a double-click on one does.
            if Prefs.d.bool(forKey: "snapshotPeek") { DispatchQueue.main.asyncAfter(deadline: .now() + 13) { [weak self] in self?.notes.peekAll() } }
            DispatchQueue.main.asyncAfter(deadline: .now() + 14) { [weak self] in self?.snapshotNotes(to: dir, hover: true) }
            // -snapshotHide YES: the menu, the icon and a widget's ✕, then
            // Hide everything and Show everything, each drawn and counted.
            // -snapshotEntry YES: the entry window (add, then today's list), drawn, with whether it has the keyboard.
            if Prefs.d.bool(forKey: "snapshotEntry") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 16) { [weak self] in self?.snapshotEntry(to: dir) }
            }
            // -snapshotFiles YES (a test copy with -testIcons): a file on a date, a second dropped on it, the day list, a rename, a removal.
            if Prefs.d.bool(forKey: "snapshotFiles") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in self?.snapshotFiles(to: dir) }
            }
            // -snapshotWeek YES: Week pressed on the calendar (as a click
            // does), the week drawn, then a drag passed through as the
            // pointer would (nothing of his moves: a test copy's own page).
            if Prefs.d.bool(forKey: "snapshotWeek") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 16) { [weak self] in self?.snapshotWeek(to: dir) }
            }
            // -snapshotStore YES (a test copy with -testStoreDir/-testDesktopDir):
            // the question, an item into a date, the day list, the shelf open
            // and folded, the class notice, the place-on-screen frame.
            if Prefs.d.bool(forKey: "snapshotStore") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 14) { [weak self] in self?.snapshotStore(to: dir) }
            }
            // -snapshotQuick "text": the quick add line with that text (and, with
            // -snapshotQuickJS, after the page ran that script: a stand-in account).
            if let text = Prefs.d.string(forKey: "snapshotQuick") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 16) { [weak self] in self?.snapshotQuick(text, to: dir) }
            }
            if Prefs.d.bool(forKey: "snapshotHide") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 16) { [weak self] in self?.snapshotHide(to: dir) }
            }
        }
        // Desk has no window and no Dock icon, so a start showed nothing
        // (his first try, 15 Dec: "it should actually display something";
        // 17 Dec: "most people wont even know wtf it's doing"). Opened by the
        // person: the other apps step aside so the desktop shows, with a
        // bubble saying what is there. At login: only the Set up bubble.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            guard let self else { return }
            // A test run drawing its pictures (-snapshotDir) leaves the other
            // apps' windows where they are.
            if Prefs.d.string(forKey: "snapshotDir") != nil { return }
            if !self.openedAtLogin || !Prefs.setupDone { self.showRunning(opened: !self.openedAtLogin) }
        }
        // Open at login: the move to /Applications is offered first (once).
        // Before setup the bubble says "Set it up now!" with a Set up button
        // (his ask, 17 Dec); setup opens from there, or by itself when the
        // bubble cannot show (no menu bar icon on screen).
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            if LoginItem.launch() { return }
            if !Prefs.setupDone, let self, !self.bubbleShowing { self.showSetup(first: true) }
        }
    }

    @objc private func openSetup() { showSetup(first: false) }

    private func showSetup(first: Bool) {
        SetupPanel.show(first: first, signedIn: calendar.signedIn, onSignIn: { [weak self] in self?.openSite() }) { [weak self] c in
            self?.applySetup(c)
        }
    }

    /// Continue in the setup window: each switch as chosen. A permission is
    /// asked only here: Finder's at the first read for Snap files to dates,
    /// the calendars' from the chooser that Mac calendars opens.
    private func applySetup(_ c: SetupPanel.Choice) {
        if c.calendar != Prefs.calendarOn {
            Prefs.calendarOn = c.calendar
            calendar.setShown(Prefs.calendarShown)
            spots.shown = Prefs.calendarShown
            if Prefs.calendarShown { clicks.start() } else { clicks.stop() }
        }
        if c.notes != Prefs.notesOn {
            Prefs.notesOn = c.notes
            notes.setShown(Prefs.notesShown)
        }
        if c.files != Prefs.filesOn {
            Prefs.filesOn = c.files
            if c.files { FileDates.askForNotifications() } else { Prefs.fileDates = [:] }
        }
        files.sync()
        bar.sync(calendarShown: Prefs.calendarShown)
        if c.macCalendars && Prefs.macCalendarIds.isEmpty { chooseCalendars() }
        // The person just chose what shows.
        setAllHidden(false, reason: "setup")
        if c.login != Prefs.openAtLogin {
            Prefs.openAtLogin = c.login
            LoginItem.apply(c.login, reason: "setup")
        }
        // Registered again even when unchanged: keys another app held may be free now.
        Prefs.showDesktopKeyOn = c.desktopKeyOn
        Prefs.showDesktopKey = c.desktopKey
        // The old keys let go first: the two may have changed places.
        HotKeys.unregister(Self.quickAddKeyId)
        registerShowDesktopKey()
        Prefs.quickAddKeyOn = c.quickKeyOn
        Prefs.quickAddKey = c.quickKey
        registerQuickAddKey()
    }

    // MARK: Show desktop

    /// The Show desktop shortcut's hot key id (1-3: calendar, notes, hide everything).
    static let showDesktopKeyId: UInt32 = 4

    /// The shortcut as chosen in settings; a refusal (another app holds the
    /// keys) is logged by HotKeys and noted for the settings window.
    private func registerShowDesktopKey() {
        guard Prefs.showDesktopKeyOn else {
            HotKeys.unregister(Self.showDesktopKeyId)
            Prefs.showDesktopKeyTaken = false
            return
        }
        let k = Prefs.showDesktopKey
        let ok = HotKeys.register(Self.showDesktopKeyId, keyCode: k.keyCode, mods: k.mods) { [weak self] in self?.showDesktop("shortcut") }
        Prefs.showDesktopKeyTaken = !ok
        Log.write("show desktop shortcut: \(HotKeys.label(k)) \(ok ? "on" : "taken")")
    }

    // MARK: Quick add

    static let quickAddKeyId: UInt32 = 5

    private func registerQuickAddKey() {
        guard Prefs.quickAddKeyOn else {
            HotKeys.unregister(Self.quickAddKeyId)
            Prefs.quickAddKeyTaken = false
            return
        }
        let k = Prefs.quickAddKey
        let ok = HotKeys.register(Self.quickAddKeyId, keyCode: k.keyCode, mods: k.mods) { [weak self] in self?.quickAdd() }
        Prefs.quickAddKeyTaken = !ok
        Log.write("quick add shortcut: \(HotKeys.label(k)) \(ok ? "on" : "taken")")
    }

    @objc private func quickAdd() {
        QuickAdd.toggle(calendar: calendar) { [weak self] in self?.openSite() }
    }

    @objc private func showDesktopFromMenu() { showDesktop("menu") }

    private func showDesktop(_ why: String) { DesktopReveal.userToggle(why) }

    /// Opening Desk.app again while it runs: the same bubble, not a second copy.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showRunning(opened: true)
        return false
    }

    private var runningBubble: NSPopover?
    private var bubbleRevealed = false
    private var bubbleShowing: Bool { runningBubble != nil }

    /// The bubble under the menu bar icon. Not set up yet: "Set it up now!"
    /// and Set up. Everything hidden: that, and Show everything. Otherwise
    /// what Desk is doing, with Settings and Done. opened: the person opened
    /// Desk, so the other apps are hidden until the bubble goes.
    private func showRunning(opened: Bool) {
        guard let button = status.button, button.window != nil else { return }
        runningBubble?.close()
        let setUp = !Prefs.setupDone && !SetupPanel.isOpen
        let title: String, sub: String?
        var buttons: [NSButton] = []
        func btn(_ t: String, _ a: Selector, main: Bool) -> NSButton {
            let b = NSButton(title: t, target: self, action: a)
            b.bezelStyle = .rounded
            if main { b.bezelColor = .systemGreen; b.keyEquivalent = "\r" }
            return b
        }
        if setUp {
            title = L("Set it up now!"); sub = nil
            buttons = [btn(L("Set up"), #selector(bubbleSetUp), main: true)]
        } else if Prefs.allHidden {
            title = L("Everything is hidden"); sub = nil
            buttons = [btn(L("Show everything"), #selector(bubbleShowAll), main: true)]
        } else {
            title = L("Desk is open"); sub = L("Your calendar, sticky notes, and widgets are on the desktop.")
            buttons = [btn(L("Settings"), #selector(bubbleSetUp), main: false), btn(L("OK"), #selector(bubbleDone), main: true)]
        }
        let t = NSTextField(labelWithString: title)
        t.font = .systemFont(ofSize: 13, weight: .semibold)
        var rows: [NSView] = [t]
        if let sub {
            let s = NSTextField(wrappingLabelWithString: sub)
            s.font = .systemFont(ofSize: 12)
            s.textColor = .secondaryLabelColor
            s.preferredMaxLayoutWidth = 240
            s.widthAnchor.constraint(equalToConstant: 240).isActive = true
            rows.append(s)
        }
        let row = NSStackView(views: [NSView()] + buttons)
        row.spacing = 8
        rows.append(row)
        let stack = NSStackView(views: rows)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 14, bottom: 12, right: 14)
        row.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -28).isActive = true
        stack.layoutSubtreeIfNeeded()
        stack.frame = NSRect(origin: .zero, size: stack.fittingSize)
        let vc = NSViewController()
        vc.view = stack
        let bubble = NSPopover()
        bubble.contentViewController = vc
        bubble.behavior = .transient
        bubble.delegate = self
        runningBubble = bubble
        let show = { [weak bubble] in
            guard let bubble, button.window != nil else { return }
            bubble.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
        if opened && !Prefs.allHidden && !bubbleRevealed {
            bubbleRevealed = true
            DesktopReveal.begin("open", then: show)
        } else {
            show()
        }
    }

    func popoverDidClose(_ notification: Notification) {
        guard (notification.object as? NSPopover) === runningBubble else { return }
        runningBubble = nil
        if bubbleRevealed { bubbleRevealed = false; DesktopReveal.end("open") }
    }

    @objc private func bubbleSetUp() {
        // Settings holds the desktop first, so the apps stay away.
        showSetup(first: !Prefs.setupDone)
        runningBubble?.close()
    }

    @objc private func bubbleShowAll() {
        runningBubble?.close()
        setAllHidden(false, reason: "bubble")
    }

    @objc private func bubbleDone() { runningBubble?.close() }

    private func snapshot(to dir: String) {
        func write(_ rep: NSBitmapImageRep?, _ name: String) {
            guard let data = rep?.representation(using: .png, properties: [:]) else { return }
            try? data.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
        }
        calendar.web.takeSnapshot(with: nil) { img, _ in
            guard let img, let tiff = img.tiffRepresentation else { return }
            write(NSBitmapImageRep(data: tiff), "desk-calendar.png")
        }
        let info = ["grid": calendar.grid.dict, "frame": [calendar.window.frame.minX, calendar.window.frame.minY, calendar.window.frame.width, calendar.window.frame.height], "signedIn": calendar.signedIn] as [String: Any]
        if let j = try? JSONSerialization.data(withJSONObject: info) { try? j.write(to: URL(fileURLWithPath: dir).appendingPathComponent("desk-info.json")) }
        for w in NSApp.windows where w.isVisible && (w.title == SetupPanel.title(first: true) || w.title == SetupPanel.title(first: false)) {
            guard let v = w.contentView?.superview else { continue }
            let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)
            if let rep { v.cacheDisplay(in: v.bounds, to: rep) }
            write(rep, "desk-setup.png")
        }
        widgets.drawPictures(to: dir)
        snapshotNotes(to: dir, hover: false)
        bar.draw(to: URL(fileURLWithPath: dir).appendingPathComponent("desk-bar.png"))
        SetupPanel.drawForTest(to: dir)
        drawMenu(to: URL(fileURLWithPath: dir).appendingPathComponent("desk-menu.png"))
        drawMenu(to: URL(fileURLWithPath: dir).appendingPathComponent("desk-menu-dark.png"), dark: true)
        // Where the click windows sit, beside the calendar window's frame.
        if let j = try? JSONSerialization.data(withJSONObject: ["frame": [calendar.window.frame.minX, calendar.window.frame.minY, calendar.window.frame.width, calendar.window.frame.height], "spots": spots.frames], options: [.prettyPrinted, .sortedKeys]) {
            try? j.write(to: URL(fileURLWithPath: dir).appendingPathComponent("desk-spots.json"))
        }
    }

    private func snapshotWeek(to dir: String) {
        spotPressed("view:week", view: NSView(), rect: .zero)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self else { return }
            self.calendar.web.takeSnapshot(with: nil) { img, _ in
                if let img, let tiff = img.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                    try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("desk-week.png"))
                }
            }
            let f = self.calendar.window.frame
            let from = NSPoint(x: f.minX + 60, y: f.maxY - 300), to = NSPoint(x: f.minX + 300, y: f.maxY - 300)
            self.spots.testDrag("item:todo:2026-12-20:none", from: from, to: to) { r in
                let info: [String: Any] = ["mode": Prefs.look.mode, "spots": self.spots.frames, "drop": r ?? NSNull()]
                if let j = try? JSONSerialization.data(withJSONObject: info, options: [.prettyPrinted, .sortedKeys]) {
                    try? j.write(to: URL(fileURLWithPath: dir).appendingPathComponent("desk-week.json"))
                }
            }
        }
    }

    /// Testing: every note drawn by itself, and all of them laid out as on
    /// the screen over a plain desktop colour with a drawn shadow
    /// (desk-notes-rest.png / desk-notes-hover.png).
    private func snapshotNotes(to dir: String, hover: Bool) {
        let wins = notes.allWindows.filter { $0.isVisible }
        for w in wins { w.forceControls = hover; w.contentView?.layoutSubtreeIfNeeded(); w.contentView?.displayIfNeeded() }
        guard !wins.isEmpty else { return }
        // A note starting "A Serif" gets formatted by the test before the hover pictures.
        if hover { for w in wins { w.formatTestForTest(to: dir) } }
        var pics: [(NSRect, NSBitmapImageRep, Bool)] = []
        for w in wins {
            guard let v = w.contentView else { continue }
            guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { continue }
            v.cacheDisplay(in: v.bounds, to: rep)
            pics.append((w.frame, rep, w.hasShadow))
        }
        let all = pics.map(\.0).reduce(pics[0].0) { $0.union($1) }.insetBy(dx: -30, dy: -30)
        let scale: CGFloat = 2
        guard let out = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(all.width * scale), pixelsHigh: Int(all.height * scale),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        out.size = all.size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: out)
        let dark = Prefs.d.bool(forKey: "snapshotDark")
        (dark ? NSColor(srgbRed: 0.13, green: 0.15, blue: 0.19, alpha: 1) : NSColor(srgbRed: 0.42, green: 0.55, blue: 0.66, alpha: 1)).setFill()
        NSRect(origin: .zero, size: all.size).fill()
        // -snapshotBusy YES: a busy stand-in wallpaper (overlapping colour shapes).
        if Prefs.d.bool(forKey: "snapshotBusy") {
            var x: UInt32 = 12345
            func rnd() -> CGFloat { x ^= x << 13; x ^= x >> 17; x ^= x << 5; return CGFloat(x % 10000) / 10000 }
            for _ in 0..<60 {
                NSColor(calibratedHue: rnd(), saturation: 0.5 + rnd() * 0.4, brightness: 0.45 + rnd() * 0.5, alpha: 0.8).setFill()
                let d = 60 + rnd() * 260
                NSBezierPath(ovalIn: NSRect(x: rnd() * all.width - d / 2, y: rnd() * all.height - d / 2, width: d, height: d)).fill()
            }
            for i in 0..<30 {
                NSColor(white: i % 2 == 0 ? 1 : 0, alpha: 0.12).setFill()
                NSRect(x: CGFloat(i) * all.width / 30, y: 0, width: all.width / 60, height: all.height).fill()
            }
        }
        for (f, rep, windowShadow) in pics {
            let r = NSRect(x: f.minX - all.minX, y: f.minY - all.minY, width: f.width, height: f.height)
            NSGraphicsContext.saveGraphicsState()
            let sh = NSShadow()
            sh.shadowColor = NSColor.black.withAlphaComponent(dark ? 0.55 : 0.32)
            sh.shadowBlurRadius = 12
            sh.shadowOffset = NSSize(width: 0, height: -4)
            // Handmade notes draw their own shadow.
            if windowShadow { sh.set() }
            rep.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            NSGraphicsContext.restoreGraphicsState()
        }
        NSGraphicsContext.restoreGraphicsState()
        if let data = out.representation(using: .png, properties: [:]) {
            try? data.write(to: URL(fileURLWithPath: dir).appendingPathComponent(hover ? "desk-notes-hover.png" : "desk-notes-rest.png"))
        }
        for (i, p) in pics.enumerated() {
            if let data = p.1.representation(using: .png, properties: [:]) {
                try? data.write(to: URL(fileURLWithPath: dir).appendingPathComponent("desk-note-\(i)\(hover ? "-hover" : "").png"))
            }
        }
        if hover { for w in wins { w.forceControls = false } }
        if hover { wins.first?.drawFoldOutsForTest(to: dir) }
        if hover { wins.first?.pasteTestForTest(to: dir) }
        // -snapshotClose YES: ✕ pressed on the last note by a sent click; the result in desk-note-close.json.
        if hover && Prefs.d.bool(forKey: "snapshotClose"), let w = wins.last {
            w.clickCloseForTest()
            // The button acts once its release has come through the event queue.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                guard let self else { return }
                let hidden = self.notes.notes[w.noteId]?.frames[Prefs.deviceId]?.hidden == true
                let kept = self.notes.notes[w.noteId] != nil
                try? JSONSerialization.data(withJSONObject: ["windowGone": !w.isVisible, "savedHidden": hidden, "noteKept": kept])
                    .write(to: URL(fileURLWithPath: dir).appendingPathComponent("desk-note-close.json"))
            }
        }
    }

    /// Testing (-snapshotQuick): the line signed out, then with the text, then
    /// saved, with the toast and the notes drawn. Nothing is put on the screen
    /// but the toast; the page's stand-in account is the test's.
    private func snapshotQuick(_ text: String, to dir: String) {
        let base = URL(fileURLWithPath: dir)
        QuickAdd.test("x", calendar: calendar, to: base.appendingPathComponent("desk-quick-out.png"), save: false) { [weak self] in
            guard let self else { return }
            let js = Prefs.d.string(forKey: "snapshotQuickJS").flatMap { try? String(contentsOfFile: $0, encoding: .utf8) } ?? "return null"
            self.calendar.call(js) { v in
                Log.write("snapshot: quick add stand-in \(v ?? "none")")
                self.notes.pageState(signedIn: true)
                QuickAdd.test(text, calendar: self.calendar, to: base.appendingPathComponent("desk-quick.png"), save: true) {
                    Toast.draw(to: base.appendingPathComponent("desk-quick-toast.png"))
                    self.notes.testLinks(calendar: self.calendar, to: base)
                }
            }
        }
    }

    /// Testing (-snapshotEntry YES): the entry window for today, adding and
    /// then the day's list, each drawn to a file and its focus logged.
    private func snapshotEntry(to dir: String) {
        let base = URL(fileURLWithPath: dir)
        let p = NSPoint(x: calendar.window.frame.midX, y: calendar.window.frame.midY)
        let day = { () -> String in let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f.string(from: Date()) }()
        openEntry(date: day, entry: nil, at: p)
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            EntryWeb.focusReport { Log.write("snapshot: entry window focus \($0)") }
            EntryWeb.draw(to: base.appendingPathComponent("desk-entry-add.png")) {
                guard let self else { return }
                self.calendar.call("return typeof deskEntryOpenFor === 'function' ? deskEntryOpenFor('more:' + d) : null", ["d": day]) { v in
                    guard let payload = v as? [String: Any] else { Log.write("snapshot: no day list"); return }
                    EntryWeb.open(payload, at: p, calendar: self.calendar, onSignIn: {}) {}
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                        EntryWeb.focusReport { Log.write("snapshot: day list focus \($0), app active \(NSApp.isActive), key \(NSApp.keyWindow?.className ?? "none")") }
                        EntryWeb.draw(to: base.appendingPathComponent("desk-entry-day.png")) {}
                    }
                }
            }
        }
    }

    /// Testing (-snapshotFiles YES, a .test copy whose Finder is the
    /// -testIcons file): the folder sits on a date, a second file is dropped
    /// on the same (full) date, then the day list is drawn, the folder gets
    /// words of its own, and the second file is taken off; desk-files.json
    /// says what the links and the icons were after each step.
    private func snapshotStore(to dir: String) {
        let base = URL(fileURLWithPath: dir)
        var report: [String: Any] = [:]
        func note(_ k: String, _ v: Any) {
            report[k] = v
            if let d = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) { try? d.write(to: base.appendingPathComponent("desk-store.json")) }
        }
        let today: String = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f.string(from: Date()) }()
        DeskStore.drawAsk(to: base.appendingPathComponent("desk-ask.png"), name: "Venture Capital & Practice KUBS", date: today)
        let store = DeskStore.shared
        let desk = FileDates.desktopDir
        store.moveIn(name: "Venture Capital & Practice KUBS", from: desk, date: today) { [weak self] a in
            store.moveIn(name: "Term paper.docx", from: desk, date: today) { b in
                store.moveIn(name: "Receipt.pdf", from: desk, date: "shelf") { c in
                    store.moveIn(name: "Photos", from: desk, date: "shelf") { d in
                        guard let self else { return }
                        let inDocs = (try? FileManager.default.contentsOfDirectory(atPath: DeskStore.folder(today).path)) ?? []
                        let onShelf = (try? FileManager.default.contentsOfDirectory(atPath: DeskStore.folder("shelf").path)) ?? []
                        let left = (try? FileManager.default.contentsOfDirectory(atPath: desk.path)) ?? []
                        note("moved", ["date": [a?.name ?? "", b?.name ?? ""], "shelf": [c?.name ?? "", d?.name ?? ""], "inDateFolder": inDocs.sorted(), "inShelfFolder": onShelf.sorted(), "desktopLeft": left.sorted()])
                        // Desk 0.37: ticks, reminders, and a file dropped on a class.
                        if let a, let b {
                            self.files.act(["action": "fileTick", "key": "s:" + a.id, "done": true]) { _ in
                                note("ticked", store.items.map { "\($0.name) \($0.done == true) \($0.added ?? "nil")" }.sorted())
                            }
                            let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm"
                            note("reminders", FileDates.reminders([(b.name, "2027-03-05"), ("Slides.key", "2027-03-05"), ("Old.pdf", "2027-03-01")], now: f.date(from: "2027-03-01 09:00")!).map { "\($0.title) \(f.string(from: $0.at)) \($0.body)" })
                        }
                        DeskStore.drawAsk(to: base.appendingPathComponent("desk-ask-course.png"), name: "Essay draft.docx", date: today, course: "International Finance")
                        note("courseFolders", [DeskStore.courseFolder(id: "c1", title: "Theory/Practice: IR"), DeskStore.courseFolder(id: "c2", title: "theory-practice- ir"), DeskStore.courseFolder(id: "c1", title: "Renamed")])
                        try? Data("x".utf8).write(to: desk.appendingPathComponent("Essay draft.docx"))
                        self.calendar.call("window.deskClassAt = () => ({id:'c1', title:'x'}); return true") { _ in
                            FileDates.stubMove("Essay draft.docx", 300, 300)
                            self.files.dropped(at: NSPoint(x: 400, y: 400))
                            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                                let dir = DeskStore.root.appendingPathComponent("Courses")
                                note("courseDrop", ["folders": ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).sorted(),
                                                    "in": (try? FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent(DeskStore.courseFolder(id: "c1", title: "")).path)) ?? [],
                                                    "leftOnDesktop": FileManager.default.fileExists(atPath: desk.appendingPathComponent("Essay draft.docx").path)])
                            }
                        }
                        let shelf = ShelfPanel()
                        shelf.draw(to: base.appendingPathComponent("desk-shelf-open.png"))
                        Prefs.shelfFolded = true
                        shelf.draw(to: base.appendingPathComponent("desk-shelf-folded.png"))
                        Prefs.shelfFolded = false
                        self.files.push {
                            // The folder just moved in: its name takes a click, which opens it.
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                                let ids = self.spots.frames.keys.filter { $0.hasPrefix("more:" + today + ":") }.sorted()
                                note("fileSpots", ids)
                                if let id = ids.first, let v = self.calendar.window.contentView { self.spotPressed(id, view: v, rect: .zero); self.spotPressed(id, view: v, rect: .zero) }
                            }
                            self.calendar.call("return deskEntryOpenFor('more:' + d)", ["d": today]) { v in
                                guard let payload = v as? [String: Any] else { note("dayList", "none"); return }
                                note("dayList", (payload["items"] as? [[String: Any]] ?? []).map { ["kind": $0["kind"] ?? "", "title": $0["title"] ?? "", "stored": $0["stored"] ?? false] })
                                let p = NSPoint(x: self.calendar.window.frame.midX, y: self.calendar.window.frame.midY)
                                EntryWeb.open(payload, at: p, calendar: self.calendar, onSignIn: {}) {}
                                DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                                    EntryWeb.draw(to: base.appendingPathComponent("desk-store-day.png")) {
                                        // Move one back to the desktop through the day list's own action.
                                        guard let first = store.onDate(today).first, let files = FileDates.shared else { return }
                                        files.act(["action": "fileBack", "key": "s:" + first.id]) { r in
                                            // One dragged out by hand and put into another date, one renamed by hand.
                                            let fm = FileManager.default, day = DeskStore.folder(today)
                                            try? fm.moveItem(at: day.appendingPathComponent("Term paper.docx"), to: desk.appendingPathComponent("Term paper.docx"))
                                            store.moveIn(name: "Term paper.docx", from: desk, date: "2026-01-05") { _ in
                                                try? fm.moveItem(at: DeskStore.folder("shelf").appendingPathComponent("Receipt.pdf"), to: DeskStore.folder("shelf").appendingPathComponent("Bill.pdf"))
                                                store.refresh(force: true)
                                                note("tidying", store.items.count)
                                                DispatchQueue.main.asyncAfter(deadline: .now() + 7) {
                                                    note("tidied", store.items.map { "\($0.date) \($0.name)\($0.missing ? " gone" : "")" }.sorted())
                                                    // Dragged out of its date onto the desktop: off the date within 2 seconds.
                                                    try? fm.moveItem(at: DeskStore.folder("2026-01-05").appendingPathComponent("Term paper.docx"), to: desk.appendingPathComponent("Term paper.docx"))
                                                    if let stub = FileDates.testIcons { try? Data("{\"Term paper.docx\": [5, 5]}".utf8).write(to: URL(fileURLWithPath: stub)) }
                                                    self.files.dropped(at: .zero)
                                                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { note("draggedOut", store.items.map { "\($0.date) \($0.name)" }.sorted()) }
                                                }
                                            }
                                            note("back", ["ok": r["ok"] ?? false, "desktop": ((try? FileManager.default.contentsOfDirectory(atPath: desk.path)) ?? []).sorted(), "left": store.onDate(today).map(\.name)])
                                            self.calendar.call("return t('deskMovedClass') + '|' + t('deskClassWarn')") { v in
                                                let parts = (v as? String ?? "Moved this class only|Classes usually keep the same time every week").components(separatedBy: "|")
                                                Toast.show(parts[0], warn: parts.count > 1 ? parts[1] : nil, action: L("Undo")) {}
                                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                                                    Toast.draw(to: base.appendingPathComponent("desk-class-notice.png"))
                                                    Toast.hide()
                                                    EntryWeb.closeAll()
                                                    self.calendar.setPlacing(true, window: false)
                                                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                                                        self.calendar.web.takeSnapshot(with: nil) { img, _ in
                                                            if let img, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
                                                                try? rep.representation(using: .png, properties: [:])?.write(to: base.appendingPathComponent("desk-place.png"))
                                                            }
                                                            self.calendar.call("return deskPlaceMove ? (deskPlaceDrag = { mode: 'size', x: 0, y: 0, n: deskPlaceNow(), box: deskPlaceBox() }, deskPlaceMove(-((deskPlaceBox() || {w: 300}).w) / 3, 0)) : null") { v in
                                                                note("placeTry", v ?? NSNull())
                                                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                                                    note("gridAfterTry", self.calendar.grid.dict)
                                                                    self.calendar.web.takeSnapshot(with: nil) { img, _ in
                                                                        if let img, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
                                                                            try? rep.representation(using: .png, properties: [:])?.write(to: base.appendingPathComponent("desk-place-smaller.png"))
                                                                        }
                                                                        self.calendar.send("placeMode", ["on": true])
                                                                        self.calendar.call("deskPost('placeDone', { save: false }); return true") { _ in
                                                                            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                                                                                note("afterCancel", ["placing": self.calendar.placing, "grid": self.calendar.grid.dict, "saved": ["side": Prefs.place.side, "cols": Prefs.place.cols]])
                                                                                note("done", true)
                                                                            }
                                                                        }
                                                                    }
                                                                }
                                                            }
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func snapshotFiles(to dir: String) {
        guard let stub = FileDates.testIcons else { return }
        let base = URL(fileURLWithPath: dir)
        var report: [String: Any] = [:]
        func note(_ step: String) {
            let icons = (try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: stub)))) ?? [:]
            report[step] = ["links": Prefs.fileLinks.map { ["name": $0.name, "date": $0.date, "label": $0.label ?? "", "missing": $0.missing, "dir": $0.dir] },
                            "hidden": Prefs.fileHidden, "icons": icons]
            if let d = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) { try? d.write(to: base.appendingPathComponent("desk-files.json")) }
        }
        func write(_ m: [String: [Double]]) {
            if let d = try? JSONSerialization.data(withJSONObject: m) { try? d.write(to: URL(fileURLWithPath: stub)) }
        }
        calendar.call("return typeof deskCells === 'function' ? deskCells() : null") { [weak self] v in
            guard let self, let cells = v as? [[String: Any]], cells.count > 20,
                  let c = Optional(cells[17]), let date = c["date"] as? String,
                  let l = c["l"] as? Double, let t = c["t"] as? Double, let w = c["w"] as? Double else { Log.write("snapshot: files, no cells"); return }
            let on = [l + w / 2, t + 46]
            let size = self.calendar.window.frame.size
            write(["Venture Capital & Practice KUBS": on, "Term paper.docx": [Double(size.width) - 60, 60]])
            DispatchQueue.main.asyncAfter(deadline: .now() + 9) {
                note("1 folder on \(date)")
                var m = (try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: stub)))) as? [String: [Double]] ?? [:]
                m["Term paper.docx"] = [on[0] + 6, on[1] + 4]
                write(m)
                self.files.dropped(at: .zero)
                DispatchQueue.main.asyncAfter(deadline: .now() + 9) {
                    note("2 paper dropped on the full date")
                    self.calendar.call("return deskEntryOpenFor('badge:' + d)", ["d": date]) { v in
                        guard let payload = v as? [String: Any] else { Log.write("snapshot: files, no day list"); return }
                        let p = NSPoint(x: self.calendar.window.frame.midX, y: self.calendar.window.frame.midY)
                        EntryWeb.open(payload, at: p, calendar: self.calendar, onSignIn: {}) {}
                        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                            EntryWeb.draw(to: base.appendingPathComponent("desk-files-day.png")) {
                                guard let files = FileDates.shared, let vc = Prefs.fileLinks.first(where: { $0.dir }),
                                      let paper = Prefs.fileLinks.first(where: { !$0.dir }) else { Log.write("snapshot: files, links missing"); return }
                                files.act(["action": "fileLabel", "key": vc.id, "label": "VC Exam"]) { _ in
                                    note("3 folder named VC Exam")
                                    files.act(["action": "fileRemove", "key": paper.id]) { _ in
                                        note("4 paper taken off")
                                        self.calendar.call("return deskEntryOpenFor('badge:' + d)", ["d": date]) { v in
                                            if let payload = v as? [String: Any] { EntryWeb.open(payload, at: p, calendar: self.calendar, onSignIn: {}) {} }
                                            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                                                EntryWeb.draw(to: base.appendingPathComponent("desk-files-after.png")) {}
                                                files.undoRemove {
                                                    note("5 undo")
                                                    // Another month under the same icons: no date may change.
                                                    self.calendar.call("deskSpotAct('nav:next'); return deskCells()[17].date") { v in
                                                        report["6 shows"] = v ?? NSNull()
                                                        DispatchQueue.main.asyncAfter(deadline: .now() + 9) { note("6 next month") }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    /// Testing (-snapshotHide YES): the menu and the menu bar icon drawn
    /// before and after Hide everything, a widget with its ✕, and what was
    /// on screen in each state (desk-hide.json).
    private func snapshotHide(to dir: String) {
        let folder = URL(fileURLWithPath: dir)
        func count() -> [String: Any] {
            ["allHidden": Prefs.allHidden, "calendarShown": Prefs.calendarShown, "calendarOn": Prefs.calendarOn,
             "notesOn": Prefs.notesOn, "notesVisible": notes.allWindows.filter(\.isVisible).count,
             "widgetsVisible": widgets.visiblePanels, "iconDimmed": status.button?.appearsDisabled ?? false]
        }
        var report: [String: Any] = ["before": count()]
        drawMenu(to: folder.appendingPathComponent("desk-menu.png"))
        drawStatusIcon(to: folder.appendingPathComponent("desk-icon.png"))
        widgets.drawPanels(to: dir, hover: true)
        toggleAll()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self else { return }
            report["hidden"] = count()
            self.drawMenu(to: folder.appendingPathComponent("desk-menu-hidden.png"))
            self.drawStatusIcon(to: folder.appendingPathComponent("desk-icon-hidden.png"))
            self.toggleAll()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                guard let self else { return }
                report["shownAgain"] = count()
                if let j = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
                    try? j.write(to: folder.appendingPathComponent("desk-hide.json"))
                }
                Log.write("snapshot: hide everything drawn")
            }
        }
    }

    /// The menu bar menu drawn as the menu draws it (a menu cannot draw
    /// itself off screen): headers, icons, ticks, shortcuts. `dark` draws
    /// it on the dark menu colours.
    private func drawMenu(to url: URL, dark: Bool = false) {
        let menu = NSMenu()
        fillMenu(menu)
        let font = NSFont.menuFont(ofSize: 13)
        let rowH: CGFloat = 22, headH: CGFloat = 26, width: CGFloat = 330, pad: CGFloat = 6
        let height = menu.items.reduce(pad * 2) { $0 + ($1.isSeparatorItem ? 11 : $1.isSectionHeader ? headH : rowH) }
        let scale: CGFloat = 2
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(width * scale), pixelsHigh: Int(height * scale),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        rep.size = NSSize(width: width, height: height)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let bg = dark ? NSColor(white: 0.17, alpha: 1) : NSColor(white: 0.96, alpha: 1)
        let inkOn: NSColor = dark ? NSColor(white: 0.95, alpha: 1) : .black
        let soft = dark ? NSColor(white: 0.62, alpha: 1) : NSColor(white: 0.45, alpha: 1)
        let off = dark ? NSColor(white: 0.45, alpha: 1) : NSColor(white: 0.6, alpha: 1)
        bg.setFill()
        NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: width, height: height), xRadius: 10, yRadius: 10).fill()
        var y = height - pad
        for i in menu.items {
            if i.isSeparatorItem {
                y -= 11
                (dark ? NSColor(white: 0.3, alpha: 1) : NSColor(white: 0.8, alpha: 1)).setFill()
                NSRect(x: 14, y: y + 5, width: width - 28, height: 1).fill()
                continue
            }
            if i.isSectionHeader {
                y -= headH
                (i.title as NSString).draw(at: NSPoint(x: 14, y: y + 4), withAttributes: [.font: NSFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: soft])
                continue
            }
            y -= rowH
            let ink: NSColor = i.isEnabled ? inkOn : off
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: ink]
            let mark = i.state == .on ? "\u{2713}" : i.state == .mixed ? "\u{2013}" : ""
            (mark as NSString).draw(at: NSPoint(x: 10, y: y + 3), withAttributes: attrs)
            if let img = i.image, let tinted = img.copy() as? NSImage {
                tinted.lockFocus()
                ink.set()
                NSRect(origin: .zero, size: tinted.size).fill(using: .sourceAtop)
                tinted.unlockFocus()
                let s = tinted.size
                tinted.draw(in: NSRect(x: 26 + (18 - s.width) / 2, y: y + (rowH - s.height) / 2, width: s.width, height: s.height))
            }
            if let a = i.attributedTitle, !i.isEnabled, i.action == nil {
                a.draw(at: NSPoint(x: 48 + CGFloat(i.indentationLevel) * 12, y: y + 4))
            } else {
                (i.title as NSString).draw(at: NSPoint(x: 48, y: y + 3), withAttributes: attrs)
            }
            var keys = ""
            if !i.keyEquivalent.isEmpty {
                let m = i.keyEquivalentModifierMask
                if m.contains(.control) { keys += "\u{2303}" }
                if m.contains(.option) { keys += "\u{2325}" }
                if m.contains(.shift) { keys += "\u{21E7}" }
                if m.contains(.command) { keys += "\u{2318}" }
                keys += i.keyEquivalent.uppercased()
            } else if i.hasSubmenu { keys = "\u{203A}" }
            let k = keys as NSString
            let kw = k.size(withAttributes: [.font: font]).width
            k.draw(at: NSPoint(x: width - 14 - kw, y: y + 3), withAttributes: [.font: font, .foregroundColor: soft])
        }
        NSGraphicsContext.restoreGraphicsState()
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    /// The menu bar icon as it draws, on a light menu bar colour.
    private func drawStatusIcon(to url: URL) {
        guard let b = status.button else { return }
        b.displayIfNeeded()
        let size = NSSize(width: max(b.bounds.width, 22), height: max(b.bounds.height, 22))
        let img = NSImage(size: size)
        img.lockFocus()
        NSColor(white: 0.92, alpha: 1).setFill()
        NSRect(origin: .zero, size: size).fill()
        if let rep = b.bitmapImageRepForCachingDisplay(in: b.bounds) {
            b.cacheDisplay(in: b.bounds, to: rep)
            rep.draw(in: NSRect(origin: .zero, size: b.bounds.size))
        }
        img.unlockFocus()
        if let tiff = img.tiffRepresentation { try? NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])?.write(to: url) }
    }

    func applicationWillTerminate(_ notification: Notification) {
        notes.finishUndo()
    }

    /// A delete made from the edit window is still waiting for its Undo:
    /// it goes now, before the page closes (at most two seconds).
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard calendar.pageReady else { return .terminateNow }
        var answered = false
        let reply = { if !answered { answered = true; NSApp.reply(toApplicationShouldTerminate: true) } }
        calendar.call("return typeof deskFlush === 'function' ? await deskFlush() : true") { _ in reply() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { reply() }
        return .terminateLater
    }

    // MARK: menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        fillMenu(menu)
    }

    /// The menu bar menu (17 Dec, his ask: "make the design of the menus a
    /// bit more stylish, in line with our app"): one line icon per item (SF
    /// Symbols, regular weight, as thin as the site's 2px marks), the items
    /// grouped under section headers instead of a separator between each.
    private func fillMenu(_ menu: NSMenu) {
        func item(_ title: String, _ action: Selector, icon: [String] = [], on: Bool? = nil, key: String = "", shows: Bool = false) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
            i.target = self
            i.image = Self.menuIcon(icon)
            if !key.isEmpty { i.keyEquivalentModifierMask = HotKeys.menuModifiers }
            // A show switch that is on but put away by Hide everything: a dash, not a tick.
            if let on { i.state = on ? (shows && Prefs.allHidden ? .mixed : .on) : .off }
            menu.addItem(i)
            return i
        }
        func note(_ text: String) {
            // A quiet line under an item (when the calendars last synced).
            let e = NSMenuItem(title: text, action: nil, keyEquivalent: "")
            e.isEnabled = false
            e.indentationLevel = 1
            e.attributedTitle = NSAttributedString(string: text, attributes: [.font: NSFont.menuFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor])
            menu.addItem(e)
        }
        // Hide everything first, with its shortcut (HotKeys: from anywhere).
        _ = item(Prefs.allHidden ? L("Show everything") : L("Hide everything"), #selector(toggleAll),
                 icon: Prefs.allHidden ? ["eye"] : ["eye.slash"], key: "d")
        let sd = item(L("Show desktop"), #selector(showDesktopFromMenu))
        sd.image = DeskBar.monitorIcon(16)
        sd.state = DesktopReveal.userShown ? .on : .off
        if Prefs.showDesktopKeyOn && !Prefs.showDesktopKeyTaken {
            let k = Prefs.showDesktopKey
            sd.keyEquivalent = HotKeys.menuKey(k)
            sd.keyEquivalentModifierMask = HotKeys.menuFlags(k.mods)
        }
        let qa = item(L("Quick add"), #selector(quickAdd), icon: ["plus.circle", "plus"])
        if Prefs.quickAddKeyOn && !Prefs.quickAddKeyTaken {
            let k = Prefs.quickAddKey
            qa.keyEquivalent = HotKeys.menuKey(k)
            qa.keyEquivalentModifierMask = HotKeys.menuFlags(k.mods)
        }

        menu.addItem(.sectionHeader(title: L("On the desktop")))
        _ = item(L("Show calendar on desktop"), #selector(toggleCalendar), icon: ["calendar"], on: Prefs.calendarOn, key: "c", shows: true)
        _ = item(L("Show sticky notes"), #selector(toggleNotes), icon: ["note.text"], on: Prefs.notesOn, key: "n", shows: true)
        _ = item(L("New sticky note"), #selector(newNote), icon: ["plus.square", "plus"])
        if Prefs.notesShown && notes.anyBehind { _ = item(L("Bring notes to front"), #selector(bringNotesFront), icon: ["square.stack", "square.on.square"]) }
        if let list = notes.menuItem() { list.image = Self.menuIcon(["list.bullet.rectangle", "list.bullet"]); menu.addItem(list) }
        let w = widgets.menuItem()
        w.image = Self.menuIcon(["square.grid.2x2"])
        menu.addItem(w)
        let f = item(L("Snap files to dates"), #selector(toggleFiles), icon: ["doc.badge.clock", "doc"], on: Prefs.filesOn)
        f.isEnabled = Prefs.calendarShown

        menu.addItem(.sectionHeader(title: L("Calendar sync")))
        let mc = item(L("Mac calendars..."), #selector(chooseCalendars), icon: ["calendar.badge.checkmark", "calendar.badge.plus", "calendar"])
        mc.toolTip = L("Google calendars show here once your Google account is in System Settings > Internet Accounts.")
        if macCals.ready {
            let s = item(L("Sync now"), #selector(syncNow), icon: ["arrow.triangle.2.circlepath", "arrow.clockwise"])
            s.isEnabled = calendar.signedIn
            if let err = Prefs.lastSyncError {
                note(err)
            } else if let at = Prefs.lastSync {
                let f = DateFormatter(); f.dateStyle = Calendar.current.isDateInToday(at) ? .none : .short; f.timeStyle = .short
                note(String(format: L("Synced %@"), f.string(from: at)))
            }
        }

        menu.addItem(.separator())
        _ = item(calendar.signedIn ? L("Open the site") : L("Sign in"), #selector(openSite), icon: calendar.signedIn ? ["globe"] : ["person.crop.circle"])
        _ = item(L("Settings..."), #selector(openSetup), icon: ["gearshape"])
        _ = item(L("Open at login"), #selector(toggleLogin), icon: ["power"], on: LoginItem.isOn)
        _ = item(L("Check for updates..."), #selector(checkUpdates), icon: ["arrow.down.circle"])
        _ = item(L("Install updates automatically"), #selector(toggleAutoUpdate), icon: ["arrow.triangle.2.circlepath"], on: updates.automatic)
        menu.addItem(.separator())
        _ = item(L("Quit Desk"), #selector(quit))
    }

    /// The first of these SF Symbols this Mac has, as a menu icon.
    static func menuIcon(_ names: [String]) -> NSImage? {
        let cfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
        for n in names {
            if let img = NSImage(systemSymbolName: n, accessibilityDescription: nil)?.withSymbolConfiguration(cfg) {
                img.isTemplate = true
                return img
            }
        }
        return nil
    }

    /// The settings window's switches, shown before Save: the calendar (with
    /// its buttons, or the top bar in its place) and the notes.
    private func preview(calendar cal: Bool, notes on: Bool) {
        let show = cal && !Prefs.allHidden
        calendar.setShown(show)
        spots.shown = show
        bar.sync(calendarShown: show)
        if show { clicks.start() } else { clicks.stop() }
        if on && !Prefs.allHidden { notes.showVisible() } else { notes.setShown(false) }
    }

    /// A double-click on a date: add there, or edit the entry under the point.
    private func openEntry(date: String, entry: [String: Any]?, time: String? = nil, at p: NSPoint) {
        // A file's or a folder's name in the date: it opens.
        if entry?["kind"] as? String == "file", let key = entry?["id"] as? String { openFile(key); return }
        if openCourse(entry) { return }
        var payload: [String: Any] = ["mode": entry == nil ? "add" : "edit", "date": date, "signedIn": calendar.signedIn]
        if let entry { payload["entry"] = entry }
        // A double-click on the week's hours (0.30): the new entry starts at that time.
        else if let time { payload["time"] = time }
        EntryWeb.open(payload, at: p, calendar: calendar, onSignIn: { [weak self] in self?.openSite() }) { [weak self] in
            guard let self else { return }
            EntryPanel.show(date: date, entry: entry, at: p, calendar: self.calendar) { [weak self] in self?.openSite() }
        }
    }

    /// A file's or a folder's name in a date was clicked: it opens straight
    /// away (his ask, 26 Dec: "you're supposed to be able to open the folders
    /// you put in the calendar directly from the desktop"). A second press
    /// right after is the same double-click. One that is gone opens the
    /// date's list instead, where it can be taken off.
    private var fileOpened: (key: String, at: Date)?
    private func openFile(_ key: String, otherwise: (() -> Void)? = nil) {
        if let f = fileOpened, f.key == key, Date().timeIntervalSince(f.at) < 1 { return }
        fileOpened = (key, Date())
        Log.write("calendar: open \(key)")
        files.act(["action": "fileOpen", "key": key]) { r in
            if r["ok"] as? Bool != true { Log.write("calendar: \(key) did not open"); otherwise?() }
        }
    }

    /// The class's own folder (Desk 0.37), when the page says it has one.
    private func openCourse(_ entry: [String: Any]?) -> Bool {
        guard let c = entry?["course"] as? [String: Any], let id = c["id"] as? String, !id.isEmpty else { return false }
        if let f = fileOpened, f.key == "course:" + id, Date().timeIntervalSince(f.at) < 1 { return true }
        fileOpened = ("course:" + id, Date())
        Log.write("calendar: open the course folder")
        return DeskStore.shared.openCourse(id: id, title: c["title"] as? String ?? "")
    }

    /// The entry window for what the page says a region holds.
    private func openFromSpot(_ id: String, at: NSRect) {
        calendar.call("return typeof deskEntryOpenFor === 'function' ? deskEntryOpenFor(id) : null", ["id": id]) { [weak self] v in
            guard let self, let payload = v as? [String: Any] else { return }
            let entry = payload["entry"] as? [String: Any]
            // A class's words open its course's folder; the dots after them its window.
            if id.hasPrefix("item:"), self.openCourse(entry) { return }
            let date = payload["date"] as? String ?? ""
            EntryWeb.open(payload, at: NSPoint(x: at.minX, y: at.minY), calendar: self.calendar, onSignIn: { [weak self] in self?.openSite() }) { [weak self] in
                guard let self, payload["mode"] as? String == "edit" else { return }
                EntryPanel.show(date: date, entry: entry, at: NSPoint(x: at.minX, y: at.minY), calendar: self.calendar) { [weak self] in self?.openSite() }
            }
        }
    }

    /// The key of the file a "more:<date>:<key>" region names, or nil.
    static func fileKey(_ id: String) -> String? {
        let p = id.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
        guard p.count == 3, p[0] == "more", !p[2].isEmpty else { return nil }
        return String(p[2]).removingPercentEncoding
    }

    // MARK: the calendar's buttons (DeskSpots)

    /// A press on one of the calendar's buttons or on its sign-in box.
    private func spotPressed(_ id: String, view: NSView, rect: NSRect) {
        Log.write("calendar button: \(id)")
        switch id {
        case "signin": openSite()
        case "signinClose":
            Prefs.signInBoxHidden = true
            calendar.send("signinHidden", ["hidden": true])
        case "settings": showSetup(first: false)
        case "note": newNote()
        case "notes":
            // Every note in one list (his ask, 18 Dec: "there is no button
            // anywhere to see all notes").
            notes.allNotesMenu(newNote: { [weak self] in self?.newNote() }).popUp(positioning: nil, at: NSPoint(x: rect.minX, y: rect.minY - 4), in: view)
        case "desktop": showDesktop("calendar button")
        case _ where id.hasPrefix("nav:") || id.hasPrefix("view:"):
            // The arrows, Today and Month | Week by the title: the page's own.
            calendar.call("return typeof deskSpotAct === 'function' ? deskSpotAct(id) : false", ["id": id]) { _ in }
        case _ where id.hasPrefix("item:") || id.hasPrefix("more:") || id.hasPrefix("badge:"):
            // An entry opens for editing; a date's "+3" or count opens its list.
            let at = view.window.map { $0.convertToScreen(view.convert(rect, to: nil)) } ?? .zero
            if let key = Self.fileKey(id) {
                openFile(key) { [weak self] in self?.openFromSpot(id, at: at) }
                return
            }
            openFromSpot(id, at: at)
        case "widgets":
            // The menu's Widgets list (a tick per kind, then each open one's
            // settings), opened under the button.
            let holder = widgets.menuItem()
            guard let m = holder.submenu else { return }
            holder.submenu = nil
            m.insertItem(.sectionHeader(title: L("Widgets")), at: 0)
            m.popUp(positioning: nil, at: NSPoint(x: rect.minX, y: rect.minY - 4), in: view)
        default: break
        }
    }

    // MARK: Hide everything

    /// An entry dragged to another date: the page's words, with Undo.
    private func entryMoved(_ r: [String: Any]?) {
        guard let r, let text = r["text"] as? String, !text.isEmpty else { return }
        guard r["undo"] as? Bool == true else { Toast.show(text, action: L("OK")) {}; return }
        guard let calendar = self.calendar else { return }
        Toast.show(text, warn: r["warn"] as? String, action: L("Undo")) {
            calendar.call("return typeof deskMoveUndo === 'function' ? await deskMoveUndo() : null") { v in
                Log.write("calendar: move undone \((v as? [String: Any])?["ok"] as? Bool == true ? "" : "(refused)")")
            }
        }
    }

    @objc private func toggleAll() { setAllHidden(!Prefs.allHidden, reason: "menu") }

    /// Puts the calendar, every note and every widget away at once (or
    /// brings back what was showing). Their own switches stay as they are.
    private func setAllHidden(_ on: Bool, reason: String) {
        guard on != Prefs.allHidden else { return }
        Prefs.allHidden = on
        Log.write("\(reason): everything \(on ? "hidden" : "shown")")
        calendar.setShown(Prefs.calendarShown)
        spots.shown = Prefs.calendarShown
        if Prefs.calendarShown { clicks.start() } else { clicks.stop() }
        if on { notes.setShown(false) } else if Prefs.notesOn { notes.showVisible() }
        if Prefs.shelfOn { shelf?.setShown(!on) }
        widgets.setSuspended(on)
        files.sync()
        bar.sync(calendarShown: Prefs.calendarShown)
        syncStatusIcon()
    }

    /// The menu bar icon dims while everything is hidden (Desk still runs).
    private func syncStatusIcon() {
        guard let b = status.button else { return }
        b.appearsDisabled = Prefs.allHidden
        b.toolTip = Prefs.allHidden ? "Desk\n" + L("Everything is hidden") : "Desk"
        b.setAccessibilityLabel(Prefs.allHidden ? "Desk, " + L("Everything is hidden") : "Desk")
    }

    @objc private func toggleCalendar() {
        // While everything is hidden the switch brings everything back,
        // the calendar with it (turned on if it was off).
        if Prefs.allHidden {
            Prefs.calendarOn = true
            setAllHidden(false, reason: "calendar switch")
            return
        }
        Prefs.calendarOn.toggle()
        Log.write("menu: calendar \(Prefs.calendarOn ? "on" : "off")")
        calendar.setShown(Prefs.calendarOn)
        spots.shown = Prefs.calendarShown
        if Prefs.calendarOn { clicks.start() } else { clicks.stop() }
        files.sync()
        bar.sync(calendarShown: Prefs.calendarShown)
    }

    @objc private func toggleFiles() {
        if Prefs.filesOn {
            Prefs.filesOn = false
            Prefs.fileDates = [:]
            files.sync()
            return
        }
        let a = NSAlert()
        a.messageText = L("Snap files to dates")
        a.informativeText = L("When you drop a file on a date, Desk moves it to a free spot there and adds its name to the date. Desk asks Finder where your icons are and only moves the ones you drop on a date. macOS will ask to let Desk control Finder.")
        a.addButton(withTitle: L("Turn on"))
        a.addButton(withTitle: L("Cancel"))
        NSApp.activate()
        guard a.runEsc() == .alertFirstButtonReturn else { return }
        Prefs.filesOn = true
        FileDates.askForNotifications()
        files.sync()
    }

    @objc private func chooseCalendars() {
        macCals.askAccess { [weak self] ok in
            guard let self else { return }
            if ok { CalendarsPanel.show(sync: self.macCals); return }
            let a = NSAlert()
            a.messageText = L("Desk may not read your calendars.")
            a.informativeText = L("You can allow Desk in System Settings > Privacy & Security > Calendars.")
            a.addButton(withTitle: L("Open Settings"))
            a.addButton(withTitle: L("Cancel"))
            NSApp.activate()
            if a.runEsc() == .alertFirstButtonReturn,
               let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
                NSWorkspace.shared.open(u)
            }
        }
    }

    @objc private func syncNow() {
        macCals.sync(reason: "Sync now") { err in
            guard let err else { return }
            let a = NSAlert()
            a.messageText = err
            NSApp.activate()
            a.runEsc()
        }
    }

    private func finderDenied() {
        let a = NSAlert()
        a.messageText = L("Finder did not allow it.")
        a.informativeText = L("You can allow Desk in System Settings > Privacy & Security > Automation.")
        NSApp.activate()
        a.runEsc()
    }

    @objc private func newNote() {
        if Prefs.allHidden { Prefs.notesOn = true; setAllHidden(false, reason: "new note") }
        if !Prefs.notesOn { Prefs.notesOn = true; notes.setShown(true) }
        notes.create()
    }

    @objc private func bringNotesFront() { notes.bringAllToFront() }

    @objc private func toggleNotes() {
        if Prefs.allHidden {
            let was = Prefs.notesOn
            Prefs.notesOn = true
            setAllHidden(false, reason: "sticky notes switch")
            if !was { notes.setShown(true) }
            return
        }
        Prefs.notesOn.toggle()
        Log.write("menu: sticky notes \(Prefs.notesOn ? "on" : "off")")
        notes.setShown(Prefs.notesOn)
    }

    @objc private func toggleAutoUpdate() { updates.automatic.toggle() }
    @objc private func checkUpdates() { updates.checkNow() }

    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func toggleLogin() {
        Prefs.openAtLogin = !LoginItem.isOn
        Log.write("menu: open at login \(Prefs.openAtLogin ? "on" : "off")")
        LoginItem.apply(Prefs.openAtLogin, reason: "menu")
    }

    /// A widget's click: the site at that view (the iPhone's ?go= links).
    func openWidgetLink(_ link: URL) {
        let query = URLComponents(url: link, resolvingAgainstBaseURL: false)?.percentEncodedQuery ?? ""
        if let web = siteWeb, siteWindow != nil, !web.isLoading {
            web.callAsyncJavaScript("if (typeof appGo === 'function') appGo(q)", arguments: ["q": query], in: nil, in: .page) { _ in }
            NSApp.activate()
            siteWindow?.makeKeyAndOrderFront(nil)
            return
        }
        openSiteWindow(query: query)
    }

    // MARK: the site in a normal window (sign-in)

    @objc func openSite() { openSiteWindow(query: "") }

    private func openSiteWindow(query: String) {
        if let w = siteWindow {
            NSApp.activate()
            w.makeKeyAndOrderFront(nil)
            return
        }
        let web = Web.make { [weak self] type, data in
            MainActor.assumeIsolated { self?.siteMessage(type, data) }
        }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 780),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.title = "kristoffergt.com"
        w.contentView = web
        w.delegate = self
        w.setFrameAutosaveName("DeskSiteWindow")
        if w.frame.origin == .zero { w.center() }
        var c = URLComponents(url: Prefs.baseURL, resolvingAgainstBaseURL: false)
        if !query.isEmpty { c?.percentEncodedQuery = query }
        web.load(URLRequest(url: c?.url ?? Prefs.baseURL))
        siteWindow = w
        siteWeb = web
        siteSignedIn = nil
        NSApp.activate()
        w.makeKeyAndOrderFront(nil)
    }

    /// Signed in or out in the window: the calendar reads the session again.
    private func siteMessage(_ type: String, _ data: [String: Any]) {
        guard type == "state" else { return }
        let s = data["signedIn"] as? Bool ?? false
        let changed = siteSignedIn != nil && siteSignedIn != s
        siteSignedIn = s
        SetupPanel.signedInChanged(s)
        if changed || s != calendar.signedIn { calendar.load() }
    }

    func windowWillClose(_ notification: Notification) {
        guard (notification.object as? NSWindow) === siteWindow else { return }
        siteWeb?.stopLoading()
        siteWindow?.contentView = nil
        siteWindow = nil
        siteWeb = nil
        calendar.load()
    }

    // Copy, paste and undo in notes and fields need these key equivalents,
    // and an app in the menu bar has no menu of its own to carry them.
    private static func editMenu() -> NSMenu {
        let main = NSMenu()
        let appItem = NSMenuItem(); main.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: L("Quit Desk"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        let editItem = NSMenuItem(); main.addItem(editItem)
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        editItem.submenu = edit
        return main
    }
}
