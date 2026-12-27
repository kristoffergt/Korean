import AppKit
import CoreGraphics

/// The calendar window takes no clicks (Finder's icons sit over it), so a
/// double-click on a date is heard from outside: a global monitor of mouse
/// presses, which macOS allows without any permission. It acts only when the
/// press landed on the empty desktop: Finder in front, no window of any app
/// at that point, no icon there, and nothing opened by it a moment later.
/// Each decision goes to Desk.log, with the test that refused it.
///
/// "Click wallpaper to reveal desktop" (on by default since macOS 14): the
/// first click on the wallpaper slides the windows aside, so at the second
/// press a window may still be on its way out. The tests run 0.45 s after
/// the press, when they have gone; a window that covered the point at the
/// press and has gone by then counts as moved aside.
@MainActor
final class DoubleClickWatcher {
    private var monitor: Any?
    private let calendar: CalendarController
    private let icons: () -> [CGRect]
    private let onHit: (String, [String: Any]?, String?, NSPoint) -> Void
    private var scrollMonitor: Any?
    /// A drag over the calendar with Finder in front ended (a file dropped
    /// on a date, perhaps).
    var onDrop: ((NSPoint) -> Void)?
    private var press: Timer?

    init(calendar: CalendarController, icons: @escaping () -> [CGRect], onHit: @escaping (String, [String: Any]?, String?, NSPoint) -> Void) {
        self.calendar = calendar
        self.icons = icons
        self.onHit = onHit
    }

    func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] e in
            let p = NSEvent.mouseLocation
            MainActor.assumeIsolated { self?.watchDrag(from: p) }
            guard e.clickCount == 2 else { return }
            MainActor.assumeIsolated { self?.pressed(at: p) }
        }
        // The wheel and the trackpad over the desktop (0.30): the week's hours
        // scroll. A global monitor hears them without any permission, and
        // Finder gets them as before (the desktop does nothing with them).
        scrollMonitor = NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel) { [weak self] e in
            let p = NSEvent.mouseLocation
            let dy = Self.pageDelta(e)
            MainActor.assumeIsolated { self?.scrolled(dy, at: p) }
        }
        Log.write("double-click: watching")
    }

    func stop() {
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
        press?.invalidate(); press = nil
        if let m = scrollMonitor { NSEvent.removeMonitor(m) }
        scrollMonitor = nil
    }

    /// The button itself is asked until it is up: the release that ends a
    /// drag and drop does not always reach a monitor.
    private func watchDrag(from start: NSPoint) {
        press?.invalidate()
        guard Prefs.filesOn, Prefs.calendarShown else { press = nil; return }
        press = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] t in
            guard NSEvent.pressedMouseButtons & 1 == 0 else { return }
            t.invalidate()
            let end = NSEvent.mouseLocation
            MainActor.assumeIsolated {
                guard let self else { return }
                self.press = nil
                guard hypot(end.x - start.x, end.y - start.y) > 6, self.calendar.window.frame.contains(end),
                      Self.finderInFront() else { return }
                self.onDrop?(end)
            }
        }
    }

    private func refuse(_ why: String, _ p: NSPoint) {
        Log.write("double-click at \(Int(p.x)),\(Int(p.y)): refused, \(why)")
    }

    private func pressed(at p: NSPoint) {
        guard Prefs.calendarShown else { refuse(Prefs.allHidden ? "everything is hidden" : "the calendar is switched off", p); return }
        guard calendar.window.isVisible else { refuse("the calendar window is not on screen", p); return }
        guard !DesktopCover.isUp else { refuse("Show desktop's cover is up", p); return }
        guard calendar.window.frame.contains(p) else { refuse("outside the calendar (menu bar, Dock or another screen)", p); return }
        if NotesStore.current?.behindNote(at: p) != nil { refuse("on a sticky note behind the icons (the note comes forward)", p); return }
        let pp = calendar.pagePoint(p)
        // A known icon under the press: that double-click opens the file.
        if icons().contains(where: { $0.contains(pp) }) { refuse("on a desktop icon (Finder opens it)", p); return }
        let before = Self.finderWindowCount()
        let coveredAtPress = Self.coveringWindow(at: p)
        let frontAtPress = Self.frontName()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
            guard let self else { return }
            guard Self.finderInFront() else {
                self.refuse("\(Self.frontName()) is in front, not Finder (at the press: \(frontAtPress))", p); return
            }
            if let w = Self.coveringWindow(at: p) { self.refuse("a window of \(w) covers the point", p); return }
            guard Self.finderWindowCount() == before else { self.refuse("a Finder window opened (the press was on a file or folder)", p); return }
            self.calendar.hit(pp) { hit in
                guard let hit, let date = hit["date"] as? String else {
                    self.refuse(self.calendar.pageReady ? "no date under page point \(Int(pp.x)),\(Int(pp.y))" : "the calendar page is not loaded", p)
                    return
                }
                let entry = hit["entry"] as? [String: Any]
                let what = entry.map { "\($0["kind"] ?? "?") \($0["id"] ?? "?")" } ?? "empty part"
                let moved = coveredAtPress.map { ", \($0) moved aside first" } ?? ""
                Log.write("double-click at \(Int(p.x)),\(Int(p.y)): accepted, \(date), \(what)\(moved)")
                self.onHit(date, entry, hit["time"] as? String, p)
            }
        }
    }

    // MARK: the wheel (0.30)

    /// A scroll event as a page scrolls it: points, more = further down.
    static func pageDelta(_ e: NSEvent) -> CGFloat {
        let dy = e.hasPreciseScrollingDeltas ? e.scrollingDeltaY : e.scrollingDeltaY * 16
        return -dy
    }
    private var scrollPending: CGFloat = 0
    private var scrollBusy = false
    private var scrollAt = CGPoint.zero
    private var coverCheck: (at: Date, p: NSPoint, covered: Bool)?

    /// Over the calendar and not over another app's window: passed to the
    /// page (deskScrollBy), which scrolls the week's hours only when the
    /// point is on them. Events coalesce while the page answers.
    func scrolled(_ dy: CGFloat, at p: NSPoint, own: Bool = false) {
        guard dy != 0, Prefs.calendarShown, calendar.window.isVisible, !DesktopCover.isUp,
              calendar.window.frame.contains(p) else { return }
        if !own {
            let now = Date()
            if let c = coverCheck, now.timeIntervalSince(c.at) < 0.3, hypot(c.p.x - p.x, c.p.y - p.y) < 40 {
                if c.covered { return }
            } else {
                let covered = Self.coveringWindow(at: p) != nil
                coverCheck = (now, p, covered)
                if covered { return }
            }
        }
        scrollPending += dy
        scrollAt = calendar.pagePoint(p)
        flushScroll()
    }

    private func flushScroll() {
        guard !scrollBusy, scrollPending != 0 else { return }
        let dy = scrollPending
        scrollPending = 0
        scrollBusy = true
        calendar.call("return typeof deskScrollBy === 'function' ? deskScrollBy(dy, x, y) : false",
                      ["dy": dy, "x": scrollAt.x, "y": scrollAt.y]) { [weak self] _ in
            guard let self else { return }
            self.scrollBusy = false
            self.flushScroll()
        }
    }

    static func finderInFront() -> Bool {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder"
    }

    static func frontName() -> String {
        let a = NSWorkspace.shared.frontmostApplication
        return a?.bundleIdentifier ?? a?.localizedName ?? "nothing"
    }

    private static func windows() -> [[String: Any]] {
        (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]) ?? []
    }

    /// macOS's own see-through layers, which are not windows a person put
    /// there: WindowManager draws one over the whole desktop once "Click
    /// wallpaper to reveal desktop" has moved the windows aside (his first
    /// try, 15 Dec: every double-click on a date was refused over it).
    static let systemOwners: Set<String> = ["com.apple.WindowManager", "com.apple.dock", "com.apple.controlcenter",
        "com.apple.notificationcenterui", "com.apple.Spotlight", "com.apple.systemuiserver", "com.apple.TextInputMenuAgent"]
    static func ownerBundle(_ w: [String: Any]) -> String? {
        guard let pid = w[kCGWindowOwnerPID as String] as? Int32 else { return nil }
        return NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
    }

    /// The owner of an ordinary window (layers 0 to 19: normal, floating,
    /// modal, pop-up menus' owners) over the point, or nil. The Dock's
    /// full-screen layer (20), the menu bar, the desktop's own layers and
    /// macOS's system layers (systemOwners) do not count. Window titles are
    /// not read (that needs screen recording).
    static func coveringWindow(at p: NSPoint) -> String? {
        guard let top = NSScreen.screens.first?.frame.maxY else { return "no screen" }
        let cg = CGPoint(x: p.x, y: top - p.y)
        for w in windows() {
            let layer = w[kCGWindowLayer as String] as? Int ?? 0
            guard layer >= 0 && layer < 20 else { continue }
            let bundle = ownerBundle(w)
            if let bundle, systemOwners.contains(bundle) { continue }
            if (w[kCGWindowOwnerName as String] as? String) == "WindowManager" { continue }
            let alpha = w[kCGWindowAlpha as String] as? Double ?? 1
            guard alpha > 0.01, let b = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: b), r.width > 4, r.height > 4 else { continue }
            if r.contains(cg) { return "\((w[kCGWindowOwnerName as String] as? String) ?? "an app") (\(bundle ?? "?"), layer \(layer))" }
        }
        return nil
    }

    static func finderWindowCount() -> Int {
        windows().filter { ($0[kCGWindowOwnerName as String] as? String) == "Finder" && ($0[kCGWindowLayer as String] as? Int) == 0 }.count
    }
}

/// The small window over a date. Adding: a title, to-do or event, a time if
/// wanted. Editing an entry drawn on the calendar: its title, date and time,
/// Done for a to-do, Delete (with Undo). Enter saves, Escape closes. Saved
/// through the page, which writes it the way the site does.
@MainActor
final class EntryPanel: NSObject, NSWindowDelegate {
    private static var open: EntryPanel?
    private let panel: NSPanel
    private let date: String
    private let entry: [String: Any]?
    private let calendar: CalendarController
    private let onSignIn: () -> Void
    private let titleField = NSTextField()
    private let kind = NSSegmentedControl(labels: [L("To-do"), L("Event")], trackingMode: .selectOne, target: nil, action: nil)
    private let datePicker = NSDatePicker()
    private let timeBox = NSButton(checkboxWithTitle: L("At a time"), target: nil, action: nil)
    private let timePicker = NSDatePicker()
    private let doneBox = NSButton(checkboxWithTitle: L("Done"), target: nil, action: nil)
    private let message = NSTextField(labelWithString: "")
    private let save = NSButton(title: L("Save"), target: nil, action: nil)

    private var editing: Bool { entry != nil }
    private var editable: Bool { entry?["editable"] as? Bool ?? true }
    private var isTodo: Bool { (entry?["kind"] as? String) == "todo" }
    private var repeating: Bool { entry?["repeating"] as? Bool ?? false }

    static func show(date: String, entry: [String: Any]?, at p: NSPoint, calendar: CalendarController, onSignIn: @escaping () -> Void) {
        open?.panel.close()
        let a = EntryPanel(date: date, entry: entry, calendar: calendar, onSignIn: onSignIn)
        open = a
        a.present(at: p)
    }

    private static let keyFormat: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private init(date: String, entry: [String: Any]?, calendar: CalendarController, onSignIn: @escaping () -> Void) {
        self.date = date
        self.entry = entry
        self.calendar = calendar
        self.onSignIn = onSignIn
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200),
                        styleMask: [.titled, .closable, .fullSizeContentView, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init()
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        // A double-click on the desktop leaves Finder in front. A panel that
        // hides when Desk is not the active app was made, then hidden at once
        // (15 Dec: accepted double-clicks, nothing on screen). This one stays
        // up and takes typing without Desk having to come to the front.
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.titlebarAppearsTransparent = true
        panel.delegate = self
        let headDate = (entry?["date"] as? String) ?? date
        panel.title = Self.dateTitle(headDate)

        let heading = NSTextField(labelWithString: Self.dateTitle(entry == nil ? date : headDate))
        heading.font = .boldSystemFont(ofSize: 15)
        titleField.placeholderString = L("Title")
        titleField.font = .systemFont(ofSize: 14)
        titleField.stringValue = entry?["title"] as? String ?? ""
        kind.selectedSegment = 0
        timeBox.target = self; timeBox.action = #selector(changed)
        timePicker.datePickerElements = .hourMinute
        timePicker.datePickerStyle = .textFieldAndStepper
        datePicker.datePickerElements = .yearMonthDay
        datePicker.datePickerStyle = .textFieldAndStepper
        datePicker.dateValue = Self.keyFormat.date(from: headDate) ?? Date()
        let time = (entry?["time"] as? String) ?? ""
        var start = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        let hm = time.split(separator: ":").compactMap { Int($0) }
        start.hour = hm.count == 2 ? hm[0] : 9
        start.minute = hm.count == 2 ? hm[1] : 0
        timePicker.dateValue = Calendar.current.date(from: start) ?? Date()
        timeBox.state = hm.count == 2 ? .on : .off
        timePicker.isEnabled = timeBox.state == .on
        doneBox.state = (entry?["done"] as? Bool ?? false) ? .on : .off
        message.textColor = .systemRed
        message.font = .systemFont(ofSize: 12)
        message.isHidden = true
        message.lineBreakMode = .byWordWrapping
        message.maximumNumberOfLines = 3

        let cancel = NSButton(title: editable ? L("Cancel") : L("Close"), target: self, action: #selector(cancelPressed))
        cancel.keyEquivalent = "\u{1b}"
        if editable { cancel.contentTintColor = .systemRed }
        save.target = self; save.action = #selector(savePressed)
        save.keyEquivalent = "\r"
        save.bezelColor = .systemGreen
        var row: [NSView] = []
        // Delete: one entry goes at once, with Undo. A repeating event is
        // deleted on the site, which asks this one or all.
        if editing && editable && !(repeating && !isTodo) {
            let del = NSButton(title: L("Delete"), target: self, action: #selector(deletePressed))
            del.bezelColor = .systemRed
            del.contentTintColor = .white
            row.append(del)
        }
        row.append(NSView())
        if editable {
            row += [cancel, save]
        } else {
            let site = NSButton(title: L("Open the site"), target: self, action: #selector(sitePressed))
            row += [site, cancel]
        }
        let buttons = NSStackView(views: row)
        buttons.distribution = .fill

        var views: [NSView] = [heading, titleField]
        if !editing { views.append(kind) }
        // The date moves only on a one-off entry (a repeating event's dates
        // come from its pattern).
        if editing && !(repeating && !isTodo) {
            let label = NSTextField(labelWithString: L("Date"))
            views.append(NSStackView(views: [label, datePicker]))
        }
        views.append(NSStackView(views: [timeBox, timePicker]))
        if editing && isTodo { views.append(doneBox) }
        if editing && !editable {
            message.stringValue = L("Change this one on the site.")
            message.textColor = .secondaryLabelColor
            message.isHidden = false
            ([titleField, datePicker, timeBox, timePicker, doneBox] as [NSControl]).forEach { $0.isEnabled = false }
        }
        views += [message, buttons]
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 30, left: 16, bottom: 14, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            titleField.widthAnchor.constraint(equalToConstant: 268),
            buttons.widthAnchor.constraint(equalToConstant: 268),
            message.widthAnchor.constraint(equalToConstant: 268),
        ])
        panel.contentView = content
    }

    private static func dateTitle(_ key: String) -> String {
        guard let d = keyFormat.date(from: key) else { return key }
        let out = DateFormatter()
        out.locale = Lang.locale
        out.setLocalizedDateFormatFromTemplate("EEEE d MMMM")
        return out.string(from: d)
    }

    private func present(at p: NSPoint) {
        panel.layoutIfNeeded()
        let size = panel.frame.size
        let screen = NSScreen.screens.first(where: { $0.frame.contains(p) })?.visibleFrame ?? NSScreen.main!.visibleFrame
        var origin = NSPoint(x: p.x + 8, y: p.y - size.height - 8)
        origin.x = min(max(origin.x, screen.minX + 8), screen.maxX - size.width - 8)
        origin.y = min(max(origin.y, screen.minY + 8), screen.maxY - size.height - 8)
        panel.setFrameOrigin(origin)
        panel.orderFrontRegardless()
        panel.makeKey()
        panel.makeFirstResponder(editable ? titleField : nil)
        if editing, editable { titleField.currentEditor()?.selectAll(nil) }
    }

    @objc private func changed() {
        timePicker.isEnabled = timeBox.state == .on
    }

    @objc private func cancelPressed() { panel.close() }

    @objc private func sitePressed() { panel.close(); onSignIn() }

    private func fail(_ r: [String: Any]?) {
        save.isEnabled = true
        message.isHidden = false
        message.textColor = .systemRed
        if r?["reason"] as? String == "signedOut" {
            message.stringValue = L("Sign in from the menu bar first.")
            onSignIn()
        } else {
            message.stringValue = L("That could not be saved. Try again.")
        }
        Log.write("entry: not saved (\(r?["reason"] ?? "no answer from the page"))")
    }

    @objc private func savePressed() {
        guard editable else { panel.close(); return }
        let title = titleField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { panel.makeFirstResponder(titleField); return }
        var time = ""
        if timeBox.state == .on {
            let c = Calendar.current.dateComponents([.hour, .minute], from: timePicker.dateValue)
            time = String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
        }
        save.isEnabled = false
        if let entry {
            let day = Self.keyFormat.string(from: datePicker.dateValue)
            var e: [String: Any] = ["kind": entry["kind"] ?? "event", "id": entry["id"] ?? "", "title": title, "date": day, "time": time]
            if isTodo { e["done"] = doneBox.state == .on }
            calendar.call("return typeof deskEntrySave === 'function' ? await deskEntrySave(e) : {ok:false, reason:'old'}", ["e": e]) { [weak self] v in
                guard let self else { return }
                let r = v as? [String: Any]
                if r?["ok"] as? Bool == true { Log.write("entry: saved \(e["kind"] ?? "") \(e["id"] ?? "") on \(day)"); self.panel.close() } else { self.fail(r) }
            }
            return
        }
        let e: [String: Any] = ["date": date, "title": title, "kind": kind.selectedSegment == 1 ? "event" : "todo", "time": time]
        calendar.call("return typeof deskAdd === 'function' ? await deskAdd(e) : {ok:false, reason:'old'}", ["e": e]) { [weak self] v in
            guard let self else { return }
            let r = v as? [String: Any]
            if r?["ok"] as? Bool == true { Log.write("entry: added \(e["kind"] ?? "") on \(self.date)"); self.panel.close() } else { self.fail(r) }
        }
    }

    @objc private func deletePressed() {
        guard let entry else { return }
        let name = entry["title"] as? String ?? ""
        let e: [String: Any] = ["kind": entry["kind"] ?? "event", "id": entry["id"] ?? ""]
        let calendar = self.calendar
        calendar.call("return typeof deskEntryDelete === 'function' ? deskEntryDelete(e) : {ok:false, reason:'old'}", ["e": e]) { [weak self] v in
            let r = v as? [String: Any]
            guard r?["ok"] as? Bool == true else { self?.fail(r); return }
            Log.write("entry: deleted \(e["kind"] ?? "") \(e["id"] ?? "") (Undo for 5 s)")
            self?.panel.close()
            let shown = name.count > 40 ? String(name.prefix(39)) + "\u{2026}" : name
            Toast.show(String(format: L("Deleted \"%@\""), shown), action: L("Undo")) {
                calendar.call("return typeof deskEntryUndo === 'function' ? deskEntryUndo() : false") { _ in }
                Log.write("entry: delete undone")
            }
        }
    }

    func windowWillClose(_ notification: Notification) {
        if EntryPanel.open === self { EntryPanel.open = nil }
    }
}
