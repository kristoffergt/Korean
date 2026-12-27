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
/// font rounded|hand|serif|mono, size s|m|l, clear (how see-through, 0 to
/// maxClear; older notes have see: true = 0.15, which is still written next
/// to clear for older copies of Desk), min (folded to its strip), look,
/// holder, tape (the tape's colour as #rrggbb; none = matched to the paper)
/// and sticker. A missing key is the default. Synced like the colour.
struct NoteStyle: Codable, Equatable {
    var paper: String?
    var font: String?
    var size: String?
    var see: Bool?
    var clear: Double?
    var min: Bool?
    /// "paper" = the Handmade look (tilted, grain, a holder, a sticker); nil = Clean.
    var look: String?
    /// Handmade only: "tape" (the default washi, its pattern from the note's
    /// id), "stripes", "dots", "check", "plain", "masking", "corners", "pin"
    /// or "none".
    var holder: String?
    /// Handmade tape's colour (#rrggbb); nil = the one that suits the paper.
    var tape: String?
    /// Handmade only: "heart", "star", "flower", "smile"; nil = none.
    var sticker: String?
    /// Files dropped on the note.
    var files: [NoteFile]?
    /// Formatting over parts of the text (see RichRun); nil = none.
    var rich: [RichRun]?
    /// Checklist lines linked to to-dos (see TodoLink); nil = none.
    var todos: [TodoLink]?

    var handmade: Bool { look == "paper" }
    static let holderKinds = ["tape", "stripes", "dots", "check", "plain", "masking", "corners", "pin", "none"]
    var holderKind: String { Self.holderKinds.contains(holder ?? "") ? holder! : "tape" }
    var isTape: Bool { !["pin", "none"].contains(holderKind) }
    var stickerKind: String? { ["heart", "star", "flower", "smile"].contains(sticker ?? "") ? sticker : nil }
    var paperKind: String { paper == "lined" || paper == "grid" ? paper! : "plain" }
    /// A Handmade note writes by hand unless another font was picked.
    var fontKind: String { ["rounded", "hand", "serif", "mono"].contains(font ?? "") ? font! : (handmade ? "hand" : "rounded") }
    var sizeKind: String { size == "s" || size == "l" ? size! : "m" }
    /// The most see-through a note goes: its paper at 25%.
    static let maxClear = 0.75
    /// How see-through, 0 (solid) to maxClear.
    var clearness: Double { clear.map { Swift.min(Swift.max($0, 0), Self.maxClear) } ?? (see == true ? 0.15 : 0) }
    mutating func setClear(_ v: Double) {
        let c = (Swift.min(Swift.max(v, 0), Self.maxClear) * 100).rounded() / 100
        clear = c > 0 ? c : nil
        see = c > 0 ? true : nil
    }
    var folded: Bool { min == true }

    var dict: [String: Any] {
        var d: [String: Any] = [:]
        if let paper { d["paper"] = paper }
        if let font { d["font"] = font }
        if let size { d["size"] = size }
        if let see { d["see"] = see }
        if let clear { d["clear"] = clear }
        if let min { d["min"] = min }
        if let look { d["look"] = look }
        if let holder { d["holder"] = holder }
        if let tape { d["tape"] = tape }
        if let sticker { d["sticker"] = sticker }
        if let files, !files.isEmpty { d["files"] = files.map(\.dict) }
        if let rich, !rich.isEmpty { d["rich"] = rich.map(\.dict) }
        if let todos, !todos.isEmpty { d["todos"] = todos.map(\.dict) }
        return d
    }
    init() {}
    init(_ d: [String: Any]?) {
        paper = d?["paper"] as? String
        font = d?["font"] as? String
        size = d?["size"] as? String
        see = d?["see"] as? Bool
        clear = (d?["clear"] as? NSNumber)?.doubleValue
        min = d?["min"] as? Bool
        look = d?["look"] as? String
        holder = d?["holder"] as? String
        tape = (d?["tape"] as? String).flatMap { NoteColor.cleanHex($0) }
        sticker = d?["sticker"] as? String
        let f = (d?["files"] as? [Any])?.compactMap { NoteFile($0) } ?? []
        files = f.isEmpty ? nil : f
        let r = (d?["rich"] as? [Any])?.compactMap { RichRun($0) } ?? []
        rich = r.isEmpty ? nil : r
        let t = (d?["todos"] as? [Any])?.compactMap { TodoLink($0) } ?? []
        todos = t.isEmpty ? nil : t
    }
}

/// Formatting over a stretch of a note's text, kept in style.rich so the
/// body stays plain text (older copies of Desk and the site read it as
/// before). s and l count UTF-16 units, as NSString and JavaScript do; f is
/// a font (rounded|hand|serif|mono), z a size (s|m|l), b/i/u bold, italic,
/// underline (1). Only what differs from the note's own font and size.
struct RichRun: Codable, Equatable {
    var s: Int, l: Int
    var f: String?, z: String?
    var b: Int?, i: Int?, u: Int?
    init(s: Int, l: Int, f: String? = nil, z: String? = nil, b: Bool = false, i: Bool = false, u: Bool = false) {
        self.s = s; self.l = l; self.f = f; self.z = z
        self.b = b ? 1 : nil; self.i = i ? 1 : nil; self.u = u ? 1 : nil
    }
    init?(_ x: Any) {
        guard let x = x as? [String: Any], let s = (x["s"] as? NSNumber)?.intValue, let l = (x["l"] as? NSNumber)?.intValue,
              s >= 0, l > 0 else { return nil }
        self.s = s; self.l = l
        f = (x["f"] as? String).flatMap { ["rounded", "hand", "serif", "mono"].contains($0) ? $0 : nil }
        z = (x["z"] as? String).flatMap { ["s", "m", "l"].contains($0) ? $0 : nil }
        b = (x["b"] as? NSNumber)?.boolValue == true ? 1 : nil
        i = (x["i"] as? NSNumber)?.boolValue == true ? 1 : nil
        u = (x["u"] as? NSNumber)?.boolValue == true ? 1 : nil
        if f == nil && z == nil && b == nil && i == nil && u == nil { return nil }
    }
    var dict: [String: Any] {
        var d: [String: Any] = ["s": s, "l": l]
        if let f { d["f"] = f }
        if let z { d["z"] = z }
        if b != nil { d["b"] = 1 }
        if i != nil { d["i"] = 1 }
        if u != nil { d["u"] = 1 }
        return d
    }
}

extension NSAttributedString.Key {
    /// The note's own marks for a stretch of text (what RichRun stores); the
    /// real font is worked out from them in NoteTextView.styleChecks.
    static let deskFont = NSAttributedString.Key("deskFont")
    static let deskSize = NSAttributedString.Key("deskSize")
    static let deskBold = NSAttributedString.Key("deskBold")
    static let deskItalic = NSAttributedString.Key("deskItalic")
    static let deskUnder = NSAttributedString.Key("deskUnder")
    static let deskKeys: [NSAttributedString.Key] = [.deskFont, .deskSize, .deskBold, .deskItalic, .deskUnder]
}

/// A file dropped on a note, kept where it is: its name, its path and a
/// bookmark (so it still opens after a move or rename) on the computer it
/// was dropped on (d = that computer's Prefs.deviceId). Elsewhere only the
/// name shows. Stored in the note's style as files: [{n, p, b, d}].
struct NoteFile: Codable, Equatable {
    var n: String
    var p: String?
    var b: String?
    var d: String?
    var dict: [String: Any] {
        var x: [String: Any] = ["n": n]
        if let p { x["p"] = p }
        if let b { x["b"] = b }
        if let d { x["d"] = d }
        return x
    }
    init(n: String, p: String?, b: String?, d: String?) { self.n = n; self.p = p; self.b = b; self.d = d }
    init?(_ x: Any) {
        guard let x = x as? [String: Any], let n = x["n"] as? String, !n.isEmpty else { return nil }
        self.n = n; p = x["p"] as? String; b = x["b"] as? String; d = x["d"] as? String
    }
    /// Where the file is now, when it was dropped on this Mac and is still there.
    var url: URL? {
        guard d == Prefs.deviceId else { return nil }
        if let b, let data = Data(base64Encoded: b) {
            var stale = false
            if let u = try? URL(resolvingBookmarkData: data, options: [.withoutUI], relativeTo: nil, bookmarkDataIsStale: &stale),
               FileManager.default.fileExists(atPath: u.path) { return u }
        }
        if let p, FileManager.default.fileExists(atPath: p) { return URL(fileURLWithPath: p) }
        return nil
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
    /// The ink on a dark paper (one picked from the colour wheel): warm white.
    static let lightInk = NSColor(srgbRed: 1, green: 0.97, blue: 0.92, alpha: 1)
    /// Dark or light ink, whichever reads better on the paper (the same rule
    /// on Windows and the site: relative luminance under 0.36 = light ink).
    static func ink(on hex: String) -> NSColor { luminance(color(hex)) < 0.36 ? lightInk : ink }
    static func luminance(_ c: NSColor) -> CGFloat {
        let s = c.usingColorSpace(.sRGB) ?? c
        func lin(_ v: CGFloat) -> CGFloat { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(s.redComponent) + 0.7152 * lin(s.greenComponent) + 0.0722 * lin(s.blueComponent)
    }
    /// "#RRGGBB" of a colour (the colour wheel's pick).
    static func hex(_ c: NSColor) -> String {
        let s = c.usingColorSpace(.sRGB) ?? c
        func h(_ v: CGFloat) -> String { String(format: "%02X", Int((Swift.min(Swift.max(v, 0), 1) * 255).rounded())) }
        return "#" + h(s.redComponent) + h(s.greenComponent) + h(s.blueComponent)
    }
    /// A stored hex as "#RRGGBB", or nil when it is not one.
    static func cleanHex(_ v: String) -> String? {
        var s = v.trimmingCharacters(in: .whitespaces).uppercased()
        if s.hasPrefix("#") { s.removeFirst() }
        return s.count == 6 && UInt32(s, radix: 16) != nil ? "#" + s : nil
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
        NotesStore.current = self
        watchBehind()
    }

    static weak var current: NotesStore?
    /// Makes a new note (AppDelegate's, so it lands where a new note should).
    var onNewNote: (() -> Void)?
    /// Whether a Finder icon is at a screen point (set by the app from the
    /// icons Snap files reads; without it every point counts as free).
    var iconAt: ((NSPoint) -> Bool)?
    private var clickMonitor: Any?

    // MARK: notes behind the icons

    /// A note behind the icons that is showing at a screen point.
    func behindNote(at p: NSPoint) -> NoteWindow? {
        // The window's own state (what is drawn), not only the saved flag.
        windows.values.first { $0.isVisible && ($0.behindIcons || behind($0.noteId)) && !$0.peeking && $0.paperFrame.contains(p) }
    }

    /// A double-click on a note behind the icons (on its paper, not on an
    /// icon, and nothing opened by it) brings that note to the front until
    /// the next click elsewhere (his 18 Dec: "if you put it behind icons,
    /// you literally cant access it anymore"). Heard the same way as the
    /// calendar's double-clicks: a global monitor, no permission needed.
    private func watchBehind() {
        // One click is enough (his 19 Dec: "still cant do shit about this
        // note when it's behind icons"): a click on the paper, where no icon
        // is, brings the note forward.
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] e in
            let p = NSEvent.mouseLocation
            MainActor.assumeIsolated {
                guard let self, let w = self.behindNote(at: p) else { return }
                if self.iconAt?(p) == true { Log.write("note: double-click on an icon over a note behind the icons, left to Finder"); return }
                if let c = DoubleClickWatcher.coveringWindow(at: p) { Log.write("note: double-click under \(c), not on the note"); return }
                let before = DoubleClickWatcher.finderWindowCount()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    guard DoubleClickWatcher.finderWindowCount() == before else {
                        Log.write("note: the click opened something, the note stays behind"); return
                    }
                    Log.write("note: brought a note from behind the icons to the front")
                    w.peek()
                }
            }
        }
    }

    /// ✕: the note goes away on this Mac, with Undo; its name in Desk's menu brings it back.
    func close(_ id: String) {
        guard notes[id] != nil else { return }
        if Prefs.deleteNoteOnClose { delete(id); return }
        windows[id]?.orderOut(nil)
        edited(id, hidden: true)
        Toast.show(L("Note closed"), action: L("Undo"), { [weak self] in self?.bringForward(id) },
                   extra: (L("All notes"), { [weak self] in
                       guard let self else { return }
                       self.allNotesMenu(newNote: { [weak self] in self?.onNewNote?() }).popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
                   }))
    }

    /// One note to the front, ready to type in (a hidden one shows again; a
    /// note behind the icons comes forward until the next click elsewhere).
    func bringForward(_ id: String) {
        guard notes[id] != nil else { return }
        if notes[id]?.frames[device]?.hidden == true { edited(id, hidden: false) }
        window(for: id).peek()
    }

    /// Desk's menu: "Sticky notes" with every note by its first line, its
    /// colour beside it, ticked while it is open on this Mac. Each has Open
    /// (or Close) and Delete note (at once, with Undo). Closing keeps the
    /// note (his 18 Dec: "When you close a note, it should still save and
    /// there should just be a place where you can delete your notes").
    /// Every note in one list, opened from the "All notes" buttons (his ask,
    /// 18 Dec: "there is no button anywhere to see all notes"): the same
    /// list as Desk's menu, then Open all and New sticky note.
    func allNotesMenu(newNote: @escaping () -> Void) -> NSMenu {
        let m = menuItem(footer: false)?.submenu ?? NSMenu()
        if notes.isEmpty {
            let none = NSMenuItem(title: L("No sticky notes yet"), action: nil, keyEquivalent: "")
            none.isEnabled = false
            m.addItem(none)
        }
        m.insertItem(.sectionHeader(title: L("All notes")), at: 0)
        m.addItem(.separator())
        if notes.values.contains(where: { windows[$0.id]?.isVisible != true }) {
            m.addItem(NoteMenuTarget.item(L("Open all")) { [weak self] in self?.openAll() })
        }
        m.addItem(NoteMenuTarget.item(L("New sticky note"), newNote))
        addListFooter(m)
        return m
    }

    /// The closed notes (the ones not open on this Mac).
    var closedIds: [String] { notes.keys.filter { windows[$0]?.isVisible != true } }

    /// "Delete all closed notes": asked once (a delete that takes several
    /// notes), then gone everywhere.
    func deleteClosed() {
        let ids = closedIds
        guard !ids.isEmpty else { return }
        let a = NSAlert()
        a.messageText = L("Delete all closed notes?")
        a.informativeText = L("They are deleted on every computer and on the site.")
        a.addButton(withTitle: L("Delete"))
        a.addButton(withTitle: L("Cancel"))
        a.buttons.first?.hasDestructiveAction = true
        NSApp.activate()
        guard a.runEsc() == .alertFirstButtonReturn else { return }
        Log.write("notes: deleted \(ids.count) closed")
        for id in ids { delete(id); finishUndo() }
        Toast.hide()
    }

    /// The settings and bulk action under every notes list.
    func addListFooter(_ m: NSMenu) {
        m.addItem(.separator())
        if !closedIds.isEmpty {
            m.addItem(NoteMenuTarget.item(L("Delete all closed notes")) { [weak self] in self?.deleteClosed() })
        }
        let t = NoteMenuTarget.item(L("Delete notes when closed")) { Prefs.deleteNoteOnClose.toggle() }
        t.state = Prefs.deleteNoteOnClose ? .on : .off
        m.addItem(t)
    }

    /// A note's name in a list: its first line without a list marker.
    static func listTitle(_ body: String) -> String? {
        for raw in body.split(whereSeparator: \.isNewline) {
            var l = raw.trimmingCharacters(in: .whitespaces)
            for p in ["[ ] ", "[x] ", "[X] ", "\u{2022} ", "- "] where l.hasPrefix(p) { l = String(l.dropFirst(p.count)); break }
            if let r = l.range(of: #"^\d{1,3}\. "#, options: .regularExpression) { l.removeSubrange(r) }
            l = l.trimmingCharacters(in: .whitespaces)
            if !l.isEmpty { return l }
        }
        return nil
    }

    func openAll() {
        for n in notes.values where windows[n.id]?.isVisible != true { bringForward(n.id) }
    }

    func menuItem(target: AnyObject? = nil, footer: Bool = true) -> NSMenuItem? {
        guard !notes.isEmpty else { return nil }
        let m = NSMenu()
        for n in notes.values.sorted(by: { $0.updatedAt > $1.updatedAt }) {
            // An empty note is named by its files, else "Empty note".
            let first = Self.listTitle(n.body) ?? n.style?.files?.first.map { $0.n }
            let i = NSMenuItem(title: String((first ?? L("Empty note")).prefix(40)), action: nil, keyEquivalent: "")
            let open = windows[n.id]?.isVisible == true
            i.state = open ? .on : .off
            let sub = NSMenu()
            let o = NSMenuItem(title: open ? L("Close") : L("Open"), action: open ? #selector(NoteMenuTarget.close(_:)) : #selector(NoteMenuTarget.pick(_:)), keyEquivalent: "")
            let d = NSMenuItem(title: L("Delete note"), action: #selector(NoteMenuTarget.delete(_:)), keyEquivalent: "")
            var items = [o, d]
            if open && (n.frames[device]?.behind == true || windows[n.id]?.behindIcons == true) {
                items.insert(NSMenuItem(title: L("In front of the icons"), action: #selector(NoteMenuTarget.front(_:)), keyEquivalent: ""), at: 0)
            }
            for x in items { x.target = NoteMenuTarget.shared; x.representedObject = n.id; sub.addItem(x) }
            i.submenu = sub
            i.image = NSImage(size: NSSize(width: 12, height: 12), flipped: false) { r in
                NoteColor.color(n.color).setFill()
                NSBezierPath(roundedRect: r.insetBy(dx: 1, dy: 1), xRadius: 2, yRadius: 2).fill()
                NSColor.black.withAlphaComponent(0.2).setStroke()
                NSBezierPath(roundedRect: r.insetBy(dx: 1, dy: 1), xRadius: 2, yRadius: 2).stroke()
                return true
            }
            m.addItem(i)
        }
        if footer { addListFooter(m) }
        let item = NSMenuItem(title: L("Sticky notes"), action: nil, keyEquivalent: "")
        item.submenu = m
        return item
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
        if let style {
            // The links count lines of the text, so they change only with it.
            let links = n.style?.todos
            n.style = style
            if body == nil { n.style?.todos = links }
        }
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
        var style = (n.style ?? NoteStyle()).dict
        func size() -> Int { (try? JSONSerialization.data(withJSONObject: style))?.count ?? 0 }
        // The server keeps a style of up to 16000 characters: the formatting
        // of parts of the text goes first (the text itself is in the body),
        // then, with many files, the bookmarks (the path still opens the file here).
        if style["rich"] != nil, size() > 15000 { style["rich"] = nil }
        if let data = try? JSONSerialization.data(withJSONObject: style), data.count > 15000,
           let files = style["files"] as? [[String: Any]] {
            style["files"] = files.map { f in var f = f; f["b"] = nil; return f }
        }
        return ["id": n.id, "body": n.body, "color": n.color, "show_web": n.showWeb, "style": style, "frames": frames]
    }

    private func push(_ id: String) {
        saveTimers[id] = nil
        guard calendar.signedIn, let n = notes[id], n.dirty else { return }
        calendar.call("return typeof deskNoteSave === 'function' ? await deskNoteSave(n) : null", ["n": row(n)]) { [weak self] v in
            guard let self, let r = v as? [String: Any] else { return }
            guard r["ok"] as? Bool == true else {
                // Kept dirty: it saves again with the next change or sign-in.
                Log.write("note: save refused (\(r["reason"] as? String ?? "?"))")
                return
            }
            // The links as they were saved: ticks passed on, gone ones left out.
            @MainActor func linked() {
                guard let sent = n.style?.todos, let style = (r["row"] as? [String: Any])?["style"] as? [String: Any] else { return }
                let kept = NoteStyle(style).todos ?? []
                self.windows[id]?.linksSaved(sent, kept)
                let now = self.windows[id].map { $0.links } ?? kept
                self.notes[id]?.style?.todos = now.isEmpty ? nil : now
                self.storeLocal()
            }
            defer { linked() }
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
        // An older copy arriving late (both times as the server writes them).
        if let was = notes[id]?.updatedAt, let now = row["updated_at"] as? String,
           was.hasSuffix("+00:00"), now.hasSuffix("+00:00"), now < was { return }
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
    /// With none chosen, a new note starts Handmade (his ask, 18 Dec).
    static var defaultLook: (color: String, style: NoteStyle) {
        let d = Prefs.d.dictionary(forKey: "noteDefaultLook")
        var st = NoteStyle(d?["style"] as? [String: Any])
        if d == nil { st.look = "paper" }
        st.min = nil
        st.rich = nil
        st.todos = nil
        return (d?["color"] as? String ?? NoteColor.all[0].hex, st)
    }
    func makeDefault(_ id: String) {
        guard let n = notes[id] else { return }
        var st = n.style ?? NoteStyle()
        st.min = nil
        st.rich = nil
        st.todos = nil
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

    /// One note out from behind the icons for good, ready to type in.
    func toFront(_ id: String) {
        edited(id, behind: false)
        windows[id]?.applyBehind(false)
        windows[id]?.peek()
    }

    /// Testing: brings every note behind the icons forward as a double-click on it would.
    func peekAll() { for (id, w) in windows where behind(id) { w.peek() } }

    /// Testing (-snapshotQuick): the stand-in account's linked note, edited,
    /// ticked both ways, drawn; desk-links.json has each step. Its window is
    /// never put on the screen.
    func testLinks(calendar: CalendarController, to base: URL) {
        guard let id = notes.values.first(where: { $0.style?.todos != nil })?.id else { Log.write("snapshot: no linked note"); return }
        let w = window(for: id)
        var out: [[String: Any]] = []
        func step(_ name: String, _ then: @escaping () -> Void) {
            calendar.call("return { db: db.todos.map(t=> [t.id, t.done]), note: db.sticky_notes.find(n=> n.id === id) }", ["id": id]) { v in
                out.append(["step": name, "window": w.testText, "links": w.links.map(\.dict), "saved": (self.notes[id]?.style?.todos ?? []).map(\.dict), "page": v ?? NSNull()])
                if let d = try? JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys]) { try? d.write(to: base.appendingPathComponent("desk-links.json")) }
                then()
            }
        }
        func after(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }
        step("start") {
            w.testLine("Pack bags") { _ in "" }    // a line above goes
            w.testEdit("Print", "Milk\n[ ] Print")  // a new one before
            w.testEdit("slides", "slides twice")   // the line reworded
            w.testLine("Pay rent") { "[x]" + $0.dropFirst(3) }  // ticked on the note
            after(2.5) { step("edited and ticked on the note") {
                w.testDraw(to: base.appendingPathComponent("desk-linked-note.png"))
                calendar.call("await toggleTodoDone('t1'); return true") { _ in
                    after(3) { step("to-do ticked elsewhere") {
                        w.testDraw(to: base.appendingPathComponent("desk-linked-note-2.png"))
                        w.testUndoLine("Pay rent")
                        after(2.5) { step("a line deleted, then undone") { step("done") {} } }
                    } }
                }
            } }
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

/// The target of the notes listed in Desk's menu.
@MainActor
final class NoteMenuTarget: NSObject {
    static let shared = NoteMenuTarget()
    /// A menu item that runs a closure.
    static func item(_ title: String, _ run: @escaping () -> Void) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: #selector(NoteMenuTarget.runIt(_:)), keyEquivalent: "")
        i.target = shared
        i.representedObject = Box(run)
        return i
    }
    final class Box: NSObject { let run: () -> Void; init(_ r: @escaping () -> Void) { run = r } }
    @objc func runIt(_ i: NSMenuItem) { (i.representedObject as? Box)?.run() }
    @objc func pick(_ i: NSMenuItem) {
        guard let id = i.representedObject as? String else { return }
        NotesStore.current?.bringForward(id)
    }
    @objc func front(_ i: NSMenuItem) {
        guard let id = i.representedObject as? String else { return }
        NotesStore.current?.toFront(id)
    }
    @objc func close(_ i: NSMenuItem) {
        guard let id = i.representedObject as? String else { return }
        NotesStore.current?.close(id)
    }
    @objc func delete(_ i: NSMenuItem) {
        guard let id = i.representedObject as? String else { return }
        NotesStore.current?.delete(id)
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
    var noteId: String { id }
    private weak var store: NotesStore?
    private let filesBox = NSStackView()
    private let text = NoteTextView()
    private let scroll = NSScrollView()
    private let paper = NotePaperView()
    private let root = NoteRootView()
    private let deco = NoteDecoView()
    private let strip = NoteStripView()
    private let controls = NotePassView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let grip = NoteGripView()
    // The right and bottom edges of the paper resize too (his ask, 18 Dec:
    // "make it so you can resize them easily"); the window's own edges sit
    // out in the clear margin around a handmade note, where nobody finds them.
    private let edgeR = NoteGripView(x: true, y: false)
    private let edgeB = NoteGripView(x: false, y: true)
    private var fold: NoteBarButton!
    private var colorButton: NoteSwatchButton!
    private var lookButton: NoteLookButton!
    private var holderButton: NoteHolderButton!
    private var barButtons: [NoteBarButton] = []
    /// What the colour wheel is picking for while it is open.
    private var wheelFor: String?
    private var showWeb: Bool
    private var colorHex: String
    private var style: NoteStyle
    /// Where the linked lines are in the text (NoteLinks.swift).
    private var tracker: NoteLinks
    private(set) var behindIcons = false
    /// A note behind the icons brought to the front for a while (a
    /// double-click on it, or its name in Desk's menu): it goes back when
    /// another window is clicked.
    private(set) var peeking = false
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
    static let minFull = NSSize(width: 180, height: 120)

    init(note: StickyNote, frame: NSRect, store: NotesStore) {
        id = note.id
        self.store = store
        showWeb = note.showWeb
        colorHex = note.color
        style = note.style ?? NoteStyle()
        tracker = NoteLinks(text: note.body)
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
        level = Self.frontLevel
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

        // The strip's controls: ✕ and the fold at the left; at the right the
        // most used ones, each showing what it is now (his ask, 18 Dec: "all,
        // most important menu buttons, are right there"): the colour, the
        // Handmade switch, the holder (Handmade only), then More.
        controls.translatesAutoresizingMaskIntoConstraints = false
        let close = NoteBarButton(symbol: "xmark", size: 9, label: L("Close"), target: self, action: #selector(closeNote))
        fold = NoteBarButton(symbol: "chevron.up", size: 9, label: L("Fold"), target: self, action: #selector(toggleFold))
        let more = NoteBarButton(symbol: "ellipsis", size: 11, label: L("More"), target: self, action: #selector(showMenu(_:)))
        let check = NoteBarButton(symbol: "checklist", size: 11, label: L("Checklist"), target: self, action: #selector(toggleChecklist))
        let attach = NoteBarButton(symbol: "paperclip", size: 11, label: L("Attach files"), target: self, action: #selector(attachFiles))
        barButtons = [close, fold, more, check, attach]
        let left = NSStackView(views: [close, fold])
        left.orientation = .horizontal
        left.spacing = 1
        left.translatesAutoresizingMaskIntoConstraints = false
        let right = NSStackView()
        right.orientation = .horizontal
        right.spacing = 4
        right.translatesAutoresizingMaskIntoConstraints = false
        colorButton = NoteSwatchButton(target: self, action: #selector(showColors(_:)))
        colorButton.toolTip = L("Colour")
        colorButton.setAccessibilityLabel(L("Colour"))
        lookButton = NoteLookButton(target: self, action: #selector(toggleLook))
        lookButton.toolTip = L("Handmade")
        lookButton.setAccessibilityLabel(L("Handmade"))
        holderButton = NoteHolderButton(target: self, action: #selector(showHolders(_:)))
        holderButton.toolTip = L("Holder")
        holderButton.setAccessibilityLabel(L("Holder"))
        holderButton.seed = NoteLook.seed(note.id)
        for v in [check, attach, colorButton!, lookButton!, holderButton!, more] as [NSView] { right.addArrangedSubview(v) }
        right.setCustomSpacing(6, after: holderButton)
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
        for e in [edgeR, edgeB] { e.translatesAutoresizingMaskIntoConstraints = false; e.window2 = self }
        filesBox.orientation = .vertical
        filesBox.alignment = .leading
        filesBox.spacing = 1
        filesBox.translatesAutoresizingMaskIntoConstraints = false
        filesBox.setHuggingPriority(.required, for: .vertical)
        text.onFiles = { [weak self] urls in self?.addFiles(urls) }
        text.onImage = { [weak self] img in self?.pastedImage(img) }
        text.onRich = { [weak self] in self?.richChanged() }
        paper.onFiles = { [weak self] urls in self?.addFiles(urls) }
        paper.addSubview(scroll)
        paper.addSubview(filesBox)
        paper.addSubview(strip)
        paper.addSubview(titleLabel)
        paper.addSubview(controls)
        paper.addSubview(edgeR)
        paper.addSubview(edgeB)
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
            scroll.bottomAnchor.constraint(equalTo: filesBox.topAnchor, constant: -2),
            filesBox.leadingAnchor.constraint(equalTo: paper.leadingAnchor, constant: 8),
            filesBox.trailingAnchor.constraint(equalTo: paper.trailingAnchor, constant: -14),
            filesBox.bottomAnchor.constraint(equalTo: paper.bottomAnchor, constant: -6),
            grip.trailingAnchor.constraint(equalTo: paper.trailingAnchor),
            grip.bottomAnchor.constraint(equalTo: paper.bottomAnchor),
            grip.widthAnchor.constraint(equalToConstant: 22),
            grip.heightAnchor.constraint(equalToConstant: 22),
            edgeR.trailingAnchor.constraint(equalTo: paper.trailingAnchor),
            edgeR.topAnchor.constraint(equalTo: paper.topAnchor, constant: Self.strip),
            edgeR.bottomAnchor.constraint(equalTo: grip.topAnchor),
            edgeR.widthAnchor.constraint(equalToConstant: 7),
            edgeB.bottomAnchor.constraint(equalTo: paper.bottomAnchor),
            edgeB.leadingAnchor.constraint(equalTo: paper.leadingAnchor),
            edgeB.trailingAnchor.constraint(equalTo: grip.leadingAnchor),
            edgeB.heightAnchor.constraint(equalToConstant: 7),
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

    override var canBecomeKey: Bool { !behindIcons || peeking }
    /// The paper on screen (the window less Handmade's room).
    var paperFrame: NSRect { noteFrame }

    func focusText() { if style.folded { setFolded(false) }; makeFirstResponder(text) }

    // MARK: look

    private func paint() {
        let c = NoteColor.color(colorHex)
        // The same colour in both looks (his 19 Dec: "dont change the color of
        // the note when i switch between the two note forms").
        let base = c
        paper.paper = base.withAlphaComponent(1 - style.clearness)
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
        // Ink that reads on the paper: dark, or light on a dark pick.
        let ink = NoteColor.ink(on: colorHex)
        text.textColor = ink
        text.ink = ink
        text.insertionPointColor = ink
        text.lightPaper = ink == NoteColor.ink
        titleLabel.textColor = ink.withAlphaComponent(0.85)
        for b in barButtons { b.contentTintColor = ink.withAlphaComponent(0.6) }
        grip.ink = ink
        colorButton.fill = c
        colorButton.ink = ink
        lookButton.on = style.handmade
        lookButton.ink = ink
        holderButton.style = style
        holderButton.tape = NoteLook.tape(for: style, paper: c)
        holderButton.ink = ink
        holderButton.isHidden = !style.handmade
        if let storage = text.textStorage, storage.length > 0 {
            storage.addAttribute(.foregroundColor, value: ink, range: NSRange(location: 0, length: storage.length))
        }
        text.typingAttributes[.foregroundColor] = ink
        text.styleChecks()
        renderFiles(ink)
        invalidateShadow()
    }

    private func applyStyle() {
        let size = NoteTextView.nominal(style.sizeKind)
        let font = NoteTextView.makeFont(style.fontKind, style.sizeKind).font
        text.fontKind = style.fontKind
        text.sizeKind = style.sizeKind
        // One fixed line height, so lined and grid paper meet the lines of text.
        let lh = (size * 1.45).rounded()
        let para = NSMutableParagraphStyle()
        para.minimumLineHeight = lh
        para.maximumLineHeight = lh
        text.font = font
        text.baseFont = font
        text.defaultParagraphStyle = para
        let ink = NoteColor.ink(on: colorHex)
        text.typingAttributes = [.font: font, .foregroundColor: ink, .paragraphStyle: para]
        if let storage = text.textStorage {
            storage.setAttributes([.font: font, .foregroundColor: ink, .paragraphStyle: para],
                                  range: NSRange(location: 0, length: storage.length))
        }
        // The parts formatted on their own (style.rich) over the note's default.
        text.applyRich(style.rich ?? [])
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
    /// A note "in front" is part of the desktop (his ask, 19 Dec: "they
    /// should never show over other things. and they should always be
    /// visible on the desktop, even when you do the swipe away of programs"):
    /// over Finder's icons and the calendar, under every app's windows, on
    /// every Space, and it stays put when macOS slides the windows aside.
    /// Over the folder cover too (the cover is icons + 1).
    static let frontLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 2)
    static var frontBehaviour: NSWindow.CollectionBehavior { [.stationary, .canJoinAllSpaces, .ignoresCycle] }

    @objc private func desktopShownChanged() {
        if behindIcons { level = DesktopCover.level(Self.behindLevel) } else { collectionBehavior = Self.frontBehaviour }
    }

    /// Behind the icons: the desktop's level just above the calendar
    /// (CalendarWindow is desktop + 1), under Finder's icons, no clicks.
    func applyBehind(_ on: Bool) {
        behindIcons = on
        peeking = false
        if on {
            if isKeyWindow { resignKey() }
            hovering = false
            level = DesktopCover.level(Self.behindLevel)
            ignoresMouseEvents = true
            collectionBehavior = [.stationary, .ignoresCycle]
        } else {
            level = Self.frontLevel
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

    /// Brings a note that sits behind the icons to the front, ready to type
    /// in, move or switch out of Behind icons; it goes back when the person
    /// clicks somewhere else. A note in front just comes forward.
    func peek() {
        if behindIcons && !peeking {
            peeking = true
            level = Self.frontLevel
            ignoresMouseEvents = false
            collectionBehavior = Self.frontBehaviour
        }
        if style.folded { setFolded(false) }
        NSApp.activate()
        makeKeyAndOrderFront(nil)
        makeFirstResponder(text)
        syncControls(animated: true)
    }

    private func endPeek() {
        guard peeking, behindIcons else { return }
        // The colour wheel is the note's own: picking in it is not leaving.
        if wheelFor != nil && NSColorPanel.shared.isVisible { return }
        applyBehind(true)
    }

    // MARK: controls

    /// At rest the note is just paper (a folded one shows its first line).
    private func syncControls(animated: Bool) {
        let typing = isKeyWindow && firstResponder === text
        let on = (!behindIcons || peeking) && (forceControls || hovering || typing)
        grip.shown = on && !style.folded && (forceControls || hovering)
        edgeR.isHidden = !(on && !style.folded)
        edgeB.isHidden = !(on && !style.folded)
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
        // Never under the person's fingers: a note being typed in keeps its
        // text, and the formatting that goes with it.
        let typing = isKeyWindow && firstResponder === text
        var next = n.style ?? NoteStyle()
        if typing { next.rich = style.rich; next.todos = linksTyping(next.todos) }
        if text.string != n.body && !typing {
            applying = true
            for k in NSAttributedString.Key.deskKeys { text.typingAttributes[k] = nil }
            text.string = n.body
            applying = false
            tracker = NoteLinks(text: n.body)
            text.applyRich(next.rich ?? [])
            text.styleChecks()
        }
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
        text.styleChecks()
        // Once more after the typing settles, for a line Enter just started.
        DispatchQueue.main.async { [weak self] in self?.text.styleChecks() }
        guard !applying else { return }
        titleLabel.stringValue = Self.firstLine(text.string)
        let rich = takeRich(), links = followLinks()
        store?.edited(id, body: text.string, style: rich || links || style.todos != nil ? style : nil)
    }

    // Testing (testLinks): the text edited as typing does.
    var testText: String { text.string }
    func testEdit(_ old: String, _ new: String) {
        let r = (text.string as NSString).range(of: old)
        guard r.location != NSNotFound, text.shouldChangeText(in: r, replacementString: new) else { return }
        text.textStorage?.replaceCharacters(in: r, with: new)
        text.didChangeText()
    }
    func testLine(_ words: String, _ change: (String) -> String) {
        let ns = text.string as NSString, line = ns.substring(with: ns.lineRange(for: ns.range(of: words)))
        testEdit(line, change(line))
    }
    func testUndoLine(_ words: String) {
        let ns = text.string as NSString, l = ns.lineRange(for: ns.range(of: words)), line = ns.substring(with: l)
        testEdit(line, "")
        let gone = links.count
        text.shouldChangeText(in: NSRange(location: l.location, length: 0), replacementString: line)
        text.textStorage?.replaceCharacters(in: NSRange(location: l.location, length: 0), with: line)
        text.didChangeText()
        Log.write("snapshot: links with the line gone \(gone), back \(links.count)")
    }
    func testDraw(to url: URL) {
        guard let v = contentView else { return }
        v.layoutSubtreeIfNeeded()
        guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    // MARK: lines linked to to-dos

    var links: [TodoLink] { style.todos ?? [] }
    /// The links stay on their lines as the text changes; true when they moved.
    private func followLinks() -> Bool {
        let next = tracker.follow(text.string, links)
        guard next != links else { return false }
        style.todos = next.isEmpty ? nil : next
        return true
    }
    /// A save's answer: each link's tick as it was passed on, and without the
    /// ones whose to-do is gone. A line ticked again since then stays.
    func linksSaved(_ sent: [TodoLink], _ kept: [TodoLink]) {
        let next = links.compactMap { l -> TodoLink? in
            var l = l
            if let k = kept.first(where: { $0.t == l.t }) { l.d = k.d } else if sent.contains(where: { $0.t == l.t }) { return nil }
            return l
        }
        style.todos = next.isEmpty ? nil : next
    }
    /// A change from elsewhere under someone typing: their text stays, only
    /// the boxes of lines ticked elsewhere follow.
    private func linksTyping(_ remote: [TodoLink]?) -> [TodoLink]? {
        let next = links.map { l -> TodoLink in
            var l = l
            guard let r = remote?.first(where: { $0.t == l.t }), r.d != l.d else { return l }
            if l.n < tracker.lines.count, NoteLinks.tick(tracker.lines[l.n]) == l.d { setTick(line: l.n, r.d == 1) }
            l.d = r.d
            return l
        }
        return next.isEmpty ? nil : next
    }
    private func setTick(line: Int, _ on: Bool) {
        let at = tracker.lines.prefix(line).reduce(0) { $0 + ($1 as NSString).length + 1 } + 1
        guard let st = text.textStorage, at < st.length else { return }
        applying = true
        st.replaceCharacters(in: NSRange(location: at, length: 1), with: on ? "x" : " ")
        text.styleChecks()
        applying = false
        _ = tracker.follow(text.string, links)
    }

    /// The text's formatting into style.rich; true when it changed.
    @discardableResult private func takeRich() -> Bool {
        let runs = text.richRuns()
        let v = runs.isEmpty ? nil : runs
        guard v != style.rich else { return false }
        style.rich = v
        return true
    }
    /// A format picked or pasted: saved like the text.
    private func richChanged() {
        guard !applying, takeRich() else { return }
        store?.edited(id, style: style)
    }

    // MARK: files

    /// The paperclip: the system's file picker (Photos and the rest in its
    /// sidebar); the picked files become chips like dropped ones.
    @objc private func attachFiles() {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        p.canChooseDirectories = true
        p.canChooseFiles = true
        p.message = L("Attach files")
        NSApp.activate()
        p.begin { [weak self] r in
            MainActor.assumeIsolated {
                guard r == .OK, let self else { return }
                self.addFiles(p.urls)
            }
        }
    }

    /// A pasted picture has no file: it is kept in Desk's own folder
    /// (Application Support/Desk/Pasted) and attached from there.
    fileprivate func pastedImage(_ img: NSImage) {
        guard let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) else { return }
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(LoginItem.isTestCopy ? "DeskTest" : "Desk").appendingPathComponent("Pasted")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let url = dir.appendingPathComponent("Image \(f.string(from: Date())).png")
        guard (try? png.write(to: url)) != nil else { return }
        addFiles([url])
    }

    /// Files dropped on the note become chips (the file stays where it is).
    private func addFiles(_ urls: [URL]) {
        var list = style.files ?? []
        for u in urls where u.isFileURL {
            if list.contains(where: { $0.p == u.path && $0.d == Prefs.deviceId }) { continue }
            let bm = try? u.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
            list.append(NoteFile(n: u.lastPathComponent, p: u.path, b: bm?.base64EncodedString(), d: Prefs.deviceId))
        }
        setStyle { $0.files = Array(list.suffix(20)) }
        Log.write("note: files dropped \(urls.count), on the note now \(list.count)")
    }

    private func renderFiles(_ ink: NSColor) {
        for v in filesBox.arrangedSubviews { filesBox.removeArrangedSubview(v); v.removeFromSuperview() }
        for (i, f) in (style.files ?? []).enumerated() {
            let url = f.url
            let chip = NoteFileChip(file: f, url: url, ink: ink, onOpen: {
                if let u = f.url { NSWorkspace.shared.open(u) }
            }, onRemove: { [weak self] in
                self?.setStyle { st in
                    var l = st.files ?? []
                    if i < l.count { l.remove(at: i) }
                    st.files = l.isEmpty ? nil : l
                }
            })
            filesBox.addArrangedSubview(chip)
            chip.widthAnchor.constraint(equalTo: filesBox.widthAnchor).isActive = true
        }
    }

    private func setColor(_ hex: String) {
        colorHex = hex
        paint()
        store?.edited(id, color: colorHex)
    }

    // MARK: fold-outs (a menu under the button: closes on a pick, Escape or a click outside)

    /// The colour button's fold-out: the papers and the colour wheel.
    @objc private func showColors(_ sender: NSButton) {
        let cur = NoteColor.index(of: colorHex)
        let row = NoteSwatchRow(colors: NoteColor.all.map { (NoteColor.color($0.hex), L($0.name)) }, picked: cur,
                                wheelPicked: cur == nil) { [weak self] i in
            guard let self else { return }
            if let i { self.setColor(NoteColor.all[i].hex) } else { self.openWheel("paper", NoteColor.color(self.colorHex)) }
        }
        let m = NSMenu()
        let item = NSMenuItem()
        item.view = row
        m.addItem(item)
        row.menu2 = m
        m.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    /// The holder button's fold-out: each holder drawn, then the tape's colours.
    @objc private func showHolders(_ sender: NSButton) {
        let m = NSMenu()
        let paperColor = NoteColor.color(colorHex)
        for (k, kind) in NoteStyle.holderKinds.enumerated() {
            let i = NSMenuItem(title: L(Self.holderWords[kind] ?? kind), action: #selector(pickHolder(_:)), keyEquivalent: "")
            i.target = self
            i.tag = k
            var st = style
            st.holder = kind
            i.image = NoteHolderButton.picture(st, tape: NoteLook.tape(for: st, paper: paperColor), paper: paperColor, seed: NoteLook.seed(id))
            i.state = kind == style.holderKind ? .on : .off
            m.addItem(i)
        }
        if style.isTape {
            m.addItem(.sectionHeader(title: L("Tape colour")))
            let cur = style.tape.flatMap { t in NoteLook.tapeChoices.firstIndex { $0.hex == t } }
            let row = NoteSwatchRow(colors: NoteLook.tapeChoices.map { (NoteColor.color($0.hex), L($0.name)) }, picked: cur,
                                    wheelPicked: style.tape != nil && cur == nil) { [weak self] i in
                guard let self else { return }
                if let i { self.setStyle { $0.tape = NoteLook.tapeChoices[i].hex } }
                else { self.openWheel("tape", NoteLook.tape(for: self.style, paper: paperColor)) }
            }
            let item = NSMenuItem()
            item.view = row
            m.addItem(item)
            row.menu2 = m
        }
        m.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    /// Testing: a press and release on ✕ sent through the window's own event
    /// handling (hit-testing, the button's tracking), as a real click goes.
    func clickCloseForTest() {
        forceControls = true
        contentView?.layoutSubtreeIfNeeded()
        guard let close = barButtons.first, let cv = contentView else { return }
        let p = close.convert(NSPoint(x: close.bounds.midX, y: close.bounds.midY), to: nil)
        func ev(_ t: NSEvent.EventType) -> NSEvent? {
            NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: t == .leftMouseDown ? 1 : 0)
        }
        let hit = cv.hitTest(cv.superview?.convert(p, from: nil) ?? p)
        Log.write("note test: ✕ at \(Int(p.x)),\(Int(p.y)) hits \(hit.map { String(describing: type(of: $0)) } ?? "nothing")")
        guard let down = ev(.leftMouseDown), let up = ev(.leftMouseUp) else { return }
        NSApp.postEvent(up, atStart: false)
        sendEvent(down)
        forceControls = false
    }

    /// Testing: pastes and copies through private pasteboards (never the
    /// general one), each result into desk-note-paste.json.
    func pasteTestForTest(to dir: String) {
        let cases: [(String, String)] = [
            ("apple notes", "Groceries\n- [ ] Milk\n- [x] Eggs"),
            ("site to-dos", "- [ ] Hand in the essay\n- [x] Seminar"),
            ("box marks", "\u{2610} Call mom\n\u{2611} Pay rent\n\u{2713} Gym"),
            ("plain text", "Just a line\nAnother"),
            ("markdown bullets", "Packing\n- Passport\n  - Visa copy\n* Charger\n1. First\n2. Second"),
        ]
        var out: [[String: Any]] = []
        let saved = text.string
        for (name, value) in cases {
            let pb = NSPasteboard(name: NSPasteboard.Name("desk-test-\(UUID().uuidString)"))
            pb.clearContents()
            pb.setString(value, forType: .string)
            applying = true
            text.string = ""
            let took = text.pasteChecklist(from: pb)
            if !took { text.insertText(value, replacementRange: text.selectedRange()) }
            text.styleChecks()
            let result = text.string
            text.setSelectedRange(NSRange(location: 0, length: (result as NSString).length))
            let copyPb = NSPasteboard(name: NSPasteboard.Name("desk-test-\(UUID().uuidString)"))
            let copied = text.copyChecklist(to: copyPb)
            out.append(["case": name, "pasted": value, "asChecklist": took, "note": result, "items": text.checkLines().map { $0.on ? "x" : " " },
                        "copyPlain": copied ? copyPb.string(forType: .string) ?? "" : "", "copyHtml": copied ? copyPb.string(forType: .html) ?? "" : ""])
            pb.releaseGlobally(); copyPb.releaseGlobally()
        }
        text.string = saved
        applying = false
        text.styleChecks()
        // A screenshot pasted: a picture with no file.
        let before = style.files?.count ?? 0
        let ipb = NSPasteboard(name: NSPasteboard.Name("desk-test-\(UUID().uuidString)"))
        ipb.clearContents()
        let img = NSImage(size: NSSize(width: 120, height: 80), flipped: false) { r in
            NSColor.systemTeal.setFill(); r.fill()
            NSColor.white.setFill(); NSBezierPath(ovalIn: r.insetBy(dx: 40, dy: 20)).fill()
            return true
        }
        ipb.writeObjects([img])
        let tookImage = text.pasteSpecial(from: ipb)
        ipb.releaseGlobally()
        out.append(["case": "pasted picture", "asFile": tookImage, "filesBefore": before, "filesAfter": style.files?.count ?? 0,
                    "lastFile": style.files?.last?.n ?? ""])
        if let j = try? JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys]) {
            try? j.write(to: URL(fileURLWithPath: dir).appendingPathComponent("desk-note-paste.json"))
        }
    }

    /// Testing: formats parts of a note whose text starts "A Serif" by the
    /// same calls the menu and keys use; the steps in desk-note-format.json.
    func formatTestForTest(to dir: String) {
        guard text.string.hasPrefix("A Serif") else { return }
        var out: [[String: Any]] = []
        func step(_ name: String) {
            out.append(["step": name, "runs": text.richRuns().map(\.dict), "saved": (store?.notes[id]?.style?.rich ?? []).map(\.dict),
                        "text": text.string])
        }
        let ns = { self.text.string as NSString }
        makeKeyAndOrderFront(nil)
        makeFirstResponder(text)
        step("start")
        text.setSelectedRange(ns().range(of: "here"))
        text.format(.deskFont, "mono")
        step("here in Mono (menu with a selection)")
        text.setSelectedRange(ns().range(of: "title"))
        if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: windowNumber,
                                    context: nil, characters: "b", charactersIgnoringModifiers: "b", isARepeat: false, keyCode: 11) {
            _ = text.performKeyEquivalent(with: e)
        }
        step("title bold (Command-B)")
        text.setSelectedRange(ns().range(of: "plain"))
        text.format(.deskSize, "l")
        step("plain Large")
        text.setSelectedRange(NSRange(location: 0, length: 0))
        text.insertText("New ", replacementRange: NSRange(location: 0, length: 0))
        step("typed at the start: runs move along")
        let rpb = NSPasteboard(name: NSPasteboard.Name("desk-test-\(UUID().uuidString)"))
        rpb.clearContents()
        let rich = NSMutableAttributedString(string: "pasted bold and plain", attributes: [.font: NSFont.systemFont(ofSize: 30)])
        rich.addAttribute(.font, value: NSFont.boldSystemFont(ofSize: 30), range: NSRange(location: 7, length: 4))
        if let d = try? rich.data(from: NSRange(location: 0, length: rich.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]) {
            rpb.setData(d, forType: .rtf)
        }
        rpb.setString(rich.string, forType: .string)
        text.setSelectedRange(NSRange(location: (text.string as NSString).length, length: 0))
        text.insertText("\n", replacementRange: text.selectedRange())
        let took = text.pasteSpecial(from: rpb)
        rpb.releaseGlobally()
        step("rich paste took=\(took)")
        text.setSelectedRange(ns().range(of: "Serif"))
        let cpb = NSPasteboard(name: NSPasteboard.Name("desk-test-\(UUID().uuidString)"))
        let copied = text.copyRich(to: cpb)
        out.append(["step": "copy Serif", "copied": copied, "rtf": cpb.data(forType: .rtf)?.count ?? 0, "html": cpb.string(forType: .html)?.contains("Serif") == true,
                    "plain": cpb.string(forType: .string) ?? ""])
        cpb.releaseGlobally()
        text.setSelectedRange(NSRange(location: 0, length: 0))
        if let st = text.textStorage {
            var fonts: [String] = []
            st.enumerateAttribute(.font, in: NSRange(location: 0, length: min(40, st.length))) { v, r, _ in
                fonts.append("\(r.location)+\(r.length) \((v as? NSFont)?.fontName ?? "-")")
            }
            out.append(["fonts": fonts, "tk2": text.textLayoutManager != nil])
        }
        for (i, cl) in text.checkLines().enumerated() {
            if let r = text.boxRect(cl.start) { out.append(["box": i, "x": r.minX, "y": r.minY]) }
        }
        if let j = try? JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys]) {
            try? j.write(to: URL(fileURLWithPath: dir).appendingPathComponent("desk-note-format.json"))
        }
    }

    /// Testing: the colour and holder fold-outs drawn to one picture (desk-note-foldouts.png).
    func drawFoldOutsForTest(to dir: String) {
        let paperColor = NoteColor.color(colorHex)
        let colours = NoteSwatchRow(colors: NoteColor.all.map { (NoteColor.color($0.hex), L($0.name)) }, picked: NoteColor.index(of: colorHex), wheelPicked: false) { _ in }
        let tapes = NoteSwatchRow(colors: NoteLook.tapeChoices.map { (NoteColor.color($0.hex), L($0.name)) }, picked: nil, wheelPicked: style.tape != nil) { _ in }
        let rowH: CGFloat = 26
        let size = NSSize(width: max(colours.frame.width, 220), height: colours.frame.height + tapes.frame.height + CGFloat(NoteStyle.holderKinds.count) * rowH + 30)
        let img = NSImage(size: size, flipped: false) { b in
            NSColor.windowBackgroundColor.setFill(); b.fill()
            var y = b.maxY - colours.frame.height
            for v in [colours] { if let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) { v.cacheDisplay(in: v.bounds, to: rep); rep.draw(in: NSRect(x: 0, y: y, width: v.frame.width, height: v.frame.height)) } }
            y -= 12
            for kind in NoteStyle.holderKinds {
                y -= rowH
                var st = self.style; st.holder = kind
                NoteHolderButton.picture(st, tape: NoteLook.tape(for: st, paper: paperColor), paper: paperColor, seed: NoteLook.seed(self.id))
                    .draw(in: NSRect(x: 12, y: y + 2, width: 46, height: 22))
                (L(Self.holderWords[kind] ?? kind) as NSString).draw(at: NSPoint(x: 66, y: y + 6), withAttributes: [.font: NSFont.menuFont(ofSize: 13), .foregroundColor: NSColor.labelColor])
            }
            y -= tapes.frame.height + 6
            if let rep = tapes.bitmapImageRepForCachingDisplay(in: tapes.bounds) { tapes.cacheDisplay(in: tapes.bounds, to: rep); rep.draw(in: NSRect(x: 0, y: y, width: tapes.frame.width, height: tapes.frame.height)) }
            return true
        }
        if let t = img.tiffRepresentation, let r = NSBitmapImageRep(data: t), let png = r.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("desk-note-foldouts.png"))
        }
    }

    static let holderWords = ["tape": "Washi tape", "stripes": "Stripes", "dots": "Dots", "check": "Checks", "plain": "Plain",
                              "masking": "Masking tape", "corners": "Corners", "pin": "Pin", "none": "None"]

    @objc private func bulletList() { if style.folded { setFolded(false) }; text.toggleList(numbered: false) }
    @objc private func numberList() { if style.folded { setFolded(false) }; text.toggleList(numbered: true) }

    @objc private func toggleChecklist() {
        if style.folded { setFolded(false) }
        makeKeyAndOrderFront(nil)
        text.toggleChecklist()
    }

    @objc private func toggleLook() { setStyle { $0.look = $0.handmade ? nil : "paper" } }

    /// The system colour panel, on its wheel, picking the paper or the tape.
    private func openWheel(_ what: String, _ current: NSColor) {
        wheelFor = what
        let p = NSColorPanel.shared
        p.mode = .wheel
        p.showsAlpha = false
        p.setTarget(nil); p.setAction(nil)
        p.color = current
        p.setTarget(self)
        p.setAction(#selector(wheelChanged(_:)))
        p.level = .floating
        NSApp.activate()
        p.makeKeyAndOrderFront(nil)
        if let o = wheelClose { NotificationCenter.default.removeObserver(o) }
        wheelClose = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: p, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.wheelFor = nil
                if !self.isKeyWindow { self.endPeek() }
            }
        }
    }
    private var wheelClose: NSObjectProtocol?

    @objc private func wheelChanged(_ sender: NSColorPanel) {
        let hex = NoteColor.hex(sender.color)
        if wheelFor == "tape" { setStyle { $0.tape = hex } } else if wheelFor == "paper" { setColor(hex) }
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
        if style.handmade {
            sub("Sticker", Self.stickers, current: style.stickerKind ?? "none", #selector(pickSticker(_:)))
            m.addItem(.separator())
        }
        add(L("Bulleted list"), #selector(bulletList), to: m)
        add(L("Numbered list"), #selector(numberList), to: m)
        m.addItem(.separator())
        sub("Paper", Self.papers, current: style.paperKind, #selector(pickPaper(_:)))
        // With words selected Font and Text size change only them (his ask,
        // 19 Dec: "change some parts of the document font by highlighting
        // before picking font"); with none, the whole note as before.
        let picked = text.selectedRange().length > 0
        sub("Font", Self.fonts, current: picked ? (text.selectionValue(.deskFont, or: style.fontKind) ?? "") : style.fontKind, #selector(pickFont(_:)))
        sub("Text size", Self.sizes, current: picked ? (text.selectionValue(.deskSize, or: style.sizeKind) ?? "") : style.sizeKind, #selector(pickSize(_:)))
        for (word, key, k) in [("Bold", NSAttributedString.Key.deskBold, "b"), ("Italic", .deskItalic, "i"), ("Underline", .deskUnder, "u")] {
            let i = NSMenuItem(title: L(word), action: #selector(pickTrait(_:)), keyEquivalent: k)
            i.keyEquivalentModifierMask = .command
            i.target = self
            i.representedObject = key.rawValue
            i.state = text.formatIsOn(key) ? .on : .off
            m.addItem(i)
        }
        // See-through: a slider, solid at the left, quite clear at the right.
        let see = NSMenuItem()
        see.view = NoteSliderRow(title: L("See-through"), value: style.clearness / NoteStyle.maxClear) { [weak self] v, done in
            guard let self else { return }
            self.style.setClear(v * NoteStyle.maxClear)
            self.paint()
            if done { self.store?.edited(self.id, style: self.style) }
        }
        m.addItem(see)
        add(L("Behind icons"), #selector(toggleBehind), on: behindIcons, to: m)
        m.addItem(.separator())
        add(L("Use as default for new notes"), #selector(useAsDefault), to: m)
        add(L("Also show on the site and phone"), #selector(toggleWeb), on: showWeb, to: m)
        m.addItem(.separator())
        add(L("Delete note"), #selector(deleteNote), to: m)
        if let store {
            let all = NSMenuItem(title: L("All notes"), action: nil, keyEquivalent: "")
            all.submenu = store.allNotesMenu(newNote: { [weak store] in store?.onNewNote?() })
            m.addItem(.separator())
            m.addItem(all)
        }
        m.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    static let stickers = [("none", "None"), ("heart", "Heart"), ("star", "Star"), ("flower", "Flower"), ("smile", "Smiley")]
    static let papers = [("plain", "Plain"), ("lined", "Lined"), ("grid", "Grid")]
    static let fonts = [("rounded", "Rounded"), ("hand", "Handwriting"), ("serif", "Serif"), ("mono", "Mono")]
    static let sizes = [("s", "Small"), ("m", "Medium"), ("l", "Large")]

    @objc private func pickPaper(_ i: NSMenuItem) { setStyle { $0.paper = i.tag == 0 ? nil : Self.papers[i.tag].0 } }
    // A picked font is stored as picked: Handmade's own default is Handwriting.
    @objc private func pickFont(_ i: NSMenuItem) {
        let k = Self.fonts[i.tag].0
        if text.selectedRange().length > 0 { text.format(.deskFont, k == style.fontKind ? nil : k); return }
        setStyle { $0.font = k }
    }
    @objc private func pickTrait(_ i: NSMenuItem) {
        guard let raw = i.representedObject as? String else { return }
        if style.folded { setFolded(false) }
        text.toggleFormat(NSAttributedString.Key(raw))
    }
    @objc private func pickHolder(_ i: NSMenuItem) { setStyle { $0.holder = i.tag == 0 ? nil : NoteStyle.holderKinds[i.tag] } }
    @objc private func pickSticker(_ i: NSMenuItem) { setStyle { $0.sticker = i.tag == 0 ? nil : Self.stickers[i.tag].0 } }
    @objc private func pickSize(_ i: NSMenuItem) {
        let k = Self.sizes[i.tag].0
        if text.selectedRange().length > 0 { text.format(.deskSize, k == style.sizeKind ? nil : k); return }
        setStyle { $0.size = i.tag == 1 ? nil : k }
    }
    @objc private func useAsDefault() { store?.makeDefault(id) }

    @objc private func toggleWeb() {
        showWeb.toggle()
        store?.edited(id, showWeb: showWeb)
    }

    @objc private func deleteNote() { store?.delete(id) }

    /// ✕ puts the note away on this Mac (Delete is in More). Called
    /// directly: performClose on a window with no title bar has no close
    /// button to press and only beeps, which is why ✕ did nothing (18 Dec).
    /// The toast's Undo, or the note's name in Desk's menu, brings it back.
    @objc private func closeNote() {
        Log.write("note: ✕ pressed")
        store?.close(id)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        store?.close(id)
        return false
    }
    func windowDidMove(_ notification: Notification) { store?.edited(id, frame: savedFrame) }
    func windowDidResize(_ notification: Notification) { if !style.folded { fitText() } }
    func windowDidEndLiveResize(_ notification: Notification) {
        if !style.folded { fullHeight = noteFrame.height }
        store?.edited(id, frame: savedFrame)
    }
    func windowDidBecomeKey(_ notification: Notification) { syncControls(animated: true) }
    func windowDidResignKey(_ notification: Notification) {
        syncControls(animated: true)
        // Clicked away from a note brought forward from behind the icons.
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.isKeyWindow else { return }
                self.endPeek()
            }
        }
    }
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
    /// The note's font (NSTextView.font reads the first character's).
    var baseFont: NSFont?
    var paperKind = "plain"
    /// Dark ink on light paper (black ruling); false = white ruling on dark paper.
    var lightPaper = true
    /// Files dropped on the text (Finder's icons): the note keeps them as
    /// chips instead of typing their paths.
    var onFiles: (([URL]) -> Void)?
    /// A picture pasted with no file behind it (a screenshot).
    var onImage: ((NSImage) -> Void)?
    var ink: NSColor = NoteColor.ink
    /// The note's own font and size (what a stretch without its own uses).
    var fontKind = "rounded"
    var sizeKind = "m"
    /// The formatting changed without the text changing (a pick, a key).
    var onRich: (() -> Void)?

    // MARK: formatting
    // Parts of the text can have their own font, size, bold, italic or
    // underline. The text storage keeps them as the desk* keys (what
    // style.rich stores); styleChecks turns them into real fonts.

    static func nominal(_ z: String) -> CGFloat { z == "s" ? 13 : z == "l" ? 18 : 15 }
    private static var fontCache: [String: (NSFont, Bool)] = [:]
    /// A font kind at a size, bold and/or italic; slant = no italic of its
    /// own, so the words lean instead.
    static func makeFont(_ kind: String, _ z: String, bold: Bool = false, italic: Bool = false) -> (font: NSFont, slant: Bool) {
        let key = "\(kind)|\(z)|\(bold)|\(italic)"
        if let c = fontCache[key] { return c }
        let size = nominal(z)
        var font: NSFont
        switch kind {
        case "hand": font = NSFont(name: "Noteworthy-Light", size: size + 1) ?? .systemFont(ofSize: size)
        case "serif":
            let b = NSFont.systemFont(ofSize: size)
            font = b.fontDescriptor.withDesign(.serif).flatMap { NSFont(descriptor: $0, size: size) } ?? b
        case "mono": font = .monospacedSystemFont(ofSize: size - 1, weight: .regular)
        default:
            let b = NSFont.systemFont(ofSize: size)
            font = b.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? b
        }
        var slant = false
        if bold || italic {
            var t = font.fontDescriptor.symbolicTraits
            if bold { t.insert(.bold) }
            if italic { t.insert(.italic) }
            if let f = NSFont(descriptor: font.fontDescriptor.withSymbolicTraits(t), size: font.pointSize) { font = f }
            let fm = NSFontManager.shared
            if bold && !fm.traits(of: font).contains(.boldFontMask) {
                font = kind == "hand" ? (NSFont(name: "Noteworthy-Bold", size: font.pointSize) ?? font) : fm.convert(font, toHaveTrait: .boldFontMask)
            }
            if italic && !fm.traits(of: font).contains(.italicFontMask) {
                let f = fm.convert(font, toHaveTrait: .italicFontMask)
                if fm.traits(of: f).contains(.italicFontMask) { font = f } else { slant = true }
            }
        }
        fontCache[key] = (font, slant)
        return (font, slant)
    }

    /// The real font for a stretch with these attributes.
    private func runFont(_ a: [NSAttributedString.Key: Any]) -> (font: NSFont, slant: Bool)? {
        let f = a[.deskFont] as? String, z = a[.deskSize] as? String
        let b = a[.deskBold] != nil, i = a[.deskItalic] != nil
        guard f != nil || z != nil || b || i else { return nil }
        return Self.makeFont(f ?? fontKind, z ?? sizeKind, bold: b, italic: i)
    }

    /// Puts style.rich on the text (stretches past its end are cut short or
    /// left out: an older copy of Desk or the site may have changed the text).
    func applyRich(_ runs: [RichRun]) {
        guard let storage = textStorage else { return }
        let n = storage.length, ns = string as NSString
        storage.beginEditing()
        for k in NSAttributedString.Key.deskKeys { storage.removeAttribute(k, range: NSRange(location: 0, length: n)) }
        for r in runs {
            let a = min(r.s, n), e = min(r.s + r.l, n)
            guard e > a else { continue }
            let rg = ns.rangeOfComposedCharacterSequences(for: NSRange(location: a, length: e - a))
            if let f = r.f { storage.addAttribute(.deskFont, value: f, range: rg) }
            if let z = r.z { storage.addAttribute(.deskSize, value: z, range: rg) }
            if r.b != nil { storage.addAttribute(.deskBold, value: true, range: rg) }
            if r.i != nil { storage.addAttribute(.deskItalic, value: true, range: rg) }
            if r.u != nil { storage.addAttribute(.deskUnder, value: true, range: rg) }
        }
        storage.endEditing()
    }

    /// The text's formatting as style.rich keeps it.
    func richRuns() -> [RichRun] {
        guard let storage = textStorage else { return [] }
        var out: [RichRun] = []
        storage.enumerateAttributes(in: NSRange(location: 0, length: storage.length)) { a, r, _ in
            let run = RichRun(s: r.location, l: r.length, f: a[.deskFont] as? String, z: a[.deskSize] as? String,
                              b: a[.deskBold] != nil, i: a[.deskItalic] != nil, u: a[.deskUnder] != nil)
            guard run.f != nil || run.z != nil || run.b != nil || run.i != nil || run.u != nil else { return }
            if let last = out.last, last.s + last.l == run.s, last.f == run.f, last.z == run.z, last.b == run.b, last.i == run.i, last.u == run.u {
                out[out.count - 1].l += run.l
            } else {
                out.append(run)
            }
        }
        return out
    }

    /// One value of `key` over the selection (`or` where none is set); nil
    /// when the selection mixes several.
    func selectionValue(_ key: NSAttributedString.Key, or d: String) -> String? {
        guard let storage = textStorage else { return d }
        var seen = Set<String>()
        storage.enumerateAttribute(key, in: selectedRange()) { v, _, _ in seen.insert(v as? String ?? d) }
        return seen.count == 1 ? seen.first : seen.isEmpty ? d : nil
    }

    /// Bold, italic or underline on all of the selection (or for the next
    /// words typed when nothing is selected).
    func formatIsOn(_ key: NSAttributedString.Key) -> Bool {
        let r = selectedRange()
        guard r.length > 0, let storage = textStorage else { return typingAttributes[key] != nil }
        var all = true
        storage.enumerateAttribute(key, in: r) { v, _, stop in if v == nil { all = false; stop.pointee = true } }
        return all
    }

    func toggleFormat(_ key: NSAttributedString.Key) { format(key, formatIsOn(key) ? nil : true) }

    /// Sets (or with nil takes off) one format on the selection, with Undo;
    /// with nothing selected it is for the next words typed.
    func format(_ key: NSAttributedString.Key, _ value: Any?) {
        let r = selectedRange()
        guard r.length > 0, let storage = textStorage else {
            typingAttributes[key] = value
            styleTyping()
            return
        }
        let before = richRuns()
        storage.beginEditing()
        if let value { storage.addAttribute(key, value: value, range: r) } else { storage.removeAttribute(key, range: r) }
        storage.endEditing()
        undoManager?.registerUndo(withTarget: self) { tv in MainActor.assumeIsolated { tv.restoreRich(before) } }
        styleChecks()
        onRich?()
    }

    private func restoreRich(_ runs: [RichRun]) {
        let now = richRuns()
        undoManager?.registerUndo(withTarget: self) { tv in MainActor.assumeIsolated { tv.restoreRich(now) } }
        applyRich(runs)
        styleChecks()
        onRich?()
    }

    /// The next words typed in the font their formatting asks for.
    private func styleTyping() {
        let rf = runFont(typingAttributes)
        if let f = rf?.font ?? baseFont { typingAttributes[.font] = f }
        typingAttributes[.obliqueness] = rf?.slant == true ? 0.18 : nil
        typingAttributes[.underlineStyle] = typingAttributes[.deskUnder] != nil ? NSUnderlineStyle.single.rawValue : nil
    }

    // Command-B, Command-I and Command-U.
    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        if window?.firstResponder === self, e.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command {
            switch e.charactersIgnoringModifiers?.lowercased() {
            case "b": toggleFormat(.deskBold); return true
            case "i": toggleFormat(.deskItalic); return true
            case "u": toggleFormat(.deskUnder); return true
            default: break
            }
        }
        return super.performKeyEquivalent(with: e)
    }

    // MARK: checklists
    // A line starting "[ ] " (open) or "[x] " (ticked) is a checklist item,
    // the same text on Windows and the site. Its marker is drawn as a box
    // (the four characters themselves are clear), a ticked item struck
    // through; a press on the box ticks it.

    /// The checklist items: where each line starts and whether it is ticked.
    func checkLines() -> [(start: Int, on: Bool)] {
        let ns = string as NSString
        var out: [(Int, Bool)] = []
        var i = 0
        while i < ns.length {
            let r = ns.lineRange(for: NSRange(location: i, length: 0))
            if r.length >= 4 {
                let head = ns.substring(with: NSRange(location: r.location, length: 4))
                if head == "[ ] " { out.append((r.location, false)) } else if head == "[x] " || head == "[X] " { out.append((r.location, true)) }
            }
            i = NSMaxRange(r)
        }
        return out
    }

    /// The box of the item whose line starts at `start`, in view coordinates.
    func boxRect(_ start: Int) -> NSRect? {
        guard let lm = layoutManager, let tc = textContainer else { return nil }
        let g = lm.glyphRange(forCharacterRange: NSRange(location: start, length: 3), actualCharacterRange: nil)
        guard g.length > 0 else { return nil }
        var r = lm.boundingRect(forGlyphRange: g, in: tc)
        r.origin.y += textContainerOrigin.y
        // Across: the line's own start (where its first character stands),
        // never the hidden characters' drawn edge, which moves with the font
        // (his screenshot, 19 Dec: boxes at different places).
        let frag = lm.lineFragmentRect(forGlyphAt: g.location, effectiveRange: nil)
        let x = frag.minX + lm.location(forGlyphAt: g.location).x + textContainerOrigin.x
        let side = Self.boxSide(baseFont ?? font)
        // A line made taller by bigger words: the box keeps to the words'
        // baseline, where it sits on an ordinary line, not the line's middle.
        if frag.height > lineHeight + 0.5 {
            let desc = abs((baseFont ?? font)?.descender ?? 3)
            let mid = frag.minY + textContainerOrigin.y + lm.location(forGlyphAt: g.location).y - lineHeight / 2 + desc
            return NSRect(x: x + 1, y: mid - side / 2 + 1, width: side, height: side)
        }
        return NSRect(x: x + 1, y: r.midY - side / 2 + 1, width: side, height: side)
    }
    static func boxSide(_ f: NSFont?) -> CGFloat { min(max(11, (f?.pointSize ?? 14) * 0.85), 15) }
    /// From a line's start to its words: the box and a clear gap after it,
    /// the same on every item whatever the font.
    static func markerWidth(_ f: NSFont?) -> CGFloat { boxSide(f) + 1 + 9 }

    /// Fonts, colours and strike-through (no undo, no save).
    func styleChecks() {
        guard let storage = textStorage else { return }
        let ns = string as NSString
        let all = NSRange(location: 0, length: storage.length)
        let mf = baseFont ?? font ?? .systemFont(ofSize: 14)
        storage.beginEditing()
        for k: NSAttributedString.Key in [.strikethroughStyle, .underlineStyle, .obliqueness, .kern] { storage.removeAttribute(k, range: all) }
        storage.addAttribute(.foregroundColor, value: ink, range: all)
        // Every stretch back in the note's own font each pass unless it was
        // given its own (style.rich), so a typed or pasted marker never keeps
        // another font (his screenshot, 18 Dec), while a word made Serif or
        // bold stays so (his 19 Dec: "change some parts of the document font
        // by highlighting before picking font").
        storage.enumerateAttributes(in: all) { a, r, _ in
            if let rf = runFont(a) {
                storage.addAttribute(.font, value: rf.font, range: r)
                if rf.slant { storage.addAttribute(.obliqueness, value: 0.18, range: r) }
            } else {
                storage.addAttribute(.font, value: mf, range: r)
            }
            if a[.deskUnder] != nil { storage.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: r) }
        }
        // A line with bigger words gets a taller line: on lined or grid
        // paper a whole number of rulings, so the ruling still meets the text.
        let baseSize = Self.nominal(sizeKind)
        var i = 0
        while i < ns.length {
            let pr = ns.paragraphRange(for: NSRange(location: i, length: 0))
            var big: CGFloat = 0
            storage.enumerateAttribute(.deskSize, in: pr) { v, _, _ in if let z = v as? String { big = max(big, Self.nominal(z)) } }
            let para = NSMutableParagraphStyle()
            var lh = lineHeight
            if big > baseSize {
                let want = (big * 1.45).rounded()
                lh = paperKind == "plain" ? max(lineHeight, want) : (want / lineHeight).rounded(.up) * lineHeight
            }
            para.minimumLineHeight = lh
            para.maximumLineHeight = lh
            storage.addAttribute(.paragraphStyle, value: para, range: pr)
            i = NSMaxRange(pr)
        }
        // Every marker ("[ ] " or "[x] ") in the note's own font, taking
        // exactly the box and a gap: the last character's spacing makes up
        // the difference, so the words always start at the same place with
        // room after the box (his 19 Dec: "there is no spacing between the
        // thing and the stuff you write").
        let want = Self.markerWidth(mf)
        for c in checkLines() {
            let marker = NSRange(location: c.start, length: 4)
            storage.addAttribute(.font, value: mf, range: marker)
            storage.removeAttribute(.underlineStyle, range: marker)
            storage.removeAttribute(.obliqueness, range: marker)
            storage.addAttribute(.foregroundColor, value: NSColor.clear, range: marker)
            let has = storage.attributedSubstring(from: marker).size().width
            storage.addAttribute(.kern, value: want - has, range: NSRange(location: c.start + 3, length: 1))
            if c.on {
                let line = ns.lineRange(for: NSRange(location: c.start, length: 0))
                let rest = NSRange(location: c.start + 4, length: max(0, line.length - 4 - (ns.substring(with: line).hasSuffix("\n") ? 1 : 0)))
                storage.addAttributes([.strikethroughStyle: NSUnderlineStyle.single.rawValue, .foregroundColor: ink.withAlphaComponent(0.5)], range: rest)
            }
        }
        storage.endEditing()
        typingAttributes[.foregroundColor] = ink
        typingAttributes[.strikethroughStyle] = nil
        typingAttributes[.kern] = nil
        styleTyping()
        needsDisplay = true
    }

    private func replace(_ r: NSRange, with s: String) {
        guard shouldChangeText(in: r, replacementString: s) else { return }
        textStorage?.replaceCharacters(in: r, with: s)
        didChangeText()
    }

    /// The checklist button: the selected lines become items, or stop being
    /// ones when every one of them already is.
    func toggleChecklist() {
        let ns = string as NSString
        let para = ns.paragraphRange(for: selectedRange())
        let text = ns.substring(with: para)
        var lines = text.components(separatedBy: "\n")
        let trailing = text.hasSuffix("\n")
        if trailing { lines.removeLast() }
        let isItem = { (l: String) in l.hasPrefix("[ ] ") || l.hasPrefix("[x] ") || l.hasPrefix("[X] ") }
        let all = !lines.isEmpty && lines.allSatisfy(isItem)
        let out = lines.map { all ? String($0.dropFirst(4)) : (isItem($0) ? $0 : "[ ] " + $0) }
        let joined = out.joined(separator: "\n") + (trailing ? "\n" : "")
        replace(para, with: joined)
        setSelectedRange(NSRange(location: para.location + (joined as NSString).length - (trailing ? 1 : 0), length: 0))
        window?.makeFirstResponder(self)
    }

    /// The item whose marker holds `loc` (start < loc < start + 4), or whose
    /// marker ends at it when `atEnd`.
    private func marker(around loc: Int, atEnd: Bool) -> Int? {
        for c in checkLines() where loc > c.start && (loc < c.start + 4 || (atEnd && loc == c.start + 4)) { return c.start }
        return nil
    }

    // Backspace right after a box (or inside its marker) takes the whole
    // marker away, never one of its characters (his ask, 18 Dec: "it should
    // delete the whole [] thing. Not just one part of it").
    override func deleteBackward(_ sender: Any?) {
        let sel = selectedRange()
        if sel.length == 0, let start = marker(around: sel.location, atEnd: true) {
            replace(NSRange(location: start, length: 4), with: "")
            setSelectedRange(NSRange(location: start, length: 0))
            return
        }
        super.deleteBackward(sender)
    }
    // Forward delete at a line's start removes its marker the same way.
    override func deleteForward(_ sender: Any?) {
        let sel = selectedRange()
        if sel.length == 0, checkLines().contains(where: { $0.start == sel.location }) {
            replace(NSRange(location: sel.location, length: 4), with: "")
            return
        }
        super.deleteForward(sender)
    }
    // The caret never stands inside a marker: it goes after the box.
    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        var out = ranges
        if ranges.count == 1, let r = ranges.first?.rangeValue, r.length == 0, let start = marker(around: r.location, atEnd: false) {
            out = [NSValue(range: NSRange(location: start + 4, length: 0))]
        }
        super.setSelectedRanges(out, affinity: affinity, stillSelecting: stillSelecting)
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        for c in checkLines() {
            if let r = boxRect(c.start), r.insetBy(dx: -3, dy: -3).contains(p) {
                replace(NSRange(location: c.start + 1, length: 1), with: c.on ? " " : "x")
                return
            }
        }
        super.mouseDown(with: event)
    }

    /// A list line's start: its indent and marker ("[ ] ", "[x] ", "\u{2022} "
    /// or "3. "), and the marker the next line gets.
    static func listPrefix(_ line: String) -> (prefix: String, next: String)? {
        if line.hasPrefix("[ ] ") || line.hasPrefix("[x] ") || line.hasPrefix("[X] ") { return (String(line.prefix(4)), "[ ] ") }
        let indent = String(line.prefix { $0 == " " })
        let rest = line.dropFirst(indent.count)
        if rest.hasPrefix("\u{2022} ") { return (indent + "\u{2022} ", indent + "\u{2022} ") }
        let digits = rest.prefix { $0.isASCII && $0.isNumber }
        if !digits.isEmpty, digits.count <= 3, rest.dropFirst(digits.count).hasPrefix(". "), let n = Int(digits) {
            return (indent + digits + ". ", indent + String(n + 1) + ". ")
        }
        return nil
    }

    private func currentLine() -> (range: NSRange, text: String) {
        let ns = string as NSString
        let line = ns.lineRange(for: NSRange(location: selectedRange().location, length: 0))
        return (line, ns.substring(with: line).trimmingCharacters(in: .newlines))
    }

    /// Enter on a list item (checklist, bullet or number) starts the next
    /// one; on an empty item it ends the list.
    override func insertNewline(_ sender: Any?) {
        let (line, text) = currentLine()
        if selectedRange().length == 0, let p = Self.listPrefix(text) {
            if (text as NSString).length <= (p.prefix as NSString).length {
                replace(NSRange(location: line.location, length: (text as NSString).length), with: "")
                return
            }
            super.insertNewline(sender)
            insertText(p.next, replacementRange: selectedRange())
            return
        }
        super.insertNewline(sender)
    }

    /// Tab and Shift-Tab move a bullet or numbered item a level in or out.
    override func insertTab(_ sender: Any?) {
        let (line, text) = currentLine()
        if let p = Self.listPrefix(text), !p.prefix.hasPrefix("[") {
            replace(NSRange(location: line.location, length: 0), with: "    ")
            return
        }
        super.insertTab(sender)
    }
    override func insertBacktab(_ sender: Any?) {
        let (line, text) = currentLine()
        if let p = Self.listPrefix(text), !p.prefix.hasPrefix("[") {
            let n = min(4, text.prefix { $0 == " " }.count)
            if n > 0 { replace(NSRange(location: line.location, length: n), with: "") }
            return
        }
        super.insertBacktab(sender)
    }

    /// More's Bulleted list / Numbered list: the selected lines become items,
    /// or plain lines again when all of them already are.
    func toggleList(numbered: Bool) {
        let ns = string as NSString
        let para = ns.paragraphRange(for: selectedRange())
        let text = ns.substring(with: para)
        var lines = text.components(separatedBy: "\n")
        let trailing = text.hasSuffix("\n")
        if trailing { lines.removeLast() }
        func kind(_ l: String) -> String? {
            guard let p = Self.listPrefix(l) else { return nil }
            return p.prefix.hasPrefix("[") ? "check" : p.prefix.contains("\u{2022}") ? "bullet" : "number"
        }
        let want = numbered ? "number" : "bullet"
        let all = !lines.isEmpty && lines.allSatisfy { kind($0) == want }
        var n = 0
        let out = lines.map { l -> String in
            let body = Self.listPrefix(l).map { String(l.dropFirst($0.prefix.count)) } ?? l
            if all { return body }
            n += 1
            return (numbered ? "\(n). " : "\u{2022} ") + body
        }
        let joined = out.joined(separator: "\n") + (trailing ? "\n" : "")
        replace(para, with: joined)
        window?.makeFirstResponder(self)
    }

    // MARK: paste and copy

    /// A pasted checklist keeps its items and ticks: Apple Notes and the
    /// site's to-do list copy "- [ ] " / "- [x] " lines, other apps a box
    /// mark (the site's parseTodoChecklist reads the same). Lines without a
    /// mark stay as they are. nil = nothing to change.
    static func checklist(fromPaste text: String) -> String? {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n")
        let bracket = try! NSRegularExpression(pattern: "^\\s*(?:[-*+\u{2022}]\\s*)?\\[([ xX\u{2713}\u{2714}]?)\\]\\s*(.*)$")
        let mark = try! NSRegularExpression(pattern: "^\\s*([\u{2610}\u{2611}\u{2612}\u{25A1}\u{25FB}\u{2B1C}\u{2705}\u{2713}\u{2714}])\\s*(.*)$")
        let bullet = try! NSRegularExpression(pattern: "^([ \\t]*)[-*+\u{2022}\u{25E6}\u{25AA}\u{2023}\u{2043}]\\s+(.*)$")
        let open: Set<String> = ["\u{2610}", "\u{25A1}", "\u{25FB}", "\u{2B1C}"]
        var any = false
        let out = lines.map { line -> String in
            let ns = line as NSString
            let full = NSRange(location: 0, length: ns.length)
            if let m = bracket.firstMatch(in: line, range: full) {
                any = true
                let done = !ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces).isEmpty
                return (done ? "[x] " : "[ ] ") + ns.substring(with: m.range(at: 2))
            }
            if let m = mark.firstMatch(in: line, range: full) {
                any = true
                return (open.contains(ns.substring(with: m.range(at: 1))) ? "[ ] " : "[x] ") + ns.substring(with: m.range(at: 2))
            }
            // A bullet from Markdown, Notes or the site stays a bullet; each
            // two spaces (or a tab) of indent is one level of four.
            if let m = bullet.firstMatch(in: line, range: full) {
                any = true
                let lead = ns.substring(with: m.range(at: 1)).replacingOccurrences(of: "\t", with: "  ")
                return String(repeating: "    ", count: min(4, lead.count / 2)) + "\u{2022} " + ns.substring(with: m.range(at: 2))
            }
            return line
        }
        return any ? out.joined(separator: "\n") : nil
    }

    /// Pastes from a pasteboard, a checklist as items (also used by the test).
    func pasteChecklist(from pb: NSPasteboard) -> Bool {
        guard let s = pb.string(forType: .string), let list = Self.checklist(fromPaste: s) else { return false }
        insertText(list, replacementRange: selectedRange())
        return true
    }

    override func paste(_ sender: Any?) {
        if !pasteSpecial(from: .general) { super.paste(sender) }
    }

    /// Files copied in Finder become chips, as when dropped; a picture with
    /// no text (a screenshot) is kept by Desk and attached; a checklist or
    /// list keeps its items. false = an ordinary paste.
    func pasteSpecial(from pb: NSPasteboard) -> Bool {
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty, let onFiles {
            onFiles(urls); return true
        }
        if pb.string(forType: .string) == nil, let onImage, let img = NSImage(pasteboard: pb) { onImage(img); return true }
        return pasteChecklist(from: pb) || pasteRich(from: pb)
    }

    /// Text copied from Notes, a web page or a document keeps its bold,
    /// italic and underline; its fonts and sizes become the note's.
    /// false = nothing formatted, an ordinary paste.
    func pasteRich(from pb: NSPasteboard) -> Bool {
        guard let types = pb.types, types.contains(.rtf) || types.contains(.rtfd) || types.contains(.html),
              let src = pb.readObjects(forClasses: [NSAttributedString.self])?.first as? NSAttributedString, src.length > 0,
              let storage = textStorage else { return false }
        let plain = src.string.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        guard (plain as NSString).length == src.length else { return false }
        var base = typingAttributes
        for k: NSAttributedString.Key in [.deskBold, .deskItalic, .deskUnder] { base[k] = nil }
        let out = NSMutableAttributedString(string: plain, attributes: base)
        var any = false
        let fm = NSFontManager.shared
        src.enumerateAttributes(in: NSRange(location: 0, length: src.length)) { a, r, _ in
            if let f = a[.font] as? NSFont {
                let t = fm.traits(of: f)
                if t.contains(.boldFontMask) { out.addAttribute(.deskBold, value: true, range: r); any = true }
                if t.contains(.italicFontMask) { out.addAttribute(.deskItalic, value: true, range: r); any = true }
            }
            if let u = a[.underlineStyle] as? Int, u != 0 { out.addAttribute(.deskUnder, value: true, range: r); any = true }
        }
        guard any else { return false }
        let sel = selectedRange()
        guard shouldChangeText(in: sel, replacementString: plain) else { return true }
        storage.replaceCharacters(in: sel, with: out)
        didChangeText()
        setSelectedRange(NSRange(location: sel.location + out.length, length: 0))
        return true
    }

    /// A selection with formatting also goes out as RTF and HTML, so other
    /// apps keep its fonts, bold, italic and underline.
    func copyRich(to pb: NSPasteboard) -> Bool {
        let r = selectedRange()
        guard r.length > 0, let storage = textStorage else { return false }
        var has = false
        storage.enumerateAttributes(in: r) { a, _, stop in
            if NSAttributedString.Key.deskKeys.contains(where: { a[$0] != nil }) { has = true; stop.pointee = true }
        }
        guard has else { return false }
        let part = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: r))
        let whole = NSRange(location: 0, length: part.length)
        for k: NSAttributedString.Key in [.foregroundColor, .kern, .paragraphStyle, .strikethroughStyle] + NSAttributedString.Key.deskKeys {
            part.removeAttribute(k, range: whole)
        }
        pb.clearContents()
        pb.setString(part.string, forType: .string)
        if let d = try? part.data(from: whole, documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]) { pb.setData(d, forType: .rtf) }
        if let d = try? part.data(from: whole, documentAttributes: [.documentType: NSAttributedString.DocumentType.html]) { pb.setData(d, forType: .html) }
        return true
    }

    /// The copy of a selection with checklist items, as other apps read a
    /// checklist: "- [ ] " lines (Apple Notes, the site's to-do list) and an
    /// HTML list with checkboxes.
    static func checklistCopy(_ text: String) -> (plain: String, html: String)? {
        let lines = text.components(separatedBy: "\n")
        guard lines.contains(where: { l in listPrefix(l) != nil }) else { return nil }
        func esc(_ s: String) -> String { s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;") }
        var plain: [String] = [], html = ""
        var inList = false
        for l in lines {
            let item = l.hasPrefix("[ ] ") || l.hasPrefix("[x] ") || l.hasPrefix("[X] ")
            if item {
                let on = !l.hasPrefix("[ ] ")
                let rest = String(l.dropFirst(4))
                plain.append((on ? "- [x] " : "- [ ] ") + rest)
                if !inList { html += "<ul style=\"list-style:none;padding-left:0\">"; inList = true }
                html += "<li><input type=\"checkbox\"\(on ? " checked" : "") disabled> \(esc(rest))</li>"
            } else if let p = listPrefix(l), p.prefix.contains("\u{2022}") {
                // A bullet: "- " for Markdown and Notes, two spaces a level.
                let indent = String(l.prefix { $0 == " " })
                let rest = String(l.dropFirst(p.prefix.count))
                plain.append(String(repeating: "  ", count: indent.count / 4) + "- " + rest)
                if !inList { html += "<ul>"; inList = true }
                html += "<li style=\"margin-left:\(indent.count / 4 * 20)px\">\(esc(rest))</li>"
            } else {
                plain.append(l)
                if inList { html += "</ul>"; inList = false }
                html += "<p>\(esc(l))</p>"
            }
        }
        if inList { html += "</ul>" }
        return (plain.joined(separator: "\n"), html)
    }

    func copyChecklist(to pb: NSPasteboard) -> Bool {
        let r = selectedRange()
        guard r.length > 0, let c = Self.checklistCopy((string as NSString).substring(with: r)) else { return false }
        pb.clearContents()
        pb.setString(c.plain, forType: .string)
        pb.setString(c.html, forType: .html)
        return true
    }

    override func copy(_ sender: Any?) {
        if !copyChecklist(to: .general) && !copyRich(to: .general) { super.copy(sender) }
    }

    override func cut(_ sender: Any?) {
        if copyChecklist(to: .general) || copyRich(to: .general) { insertText("", replacementRange: selectedRange()) } else { super.cut(sender) }
    }

    /// "[] " or "- [ ] " typed at a line's start begins an item.
    override func didChangeText() {
        let ns = string as NSString
        let sel = selectedRange()
        if sel.length == 0, sel.location > 0 {
            let line = ns.lineRange(for: NSRange(location: sel.location - 1, length: 0))
            let upTo = ns.substring(with: NSRange(location: line.location, length: sel.location - line.location))
            for start in ["[] ", "- [ ] ", "- [] ", "* [ ] "] where upTo == start {
                super.didChangeText()
                replace(NSRange(location: line.location, length: (start as NSString).length), with: "[ ] ")
                return
            }
            // "- " or "* " (after any indent) starts a bullet.
            let indent = String(upTo.prefix { $0 == " " })
            if upTo == indent + "- " || upTo == indent + "* " {
                super.didChangeText()
                replace(NSRange(location: line.location + indent.count, length: 2), with: "\u{2022} ")
                return
            }
        }
        super.didChangeText()
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty, let onFiles {
            onFiles(urls)
            return true
        }
        return super.performDragOperation(sender)
    }

    override func drawBackground(in rect: NSRect) {
        drawChecks(in: rect)
        guard paperKind != "plain" else { return }
        // Inside a tilted note the dirty rect can reach past what shows.
        let vis = visibleRect
        guard vis.width > 0 else { return }
        NSBezierPath(rect: vis).addClip()
        let top = textContainerInset.height
        let ink = (lightPaper ? NSColor.black : NSColor.white).withAlphaComponent(paperKind == "lined" ? 0.11 : 0.08)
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

extension NoteTextView {
    /// The boxes of the checklist items, under their (clear) markers.
    func drawChecks(in rect: NSRect) {
        for c in checkLines() {
            guard let r = boxRect(c.start), r.intersects(rect) else { continue }
            let box = NSBezierPath(roundedRect: r, xRadius: 2.5, yRadius: 2.5)
            box.lineWidth = 1.3
            ink.withAlphaComponent(c.on ? 0.5 : 0.7).setStroke()
            box.stroke()
            if c.on {
                let t = NSBezierPath()
                // Flipped view: y grows downward.
                t.move(to: NSPoint(x: r.minX + r.width * 0.22, y: r.minY + r.height * 0.52))
                t.line(to: NSPoint(x: r.minX + r.width * 0.43, y: r.minY + r.height * 0.74))
                t.line(to: NSPoint(x: r.minX + r.width * 0.8, y: r.minY + r.height * 0.28))
                t.lineWidth = 1.6
                t.lineCapStyle = .round
                t.lineJoinStyle = .round
                t.stroke()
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
    /// The tape colours offered in the holder's fold-out (names are the papers').
    static let tapeChoices: [(hex: String, name: String)] = [
        ("#F59AB5", "Pink"), ("#8FD3C1", "Green"), ("#F6CF5F", "Yellow"),
        ("#8FB5EE", "Blue"), ("#C3A6EE", "Purple"), ("#B9B2A5", "Grey"),
    ]
    /// Masking tape's own colour when none was picked.
    static let maskingHex = "#E6D8B5"
    /// The holder's colour: the picked one, else masking's own, else the one that suits the paper.
    static func tape(for st: NoteStyle, paper: NSColor) -> NSColor {
        if let t = st.tape { return NoteColor.color(t) }
        return st.holderKind == "masking" ? NoteColor.color(maskingHex) : tapeColor(paper)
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

/// Handmade's holder (a kind of tape or a push pin) and sticker, drawn over
/// the paper in its tilt. Takes no clicks.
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
        if !style.folded { NoteHolderArt.draw(style, in: r, tape: NoteLook.tape(for: style, paper: paper), seed: seed) }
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
}

/// The holders, our own vectors (the same kinds on Windows and the site):
/// washi tape with its pattern from the note's id, striped, dotted, checked
/// or plain washi, a short masking strip, two corner pieces, a push pin.
@MainActor
enum NoteHolderArt {
    /// Draws the holder for a paper whose rectangle is `r` (not flipped).
    static func draw(_ style: NoteStyle, in r: NSRect, tape: NSColor, seed: UInt32) {
        let angle = NoteLook.tapeTilt(seed)
        switch style.holderKind {
        case "pin": drawPin(NSPoint(x: r.midX, y: r.maxY - 9), color: style.tape == nil ? nil : tape)
        case "none": break
        case "masking":
            strip(center: NSPoint(x: r.midX, y: r.maxY - 1), w: min(56, r.width * 0.32), h: 17, angle: angle, color: tape, alpha: 0.86, pattern: 9)
        case "corners":
            let w = min(54, r.width * 0.3)
            strip(center: NSPoint(x: r.minX + 9, y: r.maxY - 9), w: w, h: 16, angle: 42, color: tape, alpha: 0.62, pattern: pattern(style, seed))
            strip(center: NSPoint(x: r.maxX - 9, y: r.maxY - 9), w: w, h: 16, angle: -42, color: tape, alpha: 0.62, pattern: pattern(style, seed))
        default:
            strip(center: NSPoint(x: r.midX, y: r.maxY - 1), w: min(78, r.width * 0.42), h: 19, angle: angle, color: tape, alpha: 0.62, pattern: pattern(style, seed))
        }
    }

    /// 0 stripes, 1 dots, 2 checks, -1 none (plain).
    static func pattern(_ st: NoteStyle, _ seed: UInt32) -> Int {
        switch st.holderKind {
        case "stripes": return 0
        case "dots": return 1
        case "check": return 2
        case "plain": return -1
        default: return NoteLook.tapePattern(seed)
        }
    }

    /// A strip of translucent tape, its two ends torn. Pattern 9: masking
    /// paper (a few faint fibres instead of a print).
    static func strip(center: NSPoint, w: CGFloat, h: CGFloat, angle: CGFloat, color: NSColor, alpha: CGFloat, pattern: Int) {
        NSGraphicsContext.saveGraphicsState()
        let t = NSAffineTransform()
        t.translateX(by: center.x, yBy: center.y)
        t.rotate(byDegrees: angle)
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
        NSGraphicsContext.saveGraphicsState()
        let sh = NSShadow()
        sh.shadowColor = NSColor.black.withAlphaComponent(0.12)
        sh.shadowBlurRadius = 1.5
        sh.shadowOffset = NSSize(width: 0, height: -0.5)
        sh.set()
        color.withAlphaComponent(alpha).setFill()
        body.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGraphicsContext.saveGraphicsState()
        body.addClip()
        let ink = NSColor.white.withAlphaComponent(0.55)
        switch pattern {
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
        case 2: // gingham checks
            NSColor.white.withAlphaComponent(0.32).setFill()
            var x = -w / 2
            while x < w / 2 { NSRect(x: x, y: -h / 2, width: 3.5, height: h).fill(); x += 7 }
            var y = -h / 2
            while y < h / 2 { NSRect(x: -w / 2, y: y, width: w, height: 3.5).fill(); y += 7 }
        case 9: // masking paper: faint fibres along the strip
            NSColor.black.withAlphaComponent(0.06).setFill()
            var y = -h / 2 + 2.5
            var k = 0
            while y < h / 2 {
                NSRect(x: -w / 2 + CGFloat(k % 3) * 4, y: y, width: w * 0.7, height: 0.6).fill()
                y += 3.2; k += 1
            }
        default: break
        }
        NSGraphicsContext.restoreGraphicsState()
        NSGraphicsContext.restoreGraphicsState()
    }

    /// A small drawn push pin: a round glossy head with its shadow.
    static func drawPin(_ c: NSPoint, color: NSColor? = nil) {
        let red = color ?? NSColor(srgbRed: 0.88, green: 0.30, blue: 0.33, alpha: 1)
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
    var onFiles: (([URL]) -> Void)? { didSet { registerForDraggedTypes([.fileURL]) } }
    private var area: NSTrackingArea?

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { onFiles == nil ? [] : .link }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
              !urls.isEmpty, let onFiles else { return false }
        onFiles(urls)
        return true
    }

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
    // Desk is never the active app: without this the first click on a
    // note only made it key and the button never heard it (18 Dec).
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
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

/// A round colour mark: one colour, or (wheel) the hue wheel that opens the
/// system colour panel. Ringed when it is the one picked.
@MainActor
enum NoteSwatchArt {
    static func draw(in b: NSRect, fill: NSColor?, picked: Bool, ink: NSColor) {
        let r = b.insetBy(dx: 2.5, dy: 2.5)
        let p = NSBezierPath(ovalIn: r)
        if let fill {
            fill.setFill()
            p.fill()
        } else {
            // The colour wheel: twelve hue wedges, white toward the middle.
            let c = NSPoint(x: r.midX, y: r.midY), rad = r.width / 2
            for i in 0..<12 {
                let w = NSBezierPath()
                w.move(to: c)
                w.appendArc(withCenter: c, radius: rad, startAngle: CGFloat(i) * 30 - 1, endAngle: CGFloat(i + 1) * 30 + 0.5)
                w.close()
                NSColor(calibratedHue: CGFloat(i) / 12, saturation: 0.75, brightness: 1, alpha: 1).setFill()
                w.fill()
            }
            let g = NSGradient(colors: [NSColor.white.withAlphaComponent(0.9), NSColor.white.withAlphaComponent(0)])
            g?.draw(in: p, relativeCenterPosition: .zero)
        }
        NSColor.black.withAlphaComponent(0.28).setStroke()
        p.lineWidth = 0.75
        p.stroke()
        if picked {
            let ring = NSBezierPath(ovalIn: b.insetBy(dx: 0.5, dy: 0.5))
            ink.withAlphaComponent(0.7).setStroke()
            ring.lineWidth = 1
            ring.stroke()
        }
    }
}

/// The colour button on the strip: the note's own colour; it folds out the others.
@MainActor
final class NoteSwatchButton: NSButton {
    var fill: NSColor = .yellow { didSet { needsDisplay = true } }
    var ink: NSColor = NoteColor.ink { didSet { needsDisplay = true } }

    init(target: AnyObject, action: Selector) {
        super.init(frame: NSRect(x: 0, y: 0, width: 16, height: 16))
        self.target = target
        self.action = action
        isBordered = false
        title = ""
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 16).isActive = true
        heightAnchor.constraint(equalToConstant: 16).isActive = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override var mouseDownCanMoveWindow: Bool { false }
    // Desk is never the active app: without this the first click on a
    // note only made it key and the button never heard it (18 Dec).
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        // A ring of colours round the note's own colour (his note, 18 Dec: a
        // dot in the paper's own colour did not read as a colour button).
        let o = bounds.insetBy(dx: 1, dy: 1)
        let c = NSPoint(x: o.midX, y: o.midY), rad = o.width / 2
        for i in 0..<12 {
            let w = NSBezierPath()
            w.move(to: c)
            w.appendArc(withCenter: c, radius: rad, startAngle: CGFloat(90 - i * 30) + 0.8, endAngle: CGFloat(90 - (i + 1) * 30) - 0.8, clockwise: true)
            w.close()
            NSColor(hue: CGFloat(i) / 12, saturation: 0.7, brightness: 0.95, alpha: 1).setFill()
            w.fill()
        }
        let p = NSBezierPath(ovalIn: o.insetBy(dx: 3.2, dy: 3.2))
        fill.setFill()
        p.fill()
        ink.withAlphaComponent(0.45).setStroke()
        p.lineWidth = 0.8
        p.stroke()
    }
}

/// The Handmade switch: a small sheet of paper, tilted with a strip of tape
/// across its top when the note is Handmade, square and flat when it is the
/// standard look. A press switches between the two.
@MainActor
final class NoteLookButton: NSButton {
    var on = false { didSet { needsDisplay = true; setAccessibilityValue(on ? "1" : "0") } }
    var ink: NSColor = NoteColor.ink { didSet { needsDisplay = true } }

    init(target: AnyObject, action: Selector) {
        super.init(frame: NSRect(x: 0, y: 0, width: 18, height: 16))
        self.target = target
        self.action = action
        isBordered = false
        title = ""
        setAccessibilityRole(.checkBox)
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 18).isActive = true
        heightAnchor.constraint(equalToConstant: 16).isActive = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override var mouseDownCanMoveWindow: Bool { false }
    // Desk is never the active app: without this the first click on a
    // note only made it key and the button never heard it (18 Dec).
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        NSGraphicsContext.saveGraphicsState()
        let t = NSAffineTransform()
        t.translateX(by: bounds.midX, yBy: bounds.midY - 0.5)
        if on { t.rotate(byDegrees: -9) }
        t.concat()
        let sheet = NSBezierPath(roundedRect: NSRect(x: -5, y: -5.5, width: 10, height: 10.5), xRadius: on ? 0.3 : 2, yRadius: on ? 0.3 : 2)
        sheet.lineWidth = 1.2
        sheet.lineJoinStyle = .round
        ink.withAlphaComponent(0.6).setStroke()
        sheet.stroke()
        if on {
            // The tape: a short band over the top edge, a little askew.
            let tape = NSBezierPath(rect: NSRect(x: -3.2, y: 3.4, width: 6.4, height: 3.2))
            let tt = NSAffineTransform(); tt.rotate(byDegrees: 14)
            tape.transform(using: tt as AffineTransform)
            ink.withAlphaComponent(0.6).setFill()
            tape.fill()
        }
        NSGraphicsContext.restoreGraphicsState()
    }
}

/// The holder button (Handmade only): a drawing of the note's holder; it
/// folds out the other holders and the tape's colours.
@MainActor
final class NoteHolderButton: NSButton {
    var style = NoteStyle() { didSet { needsDisplay = true } }
    var tape: NSColor = .systemPink { didSet { needsDisplay = true } }
    var ink: NSColor = NoteColor.ink { didSet { needsDisplay = true } }
    var seed: UInt32 = 0

    init(target: AnyObject, action: Selector) {
        super.init(frame: NSRect(x: 0, y: 0, width: 22, height: 16))
        self.target = target
        self.action = action
        isBordered = false
        title = ""
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 22).isActive = true
        heightAnchor.constraint(equalToConstant: 16).isActive = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override var mouseDownCanMoveWindow: Bool { false }
    // Desk is never the active app: without this the first click on a
    // note only made it key and the button never heard it (18 Dec).
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        if style.holderKind == "none" {
            // No holder: a small crossed-out circle in the ink.
            let r = NSRect(x: bounds.midX - 5, y: bounds.midY - 5, width: 10, height: 10)
            let p = NSBezierPath(ovalIn: r)
            p.move(to: NSPoint(x: r.minX + 1.5, y: r.minY + 1.5)); p.line(to: NSPoint(x: r.maxX - 1.5, y: r.maxY - 1.5))
            p.lineWidth = 1.2
            ink.withAlphaComponent(0.6).setStroke()
            p.stroke()
            return
        }
        Self.drawSmall(style, tape: tape, seed: seed, in: bounds, paper: nil)
    }

    /// The holder at a small scale, its paper's top edge across `b`.
    static func drawSmall(_ st: NoteStyle, tape: NSColor, seed: UInt32, in b: NSRect, paper: NSColor?) {
        NSGraphicsContext.saveGraphicsState()
        let k: CGFloat = st.holderKind == "pin" ? 0.75 : 0.36
        let t = NSAffineTransform()
        t.translateX(by: b.midX, yBy: b.midY - (st.holderKind == "pin" ? 0 : 3))
        t.scale(by: k)
        t.concat()
        // A paper as wide as the picture whose top edge passes the middle.
        let w = b.width / k
        let r = NSRect(x: -w / 2, y: st.holderKind == "pin" ? -60 + 9 : -60 + 6, width: w, height: 60)
        if let paper {
            paper.setFill()
            NSBezierPath(rect: r).fill()
        }
        NoteHolderArt.draw(st, in: r, tape: tape, seed: seed)
        NSGraphicsContext.restoreGraphicsState()
    }

    /// A menu picture of one holder on a strip of the note's paper.
    static func picture(_ st: NoteStyle, tape: NSColor, paper: NSColor, seed: UInt32) -> NSImage {
        NSImage(size: NSSize(width: 46, height: 22), flipped: false) { b in
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(rect: b.insetBy(dx: 1, dy: 1)).addClip()
            drawSmall(st, tape: tape, seed: seed, in: b, paper: paper)
            NSGraphicsContext.restoreGraphicsState()
            NSColor.black.withAlphaComponent(0.15).setStroke()
            NSBezierPath(rect: b.insetBy(dx: 1.5, dy: 1.5)).stroke()
            return true
        }
    }
}

/// A fold-out's row of colours: each a round mark, the colour wheel last.
/// A pick closes the fold-out.
@MainActor
final class NoteSwatchRow: NSView {
    weak var menu2: NSMenu?
    private let colors: [(NSColor, String)]
    private let picked: Int?
    private let wheelPicked: Bool
    private let onPick: (Int?) -> Void
    private var hot: Int? { didSet { needsDisplay = true } }
    private static let size: CGFloat = 22, gap: CGFloat = 6, inset: CGFloat = 12

    init(colors: [(NSColor, String)], picked: Int?, wheelPicked: Bool, onPick: @escaping (Int?) -> Void) {
        self.colors = colors
        self.picked = picked
        self.wheelPicked = wheelPicked
        self.onPick = onPick
        let n = CGFloat(colors.count + 1)
        super.init(frame: NSRect(x: 0, y: 0, width: Self.inset * 2 + n * Self.size + (n - 1) * Self.gap, height: Self.size + 12))
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        setAccessibilityRole(.group)
        for (i, c) in colors.enumerated() { addAccessibilityChild(i, c.1) }
        addAccessibilityChild(colors.count, L("Colour wheel"))
    }
    required init?(coder: NSCoder) { fatalError() }

    private func addAccessibilityChild(_ i: Int, _ label: String) {
        let e = NSAccessibilityElement.element(withRole: .button, frame: .zero, label: label, parent: self) as? NSAccessibilityElement
        e?.setAccessibilityFrameInParentSpace(rect(i))
        if let e { setAccessibilityChildren((accessibilityChildren() ?? []) + [e]) }
    }

    private func rect(_ i: Int) -> NSRect {
        NSRect(x: Self.inset + CGFloat(i) * (Self.size + Self.gap), y: 6, width: Self.size, height: Self.size)
    }
    private func index(at p: NSPoint) -> Int? { (0...colors.count).first { rect($0).insetBy(dx: -3, dy: -4).contains(p) } }

    override func draw(_ dirtyRect: NSRect) {
        for i in 0...colors.count {
            let r = rect(i)
            if hot == i {
                NSColor.selectedContentBackgroundColor.withAlphaComponent(0.18).setFill()
                NSBezierPath(roundedRect: r.insetBy(dx: -3, dy: -3), xRadius: 6, yRadius: 6).fill()
            }
            NoteSwatchArt.draw(in: r, fill: i < colors.count ? colors[i].0 : nil,
                               picked: i < colors.count ? i == picked : wheelPicked, ink: NSColor.labelColor)
        }
    }
    override func mouseMoved(with event: NSEvent) { hot = index(at: convert(event.locationInWindow, from: nil)) }
    override func mouseExited(with event: NSEvent) { hot = nil }
    override func mouseUp(with event: NSEvent) {
        guard let i = index(at: convert(event.locationInWindow, from: nil)) else { return }
        menu2?.cancelTracking()
        let pick = onPick
        DispatchQueue.main.async { pick(i < self.colors.count ? i : nil) }
    }
}

/// A fold-out row with a word and a slider (See-through: solid at the left,
/// quite clear at the right). Changes show at once and save on release.
@MainActor
final class NoteSliderRow: NSView {
    private let slider = NSSlider()
    private let onChange: (Double, Bool) -> Void

    init(title: String, value: Double, onChange: @escaping (Double, Bool) -> Void) {
        self.onChange = onChange
        super.init(frame: NSRect(x: 0, y: 0, width: 230, height: 50))
        let label = NSTextField(labelWithString: title)
        label.font = .menuFont(ofSize: 0)
        label.frame = NSRect(x: 20, y: 28, width: 200, height: 17)
        slider.minValue = 0
        slider.maxValue = 1
        slider.doubleValue = value
        slider.isContinuous = true
        slider.controlSize = .small
        slider.target = self
        slider.action = #selector(moved(_:))
        slider.setAccessibilityLabel(title)
        slider.frame = NSRect(x: 18, y: 6, width: 196, height: 20)
        addSubview(label)
        addSubview(slider)
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func moved(_ s: NSSlider) {
        let up = NSApp.currentEvent?.type == .leftMouseUp
        onChange(s.doubleValue, up)
    }
}

/// A file dropped on a note: its icon and name. A click opens it (on the
/// computer it was dropped on; elsewhere the name shows greyed and does
/// nothing); ✕ on hover takes it off the note (the file stays where it is).
@MainActor
final class NoteFileChip: NSView {
    private let file: NoteFile
    private let here: URL?
    private let onOpen: () -> Void
    private let onRemove: () -> Void
    private var x: NoteBarButton!
    private let name = NSTextField(labelWithString: "")
    private let icon = NSImageView()

    static let pictureTypes: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "gif", "webp", "tiff", "tif", "bmp"]
    private let thumb = NSImageView()

    init(file: NoteFile, url: URL?, ink: NSColor, onOpen: @escaping () -> Void, onRemove: @escaping () -> Void) {
        self.file = file
        self.here = url
        self.onOpen = onOpen
        self.onRemove = onRemove
        super.init(frame: .zero)
        // A picture on this Mac shows small above its name.
        let picture = url.flatMap { Self.pictureTypes.contains($0.pathExtension.lowercased()) ? NSImage(contentsOf: $0) : nil }
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 4
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.image = url.map { NSWorkspace.shared.icon(forFile: $0.path) } ?? NSImage(systemSymbolName: "doc", accessibilityDescription: nil)
        icon.alphaValue = url == nil ? 0.45 : 1
        name.translatesAutoresizingMaskIntoConstraints = false
        name.stringValue = file.n
        name.font = .systemFont(ofSize: 12)
        name.lineBreakMode = .byTruncatingMiddle
        name.textColor = ink.withAlphaComponent(url == nil ? 0.45 : 0.9)
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        x = NoteBarButton(symbol: "xmark", size: 8, label: L("Remove"), target: self, action: #selector(remove))
        x.contentTintColor = ink.withAlphaComponent(0.6)
        x.isHidden = true
        toolTip = url == nil ? L("On another computer") : url!.path
        setAccessibilityRole(.button)
        setAccessibilityLabel(file.n)
        addSubview(icon); addSubview(name); addSubview(x)
        let thumbH: CGFloat = picture == nil ? 0 : 64
        if let picture {
            thumb.image = picture
            thumb.imageScaling = .scaleProportionallyUpOrDown
            thumb.imageAlignment = .alignLeft
            thumb.wantsLayer = true
            thumb.layer?.cornerRadius = 3
            thumb.translatesAutoresizingMaskIntoConstraints = false
            addSubview(thumb)
            NSLayoutConstraint.activate([
                thumb.topAnchor.constraint(equalTo: topAnchor, constant: 2),
                thumb.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 3),
                thumb.heightAnchor.constraint(equalToConstant: thumbH - 4),
                thumb.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -20),
                thumb.widthAnchor.constraint(lessThanOrEqualToConstant: 160),
            ])
        }
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 20 + thumbH),
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 3),
            icon.centerYAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            icon.widthAnchor.constraint(equalToConstant: 16), icon.heightAnchor.constraint(equalToConstant: 16),
            name.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 5),
            name.centerYAnchor.constraint(equalTo: icon.centerYAnchor),
            x.leadingAnchor.constraint(greaterThanOrEqualTo: name.trailingAnchor, constant: 2),
            x.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
            x.centerYAnchor.constraint(equalTo: icon.centerYAnchor),
        ])
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }
    override var mouseDownCanMoveWindow: Bool { false }
    // Desk is never the active app: without this the first click on a
    // note only made it key and the button never heard it (18 Dec).
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseEntered(with event: NSEvent) {
        x.isHidden = false
        if here != nil { layer?.backgroundColor = NSColor.black.withAlphaComponent(0.07).cgColor }
    }
    override func mouseExited(with event: NSEvent) { x.isHidden = true; layer?.backgroundColor = nil }
    override func mouseUp(with event: NSEvent) {
        guard here != nil, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onOpen()
    }
    override func resetCursorRects() { if here != nil { addCursorRect(bounds, cursor: .pointingHand) } }
    override func accessibilityPerformPress() -> Bool { if here != nil { onOpen() }; return here != nil }
    @objc private func remove() { onRemove() }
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
    // Desk is never the active app: without this the first click on a
    // note only made it key and the button never heard it (18 Dec).
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The bottom-right corner: three short diagonal lines (only while the
/// pointer is over the note) and a drag that resizes from that corner.
@MainActor
final class NoteGripView: NSView {
    weak var window2: NoteWindow?
    /// Which way a drag resizes: the corner both, an edge one.
    private let dx: Bool, dy: Bool
    init(x: Bool = true, y: Bool = true) { dx = x; dy = y; super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError() }
    var shown = false { didSet { if shown != oldValue { needsDisplay = true } } }
    var ink: NSColor = NoteColor.ink { didSet { needsDisplay = true } }
    private var start: (mouse: NSPoint, frame: NSRect)?

    override var mouseDownCanMoveWindow: Bool { false }
    // Desk is never the active app: without this the first click on a
    // note only made it key and the button never heard it (18 Dec).
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() {
        if #available(macOS 15.0, *) {
            let pos: NSCursor.FrameResizePosition = dx && dy ? .bottomRight : dx ? .right : .bottom
            addCursorRect(bounds, cursor: .frameResize(position: pos, directions: .all))
        } else { addCursorRect(bounds, cursor: dx && dy ? .crosshair : dx ? .resizeLeftRight : .resizeUpDown) }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard shown, dx && dy else { return }
        let p = NSBezierPath()
        for k in [5.0, 9.5, 14.0] as [CGFloat] {
            p.move(to: NSPoint(x: bounds.maxX - 3, y: bounds.minY + 3 + k - 3))
            p.line(to: NSPoint(x: bounds.maxX - 3 - (k - 3) + 0, y: bounds.minY + 3))
        }
        p.lineWidth = 1.3
        p.lineCapStyle = .round
        ink.withAlphaComponent(0.5).setStroke()
        p.stroke()
    }

    override func mouseDown(with event: NSEvent) {
        guard let w = window2 else { return }
        start = (NSEvent.mouseLocation, w.frame)
    }
    override func mouseDragged(with event: NSEvent) {
        guard let w = window2, let s = start else { return }
        let m = NSEvent.mouseLocation
        let width = dx ? max(w.minSize.width, s.frame.width + (m.x - s.mouse.x)) : s.frame.width
        let height = dy ? max(w.minSize.height, s.frame.height - (m.y - s.mouse.y)) : s.frame.height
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
    private static var extraAction: (() -> Void)?
    private static var timer: Timer?

    static func show(_ message: String, action title: String, _ onAction: @escaping () -> Void, extra: (String, () -> Void)? = nil) {
        show(message, warn: nil, action: title, onAction, extra: extra)
    }

    /// warn: words after the message in red (a class moved, Desk 0.31: the
    /// page's notice that classes keep the same time every week).
    static func show(_ message: String, warn: String?, action title: String, _ onAction: @escaping () -> Void, extra: (String, () -> Void)? = nil) {
        hide()
        action = onAction
        extraAction = extra?.1
        let label = NSTextField(labelWithString: message)
        label.font = .systemFont(ofSize: 13, weight: .medium)
        if let warn, !warn.isEmpty {
            let t = NSMutableAttributedString(string: message + "\n", attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.labelColor])
            t.append(NSAttributedString(string: warn, attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor.systemRed]))
            label.attributedStringValue = t
            label.maximumNumberOfLines = 2
        }
        let button = NSButton(title: title, target: ToastTarget.shared, action: #selector(ToastTarget.pressed))
        button.bezelStyle = .rounded
        var views: [NSView] = [label, button]
        if let extra {
            let b = NSButton(title: extra.0, target: ToastTarget.shared, action: #selector(ToastTarget.pressedExtra))
            b.bezelStyle = .rounded
            views.append(b)
        }
        let stack = NSStackView(views: views)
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
        // Over a full-screen app too (quick add can come from one).
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.contentView = fx
        let size = fx.fittingSize
        let vf = NSScreen.main?.visibleFrame ?? .zero
        p.setFrame(NSRect(x: vf.midX - size.width / 2, y: vf.minY + 40, width: size.width, height: size.height), display: true)
        p.orderFrontRegardless()
        panel = p
        // A notice with red words stays a little longer to be read.
        timer = Timer.scheduledTimer(withTimeInterval: (warn?.isEmpty == false) ? 8 : 5, repeats: false) { _ in MainActor.assumeIsolated { hide() } }
    }

    static func hide() {
        timer?.invalidate(); timer = nil
        panel?.orderOut(nil); panel = nil
        action = nil
        extraAction = nil
    }

    fileprivate static func run() { let a = action; hide(); a?() }
    /// Testing (-snapshotDir): the toast's picture, if it is up.
    static func draw(to url: URL) {
        guard let v = panel?.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
    fileprivate static func runExtra() { let a = extraAction; hide(); a?() }
}

@MainActor
final class ToastTarget: NSObject {
    static let shared = ToastTarget()
    @objc func pressed() { Toast.run() }
    @objc func pressedExtra() { Toast.runExtra() }
}
