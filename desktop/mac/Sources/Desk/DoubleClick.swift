import AppKit
import CoreGraphics

/// The calendar window takes no clicks (Finder's icons sit over it), so a
/// double-click on a date is heard from outside: a global monitor of mouse
/// presses, which macOS allows without any permission. It acts only when the
/// press landed on the empty desktop: Finder in front, no window of any app
/// at that point, no icon there, and nothing opened by it a moment later.
@MainActor
final class DoubleClickWatcher {
    private var monitor: Any?
    private let calendar: CalendarController
    private let icons: () -> [CGRect]
    private let onDate: (String, NSPoint) -> Void

    init(calendar: CalendarController, icons: @escaping () -> [CGRect], onDate: @escaping (String, NSPoint) -> Void) {
        self.calendar = calendar
        self.icons = icons
        self.onDate = onDate
    }

    func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] e in
            guard e.clickCount == 2 else { return }
            let p = NSEvent.mouseLocation
            MainActor.assumeIsolated { self?.pressed(at: p) }
        }
    }

    func stop() {
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
    }

    private func pressed(at p: NSPoint) {
        guard Prefs.calendarOn, calendar.window.isVisible, calendar.window.frame.contains(p) else { return }
        guard Self.finderInFront(), Self.emptyDesktop(at: p) else { return }
        let pp = calendar.pagePoint(p)
        // A known icon under the press: that double-click opens the file.
        if icons().contains(where: { $0.contains(pp) }) { return }
        let before = Self.finderWindowCount()
        // A double-click on an icon opens it: another app comes forward or a
        // Finder window opens. Wait a moment and leave it alone if so.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
            guard let self, Self.finderInFront(), Self.finderWindowCount() == before else { return }
            self.calendar.dateAt(pp) { date in
                if let date { self.onDate(date, p) }
            }
        }
    }

    static func finderInFront() -> Bool {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder"
    }

    private static func windows() -> [[String: Any]] {
        (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]) ?? []
    }

    /// No ordinary window (layers 0 to 19: normal, floating, modal, pop-up
    /// menus' owners) of any app covers the point. The Dock's full-screen
    /// layer (20), the menu bar and the desktop's own layers do not count.
    static func emptyDesktop(at p: NSPoint) -> Bool {
        guard let top = NSScreen.screens.first?.frame.maxY else { return false }
        let cg = CGPoint(x: p.x, y: top - p.y)
        for w in windows() {
            let layer = w[kCGWindowLayer as String] as? Int ?? 0
            guard layer >= 0 && layer < 20 else { continue }
            let alpha = w[kCGWindowAlpha as String] as? Double ?? 1
            guard alpha > 0.01, let b = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: b), r.width > 4, r.height > 4 else { continue }
            if r.contains(cg) { return false }
        }
        return true
    }

    static func finderWindowCount() -> Int {
        windows().filter { ($0[kCGWindowOwnerName as String] as? String) == "Finder" && ($0[kCGWindowLayer as String] as? Int) == 0 }.count
    }
}

/// The small window over a date: a title, to-do or event, a time if wanted.
/// Saved through the page, which writes it the way the site does.
@MainActor
final class AddPanel: NSObject, NSWindowDelegate {
    private static var open: AddPanel?
    private let panel: NSPanel
    private let date: String
    private let calendar: CalendarController
    private let onSignIn: () -> Void
    private let titleField = NSTextField()
    private let kind = NSSegmentedControl(labels: [L("To-do"), L("Event")], trackingMode: .selectOne, target: nil, action: nil)
    private let timeBox = NSButton(checkboxWithTitle: L("At a time"), target: nil, action: nil)
    private let timePicker = NSDatePicker()
    private let message = NSTextField(labelWithString: "")
    private let save = NSButton(title: L("Save"), target: nil, action: nil)

    static func show(date: String, at p: NSPoint, calendar: CalendarController, onSignIn: @escaping () -> Void) {
        open?.panel.close()
        let a = AddPanel(date: date, calendar: calendar, onSignIn: onSignIn)
        open = a
        a.present(at: p)
    }

    private init(date: String, calendar: CalendarController, onSignIn: @escaping () -> Void) {
        self.date = date
        self.calendar = calendar
        self.onSignIn = onSignIn
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200),
                        styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        super.init()
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.titlebarAppearsTransparent = true
        panel.delegate = self
        panel.title = Self.dateTitle(date)

        let heading = NSTextField(labelWithString: Self.dateTitle(date))
        heading.font = .boldSystemFont(ofSize: 15)
        titleField.placeholderString = L("Title")
        titleField.font = .systemFont(ofSize: 14)
        kind.selectedSegment = 0
        kind.target = self; kind.action = #selector(changed)
        timeBox.target = self; timeBox.action = #selector(changed)
        timePicker.datePickerElements = .hourMinute
        timePicker.datePickerStyle = .textFieldAndStepper
        var start = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        start.hour = 9; start.minute = 0
        timePicker.dateValue = Calendar.current.date(from: start) ?? Date()
        timePicker.isEnabled = false
        message.textColor = .systemRed
        message.font = .systemFont(ofSize: 12)
        message.isHidden = true
        message.lineBreakMode = .byWordWrapping
        message.maximumNumberOfLines = 3

        let cancel = NSButton(title: L("Cancel"), target: self, action: #selector(cancelPressed))
        cancel.keyEquivalent = "\u{1b}"
        cancel.contentTintColor = .systemRed
        save.target = self; save.action = #selector(savePressed)
        save.keyEquivalent = "\r"
        save.bezelColor = .systemGreen
        let buttons = NSStackView(views: [NSView(), cancel, save])
        buttons.distribution = .fill
        let time = NSStackView(views: [timeBox, timePicker])
        let stack = NSStackView(views: [heading, titleField, kind, time, message, buttons])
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
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        guard let d = f.date(from: key) else { return key }
        let out = DateFormatter()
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
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(titleField)
    }

    @objc private func changed() {
        timePicker.isEnabled = timeBox.state == .on
    }

    @objc private func cancelPressed() { panel.close() }

    @objc private func savePressed() {
        let title = titleField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { panel.makeFirstResponder(titleField); return }
        var time: String? = nil
        if timeBox.state == .on {
            let c = Calendar.current.dateComponents([.hour, .minute], from: timePicker.dateValue)
            time = String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
        }
        let entry: [String: Any] = ["date": date, "title": title, "kind": kind.selectedSegment == 1 ? "event" : "todo", "time": time ?? ""]
        save.isEnabled = false
        calendar.call("return typeof deskAdd === 'function' ? await deskAdd(e) : {ok:false, reason:'old'}", ["e": entry]) { [weak self] v in
            guard let self else { return }
            self.save.isEnabled = true
            let r = v as? [String: Any]
            if r?["ok"] as? Bool == true { self.panel.close(); return }
            self.message.isHidden = false
            if r?["reason"] as? String == "signedOut" {
                self.message.stringValue = L("Sign in from the menu bar first.")
                self.onSignIn()
            } else {
                self.message.stringValue = L("That could not be saved. Try again.")
            }
        }
    }

    func windowWillClose(_ notification: Notification) {
        if AddPanel.open === self { AddPanel.open = nil }
    }
}
