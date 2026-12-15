import AppKit
import WebKit
import Carbon.HIToolbox

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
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
    private let updates = Updates()

    func applicationDidFinishLaunching(_ notification: Notification) {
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
        // Desktop widgets: drawn here from the calendar page's snapshot.
        widgets = DeskWidgetStore(calendar: calendar) { [weak self] url in self?.openWidgetLink(url) }
        calendar.onSnapshot = { [weak self] data in self?.widgets.receive(data) }
        clicks = DoubleClickWatcher(calendar: calendar, icons: { [weak self] in self?.files.iconRects ?? [] }) { [weak self] date, entry, p in
            guard let self else { return }
            EntryPanel.show(date: date, entry: entry, at: p, calendar: self.calendar) { [weak self] in self?.openSite() }
        }
        calendar.start()
        widgets.start()
        updates.start()
        macCals.start()
        if Prefs.calendarOn { clicks.start() }
        if Prefs.notesOn { notes.showVisible() }
        HotKeys.register(1, keyCode: kVK_ANSI_C) { [weak self] in self?.toggleCalendar() }
        HotKeys.register(2, keyCode: kVK_ANSI_N) { [weak self] in self?.toggleNotes() }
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
        Log.write("launch: Desk \(version), login item \(LoginItem.isTestCopy ? "test copy" : LoginItem.statusName), site \(Prefs.baseURL.host ?? "?"), calendar \(Prefs.calendarOn ? "on" : "off"), sticky notes \(Prefs.notesOn ? "on" : "off") (\(notes.notes.count) on this Mac), snap files \(Prefs.filesOn ? "on" : "off"), Mac calendars \(Prefs.macCalendarIds.count) chosen, calendar access \(access), Finder space \(FinderSpace.name)")
        // Testing: `open Desk.app --args -snapshotDir /some/dir` writes pictures
        // of the app's own windows there after 12 seconds (no screen recording
        // permission needed: each window draws itself).
        if let dir = Prefs.d.string(forKey: "snapshotDir") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in self?.snapshot(to: dir) }
            // The notes once more with their controls showing, as under the pointer.
            DispatchQueue.main.asyncAfter(deadline: .now() + 14) { [weak self] in self?.snapshotNotes(to: dir, hover: true) }
        }
        // Desk has no window and no Dock icon, so a start showed nothing
        // (his first try, 15 Dec: "it should actually display something").
        // A short bubble under its menu bar icon says it is running.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in self?.showRunning() }
        // Open at login: the move to /Applications is offered first (once);
        // then the setup window, once, on the first open.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            if LoginItem.launch() { return }
            if !Prefs.setupDone { self?.showSetup(first: true) }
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
            calendar.setShown(c.calendar)
            if c.calendar { clicks.start() } else { clicks.stop() }
        }
        if c.notes != Prefs.notesOn {
            Prefs.notesOn = c.notes
            notes.setShown(c.notes)
        }
        if c.files != Prefs.filesOn {
            Prefs.filesOn = c.files
            if c.files { FileDates.askForNotifications() } else { Prefs.fileDates = [:] }
        }
        files.sync()
        if c.macCalendars && Prefs.macCalendarIds.isEmpty { chooseCalendars() }
        if c.login != Prefs.openAtLogin {
            Prefs.openAtLogin = c.login
            LoginItem.apply(c.login, reason: "setup")
        }
    }

    /// Opening Desk.app again while it runs: the same bubble, not a second copy.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showRunning()
        return false
    }

    private var runningBubble: NSPopover?
    private func showRunning() {
        guard let button = status.button, button.window != nil else { return }
        runningBubble?.close()
        let label = NSTextField(labelWithString: L("Desk is running"))
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.sizeToFit()
        let v = NSView(frame: NSRect(x: 0, y: 0, width: ceil(label.frame.width) + 28, height: 36))
        label.setFrameOrigin(NSPoint(x: 14, y: floor((36 - label.frame.height) / 2)))
        v.addSubview(label)
        let vc = NSViewController()
        vc.view = v
        let bubble = NSPopover()
        bubble.contentViewController = vc
        bubble.behavior = .transient
        bubble.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        runningBubble = bubble
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self, weak bubble] in
            bubble?.close()
            if let self, self.runningBubble === bubble { self.runningBubble = nil }
        }
    }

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
        for w in NSApp.windows where w.isVisible && w.title == L("Set up Desk") {
            guard let v = w.contentView?.superview else { continue }
            let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)
            if let rep { v.cacheDisplay(in: v.bounds, to: rep) }
            write(rep, "desk-setup.png")
        }
        widgets.drawPictures(to: dir)
        snapshotNotes(to: dir, hover: false)
    }

    /// Testing: every note drawn by itself, and all of them laid out as on
    /// the screen over a plain desktop colour with a drawn shadow
    /// (desk-notes-rest.png / desk-notes-hover.png).
    private func snapshotNotes(to dir: String, hover: Bool) {
        let wins = notes.allWindows.filter { $0.isVisible }
        for w in wins { w.forceControls = hover; w.contentView?.layoutSubtreeIfNeeded(); w.contentView?.displayIfNeeded() }
        guard !wins.isEmpty else { return }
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
        func item(_ title: String, _ action: Selector, on: Bool? = nil, key: String = "") -> NSMenuItem {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
            i.target = self
            if !key.isEmpty { i.keyEquivalentModifierMask = [.control, .option] }
            if let on { i.state = on ? .on : .off }
            menu.addItem(i)
            return i
        }
        // The two switches first, with their shortcuts (HotKeys: from anywhere).
        _ = item(L("Show calendar on desktop"), #selector(toggleCalendar), on: Prefs.calendarOn, key: "c")
        _ = item(L("Show sticky notes"), #selector(toggleNotes), on: Prefs.notesOn, key: "n")
        _ = item(L("New sticky note"), #selector(newNote))
        if Prefs.notesOn && notes.anyBehind { _ = item(L("Bring notes to front"), #selector(bringNotesFront)) }
        menu.addItem(.separator())
        let f = item(L("Snap files to dates"), #selector(toggleFiles), on: Prefs.filesOn)
        f.isEnabled = Prefs.calendarOn
        menu.addItem(.separator())
        let mc = item(L("Mac calendars..."), #selector(chooseCalendars))
        mc.toolTip = L("Google calendars show here once your Google account is in System Settings > Internet Accounts.")
        if macCals.ready {
            let s = item(L("Sync now"), #selector(syncNow))
            s.isEnabled = calendar.signedIn
            if let err = Prefs.lastSyncError {
                let e = NSMenuItem(title: err, action: nil, keyEquivalent: ""); e.isEnabled = false; menu.addItem(e)
            } else if let at = Prefs.lastSync {
                let f = DateFormatter(); f.dateStyle = Calendar.current.isDateInToday(at) ? .none : .short; f.timeStyle = .short
                let e = NSMenuItem(title: String(format: L("Synced %@"), f.string(from: at)), action: nil, keyEquivalent: ""); e.isEnabled = false; menu.addItem(e)
            }
        }
        menu.addItem(.separator())
        // Desktop widgets and Open at login (their own block).
        menu.addItem(widgets.menuItem())
        menu.addItem(.separator())
        _ = item(calendar.signedIn ? L("Open the site") : L("Sign in"), #selector(openSite))
        _ = item(L("Setup..."), #selector(openSetup))
        _ = item(L("Open at login"), #selector(toggleLogin), on: LoginItem.isOn)
        _ = item(L("Check for updates..."), #selector(checkUpdates))
        menu.addItem(.separator())
        _ = item(L("Quit Desk"), #selector(quit))
    }

    @objc private func toggleCalendar() {
        Prefs.calendarOn.toggle()
        Log.write("menu: calendar \(Prefs.calendarOn ? "on" : "off")")
        calendar.setShown(Prefs.calendarOn)
        if Prefs.calendarOn { clicks.start() } else { clicks.stop() }
        files.sync()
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
        a.informativeText = L("A file you drop on a date moves into a free spot of that date, and the date shows its name. Desk asks Finder where the icons sit and moves only icons dropped on a date. macOS will ask to let Desk control Finder.")
        a.addButton(withTitle: L("Turn on"))
        a.addButton(withTitle: L("Cancel"))
        NSApp.activate()
        guard a.runModal() == .alertFirstButtonReturn else { return }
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
            if a.runModal() == .alertFirstButtonReturn,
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
            a.runModal()
        }
    }

    private func finderDenied() {
        let a = NSAlert()
        a.messageText = L("Finder did not allow it.")
        a.informativeText = L("You can allow Desk in System Settings > Privacy & Security > Automation.")
        NSApp.activate()
        a.runModal()
    }

    @objc private func newNote() {
        if !Prefs.notesOn { Prefs.notesOn = true; notes.setShown(true) }
        notes.create()
    }

    @objc private func bringNotesFront() { notes.bringAllToFront() }

    @objc private func toggleNotes() {
        Prefs.notesOn.toggle()
        Log.write("menu: sticky notes \(Prefs.notesOn ? "on" : "off")")
        notes.setShown(Prefs.notesOn)
    }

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
