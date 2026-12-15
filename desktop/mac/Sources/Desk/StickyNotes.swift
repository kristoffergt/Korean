import AppKit

struct NoteFrame: Codable, Equatable {
    var x: Double, y: Double, w: Double, h: Double
    var hidden: Bool?
    /// Sits behind the desktop icons on this Mac (takes no clicks there).
    var behind: Bool?
    var rect: NSRect { NSRect(x: x, y: y, width: w, height: h) }
    init(_ r: NSRect, hidden: Bool? = nil, behind: Bool? = nil) { x = r.minX; y = r.minY; w = r.width; h = r.height; self.hidden = hidden; self.behind = behind }
}

/// A note's look, the sticky_notes.style column: paper plain|lined|grid,
/// font rounded|hand|serif|mono, size s|m|l, see (see-through), min (folded
/// to its strip). A missing key is the default. Synced like the colour.
struct NoteStyle: Codable, Equatable {
    var paper: String?
    var font: String?
    var size: String?
    var see: Bool?
    var min: Bool?

    var paperKind: String { paper == "lined" || paper == "grid" ? paper! : "plain" }
    var fontKind: String { ["hand", "serif", "mono"].contains(font ?? "") ? font! : "rounded" }
    var sizeKind: String { size == "s" || size == "l" ? size! : "m" }
    var seeThrough: Bool { see == true }
    var folded: Bool { min == true }

    var dict: [String: Any] {
        var d: [String: Any] = [:]
        if let paper { d["paper"] = paper }
        if let font { d["font"] = font }
        if let size { d["size"] = size }
        if let see { d["see"] = see }
        if let min { d["min"] = min }
        return d
    }
    init() {}
    init(_ d: [String: Any]?) {
        paper = d?["paper"] as? String
        font = d?["font"] as? String
        size = d?["size"] as? String
        see = d?["see"] as? Bool
        min = d?["min"] as? Bool
    }
}

struct StickyNote: Codable {
    var id: String
    var body: String
    var color: String
    var showWeb: Bool
    /// The look (nil on notes kept before looks existed: the default).
    var style: NoteStyle?
    /// Each Mac's place for the note, by Prefs.deviceId.
    var frames: [String: NoteFrame]
    var updatedAt: String
    /// Changed here and not yet saved to the account.
    var dirty: Bool
}

/// The colours a note can be: sticky-note paper. The first six hex values
/// (the pastels the notes started with) are still stored on older notes and
/// paint as their paper equivalent; a new pick stores the new hex. The same
/// table is in desktop/windows/StickyNotes.cs and index.html (STICKY_PAPER).
enum NoteColor {
    static let all: [(hex: String, name: String)] = [
        ("#FFE873", "Yellow"), ("#FFBCD3", "Pink"), ("#C3EDA5", "Green"),
        ("#AFD8FF", "Blue"), ("#D9C6FF", "Purple"), ("#E2DFD6", "Grey"),
    ]
    private static let old: [String: String] = [
        "FFF2A8": "#FFE873", "FFD1DC": "#FFBCD3", "CDEFC4": "#C3EDA5",
        "CDE4FF": "#AFD8FF", "E3D4FF": "#D9C6FF", "E8E8E8": "#E2DFD6",
    ]
    /// The paper a stored colour paints as (an old pastel becomes its new paper).
    static func paper(_ hex: String) -> String {
        var s = hex.trimmingCharacters(in: .whitespaces).uppercased()
        if s.hasPrefix("#") { s.removeFirst() }
        return old[s] ?? "#" + s
    }
    /// Which of `all` a stored colour is, old or new.
    static func index(of hex: String) -> Int? {
        let p = paper(hex).uppercased()
        return all.firstIndex { $0.hex.uppercased() == p }
    }
    static func color(_ hex: String) -> NSColor {
        var s = paper(hex)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return NSColor(srgbRed: 1, green: 0.91, blue: 0.45, alpha: 1) }
        return NSColor(srgbRed: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255, blue: CGFloat(v & 0xff) / 255, alpha: 1)
    }
    /// The ink on every paper: dark and warm.
    static let ink = NSColor(srgbRed: 0.17, green: 0.15, blue: 0.10, alpha: 1)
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
        if n.frames[device]?.behind == true { w.applyBehind(true) }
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
        let def = NotesStore.defaultLook
        notes[id] = StickyNote(id: id, body: "", color: def.color, showWeb: false, style: def.style, frames: [:],
                               updatedAt: ISO8601DateFormatter().string(from: Date()), dirty: true)
        let w = window(for: id)
        storeLocal()
        NSApp.activate()
        w.makeKeyAndOrderFront(nil)
        w.focusText()
        scheduleSave(id)
    }

    // MARK: edits from a window

    func edited(_ id: String, body: String? = nil, color: String? = nil, showWeb: Bool? = nil, style: NoteStyle? = nil,
                frame: NSRect? = nil, hidden: Bool? = nil, behind: Bool? = nil) {
        guard var n = notes[id] else { return }
        if let body { n.body = String(body.prefix(20000)) }
        if let color { n.color = color }
        if let showWeb { n.showWeb = showWeb }
        if let style { n.style = style }
        var f = n.frames[device] ?? NoteFrame(frame ?? nextFrame())
        if let frame { f = NoteFrame(frame, hidden: f.hidden, behind: f.behind) }
        if let hidden { f.hidden = hidden }
        if let behind { f.behind = behind ? true : nil }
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
            if let b = f.behind { d["behind"] = b }
            frames[k] = d
        }
        return ["id": n.id, "body": n.body, "color": n.color, "show_web": n.showWeb, "style": (n.style ?? NoteStyle()).dict, "frames": frames]
    }

    private func push(_ id: String) {
        saveTimers[id] = nil
        guard calendar.signedIn, let n = notes[id], n.dirty else { return }
        calendar.call("return typeof deskNoteSave === 'function' ? await deskNoteSave(n) : null", ["n": row(n)]) { [weak self] v in
            guard let self, let r = v as? [String: Any], r["ok"] as? Bool == true else { return }
            // Typed again while it was saving: that newer text saves next.
            if var cur = self.notes[id], cur.body == n.body, cur.color == n.color, cur.showWeb == n.showWeb, cur.style == n.style {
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
                f.behind = d["behind"] as? Bool
                frames[k] = f
            }
        }
        // This Mac's own place stays as it is here.
        if let mine = notes[id]?.frames[device] { frames[device] = mine }
        // Before the style column exists the row has none: keep this Mac's.
        let style = row["style"] is [String: Any] ? NoteStyle(row["style"] as? [String: Any]) : notes[id]?.style
        let n = StickyNote(id: id, body: row["body"] as? String ?? "", color: row["color"] as? String ?? NoteColor.all[0].hex,
                           showWeb: row["show_web"] as? Bool ?? false, style: style, frames: frames,
                           updatedAt: row["updated_at"] as? String ?? "", dirty: false)
        let isNew = notes[id] == nil
        notes[id] = n
        if let w = windows[id] { w.update(from: n) }
        else if isNew && n.frames[device]?.hidden != true && Prefs.d.object(forKey: "notesAllHidden") as? Bool != true {
            window(for: id).orderFront(nil)
        }
    }

    // MARK: looks and places

    /// The look a new note starts with on this Mac ("Use as default for new notes").
    static var defaultLook: (color: String, style: NoteStyle) {
        let d = Prefs.d.dictionary(forKey: "noteDefaultLook")
        var st = NoteStyle(d?["style"] as? [String: Any])
        st.min = nil
        return (d?["color"] as? String ?? NoteColor.all[0].hex, st)
    }
    func makeDefault(_ id: String) {
        guard let n = notes[id] else { return }
        var st = n.style ?? NoteStyle()
        st.min = nil
        Prefs.d.set(["color": NoteColor.paper(n.color), "style": st.dict], forKey: "noteDefaultLook")
    }

    /// Notes behind the icons on this Mac that are showing.
    var anyBehind: Bool { notes.contains { $0.value.frames[device]?.behind == true && windows[$0.key]?.isVisible == true } }
    func behind(_ id: String) -> Bool { notes[id]?.frames[device]?.behind == true }

    /// Desk's menu: every note behind the icons comes forward again.
    func bringAllToFront() {
        for (id, n) in notes where n.frames[device]?.behind == true {
            edited(id, behind: false)
            windows[id]?.applyBehind(false)
        }
    }

    /// Testing: every note window, for the snapshot.
    var allWindows: [NoteWindow] { Array(windows.values) }

    private func drop(_ id: String) {
        windows[id]?.orderOut(nil)
        windows[id] = nil
        notes[id] = nil
    }
}

/// A note's window: a piece of paper with no title bar. Typed plain text on
/// its colour, moved by its top strip (or any paper that is not text),
/// resized from its edges or the corner grip. The ✕, the fold, the colours
/// and More show only while the pointer is over the note or it is being
/// typed in. ✕ hides it on this Mac; Delete is in its menu. Its look
/// (NoteStyle) is chosen in More; folded, only the strip and the first line
/// show; behind icons, it sits under Finder's icons and takes no clicks.
@MainActor
final class NoteWindow: NSPanel, NSWindowDelegate, NSTextViewDelegate {
    private let id: String
    private weak var store: NotesStore?
    private let text = NoteTextView()
    private let scroll = NSScrollView()
    private let paper = NotePaperView()
    private let strip = NoteStripView()
    private let controls = NotePassView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let grip = NoteGripView()
    private var fold: NoteBarButton!
    private var dots: [NoteDotButton] = []
    private var showWeb: Bool
    private var colorHex: String
    private var style: NoteStyle
    private var behindIcons = false
    private var applying = false
    private var hovering = false
    /// The height to come back to when unfolded (the saved frame keeps it).
    private var fullHeight: CGFloat
    private var titleRest: [NSLayoutConstraint] = []
    private var titleHover: [NSLayoutConstraint] = []
    /// Testing (-snapshotHover): the controls stay shown.
    var forceControls = false { didSet { syncControls(animated: false) } }

    static let strip: CGFloat = 22
    static let foldedHeight: CGFloat = 26
    static let minFull = NSSize(width: 160, height: 120)

    init(note: StickyNote, frame: NSRect, store: NotesStore) {
        id = note.id
        self.store = store
        showWeb = note.showWeb
        colorHex = note.color
        style = note.style ?? NoteStyle()
        fullHeight = max(frame.height, Self.minFull.height)
        // Borderless, but .closable keeps performClose (and windowShouldClose)
        // and .resizable keeps the edges' resize.
        super.init(contentRect: frame, styleMask: [.borderless, .closable, .resizable, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        title = L("Sticky note")
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = true
        hidesOnDeactivate = false
        isFloatingPanel = false
        becomesKeyOnlyIfNeeded = false
        level = .normal
        minSize = Self.minFull
        collectionBehavior = [.managed, .participatesInCycle]
        delegate = self

        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.borderType = .noBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        text.isRichText = false
        text.importsGraphics = false
        text.allowsUndo = true
        text.drawsBackground = false
        text.textColor = NoteColor.ink
        text.insertionPointColor = NoteColor.ink
        text.selectedTextAttributes = [.backgroundColor: NSColor.black.withAlphaComponent(0.14)]
        // About 12px from the paper's edge (5px of it is the line padding).
        text.textContainerInset = NSSize(width: 7, height: 6)
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticDashSubstitutionEnabled = false
        text.autoresizingMask = [.width]
        text.isVerticallyResizable = true
        text.textContainer?.widthTracksTextView = true
        text.string = note.body
        text.delegate = self
        scroll.documentView = text

        // The strip's controls: ✕ and the fold at the left, the colours and More at the right.
        controls.translatesAutoresizingMaskIntoConstraints = false
        let close = NoteBarButton(symbol: "xmark", size: 9, label: L("Close"), target: self, action: #selector(closeNote))
        fold = NoteBarButton(symbol: "chevron.up", size: 9, label: L("Fold"), target: self, action: #selector(toggleFold))
        let more = NoteBarButton(symbol: "ellipsis", size: 11, label: L("More"), target: self, action: #selector(showMenu(_:)))
        let left = NSStackView(views: [close, fold])
        left.orientation = .horizontal
        left.spacing = 1
        left.translatesAutoresizingMaskIntoConstraints = false
        let right = NSStackView()
        right.orientation = .horizontal
        right.spacing = 4
        right.translatesAutoresizingMaskIntoConstraints = false
        for (i, c) in NoteColor.all.enumerated() {
            let b = NoteDotButton(color: NoteColor.color(c.hex), target: self, action: #selector(pickColor(_:)))
            b.tag = i
            b.toolTip = L(c.name)
            b.setAccessibilityLabel(L(c.name))
            right.addArrangedSubview(b)
            dots.append(b)
        }
        right.setCustomSpacing(6, after: dots.last!)
        right.addArrangedSubview(more)
        controls.addSubview(left)
        controls.addSubview(right)

        // A folded note's name: its first line.
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.textColor = NoteColor.ink.withAlphaComponent(0.85)
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        strip.translatesAutoresizingMaskIntoConstraints = false
        strip.onDoubleClick = { [weak self] in self?.toggleFold() }
        paper.translatesAutoresizingMaskIntoConstraints = false
        grip.translatesAutoresizingMaskIntoConstraints = false
        grip.window2 = self
        paper.addSubview(scroll)
        paper.addSubview(strip)
        paper.addSubview(titleLabel)
        paper.addSubview(controls)
        paper.addSubview(grip)
        titleRest = [titleLabel.leadingAnchor.constraint(equalTo: paper.leadingAnchor, constant: 12),
                     titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: paper.trailingAnchor, constant: -12)]
        titleHover = [titleLabel.leadingAnchor.constraint(equalTo: left.trailingAnchor, constant: 4),
                      titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: right.leadingAnchor, constant: -6)]
        NSLayoutConstraint.activate([
            strip.topAnchor.constraint(equalTo: paper.topAnchor),
            strip.leadingAnchor.constraint(equalTo: paper.leadingAnchor),
            strip.trailingAnchor.constraint(equalTo: paper.trailingAnchor),
            strip.heightAnchor.constraint(equalToConstant: Self.strip),
            controls.topAnchor.constraint(equalTo: paper.topAnchor),
            controls.leadingAnchor.constraint(equalTo: paper.leadingAnchor),
            controls.trailingAnchor.constraint(equalTo: paper.trailingAnchor),
            controls.heightAnchor.constraint(equalToConstant: Self.strip),
            left.leadingAnchor.constraint(equalTo: controls.leadingAnchor, constant: 5),
            left.centerYAnchor.constraint(equalTo: controls.centerYAnchor),
            right.trailingAnchor.constraint(equalTo: controls.trailingAnchor, constant: -5),
            right.centerYAnchor.constraint(equalTo: controls.centerYAnchor),
            titleLabel.centerYAnchor.constraint(equalTo: strip.centerYAnchor, constant: 1),
            // A thin margin of paper around the text stays a place to drag from.
            scroll.topAnchor.constraint(equalTo: paper.topAnchor, constant: Self.strip + 2),
            scroll.leadingAnchor.constraint(equalTo: paper.leadingAnchor, constant: 5),
            scroll.trailingAnchor.constraint(equalTo: paper.trailingAnchor, constant: -3),
            scroll.bottomAnchor.constraint(equalTo: paper.bottomAnchor, constant: -8),
            grip.trailingAnchor.constraint(equalTo: paper.trailingAnchor),
            grip.bottomAnchor.constraint(equalTo: paper.bottomAnchor),
            grip.widthAnchor.constraint(equalToConstant: 14),
            grip.heightAnchor.constraint(equalToConstant: 14),
        ] + titleRest)
        paper.onHover = { [weak self] inside in self?.hovering = inside; self?.syncControls(animated: true) }
        contentView = paper
        paint()
        applyStyle()
        var f = frame
        if style.folded { f = NSRect(x: frame.minX, y: frame.maxY - Self.foldedHeight, width: frame.width, height: Self.foldedHeight) }
        applyFold(animated: false)
        setFrame(f, display: false)
        fitText()
    }

    override var canBecomeKey: Bool { !behindIcons }

    func focusText() { if style.folded { setFolded(false) }; makeFirstResponder(text) }

    // MARK: look

    private func paint() {
        let c = NoteColor.color(colorHex)
        paper.paper = style.seeThrough ? c.withAlphaComponent(0.85) : c
        let cur = NoteColor.index(of: colorHex)
        for (i, d) in dots.enumerated() { d.picked = i == cur }
        invalidateShadow()
    }

    private func applyStyle() {
        let size: CGFloat = style.sizeKind == "s" ? 13 : style.sizeKind == "l" ? 18 : 15
        var font: NSFont
        switch style.fontKind {
        case "hand": font = NSFont(name: "Noteworthy-Light", size: size + 1) ?? .systemFont(ofSize: size)
        case "serif":
            let b = NSFont.systemFont(ofSize: size)
            font = b.fontDescriptor.withDesign(.serif).flatMap { NSFont(descriptor: $0, size: size) } ?? b
        case "mono": font = .monospacedSystemFont(ofSize: size - 1, weight: .regular)
        default:
            let b = NSFont.systemFont(ofSize: size)
            font = b.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? b
        }
        // One fixed line height, so lined and grid paper meet the lines of text.
        let lh = (size * 1.45).rounded()
        let para = NSMutableParagraphStyle()
        para.minimumLineHeight = lh
        para.maximumLineHeight = lh
        text.font = font
        text.defaultParagraphStyle = para
        text.typingAttributes = [.font: font, .foregroundColor: NoteColor.ink, .paragraphStyle: para]
        if let storage = text.textStorage {
            storage.setAttributes([.font: font, .foregroundColor: NoteColor.ink, .paragraphStyle: para],
                                  range: NSRange(location: 0, length: storage.length))
        }
        // Text sits a little lower in its line so it rests on the ruling.
        text.lineHeight = lh
        text.paperKind = style.paperKind
        titleLabel.font = NSFontManager.shared.convert(font, toSize: min(size, 14))
        titleLabel.stringValue = Self.firstLine(text.string)
        paint()
        text.needsDisplay = true
    }

    private static func firstLine(_ s: String) -> String {
        s.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? ""
    }

    /// The text view at least as tall as its view, so the ruling reaches the bottom.
    private func fitText() {
        let c = scroll.contentSize
        if text.frame.width != c.width { text.setFrameSize(NSSize(width: c.width, height: max(text.frame.height, c.height))) }
        text.minSize = NSSize(width: 0, height: c.height)
        text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        text.sizeToFit()
    }

    private func setStyle(_ change: (inout NoteStyle) -> Void) {
        change(&style)
        applyStyle()
        store?.edited(id, style: style)
    }

    // MARK: fold

    @objc private func toggleFold() { setFolded(!style.folded) }

    private func setFolded(_ on: Bool) {
        guard on != style.folded else { return }
        let f = frame
        if on {
            fullHeight = f.height
            if firstResponder === text { makeFirstResponder(nil) }
        }
        style.min = on ? true : nil
        applyFold(animated: true)
        let h = on ? Self.foldedHeight : fullHeight
        setFrame(NSRect(x: f.minX, y: f.maxY - h, width: f.width, height: h), display: true, animate: true)
        fitText()
        store?.edited(id, style: style, frame: savedFrame)
    }

    private func applyFold(animated: Bool) {
        let on = style.folded
        scroll.isHidden = on
        titleLabel.stringValue = Self.firstLine(text.string)
        minSize = on ? NSSize(width: Self.minFull.width, height: Self.foldedHeight) : Self.minFull
        maxSize = on ? NSSize(width: 10000, height: Self.foldedHeight) : NSSize(width: 10000, height: 10000)
        fold.image = NSImage(systemSymbolName: on ? "chevron.down" : "chevron.up", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 9, weight: .semibold))
        fold.toolTip = on ? L("Unfold") : L("Fold")
        fold.setAccessibilityLabel(fold.toolTip)
        syncControls(animated: animated)
    }

    /// The frame to save: folded, it keeps the unfolded height (top edge fixed).
    private var savedFrame: NSRect {
        let f = frame
        guard style.folded else { return f }
        return NSRect(x: f.minX, y: f.maxY - fullHeight, width: f.width, height: fullHeight)
    }

    // MARK: behind icons

    /// Behind the icons: the desktop's level just above the calendar
    /// (CalendarWindow is desktop + 1), under Finder's icons, no clicks.
    func applyBehind(_ on: Bool) {
        behindIcons = on
        if on {
            if isKeyWindow { resignKey() }
            hovering = false
            level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 2)
            ignoresMouseEvents = true
            collectionBehavior = [.stationary, .ignoresCycle]
        } else {
            level = .normal
            ignoresMouseEvents = false
            collectionBehavior = [.managed, .participatesInCycle]
            if isVisible { orderFront(nil) }
        }
        syncControls(animated: false)
    }

    @objc private func toggleBehind() {
        let on = !behindIcons
        applyBehind(on)
        store?.edited(id, behind: on)
    }

    // MARK: controls

    /// At rest the note is just paper (a folded one shows its first line).
    private func syncControls(animated: Bool) {
        let typing = isKeyWindow && firstResponder === text
        let on = !behindIcons && (forceControls || hovering || typing)
        grip.shown = on && !style.folded && (forceControls || hovering)
        titleLabel.isHidden = !style.folded
        NSLayoutConstraint.deactivate(on ? titleRest : titleHover)
        NSLayoutConstraint.activate(on ? titleHover : titleRest)
        let target: CGFloat = on ? 1 : 0
        if on { controls.isHidden = false }
        guard controls.alphaValue != target || (!on && !controls.isHidden) else { return }
        if animated {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = on ? 0.15 : 0.25
                controls.animator().alphaValue = target
            }, completionHandler: { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if self.controls.alphaValue == 0 { self.controls.isHidden = true }
                }
            })
        } else {
            controls.alphaValue = target
            controls.isHidden = !on
        }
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
        let next = n.style ?? NoteStyle()
        if next != style {
            let wasFolded = style.folded
            if next.folded && !wasFolded { fullHeight = frame.height }
            style = next
            applyStyle()
            if next.folded != wasFolded {
                applyFold(animated: false)
                let f = frame, h = next.folded ? Self.foldedHeight : fullHeight
                setFrame(NSRect(x: f.minX, y: f.maxY - h, width: f.width, height: h), display: true)
                fitText()
            }
        } else {
            titleLabel.stringValue = Self.firstLine(text.string)
        }
    }

    func textDidChange(_ notification: Notification) {
        guard !applying else { return }
        titleLabel.stringValue = Self.firstLine(text.string)
        store?.edited(id, body: text.string)
    }

    @objc private func pickColor(_ sender: NSButton) {
        colorHex = NoteColor.all[sender.tag].hex
        paint()
        store?.edited(id, color: colorHex)
    }

    // MARK: More

    @objc private func showMenu(_ sender: NSButton) {
        let m = NSMenu()
        func add(_ title: String, _ action: Selector, on: Bool? = nil, to menu: NSMenu, tag: Int = 0) {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
            i.target = self
            i.tag = tag
            if let on { i.state = on ? .on : .off }
            menu.addItem(i)
        }
        func sub(_ title: String, _ items: [(String, String)], current: String, _ action: Selector) {
            let s = NSMenu()
            for (k, (key, word)) in items.enumerated() {
                add(L(word), action, on: key == current, to: s, tag: k)
            }
            let i = NSMenuItem(title: L(title), action: nil, keyEquivalent: "")
            i.submenu = s
            m.addItem(i)
        }
        sub("Paper", Self.papers, current: style.paperKind, #selector(pickPaper(_:)))
        sub("Font", Self.fonts, current: style.fontKind, #selector(pickFont(_:)))
        sub("Text size", Self.sizes, current: style.sizeKind, #selector(pickSize(_:)))
        add(L("See-through"), #selector(toggleSee), on: style.seeThrough, to: m)
        add(L("Behind icons"), #selector(toggleBehind), on: behindIcons, to: m)
        m.addItem(.separator())
        add(L("Use as default for new notes"), #selector(useAsDefault), to: m)
        add(L("Also show on the site and phone"), #selector(toggleWeb), on: showWeb, to: m)
        m.addItem(.separator())
        add(L("Delete note"), #selector(deleteNote), to: m)
        m.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    static let papers = [("plain", "Plain"), ("lined", "Lined"), ("grid", "Grid")]
    static let fonts = [("rounded", "Rounded"), ("hand", "Handwriting"), ("serif", "Serif"), ("mono", "Mono")]
    static let sizes = [("s", "Small"), ("m", "Medium"), ("l", "Large")]

    @objc private func pickPaper(_ i: NSMenuItem) { setStyle { $0.paper = i.tag == 0 ? nil : Self.papers[i.tag].0 } }
    @objc private func pickFont(_ i: NSMenuItem) { setStyle { $0.font = i.tag == 0 ? nil : Self.fonts[i.tag].0 } }
    @objc private func pickSize(_ i: NSMenuItem) { setStyle { $0.size = i.tag == 1 ? nil : Self.sizes[i.tag].0 } }
    @objc private func toggleSee() { setStyle { $0.see = $0.seeThrough ? nil : true } }
    @objc private func useAsDefault() { store?.makeDefault(id) }

    @objc private func toggleWeb() {
        showWeb.toggle()
        store?.edited(id, showWeb: showWeb)
    }

    @objc private func deleteNote() { store?.delete(id) }

    @objc private func closeNote() { performClose(nil) }

    // Close = hide on this Mac.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        orderOut(nil)
        store?.edited(id, hidden: true)
        return false
    }
    func windowDidMove(_ notification: Notification) { store?.edited(id, frame: savedFrame) }
    func windowDidResize(_ notification: Notification) { if !style.folded { fitText() } }
    func windowDidEndLiveResize(_ notification: Notification) {
        if !style.folded { fullHeight = frame.height }
        store?.edited(id, frame: savedFrame)
    }
    func windowDidBecomeKey(_ notification: Notification) { syncControls(animated: true) }
    func windowDidResignKey(_ notification: Notification) { syncControls(animated: true) }
    func textDidBeginEditing(_ notification: Notification) { syncControls(animated: true) }

    /// The corner grip's drag (a borderless window has no corner of its own).
    fileprivate func gripResized() {
        fullHeight = frame.height
        store?.edited(id, frame: savedFrame)
    }
}

/// The note's text: plain, and on lined or grid paper it draws the ruling
/// behind itself (so the lines scroll with the text), in a darker shade of
/// the paper.
@MainActor
final class NoteTextView: NSTextView {
    var lineHeight: CGFloat = 22
    var paperKind = "plain"

    override func drawBackground(in rect: NSRect) {
        guard paperKind != "plain" else { return }
        let top = textContainerInset.height
        let ink = NSColor.black.withAlphaComponent(paperKind == "lined" ? 0.11 : 0.08)
        ink.setFill()
        // Flipped: y grows downward. A line under every line of text.
        var y = top + lineHeight
        while y < bounds.maxY {
            if y + 1 > rect.minY && y < rect.maxY { NSRect(x: rect.minX, y: y - 1, width: rect.width, height: 1).fill() }
            y += lineHeight
        }
        if paperKind == "grid" {
            // Squares of one line's height, from the text's left edge.
            var x = textContainerInset.width + (textContainer?.lineFragmentPadding ?? 5) - 4
            while x < bounds.maxX {
                if x + 1 > rect.minX && x < rect.maxX { NSRect(x: x, y: max(rect.minY, top), width: 1, height: rect.maxY - max(rect.minY, top)).fill() }
                x += lineHeight
            }
        }
    }
}

/// The paper: the colour, a slightly darker strip at the top (the handle),
/// a faint shade toward the bottom edge, corners rounded 3px. Drawn in
/// draw(_:) so the window's shadow follows its shape.
@MainActor
final class NotePaperView: NSView {
    var paper: NSColor = NoteColor.color(NoteColor.all[0].hex) { didSet { needsDisplay = true } }
    var onHover: ((Bool) -> Void)?
    private var area: NSTrackingArea?

    override var isOpaque: Bool { false }
    override var mouseDownCanMoveWindow: Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let a = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(a)
        area = a
    }
    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds
        let shape = NSBezierPath(roundedRect: r, xRadius: 3, yRadius: 3)
        paper.setFill()
        shape.fill()
        NSGraphicsContext.saveGraphicsState()
        shape.addClip()
        // The strip: a few percent darker than the paper.
        NSColor.black.withAlphaComponent(0.045).setFill()
        NSRect(x: r.minX, y: r.maxY - NoteWindow.strip, width: r.width, height: NoteWindow.strip).fill()
        NSColor.black.withAlphaComponent(0.035).setFill()
        NSRect(x: r.minX, y: r.maxY - NoteWindow.strip - 0.5, width: r.width, height: 0.5).fill()
        // Paper: the lower third shades very slightly toward the edge.
        if r.height > NoteWindow.foldedHeight + 1 {
            let shade = NSGradient(colors: [NSColor.black.withAlphaComponent(0), NSColor.black.withAlphaComponent(0.05)])
            shade?.draw(in: NSRect(x: r.minX, y: r.minY, width: r.width, height: r.height * 0.35), angle: -90)
        }
        NSGraphicsContext.restoreGraphicsState()
    }
}

/// The strip under the controls: drags the note; a double-click folds it.
@MainActor
final class NoteStripView: NSView {
    var onDoubleClick: (() -> Void)?
    override var mouseDownCanMoveWindow: Bool { false }
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { onDoubleClick?(); return }
        window?.performDrag(with: event)
    }
}

/// Holds the controls and lets every click that misses them through.
@MainActor
final class NotePassView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        let v = super.hitTest(point)
        return v === self ? nil : v
    }
}

/// One colour on the strip: a small round dot, ringed when it is the note's.
@MainActor
final class NoteDotButton: NSButton {
    private let dot: NSColor
    var picked = false { didSet { needsDisplay = true } }

    init(color: NSColor, target: AnyObject, action: Selector) {
        dot = color
        super.init(frame: NSRect(x: 0, y: 0, width: 13, height: 13))
        self.target = target
        self.action = action
        isBordered = false
        title = ""
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 13).isActive = true
        heightAnchor.constraint(equalToConstant: 13).isActive = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override var mouseDownCanMoveWindow: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 2, dy: 2)
        let p = NSBezierPath(ovalIn: r)
        dot.setFill()
        p.fill()
        NSColor.black.withAlphaComponent(0.28).setStroke()
        p.lineWidth = 0.75
        p.stroke()
        if picked {
            let ring = NSBezierPath(ovalIn: bounds.insetBy(dx: 0.5, dy: 0.5))
            NoteColor.ink.withAlphaComponent(0.7).setStroke()
            ring.lineWidth = 1
            ring.stroke()
        }
    }
}

/// ✕ and More: a small SF Symbol in the note's ink.
@MainActor
final class NoteBarButton: NSButton {
    init(symbol: String, size: CGFloat, label: String, target: AnyObject, action: Selector) {
        super.init(frame: .zero)
        let cfg = NSImage.SymbolConfiguration(pointSize: size, weight: .semibold)
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)?.withSymbolConfiguration(cfg)
        imagePosition = .imageOnly
        isBordered = false
        contentTintColor = NoteColor.ink.withAlphaComponent(0.6)
        toolTip = label
        setAccessibilityLabel(label)
        self.target = target
        self.action = action
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 16).isActive = true
        heightAnchor.constraint(equalToConstant: 16).isActive = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override var mouseDownCanMoveWindow: Bool { false }
}

/// The bottom-right corner: three short diagonal lines (only while the
/// pointer is over the note) and a drag that resizes from that corner.
@MainActor
final class NoteGripView: NSView {
    weak var window2: NoteWindow?
    var shown = false { didSet { if shown != oldValue { needsDisplay = true } } }
    private var start: (mouse: NSPoint, frame: NSRect)?

    override var mouseDownCanMoveWindow: Bool { false }
    override func resetCursorRects() {
        if #available(macOS 15.0, *) { addCursorRect(bounds, cursor: .frameResize(position: .bottomRight, directions: .all)) }
        else { addCursorRect(bounds, cursor: .crosshair) }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard shown else { return }
        let p = NSBezierPath()
        for k in [4.0, 7.5, 11.0] as [CGFloat] {
            p.move(to: NSPoint(x: bounds.maxX - 3, y: bounds.minY + 3 + k - 3))
            p.line(to: NSPoint(x: bounds.maxX - 3 - (k - 3) + 0, y: bounds.minY + 3))
        }
        p.lineWidth = 1
        p.lineCapStyle = .round
        NoteColor.ink.withAlphaComponent(0.3).setStroke()
        p.stroke()
    }

    override func mouseDown(with event: NSEvent) {
        guard let w = window2 else { return }
        start = (NSEvent.mouseLocation, w.frame)
    }
    override func mouseDragged(with event: NSEvent) {
        guard let w = window2, let s = start else { return }
        let m = NSEvent.mouseLocation
        let width = max(w.minSize.width, s.frame.width + (m.x - s.mouse.x))
        let height = max(w.minSize.height, s.frame.height - (m.y - s.mouse.y))
        // The top edge stays where it is.
        w.setFrame(NSRect(x: s.frame.minX, y: s.frame.maxY - height, width: width, height: height), display: true)
    }
    override func mouseUp(with event: NSEvent) {
        if start != nil { window2?.gripResized() }
        start = nil
    }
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
