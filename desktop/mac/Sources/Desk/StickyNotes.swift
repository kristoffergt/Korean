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
    /// "paper" = the Handmade look (tilted, grain, a holder, a sticker); nil = Clean.
    var look: String?
    /// Handmade only: "tape" (the default), "pin" or "none".
    var holder: String?
    /// Handmade only: "heart", "star", "flower", "smile"; nil = none.
    var sticker: String?

    var handmade: Bool { look == "paper" }
    var holderKind: String { holder == "pin" || holder == "none" ? holder! : "tape" }
    var stickerKind: String? { ["heart", "star", "flower", "smile"].contains(sticker ?? "") ? sticker : nil }
    var paperKind: String { paper == "lined" || paper == "grid" ? paper! : "plain" }
    /// A Handmade note writes by hand unless another font was picked.
    var fontKind: String { ["rounded", "hand", "serif", "mono"].contains(font ?? "") ? font! : (handmade ? "hand" : "rounded") }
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
        if let look { d["look"] = look }
        if let holder { d["holder"] = holder }
        if let sticker { d["sticker"] = sticker }
        return d
    }
    init() {}
    init(_ d: [String: Any]?) {
        paper = d?["paper"] as? String
        font = d?["font"] as? String
        size = d?["size"] as? String
        see = d?["see"] as? Bool
        min = d?["min"] as? Bool
        look = d?["look"] as? String
        holder = d?["holder"] as? String
        sticker = d?["sticker"] as? String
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
        let w = window(for: u.note.id)
        if Prefs.notesShown { w.orderFront(nil) }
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
        else if isNew && n.frames[device]?.hidden != true && Prefs.notesShown {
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
    private let root = NoteRootView()
    private let deco = NoteDecoView()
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
    /// Handmade: room around the tilted paper for its tape and shadow.
    private var pad: CGFloat = 0
    static let handmadePad: CGFloat = 16
    /// The note's own rectangle (the window less the Handmade room).
    private var noteFrame: NSRect {
        get { frame.insetBy(dx: pad, dy: pad) }
        set { setFrame(newValue.insetBy(dx: -pad, dy: -pad), display: true) }
    }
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
        pad = style.handmade ? Self.handmadePad : 0
        // Borderless, but .closable keeps performClose (and windowShouldClose)
        // and .resizable keeps the edges' resize.
        super.init(contentRect: frame.insetBy(dx: -pad, dy: -pad), styleMask: [.borderless, .closable, .resizable, .nonactivatingPanel],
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
        collectionBehavior = Self.frontBehaviour
        delegate = self
        NotificationCenter.default.addObserver(self, selector: #selector(desktopShownChanged), name: .deskDesktopShown, object: nil)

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
        paper.translatesAutoresizingMaskIntoConstraints = true
        // Since macOS 14 a view draws past its bounds unless told not to.
        paper.clipsToBounds = true
        root.paper = paper
        root.deco = deco
        root.addSubview(paper)
        root.addSubview(deco)
        contentView = root
        let seed = NoteLook.seed(id)
        root.seed = seed
        deco.seed = seed
        paint()
        applyStyle()
        var f = frame
        if style.folded { f = NSRect(x: frame.minX, y: frame.maxY - Self.foldedHeight, width: frame.width, height: Self.foldedHeight) }
        applyFold(animated: false)
        setFrame(f.insetBy(dx: -pad, dy: -pad), display: false)
        fitText()
    }

    override var canBecomeKey: Bool { !behindIcons }

    func focusText() { if style.folded { setFolded(false) }; makeFirstResponder(text) }

    // MARK: look

    private func paint() {
        let c = NoteColor.color(colorHex)
        let base = style.handmade ? NoteLook.warm(c) : c
        paper.paper = style.seeThrough ? base.withAlphaComponent(0.85) : base
        paper.handmade = style.handmade
        root.handmade = style.handmade
        root.pad = pad
        root.folded = style.folded
        deco.paper = c
        deco.style = style
        deco.pad = pad
        root.needsLayout = true
        root.needsDisplay = true
        deco.needsDisplay = true
        // Handmade draws its own lifted-corner shadow.
        hasShadow = !style.handmade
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
        applyLookPad()
        applyStyle()
        store?.edited(id, style: style)
    }

    /// Clean and Handmade differ in the room around the paper: the note
    /// itself stays where it is.
    private func applyLookPad() {
        let want = style.handmade ? Self.handmadePad : 0
        guard want != pad else { return }
        let nf = noteFrame
        pad = want
        minSize = NSSize(width: (style.folded ? Self.minFull.width : Self.minFull.width) + 2 * pad,
                         height: (style.folded ? Self.foldedHeight : Self.minFull.height) + 2 * pad)
        noteFrame = nf
        root.pad = pad
        deco.pad = pad
    }

    // MARK: fold

    @objc private func toggleFold() { setFolded(!style.folded) }

    private func setFolded(_ on: Bool) {
        guard on != style.folded else { return }
        let f = noteFrame
        if on {
            fullHeight = f.height
            if firstResponder === text { makeFirstResponder(nil) }
        }
        style.min = on ? true : nil
        applyFold(animated: true)
        let h = on ? Self.foldedHeight : fullHeight
        setFrame(NSRect(x: f.minX, y: f.maxY - h, width: f.width, height: h).insetBy(dx: -pad, dy: -pad), display: true, animate: true)
        paint()
        fitText()
        store?.edited(id, style: style, frame: savedFrame)
    }

    private func applyFold(animated: Bool) {
        let on = style.folded
        scroll.isHidden = on
        titleLabel.stringValue = Self.firstLine(text.string)
        minSize = on ? NSSize(width: Self.minFull.width + 2 * pad, height: Self.foldedHeight + 2 * pad)
                     : NSSize(width: Self.minFull.width + 2 * pad, height: Self.minFull.height + 2 * pad)
        maxSize = on ? NSSize(width: 10000, height: Self.foldedHeight + 2 * pad) : NSSize(width: 10000, height: 10000)
        fold.image = NSImage(systemSymbolName: on ? "chevron.down" : "chevron.up", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 9, weight: .semibold))
        fold.toolTip = on ? L("Unfold") : L("Fold")
        fold.setAccessibilityLabel(fold.toolTip)
        syncControls(animated: animated)
    }

    /// The frame to save: folded, it keeps the unfolded height (top edge fixed).
    private var savedFrame: NSRect {
        let f = noteFrame
        guard style.folded else { return f }
        return NSRect(x: f.minX, y: f.maxY - fullHeight, width: f.width, height: fullHeight)
    }

    // MARK: behind icons

    static let behindLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 2)
    /// A note in front: managed as any window, except while the person's own
    /// Show desktop is on, when it stays put instead of gliding aside with
    /// the other windows (Show desktop shows the notes and the desktop).
    static var frontBehaviour: NSWindow.CollectionBehavior {
        DesktopReveal.userShown ? [.stationary, .participatesInCycle] : [.managed, .participatesInCycle]
    }

    @objc private func desktopShownChanged() {
        if behindIcons { level = DesktopCover.level(Self.behindLevel) } else { collectionBehavior = Self.frontBehaviour }
    }

    /// Behind the icons: the desktop's level just above the calendar
    /// (CalendarWindow is desktop + 1), under Finder's icons, no clicks.
    func applyBehind(_ on: Bool) {
        behindIcons = on
        if on {
            if isKeyWindow { resignKey() }
            hovering = false
            level = DesktopCover.level(Self.behindLevel)
            ignoresMouseEvents = true
            collectionBehavior = [.stationary, .ignoresCycle]
        } else {
            level = .normal
            ignoresMouseEvents = false
            collectionBehavior = Self.frontBehaviour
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
        deco.quiet = on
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
            if next.folded && !wasFolded { fullHeight = noteFrame.height }
            style = next
            applyLookPad()
            applyStyle()
            if next.folded != wasFolded {
                applyFold(animated: false)
                let f = noteFrame, h = next.folded ? Self.foldedHeight : fullHeight
                noteFrame = NSRect(x: f.minX, y: f.maxY - h, width: f.width, height: h)
                paint()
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
        sub("Look", Self.looks, current: style.handmade ? "paper" : "clean", #selector(pickLook(_:)))
        if style.handmade {
            sub("Holder", Self.holders, current: style.holderKind, #selector(pickHolder(_:)))
            sub("Sticker", Self.stickers, current: style.stickerKind ?? "none", #selector(pickSticker(_:)))
        }
        m.addItem(.separator())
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

    static let looks = [("clean", "Clean"), ("paper", "Handmade")]
    static let holders = [("tape", "Washi tape"), ("pin", "Pin"), ("none", "None")]
    static let stickers = [("none", "None"), ("heart", "Heart"), ("star", "Star"), ("flower", "Flower"), ("smile", "Smiley")]
    static let papers = [("plain", "Plain"), ("lined", "Lined"), ("grid", "Grid")]
    static let fonts = [("rounded", "Rounded"), ("hand", "Handwriting"), ("serif", "Serif"), ("mono", "Mono")]
    static let sizes = [("s", "Small"), ("m", "Medium"), ("l", "Large")]

    @objc private func pickPaper(_ i: NSMenuItem) { setStyle { $0.paper = i.tag == 0 ? nil : Self.papers[i.tag].0 } }
    // A picked font is stored as picked: Handmade's own default is Handwriting.
    @objc private func pickFont(_ i: NSMenuItem) { setStyle { $0.font = Self.fonts[i.tag].0 } }
    @objc private func pickLook(_ i: NSMenuItem) { setStyle { $0.look = i.tag == 1 ? "paper" : nil } }
    @objc private func pickHolder(_ i: NSMenuItem) { setStyle { $0.holder = i.tag == 0 ? nil : Self.holders[i.tag].0 } }
    @objc private func pickSticker(_ i: NSMenuItem) { setStyle { $0.sticker = i.tag == 0 ? nil : Self.stickers[i.tag].0 } }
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
        if !style.folded { fullHeight = noteFrame.height }
        store?.edited(id, frame: savedFrame)
    }
    func windowDidBecomeKey(_ notification: Notification) { syncControls(animated: true) }
    func windowDidResignKey(_ notification: Notification) { syncControls(animated: true) }
    func textDidBeginEditing(_ notification: Notification) { syncControls(animated: true) }

    /// The corner grip's drag (a borderless window has no corner of its own).
    fileprivate func gripResized() {
        fullHeight = noteFrame.height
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
        // Inside a tilted note the dirty rect can reach past what shows.
        let vis = visibleRect
        guard vis.width > 0 else { return }
        NSBezierPath(rect: vis).addClip()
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

/// The Handmade look's fixed choices per note: one stable number from the
/// note's id (FNV-1a over its UTF-8, the same on Windows and the site) gives
/// the tilt, the tape's pattern and angle and the sticker's turn.
enum NoteLook {
    static func seed(_ id: String) -> UInt32 {
        var h: UInt32 = 2166136261
        for b in id.utf8 { h = (h ^ UInt32(b)) &* 16777619 }
        return h
    }
    /// Degrees, -2.5 to +2.5.
    static func tilt(_ s: UInt32) -> CGFloat { CGFloat(s % 1001) / 1000 * 5 - 2.5 }
    /// 0 stripes, 1 dots, 2 gingham.
    static func tapePattern(_ s: UInt32) -> Int { Int((s >> 10) % 3) }
    /// Degrees, -4 to +4, never the same way as the note leans.
    static func tapeTilt(_ s: UInt32) -> CGFloat {
        let t = CGFloat((s >> 13) % 5) + 2
        return tilt(s) > 0 ? -t : t
    }
    static func stickerTurn(_ s: UInt32) -> CGFloat { CGFloat((s >> 17) % 31) - 15 }

    /// A slightly warmer paper.
    static func warm(_ c: NSColor) -> NSColor {
        c.blended(withFraction: 0.07, of: NSColor(srgbRed: 0.93, green: 0.82, blue: 0.62, alpha: 1)) ?? c
    }
    /// The tape that suits each paper (by the paper's place in NoteColor.all).
    static func tapeColor(_ paper: NSColor) -> NSColor {
        let hexes = ["#F59AB5", "#8FD3C1", "#F5A3B8", "#F6CF5F", "#9CD9C4", "#F2A48E"]
        var best = 0, dist = CGFloat.greatestFiniteMagnitude
        let p = paper.usingColorSpace(.sRGB) ?? paper
        for (i, c) in NoteColor.all.enumerated() {
            let q = NoteColor.color(c.hex)
            let d = pow(p.redComponent - q.redComponent, 2) + pow(p.greenComponent - q.greenComponent, 2) + pow(p.blueComponent - q.blueComponent, 2)
            if d < dist { dist = d; best = i }
        }
        return NoteColor.color(hexes[best])
    }

    /// Very faint paper grain: generated noise, tiled.
    static let grain: NSColor = {
        let n = 96
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        var x: UInt32 = 0x9E3779B9
        for py in 0..<n {
            for px in 0..<n {
                x ^= x << 13; x ^= x >> 17; x ^= x << 5
                let v = Int(x % 100)
                // Mostly nothing; a few darker and a few lighter flecks.
                let a: CGFloat = v < 18 ? 0.05 : v > 90 ? 0.06 : 0
                let light = v > 90
                rep.setColor(NSColor(deviceRed: light ? 1 : 0.35, green: light ? 1 : 0.28, blue: light ? 1 : 0.18, alpha: a), atX: px, y: py)
            }
        }
        let img = NSImage(size: NSSize(width: n / 2, height: n / 2))
        img.addRepresentation(rep)
        return NSColor(patternImage: img)
    }()
}

/// The window's content: the paper, tilted for Handmade, the shadow under
/// it (stronger under the two bottom corners, as a lifted corner throws),
/// and the holder and sticker over it (NoteDecoView).
@MainActor
final class NoteRootView: NSView {
    weak var paper: NotePaperView?
    weak var deco: NoteDecoView?
    var handmade = false
    var pad: CGFloat = 0
    var folded = false
    var seed: UInt32 = 0

    override var isOpaque: Bool { false }
    override var isFlipped: Bool { false }

    var tilt: CGFloat { handmade ? NoteLook.tilt(seed) : 0 }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard let paper else { return }
        paper.frameCenterRotation = 0
        paper.frame = bounds.insetBy(dx: pad, dy: pad)
        paper.frameCenterRotation = tilt
        deco?.frame = bounds
    }

    /// Clicks on the empty room around Handmade paper go to what is below.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let v = super.hitTest(point)
        return v === self ? nil : v
    }

    override func draw(_ dirtyRect: NSRect) {
        guard handmade else { return }
        let r = bounds.insetBy(dx: pad, dy: pad)
        NSGraphicsContext.saveGraphicsState()
        let t = NSAffineTransform()
        t.translateX(by: r.midX, yBy: r.midY)
        t.rotate(byDegrees: tilt)
        t.translateX(by: -r.midX, yBy: -r.midY)
        t.concat()
        // A soft contact shadow all round, then the corners' longer shadow:
        // a shape whose bottom corners reach lower than its middle.
        let ambient = NSShadow()
        ambient.shadowColor = NSColor.black.withAlphaComponent(0.22)
        ambient.shadowBlurRadius = 2.5
        ambient.shadowOffset = NSSize(width: 0, height: -1)
        // The shape stays inside the paper (so only its shadow shows); its
        // middle rises, so the shadow reaches furthest under the corners.
        let lift: CGFloat = folded ? 3 : min(14, r.height * 0.12)
        let curl = NSBezierPath()
        curl.move(to: NSPoint(x: r.minX + 3, y: r.maxY - 4))
        curl.line(to: NSPoint(x: r.maxX - 3, y: r.maxY - 4))
        curl.line(to: NSPoint(x: r.maxX - 2, y: r.minY + 1.5))
        curl.curve(to: NSPoint(x: r.midX, y: r.minY + lift), controlPoint1: NSPoint(x: r.maxX - r.width * 0.2, y: r.minY + lift * 0.6),
                   controlPoint2: NSPoint(x: r.midX + r.width * 0.2, y: r.minY + lift))
        curl.curve(to: NSPoint(x: r.minX + 2, y: r.minY + 1.5), controlPoint1: NSPoint(x: r.midX - r.width * 0.2, y: r.minY + lift),
                   controlPoint2: NSPoint(x: r.minX + r.width * 0.2, y: r.minY + lift * 0.6))
        curl.close()
        NSGraphicsContext.saveGraphicsState()
        let sh = NSShadow()
        sh.shadowColor = NSColor.black.withAlphaComponent(0.5)
        sh.shadowBlurRadius = 6
        sh.shadowOffset = NSSize(width: 0, height: -5)
        sh.set()
        NSColor.black.withAlphaComponent(0.5).setFill()
        curl.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGraphicsContext.saveGraphicsState()
        ambient.set()
        NSColor.black.withAlphaComponent(0.5).setFill()
        NSBezierPath(rect: r.insetBy(dx: 1, dy: 1)).fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGraphicsContext.restoreGraphicsState()
    }
}

/// Handmade's holder (washi tape or a push pin) and sticker, drawn over the
/// paper in its tilt. Takes no clicks.
@MainActor
final class NoteDecoView: NSView {
    var style = NoteStyle()
    var paper: NSColor = .yellow
    var pad: CGFloat = 0
    var seed: UInt32 = 0
    /// The controls are showing: the holder steps back so they read.
    var quiet = false { didSet { if quiet != oldValue { needsDisplay = true } } }

    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard style.handmade else { return }
        let r = bounds.insetBy(dx: pad, dy: pad)
        NSGraphicsContext.saveGraphicsState()
        let t = NSAffineTransform()
        t.translateX(by: r.midX, yBy: r.midY)
        t.rotate(byDegrees: NoteLook.tilt(seed))
        t.translateX(by: -r.midX, yBy: -r.midY)
        t.concat()
        // Folded, the holder would sit on the note's name: none then.
        let cg = NSGraphicsContext.current?.cgContext
        cg?.setAlpha(quiet ? 0.22 : 1)
        cg?.beginTransparencyLayer(auxiliaryInfo: nil)
        switch style.folded ? "none" : style.holderKind {
        case "tape": drawTape(r)
        case "pin": drawPin(NSPoint(x: r.midX, y: r.maxY - 9))
        default: break
        }
        cg?.endTransparencyLayer()
        cg?.setAlpha(1)
        if let s = style.stickerKind, !style.folded {
            let c = NSPoint(x: r.maxX - 22, y: r.minY + 22)
            NSGraphicsContext.saveGraphicsState()
            let st = NSAffineTransform()
            st.translateX(by: c.x, yBy: c.y)
            st.rotate(byDegrees: NoteLook.stickerTurn(seed))
            st.concat()
            NoteSticker.draw(s, size: 26)
            NSGraphicsContext.restoreGraphicsState()
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    /// A strip of translucent patterned tape across the top, a little askew,
    /// its two ends torn.
    private func drawTape(_ r: NSRect) {
        let w = min(78, r.width * 0.42), h: CGFloat = 19
        NSGraphicsContext.saveGraphicsState()
        let t = NSAffineTransform()
        t.translateX(by: r.midX, yBy: r.maxY - 1)
        t.rotate(byDegrees: NoteLook.tapeTilt(seed))
        t.concat()
        let body = NSBezierPath()
        let teeth = 5
        body.move(to: NSPoint(x: -w / 2, y: -h / 2))
        body.line(to: NSPoint(x: w / 2, y: -h / 2))
        for i in 1...teeth {
            let y = -h / 2 + h * CGFloat(i) / CGFloat(teeth)
            body.line(to: NSPoint(x: w / 2 + (i % 2 == 0 ? 0 : 1.6), y: y))
        }
        body.line(to: NSPoint(x: -w / 2, y: h / 2))
        for i in 1...teeth {
            let y = h / 2 - h * CGFloat(i) / CGFloat(teeth)
            body.line(to: NSPoint(x: -w / 2 - (i % 2 == 0 ? 0 : 1.6), y: y))
        }
        body.close()
        let tape = NoteLook.tapeColor(paper)
        NSGraphicsContext.saveGraphicsState()
        let sh = NSShadow()
        sh.shadowColor = NSColor.black.withAlphaComponent(0.12)
        sh.shadowBlurRadius = 1.5
        sh.shadowOffset = NSSize(width: 0, height: -0.5)
        sh.set()
        tape.withAlphaComponent(0.62).setFill()
        body.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGraphicsContext.saveGraphicsState()
        body.addClip()
        let ink = NSColor.white.withAlphaComponent(0.55)
        switch NoteLook.tapePattern(seed) {
        case 0: // diagonal stripes
            ink.setFill()
            var x = -w / 2 - h
            while x < w / 2 + h {
                let p = NSBezierPath()
                p.move(to: NSPoint(x: x, y: -h / 2)); p.line(to: NSPoint(x: x + 3.5, y: -h / 2))
                p.line(to: NSPoint(x: x + 3.5 + h, y: h / 2)); p.line(to: NSPoint(x: x + h, y: h / 2)); p.close()
                p.fill()
                x += 9
            }
        case 1: // dots
            ink.setFill()
            var row = 0
            var y = -h / 2 + 3.5
            while y < h / 2 {
                var x = -w / 2 + (row % 2 == 0 ? 3 : 7.5)
                while x < w / 2 { NSBezierPath(ovalIn: NSRect(x: x - 1.6, y: y - 1.6, width: 3.2, height: 3.2)).fill(); x += 9 }
                y += 6; row += 1
            }
        default: // gingham
            NSColor.white.withAlphaComponent(0.32).setFill()
            var x = -w / 2
            while x < w / 2 { NSRect(x: x, y: -h / 2, width: 3.5, height: h).fill(); x += 7 }
            var y = -h / 2
            while y < h / 2 { NSRect(x: -w / 2, y: y, width: w, height: 3.5).fill(); y += 7 }
        }
        NSGraphicsContext.restoreGraphicsState()
        NSGraphicsContext.restoreGraphicsState()
    }

    /// A small drawn push pin: a round glossy head with its shadow.
    private func drawPin(_ c: NSPoint) {
        let red = NSColor(srgbRed: 0.88, green: 0.30, blue: 0.33, alpha: 1)
        NSGraphicsContext.saveGraphicsState()
        let sh = NSShadow()
        sh.shadowColor = NSColor.black.withAlphaComponent(0.35)
        sh.shadowBlurRadius = 2.5
        sh.shadowOffset = NSSize(width: 2, height: -2.5)
        sh.set()
        let head = NSBezierPath(ovalIn: NSRect(x: c.x - 6.5, y: c.y - 6.5, width: 13, height: 13))
        red.setFill()
        head.fill()
        NSGraphicsContext.restoreGraphicsState()
        let g = NSGradient(colors: [NSColor.white.withAlphaComponent(0.55), red.withAlphaComponent(0), NSColor.black.withAlphaComponent(0.18)])
        g?.draw(in: NSBezierPath(ovalIn: NSRect(x: c.x - 6.5, y: c.y - 6.5, width: 13, height: 13)), relativeCenterPosition: NSPoint(x: -0.35, y: 0.4))
        NSColor.white.withAlphaComponent(0.8).setFill()
        NSBezierPath(ovalIn: NSRect(x: c.x - 3.6, y: c.y + 1.2, width: 3.2, height: 2.4)).fill()
    }
}

/// The stickers: our own small vector drawings with a white die-cut edge,
/// centred on the origin. No emoji.
@MainActor
enum NoteSticker {
    static func draw(_ kind: String, size s: CGFloat) {
        let shape: NSBezierPath
        var fill = NSColor(srgbRed: 0.95, green: 0.42, blue: 0.55, alpha: 1)
        switch kind {
        case "heart":
            shape = heart(s)
        case "star":
            shape = star(s)
            fill = NSColor(srgbRed: 0.98, green: 0.74, blue: 0.25, alpha: 1)
        case "flower":
            shape = flower(s)
            fill = NSColor(srgbRed: 0.98, green: 0.62, blue: 0.74, alpha: 1)
        default:
            shape = NSBezierPath(ovalIn: NSRect(x: -s * 0.42, y: -s * 0.42, width: s * 0.84, height: s * 0.84))
            fill = NSColor(srgbRed: 1.0, green: 0.84, blue: 0.30, alpha: 1)
        }
        // Die-cut white edge with a soft shadow, then the colour.
        NSGraphicsContext.saveGraphicsState()
        let sh = NSShadow()
        sh.shadowColor = NSColor.black.withAlphaComponent(0.25)
        sh.shadowBlurRadius = 1.8
        sh.shadowOffset = NSSize(width: 0, height: -1)
        sh.set()
        NSColor.white.setStroke()
        shape.lineWidth = 4.5
        shape.lineJoinStyle = .round
        shape.stroke()
        NSColor.white.setFill()
        shape.fill()
        NSGraphicsContext.restoreGraphicsState()
        fill.setFill()
        shape.fill()
        let ink = NSColor(srgbRed: 0.30, green: 0.20, blue: 0.16, alpha: 1)
        switch kind {
        case "flower":
            NSColor(srgbRed: 1.0, green: 0.85, blue: 0.35, alpha: 1).setFill()
            NSBezierPath(ovalIn: NSRect(x: -s * 0.14, y: -s * 0.14, width: s * 0.28, height: s * 0.28)).fill()
        case "smile":
            ink.setFill()
            NSBezierPath(ovalIn: NSRect(x: -s * 0.17, y: s * 0.04, width: s * 0.09, height: s * 0.13)).fill()
            NSBezierPath(ovalIn: NSRect(x: s * 0.08, y: s * 0.04, width: s * 0.09, height: s * 0.13)).fill()
            let m = NSBezierPath()
            m.appendArc(withCenter: NSPoint(x: 0, y: -s * 0.02), radius: s * 0.2, startAngle: 200, endAngle: 340)
            m.lineWidth = 1.6
            m.lineCapStyle = .round
            ink.setStroke()
            m.stroke()
            NSColor(srgbRed: 1, green: 0.55, blue: 0.55, alpha: 0.45).setFill()
            NSBezierPath(ovalIn: NSRect(x: -s * 0.33, y: -s * 0.12, width: s * 0.12, height: s * 0.08)).fill()
            NSBezierPath(ovalIn: NSRect(x: s * 0.21, y: -s * 0.12, width: s * 0.12, height: s * 0.08)).fill()
        default:
            // A little shine.
            NSColor.white.withAlphaComponent(0.6).setFill()
            NSBezierPath(ovalIn: NSRect(x: -s * 0.22, y: s * 0.08, width: s * 0.12, height: s * 0.08)).fill()
        }
    }

    private static func heart(_ s: CGFloat) -> NSBezierPath {
        let p = NSBezierPath()
        let k = s / 26
        p.move(to: NSPoint(x: 0, y: -10 * k))
        p.curve(to: NSPoint(x: -11 * k, y: 4 * k), controlPoint1: NSPoint(x: -5 * k, y: -5 * k), controlPoint2: NSPoint(x: -11 * k, y: -2 * k))
        p.curve(to: NSPoint(x: 0, y: 6 * k), controlPoint1: NSPoint(x: -11 * k, y: 12 * k), controlPoint2: NSPoint(x: -2 * k, y: 12 * k))
        p.curve(to: NSPoint(x: 11 * k, y: 4 * k), controlPoint1: NSPoint(x: 2 * k, y: 12 * k), controlPoint2: NSPoint(x: 11 * k, y: 12 * k))
        p.curve(to: NSPoint(x: 0, y: -10 * k), controlPoint1: NSPoint(x: 11 * k, y: -2 * k), controlPoint2: NSPoint(x: 5 * k, y: -5 * k))
        p.close()
        return p
    }

    private static func star(_ s: CGFloat) -> NSBezierPath {
        let p = NSBezierPath()
        let ro = s * 0.46, ri = s * 0.22
        for i in 0..<10 {
            let a = (CGFloat(i) * 36 + 90) * .pi / 180
            let r = i % 2 == 0 ? ro : ri
            let pt = NSPoint(x: cos(a) * r, y: sin(a) * r - s * 0.03)
            if i == 0 { p.move(to: pt) } else { p.line(to: pt) }
        }
        p.close()
        p.lineJoinStyle = .round
        return p
    }

    private static func flower(_ s: CGFloat) -> NSBezierPath {
        let p = NSBezierPath()
        let r = s * 0.17, d = s * 0.24
        for i in 0..<5 {
            let a = (CGFloat(i) * 72 + 90) * .pi / 180
            p.append(NSBezierPath(ovalIn: NSRect(x: cos(a) * d - r, y: sin(a) * d - r, width: r * 2, height: r * 2)))
        }
        p.append(NSBezierPath(ovalIn: NSRect(x: -d, y: -d, width: d * 2, height: d * 2)))
        p.windingRule = .nonZero
        return p
    }
}

/// The paper: the colour, a slightly darker strip at the top (the handle),
/// a faint shade toward the bottom edge, corners rounded 3px. Drawn in
/// draw(_:) so the window's shadow follows its shape.
@MainActor
final class NotePaperView: NSView {
    var paper: NSColor = NoteColor.color(NoteColor.all[0].hex) { didSet { needsDisplay = true } }
    var handmade = false { didSet { needsDisplay = true } }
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
        if handmade { drawHandmade(); return }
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

extension NotePaperView {
    /// Handmade paper: square-cut, warm, a faint grain, no darker strip,
    /// and the bottom-right corner a touch shaded where it lifts.
    func drawHandmade() {
        let r = bounds
        paper.setFill()
        r.fill()
        NoteLook.grain.setFill()
        NSGraphicsContext.current?.patternPhase = .zero
        r.fill()
        let top = NSGradient(colors: [NSColor.white.withAlphaComponent(0.10), NSColor.white.withAlphaComponent(0)])
        top?.draw(in: NSRect(x: r.minX, y: r.maxY - r.height * 0.3, width: r.width, height: r.height * 0.3), angle: -90)
        if r.height > NoteWindow.foldedHeight + 1 {
            let shade = NSGradient(colors: [NSColor.black.withAlphaComponent(0), NSColor.black.withAlphaComponent(0.06)])
            shade?.draw(in: NSRect(x: r.minX, y: r.minY, width: r.width, height: r.height * 0.3), angle: -90)
            // The lifted corner: a soft darkening toward the bottom right.
            let k: CGFloat = min(46, r.width * 0.25)
            let corner = NSBezierPath()
            corner.move(to: NSPoint(x: r.maxX - k, y: r.minY))
            corner.line(to: NSPoint(x: r.maxX, y: r.minY))
            corner.line(to: NSPoint(x: r.maxX, y: r.minY + k))
            corner.close()
            NSGradient(colors: [NSColor.black.withAlphaComponent(0), NSColor.black.withAlphaComponent(0.07)])?.draw(in: corner, angle: -45)
        }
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
