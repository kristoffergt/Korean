import AppKit

struct NoteFrame: Codable, Equatable {
    var x: Double, y: Double, w: Double, h: Double
    var hidden: Bool?
    var rect: NSRect { NSRect(x: x, y: y, width: w, height: h) }
    init(_ r: NSRect, hidden: Bool? = nil) { x = r.minX; y = r.minY; w = r.width; h = r.height; self.hidden = hidden }
}

struct StickyNote: Codable {
    var id: String
    var body: String
    var color: String
    var showWeb: Bool
    /// Each Mac's place for the note, by Prefs.deviceId.
    var frames: [String: NoteFrame]
    var updatedAt: String
    /// Changed here and not yet saved to the account.
    var dirty: Bool
}

/// The colours a note can be.
enum NoteColor {
    static let all: [(hex: String, name: String)] = [
        ("#FFF2A8", "Yellow"), ("#FFD1DC", "Pink"), ("#CDEFC4", "Green"),
        ("#CDE4FF", "Blue"), ("#E3D4FF", "Purple"), ("#E8E8E8", "Grey"),
    ]
    static func color(_ hex: String) -> NSColor {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return NSColor(red: 1, green: 0.95, blue: 0.66, alpha: 1) }
        return NSColor(srgbRed: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255, blue: CGFloat(v & 0xff) / 255, alpha: 1)
    }
}

/// The notes on this Mac and their windows. Kept on the Mac (so they show
/// signed out and offline) and saved to the account's sticky_notes table
/// through the page in the calendar's web view, a second after typing stops.
@MainActor
final class NotesStore {
    private let calendar: CalendarController
    private(set) var notes: [String: StickyNote] = [:]
    private var windows: [String: NoteWindow] = [:]
    private var saveTimers: [String: Timer] = [:]
    /// Deleted here, not yet deleted on the account.
    private var pendingDeletes: Set<String> = []
    private var undo: (note: StickyNote, timer: Timer)?
    private var device: String { Prefs.deviceId }

    init(calendar: CalendarController) {
        self.calendar = calendar
        loadLocal()
    }

    // MARK: local copy

    private func loadLocal() {
        if let data = Prefs.d.data(forKey: "notes"), let list = try? JSONDecoder().decode([StickyNote].self, from: data) {
            for n in list { notes[n.id] = n }
        }
        pendingDeletes = Set(Prefs.d.stringArray(forKey: "noteDeletes") ?? [])
    }

    private func storeLocal() {
        let list = notes.values.sorted { $0.id < $1.id }
        Prefs.d.set(try? JSONEncoder().encode(list), forKey: "notes")
        Prefs.d.set(Array(pendingDeletes), forKey: "noteDeletes")
    }

    // MARK: windows

    var anyShown: Bool { windows.values.contains { $0.isVisible } }

    func showAll() {
        for id in notes.keys {
            notes[id]?.frames[device]?.hidden = false
            window(for: id).orderFront(nil)
        }
        storeLocal()
    }

    func hideAll() {
        for (id, w) in windows { w.orderOut(nil); notes[id]?.frames[device]?.hidden = true }
        storeLocal()
    }

    /// The menu's "Show sticky notes": off puts every note away without
    /// touching which ones are hidden one by one; on brings back those that
    /// are not (all of them when every one was hidden).
    func setShown(_ on: Bool) {
        if !on { for w in windows.values { w.orderOut(nil) }; return }
        if !notes.isEmpty && !notes.values.contains(where: { $0.frames[device]?.hidden != true }) { showAll() } else { showVisible() }
    }

    /// Opens the windows of the notes that are not hidden on this Mac.
    func showVisible() {
        for (id, n) in notes where n.frames[device]?.hidden != true {
            window(for: id).orderFront(nil)
        }
    }

    private func window(for id: String) -> NoteWindow {
        if let w = windows[id] { return w }
        let n = notes[id]!
        let frame = n.frames[device]?.rect ?? nextFrame()
        let w = NoteWindow(note: n, frame: frame, store: self)
        windows[id] = w
        if n.frames[device] == nil { notes[id]?.frames[device] = NoteFrame(frame) }
        return w
    }

    private func nextFrame() -> NSRect {
        let vf = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        let k = CGFloat(windows.count % 8) * 26
        return NSRect(x: vf.maxX - 290 - k, y: vf.maxY - 260 - k, width: 240, height: 220)
    }

    func create() {
        let id = UUID().uuidString.lowercased()
        notes[id] = StickyNote(id: id, body: "", color: NoteColor.all[0].hex, showWeb: false, frames: [:],
                               updatedAt: ISO8601DateFormatter().string(from: Date()), dirty: true)
        let w = window(for: id)
        storeLocal()
        NSApp.activate()
        w.makeKeyAndOrderFront(nil)
        w.focusText()
        scheduleSave(id)
    }

    // MARK: edits from a window

    func edited(_ id: String, body: String? = nil, color: String? = nil, showWeb: Bool? = nil, frame: NSRect? = nil, hidden: Bool? = nil) {
        guard var n = notes[id] else { return }
        if let body { n.body = String(body.prefix(20000)) }
        if let color { n.color = color }
        if let showWeb { n.showWeb = showWeb }
        var f = n.frames[device] ?? NoteFrame(frame ?? nextFrame())
        if let frame { f = NoteFrame(frame, hidden: f.hidden) }
        if let hidden { f.hidden = hidden }
        n.frames[device] = f
        n.dirty = true
        notes[id] = n
        storeLocal()
        scheduleSave(id)
    }

    /// One note goes at once, with Undo for five seconds; then it is deleted
    /// for good (and from the account). A second delete finishes the first.
    func delete(_ id: String) {
        guard let n = notes[id] else { return }
        finishUndo()
        windows[id]?.orderOut(nil)
        windows[id] = nil
        notes[id] = nil
        saveTimers[id]?.invalidate(); saveTimers[id] = nil
        storeLocal()
        let t = Timer.scheduledTimer(withTimeInterval: 5, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.finishUndo() }
        }
        undo = (n, t)
        Toast.show(L("Note deleted"), action: L("Undo")) { [weak self] in self?.undoDelete() }
    }

    private func undoDelete() {
        guard let u = undo else { return }
        u.timer.invalidate()
        undo = nil
        notes[u.note.id] = u.note
        storeLocal()
        window(for: u.note.id).orderFront(nil)
        Toast.hide()
    }

    func finishUndo() {
        guard let u = undo else { return }
        u.timer.invalidate()
        undo = nil
        Toast.hide()
        pendingDeletes.insert(u.note.id)
        storeLocal()
        pushDeletes()
    }

    // MARK: the account

    private func scheduleSave(_ id: String) {
        saveTimers[id]?.invalidate()
        saveTimers[id] = Timer.scheduledTimer(withTimeInterval: 1, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.push(id) }
        }
    }

    private func row(_ n: StickyNote) -> [String: Any] {
        var frames: [String: Any] = [:]
        for (k, f) in n.frames {
            var d: [String: Any] = ["x": f.x, "y": f.y, "w": f.w, "h": f.h]
            if let h = f.hidden { d["hidden"] = h }
            frames[k] = d
        }
        return ["id": n.id, "body": n.body, "color": n.color, "show_web": n.showWeb, "frames": frames]
    }

    private func push(_ id: String) {
        saveTimers[id] = nil
        guard calendar.signedIn, let n = notes[id], n.dirty else { return }
        calendar.call("return typeof deskNoteSave === 'function' ? await deskNoteSave(n) : null", ["n": row(n)]) { [weak self] v in
            guard let self, let r = v as? [String: Any], r["ok"] as? Bool == true else { return }
            // Typed again while it was saving: that newer text saves next.
            if var cur = self.notes[id], cur.body == n.body, cur.color == n.color, cur.showWeb == n.showWeb {
                cur.dirty = false
                if let row = r["row"] as? [String: Any], let u = row["updated_at"] as? String { cur.updatedAt = u }
                self.notes[id] = cur
                self.storeLocal()
            }
        }
    }

    private func pushDeletes() {
        guard calendar.signedIn else { return }
        for id in pendingDeletes {
            calendar.call("return typeof deskNoteDelete === 'function' ? await deskNoteDelete(id) : null", ["id": id]) { [weak self] v in
                guard let self, (v as? [String: Any])?["ok"] as? Bool == true else { return }
                self.pendingDeletes.remove(id)
                self.storeLocal()
            }
        }
    }

    /// Signed in (or the page reloaded): deletions go first, then the
    /// account's notes are read and joined with this Mac's.
    func pageState(signedIn: Bool) {
        guard signedIn else { return }
        pushDeletes()
        calendar.call("return typeof deskNotesList === 'function' ? await deskNotesList() : null") { [weak self] v in
            guard let self, let r = v as? [String: Any], r["signedIn"] as? Bool == true, r["error"] == nil,
                  let rows = r["rows"] as? [[String: Any]] else { return }
            var seen = Set<String>()
            for row in rows {
                guard let id = row["id"] as? String, !self.pendingDeletes.contains(id) else { continue }
                seen.insert(id)
                self.apply(row)
            }
            // Saved before and gone from the account now: deleted elsewhere.
            for (id, n) in self.notes where !seen.contains(id) && !n.dirty { self.drop(id) }
            for (id, n) in self.notes where n.dirty { self.push(id) }
            self.storeLocal()
        }
    }

    /// A change from another Mac or the site (realtime through the page).
    func remoteChange(_ data: [String: Any]) {
        if data["event"] as? String == "DELETE" {
            if let id = data["id"] as? String, notes[id]?.dirty != true { drop(id); storeLocal() }
            return
        }
        if let row = data["row"] as? [String: Any] { apply(row); storeLocal() }
    }

    private func apply(_ row: [String: Any]) {
        guard let id = row["id"] as? String else { return }
        if let cur = notes[id], cur.dirty { return }
        var frames: [String: NoteFrame] = [:]
        if let fr = row["frames"] as? [String: Any] {
            for (k, v) in fr {
                guard let d = v as? [String: Any], let x = d["x"] as? Double, let y = d["y"] as? Double,
                      let w = d["w"] as? Double, let h = d["h"] as? Double else { continue }
                var f = NoteFrame(NSRect(x: x, y: y, width: w, height: h))
                f.hidden = d["hidden"] as? Bool
                frames[k] = f
            }
        }
        // This Mac's own place stays as it is here.
        if let mine = notes[id]?.frames[device] { frames[device] = mine }
        let n = StickyNote(id: id, body: row["body"] as? String ?? "", color: row["color"] as? String ?? NoteColor.all[0].hex,
                           showWeb: row["show_web"] as? Bool ?? false, frames: frames,
                           updatedAt: row["updated_at"] as? String ?? "", dirty: false)
        let isNew = notes[id] == nil
        notes[id] = n
        if let w = windows[id] { w.update(from: n) }
        else if isNew && n.frames[device]?.hidden != true && Prefs.d.object(forKey: "notesAllHidden") as? Bool != true {
            window(for: id).orderFront(nil)
        }
    }

    private func drop(_ id: String) {
        windows[id]?.orderOut(nil)
        windows[id] = nil
        notes[id] = nil
    }
}

/// A note's window: typed plain text on its colour, moved by its background,
/// resized from its edges. Closing hides it; Delete is in its menu.
@MainActor
final class NoteWindow: NSPanel, NSWindowDelegate, NSTextViewDelegate {
    private let id: String
    private weak var store: NotesStore?
    private let text = NSTextView()
    private var showWeb: Bool
    private var colorHex: String
    private var applying = false

    init(note: StickyNote, frame: NSRect, store: NotesStore) {
        id = note.id
        self.store = store
        showWeb = note.showWeb
        colorHex = note.color
        super.init(contentRect: frame, styleMask: [.titled, .closable, .resizable, .fullSizeContentView, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        titlebarAppearsTransparent = true
        titleVisibility = .hidden
        title = L("Sticky note")
        isMovableByWindowBackground = true
        hidesOnDeactivate = false
        isFloatingPanel = false
        becomesKeyOnlyIfNeeded = false
        level = .normal
        minSize = NSSize(width: 160, height: 120)
        collectionBehavior = [.managed, .participatesInCycle]
        delegate = self
        standardWindowButton(.miniaturizeButton)?.isHidden = true
        standardWindowButton(.zoomButton)?.isHidden = true

        let content = NSView()
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        text.isRichText = false
        text.importsGraphics = false
        text.allowsUndo = true
        text.drawsBackground = false
        text.font = .systemFont(ofSize: 14)
        text.textColor = NSColor(srgbRed: 0.15, green: 0.14, blue: 0.1, alpha: 1)
        text.insertionPointColor = text.textColor ?? .black
        text.textContainerInset = NSSize(width: 8, height: 6)
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticDashSubstitutionEnabled = false
        text.autoresizingMask = [.width]
        text.isVerticallyResizable = true
        text.textContainer?.widthTracksTextView = true
        text.string = note.body
        text.delegate = self
        scroll.documentView = text

        let bar = NSStackView()
        bar.orientation = .horizontal
        bar.spacing = 5
        bar.translatesAutoresizingMaskIntoConstraints = false
        for (i, c) in NoteColor.all.enumerated() {
            let b = NSButton(title: "", target: self, action: #selector(pickColor(_:)))
            b.tag = i
            b.isBordered = false
            b.wantsLayer = true
            b.layer?.backgroundColor = NoteColor.color(c.hex).cgColor
            b.layer?.cornerRadius = 6
            b.layer?.borderWidth = 1
            b.layer?.borderColor = NSColor.black.withAlphaComponent(0.25).cgColor
            b.toolTip = L(c.name)
            b.setAccessibilityLabel(L(c.name))
            b.widthAnchor.constraint(equalToConstant: 12).isActive = true
            b.heightAnchor.constraint(equalToConstant: 12).isActive = true
            bar.addArrangedSubview(b)
        }
        let more = NSButton(image: NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: L("More"))!,
                            target: self, action: #selector(showMenu(_:)))
        more.isBordered = false
        more.contentTintColor = NSColor.black.withAlphaComponent(0.55)
        more.toolTip = L("More")
        bar.addArrangedSubview(more)

        content.addSubview(scroll)
        content.addSubview(bar)
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: content.topAnchor, constant: 7),
            bar.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -8),
            scroll.topAnchor.constraint(equalTo: content.topAnchor, constant: 28),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        contentView = content
        paint()
        setFrame(frame, display: false)
    }

    override var canBecomeKey: Bool { true }

    func focusText() { makeFirstResponder(text) }

    private func paint() {
        backgroundColor = NoteColor.color(colorHex)
    }

    func update(from n: StickyNote) {
        showWeb = n.showWeb
        if colorHex != n.color { colorHex = n.color; paint() }
        // Never under the person's fingers: a note being typed in keeps its text.
        if text.string != n.body && !(isKeyWindow && firstResponder === text) {
            applying = true
            text.string = n.body
            applying = false
        }
    }

    func textDidChange(_ notification: Notification) {
        guard !applying else { return }
        store?.edited(id, body: text.string)
    }

    @objc private func pickColor(_ sender: NSButton) {
        colorHex = NoteColor.all[sender.tag].hex
        paint()
        store?.edited(id, color: colorHex)
    }

    @objc private func showMenu(_ sender: NSButton) {
        let m = NSMenu()
        let web = NSMenuItem(title: L("Also show on the site and phone"), action: #selector(toggleWeb), keyEquivalent: "")
        web.target = self
        web.state = showWeb ? .on : .off
        m.addItem(web)
        m.addItem(.separator())
        let del = NSMenuItem(title: L("Delete note"), action: #selector(deleteNote), keyEquivalent: "")
        del.target = self
        m.addItem(del)
        m.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    @objc private func toggleWeb() {
        showWeb.toggle()
        store?.edited(id, showWeb: showWeb)
    }

    @objc private func deleteNote() { store?.delete(id) }

    // Close = hide on this Mac.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        orderOut(nil)
        store?.edited(id, hidden: true)
        return false
    }
    func windowDidMove(_ notification: Notification) { store?.edited(id, frame: frame) }
    func windowDidEndLiveResize(_ notification: Notification) { store?.edited(id, frame: frame) }
}

/// The app's own small message at the bottom of the screen, with one action.
@MainActor
enum Toast {
    private static var panel: NSPanel?
    private static var action: (() -> Void)?
    private static var timer: Timer?

    static func show(_ message: String, action title: String, _ onAction: @escaping () -> Void) {
        hide()
        action = onAction
        let label = NSTextField(labelWithString: message)
        label.font = .systemFont(ofSize: 13, weight: .medium)
        let button = NSButton(title: title, target: ToastTarget.shared, action: #selector(ToastTarget.pressed))
        button.bezelStyle = .rounded
        let stack = NSStackView(views: [label, button])
        stack.spacing = 14
        stack.edgeInsets = NSEdgeInsets(top: 10, left: 16, bottom: 10, right: 10)
        let fx = NSVisualEffectView()
        fx.material = .hudWindow
        fx.state = .active
        fx.wantsLayer = true
        fx.layer?.cornerRadius = 12
        fx.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: fx.leadingAnchor), stack.trailingAnchor.constraint(equalTo: fx.trailingAnchor),
            stack.topAnchor.constraint(equalTo: fx.topAnchor), stack.bottomAnchor.constraint(equalTo: fx.bottomAnchor),
        ])
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 260, height: 48), styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .floating
        p.contentView = fx
        let size = fx.fittingSize
        let vf = NSScreen.main?.visibleFrame ?? .zero
        p.setFrame(NSRect(x: vf.midX - size.width / 2, y: vf.minY + 40, width: size.width, height: size.height), display: true)
        p.orderFrontRegardless()
        panel = p
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: false) { _ in MainActor.assumeIsolated { hide() } }
    }

    static func hide() {
        timer?.invalidate(); timer = nil
        panel?.orderOut(nil); panel = nil
        action = nil
    }

    fileprivate static func run() { let a = action; hide(); a?() }
}

@MainActor
final class ToastTarget: NSObject {
    static let shared = ToastTarget()
    @objc func pressed() { Toast.run() }
}
