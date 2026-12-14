import AppKit
import WebKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private var status: NSStatusItem!
    private var calendar: CalendarController!
    private var notes: NotesStore!
    private var files: FileDates!
    private var clicks: DoubleClickWatcher!
    private var siteWindow: NSWindow?
    private var siteWeb: WKWebView?
    private var siteSignedIn: Bool?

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
        calendar.onState = { [weak self] signedIn in
            self?.notes.pageState(signedIn: signedIn)
            self?.files.sync()
        }
        calendar.onNotesChanged = { [weak self] data in self?.notes.remoteChange(data) }
        clicks = DoubleClickWatcher(calendar: calendar, icons: { [weak self] in self?.files.iconRects ?? [] }) { [weak self] date, p in
            guard let self else { return }
            AddPanel.show(date: date, at: p, calendar: self.calendar) { [weak self] in self?.openSite() }
        }
        calendar.start()
        if Prefs.calendarOn { clicks.start() }
        if Prefs.d.object(forKey: "notesAllHidden") as? Bool != true { notes.showVisible() }
        // Testing: `open Desk.app --args -snapshotDir /some/dir` writes pictures
        // of the app's own windows there after 12 seconds (no screen recording
        // permission needed: each window draws itself).
        if let dir = Prefs.d.string(forKey: "snapshotDir") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in self?.snapshot(to: dir) }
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
        for (i, w) in NSApp.windows.enumerated() where w is NoteWindow && w.isVisible {
            guard let v = w.contentView?.superview else { continue }
            let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)
            if let rep { v.cacheDisplay(in: v.bounds, to: rep) }
            write(rep, "desk-note-\(i).png")
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        notes.finishUndo()
    }

    // MARK: menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func item(_ title: String, _ action: Selector, on: Bool? = nil) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
            i.target = self
            if let on { i.state = on ? .on : .off }
            menu.addItem(i)
            return i
        }
        _ = item(L("Show calendar on desktop"), #selector(toggleCalendar), on: Prefs.calendarOn)
        let f = item(L("Read which file sits on which date"), #selector(toggleFiles), on: Prefs.filesOn)
        f.isEnabled = Prefs.calendarOn
        menu.addItem(.separator())
        _ = item(L("New sticky note"), #selector(newNote))
        if !notes.notes.isEmpty {
            _ = item(notes.anyShown ? L("Hide notes") : L("Show notes"), #selector(toggleNotes))
        }
        menu.addItem(.separator())
        _ = item(calendar.signedIn ? L("Open the site") : L("Sign in"), #selector(openSite))
        menu.addItem(.separator())
        _ = item(L("Quit Desk"), #selector(quit))
    }

    @objc private func toggleCalendar() {
        Prefs.calendarOn.toggle()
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
        a.messageText = L("Read which file sits on which date")
        a.informativeText = L("Desk reads where your desktop icons sit and shows each file on its date. macOS will ask to let Desk control Finder.")
        a.addButton(withTitle: L("Turn on"))
        a.addButton(withTitle: L("Cancel"))
        NSApp.activate()
        guard a.runModal() == .alertFirstButtonReturn else { return }
        Prefs.filesOn = true
        FileDates.askForNotifications()
        files.sync()
    }

    private func finderDenied() {
        let a = NSAlert()
        a.messageText = L("Finder did not allow it.")
        a.informativeText = L("You can allow Desk in System Settings > Privacy & Security > Automation.")
        NSApp.activate()
        a.runModal()
    }

    @objc private func newNote() {
        Prefs.d.set(false, forKey: "notesAllHidden")
        notes.create()
    }

    @objc private func toggleNotes() {
        if notes.anyShown {
            notes.hideAll()
            Prefs.d.set(true, forKey: "notesAllHidden")
        } else {
            notes.showAll()
            Prefs.d.set(false, forKey: "notesAllHidden")
        }
    }

    @objc private func quit() { NSApp.terminate(nil) }

    // MARK: the site in a normal window (sign-in)

    @objc func openSite() {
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
        web.load(URLRequest(url: Prefs.baseURL))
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
