import AppKit
import UniformTypeIdentifiers

/// One desktop file or folder moved into a date, or onto the shelf (Desk 0.31).
struct StoredItem: Codable, Equatable {
    var id: String
    /// Its name in Desk's folder for the date (may differ from the desktop
    /// name when that folder already had one: "Notes 2.pdf").
    var name: String
    /// yyyy-mm-dd, or "shelf".
    var date: String
    var dir: Bool
    /// The words the date shows for it instead of its name.
    var label: String?
    var missing: Bool = false
    /// Ticked off (Desk 0.37: the date is its deadline).
    var done: Bool? = nil
    /// The day it was put into its date; one put on a date already past is
    /// never late.
    var added: String? = nil
}

/// Files and folders put INTO dates (his ask, 21 Dec: "you should be able to
/// move folders INTO the dates. So they move to a different folder somewhere
/// on your pc ... Because then you can clear up space on your desktop too")
/// and onto the shelf.
///
/// Where: ~/Documents/Desk/<yyyy-mm-dd>/ and ~/Documents/Desk/Shelf/. In
/// Documents because that is where a person looks for their own files, it
/// is in iCloud on his Mac (Desktop & Documents), so the files stay synced
/// as they were on the desktop, and the folder names sort by date in Finder.
///
/// How: every move, listing, opening and showing goes through Finder by
/// AppleScript, the permission Desk already has for snapping. Desk itself
/// never reads Desktop or Documents (that asks macOS for a folder
/// permission, and his rule is "if it has to ask, then it also shouldnt do
/// it"), so the items' pictures are the type's own, not read from the files.
/// A test copy (bundle id ending .test) with -testStoreDir and
/// -testDesktopDir does the same with FileManager in scratch folders, so no
/// test ever touches Finder, his desktop or his documents.
@MainActor
final class DeskStore {
    static let shared = DeskStore()
    private(set) var items: [StoredItem] = Prefs.storedItems.map { it in
        var it = it
        if it.added == nil { it.added = DeskStore.today }
        return it
    }
    static var today: String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }
    /// Called after anything changes (the calendar and the shelf redraw).
    var onChange: (() -> Void)?
    private var lastRefresh = Date.distantPast

    /// Testing only: scratch folders standing in for Documents and the desktop.
    static var testRoot: URL? {
        guard LoginItem.isTestCopy, let t = Prefs.d.string(forKey: "testStoreDir") else { return nil }
        return URL(fileURLWithPath: t, isDirectory: true)
    }
    /// The folder that holds "Desk" (the person's Documents).
    static var base: URL { testRoot ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents", isDirectory: true) }
    static var root: URL { base.appendingPathComponent("Desk", isDirectory: true) }
    static func folderName(_ date: String) -> String { date == "shelf" ? "Shelf" : date }
    static func folder(_ date: String) -> URL { root.appendingPathComponent(folderName(date), isDirectory: true) }
    func url(_ it: StoredItem) -> URL { Self.folder(it.date).appendingPathComponent(it.name) }

    func onDate(_ date: String) -> [StoredItem] { items.filter { $0.date == date } }
    var shelf: [StoredItem] { items.filter { $0.date == "shelf" } }

    private func save() {
        Prefs.storedItems = items
        onChange?()
    }

    // MARK: Finder

    /// Moves `name` from the folder `from` into `into` (made first under
    /// `base` from the `parts`), with a free name there: "x 2.pdf" when "x.pdf"
    /// is taken. Answers the name it ends up with.
    nonisolated private static let moveScript = """
    on run argv
      set srcDir to item 1 of argv
      set nm to item 2 of argv
      set baseDir to item 3 of argv
      tell application "Finder"
        set dest to (POSIX file baseDir) as alias
        repeat with i from 4 to (count of argv)
          set part to item i of argv
          if not (exists folder part of dest) then make new folder at dest with properties {name:part}
          set dest to folder part of dest
        end repeat
        set srcFolder to (POSIX file srcDir) as alias
        set src to item nm of srcFolder
        set final to nm
        if exists item nm of dest then
          set ext to name extension of src
          if ext is "" then
            set stem to nm
          else
            set stem to text 1 thru -((length of ext) + 2) of nm
          end if
          repeat with n from 2 to 500
            if ext is "" then
              set final to stem & " " & n
            else
              set final to stem & " " & n & "." & ext
            end if
            if not (exists item final of dest) and not (exists item final of srcFolder) then exit repeat
          end repeat
          set name of src to final
          set src to item final of srcFolder
        end if
        set k to "file"
        if class of src is folder then set k to "dir"
        try
          move src to dest
        on error e number n
          -- The name it had, if a free one was given above.
          if final is not nm then set name of src to nm
          error e number n
        end try
        return final & tab & k
      end tell
    end run
    """

    /// A folder opened, or an item shown selected, in a column window that
    /// starts at Desk's own folder: every date stays in a column on the left
    /// (his ask, 27 Dec: "an easy way back to all the dates"). Finder's back
    /// arrow cannot be given a history by a script. The same window is used
    /// again; one of his in another view is left alone.
    nonisolated private static let showScript = """
    on run argv
      set root to (POSIX file (item 1 of argv)) as alias
      set p to (POSIX file (item 2 of argv)) as alias
      tell application "Finder"
        set w to missing value
        try
          set us to URL of target of every Finder window
          set base to URL of root
          repeat with i from 1 to count of us
            if (item i of us as text) starts with base then
              if current view of Finder window i is column view then
                set w to Finder window id (id of Finder window i)
                exit repeat
              end if
            end if
          end repeat
        end try
        if w is missing value then
          set w to make new Finder window to root
          set current view of w to column view
        end if
        if item 3 of argv is "open" then
          set target of w to p
        else
          set target of w to (container of p)
          select p
        end if
        set index of w to 1
        activate
      end tell
    end run
    """

    nonisolated private static let listScript = """
    on run argv
      set out to ""
      tell application "Finder"
        repeat with p in argv
          try
            set f to (POSIX file (p as text)) as alias
            set nms to name of every item of f
            set out to out & (p as text) & linefeed
            repeat with nm in nms
              set out to out & tab & nm & linefeed
            end repeat
          end try
        end repeat
      end tell
      return out
    end run
    """

    nonisolated private static func osascript(_ source: String, _ args: [String]) -> (out: String, err: String, ok: Bool) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", source] + args
        let out = Pipe(), err = Pipe()
        p.standardOutput = out; p.standardError = err
        var text = "", error = ""
        do {
            try p.run()
            text = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            error = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            p.waitUntilExit()
        } catch { return ("", "\(error)", false) }
        return (text.trimmingCharacters(in: .newlines), error, p.terminationStatus == 0)
    }

    /// A free name in `dir` for `name` (the test copy's FileManager path).
    nonisolated private static func freeName(_ name: String, in dir: URL) -> String {
        let fm = FileManager.default
        guard fm.fileExists(atPath: dir.appendingPathComponent(name).path) else { return name }
        let ext = (name as NSString).pathExtension, stem = (name as NSString).deletingPathExtension
        for n in 2...500 {
            let c = ext.isEmpty ? "\(stem) \(n)" : "\(stem) \(n).\(ext)"
            if !fm.fileExists(atPath: dir.appendingPathComponent(c).path) { return c }
        }
        return name
    }

    /// The person said no to Desk reaching the Desktop or Documents folder.
    private(set) var refused = false

    /// Moves one item itself, by a rename: whole or not at all, nothing
    /// copied, downloaded or written over. Finder refuses any FOLDER between
    /// Desktop and Documents when iCloud keeps them (-8013 "needs to be
    /// downloaded", also for one that is all on this Mac, 26 Dec). macOS asks
    /// once for each of the two folders.
    nonisolated private static func renameItem(_ name: String, from: URL, base: URL, parts: [String]) -> (final: (name: String, dir: Bool)?, code: Int32) {
        let fm = FileManager.default
        var dest = base
        for p in parts { dest.appendPathComponent(p, isDirectory: true) }
        do { try fm.createDirectory(at: dest, withIntermediateDirectories: true) }
        catch { return (nil, (error as NSError).code == NSFileWriteNoPermissionError ? EPERM : EIO) }
        let src = from.appendingPathComponent(name)
        var st = stat()
        guard lstat(src.path, &st) == 0 else { return (nil, errno) }
        let n = freeName(name, in: dest)
        guard renamex_np(src.path, dest.appendingPathComponent(n).path, UInt32(RENAME_EXCL)) == 0 else { return (nil, errno) }
        return ((n, st.st_mode & S_IFMT == S_IFDIR), 0)
    }

    /// Moves one item from `from` into `parts` under `base`; done(nil) when
    /// it failed, else the name it has there and whether it is a folder.
    private func move(name: String, from: URL, intoBase base: URL, parts: [String], done: @escaping ((name: String, dir: Bool)?) -> Void) {
        let test = Self.testRoot != nil
        DispatchQueue.global(qos: .userInitiated).async {
            var final: (name: String, dir: Bool)?
            var refused = false
            func rename() {
                let r = Self.renameItem(name, from: from, base: base, parts: parts)
                final = r.final
                refused = r.code == EPERM || r.code == EACCES
                if r.final == nil { Log.write("store: the rename of \(name) failed, \(String(cString: strerror(r.code)))") }
            }
            if test { rename() } else {
                let r = Self.osascript(Self.moveScript, [from.path, name, base.path] + parts)
                let f = r.out.components(separatedBy: "\t")
                if r.ok, let n = f.first, !n.isEmpty { final = (n, f.count > 1 && f[1] == "dir") } else {
                    Log.write("store: Finder did not move \(name): \(r.err.trimmingCharacters(in: .whitespacesAndNewlines))")
                    if r.err.contains("-8013") {
                        rename()
                        if final != nil { Log.write("store: Desk moved \(name) itself") }
                    }
                }
            }
            DispatchQueue.main.async { self.refused = refused; done(final) }
        }
    }

    /// A desktop file or folder into a date (or "shelf"). `from` is its folder.
    func moveIn(name: String, from: URL, date: String, done: @escaping (StoredItem?) -> Void) {
        move(name: name, from: from, intoBase: Self.base, parts: ["Desk", Self.folderName(date)]) { [weak self] final in
            guard let self, let final else { done(nil); return }
            let it = StoredItem(id: UUID().uuidString.lowercased(), name: final.name, date: date, dir: final.dir, done: false, added: Self.today)
            self.items.append(it)
            Log.write("store: \(name) moved into \(Self.folderName(date))\(final.name == name ? "" : " as \(final.name)")")
            self.save()
            done(it)
            // It may have come out of another date.
            self.refresh(force: true)
        }
    }

    // MARK: course folders (Desk 0.37, "Click a class on the calendar to open
    // that course's folder, and drop a file on the class to put it there")

    /// ~/Documents/Desk/Courses/<title>, one per course: the name is kept
    /// from the first time, so a course renamed on the site keeps its files.
    static func courseFolder(id: String, title: String) -> String {
        var map = Prefs.courseFolders
        if let n = map[id] { return n }
        var n = String(title.components(separatedBy: CharacterSet(charactersIn: "/:\\").union(.controlCharacters)).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines).prefix(100))
        while n.hasPrefix(".") { n.removeFirst() }
        if n.isEmpty { n = "Course" }
        let taken = Set(map.values.map { $0.lowercased() })
        if taken.contains(n.lowercased()) {
            let k = (2...500).first { !taken.contains("\(n) \($0)".lowercased()) } ?? 2
            n = "\(n) \(k)"
        }
        map[id] = n
        Prefs.courseFolders = map
        return n
    }

    nonisolated private static let ensureScript = """
    on run argv
      tell application "Finder"
        set dest to (POSIX file (item 1 of argv)) as alias
        repeat with i from 2 to (count of argv)
          set part to item i of argv
          if not (exists folder part of dest) then make new folder at dest with properties {name:part}
          set dest to folder part of dest
        end repeat
      end tell
    end run
    """

    /// Opens the course's folder, made the first time.
    func openCourse(id: String, title: String) -> Bool {
        let n = Self.courseFolder(id: id, title: title)
        let base = Self.base, dir = Self.root.appendingPathComponent("Courses/\(n)", isDirectory: true)
        if Self.testRoot != nil {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            Log.write("store: test open course \(n)")
            return true
        }
        DispatchQueue.global(qos: .userInitiated).async {
            var r = Self.osascript(Self.ensureScript, [base.path, "Desk", "Courses", n])
            if r.ok { r = Self.osascript(Self.showScript, [Self.root.path, dir.path, "open"]) }
            if !r.ok { Log.write("store: the course folder \(n) did not open: \(r.err)") }
        }
        return true
    }

    /// A desktop item into the course's folder; done(its name there) or nil.
    func moveToCourse(name: String, id: String, title: String, done: @escaping (String?) -> Void) {
        let n = Self.courseFolder(id: id, title: title)
        move(name: name, from: FileDates.desktopDir, intoBase: Self.base, parts: ["Desk", "Courses", n]) { final in
            if let final { Log.write("store: \(name) moved into the course folder \(n)\(final.name == name ? "" : " as \(final.name)")") }
            done(final?.name)
        }
    }

    func moveFromCourse(name: String, id: String, title: String, done: @escaping (Bool) -> Void) {
        let n = Self.courseFolder(id: id, title: title)
        move(name: name, from: Self.root.appendingPathComponent("Courses/\(n)", isDirectory: true), intoBase: FileDates.desktopDir, parts: []) { done($0 != nil) }
    }

    /// Items kept before 0.37 have today as the day they were added, written once.
    func keepAdded() {
        if Prefs.storedItems.contains(where: { $0.added == nil }) { Prefs.storedItems = items }
    }

    func setDone(_ id: String, _ on: Bool) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].done = on
        Log.write("store: \(items[i].name) on \(items[i].date) \(on ? "done" : "open again")")
        save()
    }

    /// Back onto the desktop (the shelf's item, or a date's).
    func moveBack(_ id: String, done: @escaping (Bool) -> Void) {
        guard let it = items.first(where: { $0.id == id }) else { done(false); return }
        let desk = FileDates.desktopDir
        move(name: it.name, from: Self.folder(it.date), intoBase: desk, parts: []) { [weak self] final in
            guard let self else { return }
            if final != nil {
                self.items.removeAll { $0.id == id }
                Log.write("store: \(it.name) moved back to the desktop from \(Self.folderName(it.date))")
                self.save()
            }
            done(final != nil)
        }
    }

    /// Opens it (Finder opens it, as a double-click there would).
    func open(_ id: String) -> Bool {
        guard let it = items.first(where: { $0.id == id }), !it.missing else { return false }
        if Self.testRoot != nil { Log.write("store: test open \(it.name)"); return true }
        let u = url(it)
        DispatchQueue.global().async {
            let r = it.dir ? Self.osascript(Self.showScript, [Self.root.path, u.path, "open"])
                : Self.osascript("on run argv\ntell application \"Finder\"\nactivate\nopen ((POSIX file (item 1 of argv)) as alias)\nend tell\nend run", [u.path])
            if !r.ok { Log.write("store: Finder did not open \(it.name): \(r.err)") }
        }
        return true
    }

    /// Shows it selected in a Finder window.
    func reveal(_ id: String) -> Bool {
        guard let it = items.first(where: { $0.id == id }) else { return false }
        if Self.testRoot != nil { Log.write("store: test reveal \(it.name)"); return true }
        let u = url(it)
        DispatchQueue.global().async {
            let r = Self.osascript(Self.showScript, [Self.root.path, u.path, "show"])
            if !r.ok { Log.write("store: Finder did not show \(it.name): \(r.err)") }
        }
        return true
    }

    func setLabel(_ id: String, _ label: String?) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].label = label
        save()
    }

    /// When an item was first not found in its folder.
    private var absent: [String: Date] = [:]

    /// Which items are still where Desk put them. One dragged out of its
    /// date (or off the shelf) or deleted in Finder leaves the calendar (27
    /// Dec: a folder moved to the 23rd was still drawn on the 24th); one
    /// renamed there is followed. Only a folder that could not be read keeps
    /// its items, greyed.
    func refresh(force: Bool = false, then: (() -> Void)? = nil) {
        guard !items.isEmpty, force || Date().timeIntervalSince(lastRefresh) > 15 else { then?(); return }
        lastRefresh = Date()
        let folders = Array(Set(items.map { Self.folder($0.date).path }))
        let test = Self.testRoot != nil
        let asked = Set(items.map(\.id))
        DispatchQueue.global(qos: .utility).async {
            var found: [String: Set<String>] = [:]
            var ok = true
            if test {
                for f in folders { if let l = try? FileManager.default.contentsOfDirectory(atPath: f) { found[f] = Set(l.filter { !$0.hasPrefix(".") }) } }
            } else {
                let r = Self.osascript(Self.listScript, folders)
                ok = r.ok
                var cur = ""
                for line in r.out.components(separatedBy: "\n") {
                    if line.hasPrefix("\t") { found[cur, default: []].insert(String(line.dropFirst())) }
                    else if !line.isEmpty { cur = line; found[cur] = found[cur] ?? [] }
                }
            }
            DispatchQueue.main.async {
                guard ok else { then?(); return }
                let before = self.items
                var again = false
                // One moved in while the folders were read is not judged.
                self.items = self.items.compactMap { it in
                    guard asked.contains(it.id) else { return it }
                    var it = it
                    guard let names = found[Self.folder(it.date).path] else { it.missing = true; return it }
                    it.missing = false
                    if names.contains(it.name) { self.absent[it.id] = nil; return it }
                    // Finder's list can lag behind a move just made: it is
                    // gone when a second look, 5 s later, says so too.
                    // On the desktop now: dragged out, no second look needed.
                    let out = FileManager.default.fileExists(atPath: FileDates.desktopDir.appendingPathComponent(it.name).path)
                    if out { self.absent[it.id] = .distantPast }
                    guard let first = self.absent[it.id] else { self.absent[it.id] = Date(); again = true; return it }
                    if Date().timeIntervalSince(first) < 5 { again = true; return it }
                    // One name gone and one new in the same folder: renamed.
                    self.absent[it.id] = nil
                    let mine = before.filter { $0.date == it.date }
                    let new = names.subtracting(mine.map(\.name))
                    if !out, new.count == 1, let n = new.first, mine.filter({ !names.contains($0.name) }).count == 1 {
                        Log.write("store: \(it.name) is called \(n) now")
                        it.name = n
                        return it
                    }
                    Log.write("store: \(it.name) is no longer in \(Self.folderName(it.date)), off the calendar")
                    return nil
                }
                if self.items != before { self.save() }
                if again { DispatchQueue.main.asyncAfter(deadline: .now() + 5.2) { [weak self] in self?.refresh(force: true) } }
                then?()
            }
        }
    }

    /// The type's own picture (no file is read), 40 pixels as a PNG data URL.
    static func iconData(_ it: StoredItem) -> String {
        let img = icon(it)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 40, pixelsHigh: 40, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return "" }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        img.draw(in: NSRect(x: 0, y: 0, width: 40, height: 40))
        NSGraphicsContext.restoreGraphicsState()
        guard let png = rep.representation(using: .png, properties: [:]) else { return "" }
        return "data:image/png;base64," + png.base64EncodedString()
    }

    static func icon(_ it: StoredItem) -> NSImage {
        if it.dir { return NSWorkspace.shared.icon(for: .folder) }
        let ext = (it.name as NSString).pathExtension
        return NSWorkspace.shared.icon(for: UTType(filenameExtension: ext) ?? .data)
    }

    // MARK: asking

    /// "Put it into the date?" (his words: "It should ask you, though, if you
    /// want to insert it (you can add a "don't ask me again" thing)").
    /// Answers "move", "link" or "none" (his ask, 28 Dec: a button "to just
    /// not have it as part of the calendar"); "Don't ask again" keeps the answer.
    static func askAlert(name: String, date: String) -> NSAlert {
        let a = NSAlert()
        a.messageText = String(format: L("Put %@ into the date?"), name)
        a.informativeText = String(format: L("It moves off the desktop into Documents > Desk > %@. You can still open it from the calendar."), date)
        a.addButton(withTitle: L("Put it in the date"))
        a.addButton(withTitle: L("Keep it on the desktop"))
        a.addButton(withTitle: L("Don't add it to the calendar"))
        a.showsSuppressionButton = true
        a.suppressionButton?.title = L("Don't ask again")
        a.icon = NSWorkspace.shared.icon(for: (name as NSString).pathExtension.isEmpty ? .folder : (UTType(filenameExtension: (name as NSString).pathExtension) ?? .data))
        return a
    }

    /// Dropped on a class: its course's folder, the date, or neither.
    static func askCourseAlert(name: String, course: String) -> NSAlert {
        let a = NSAlert()
        a.messageText = String(format: L("Put %@ into the course folder?"), name)
        a.informativeText = String(format: L("It moves off the desktop into Documents > Desk > Courses > %@."), course)
        a.addButton(withTitle: L("Put it in the course folder"))
        a.addButton(withTitle: L("Put it in the date"))
        a.addButton(withTitle: L("Keep it on the desktop"))
        a.addButton(withTitle: L("Don't add it to the calendar"))
        a.icon = NSWorkspace.shared.icon(for: (name as NSString).pathExtension.isEmpty ? .folder : (UTType(filenameExtension: (name as NSString).pathExtension) ?? .data))
        return a
    }

    static func askCourse(name: String, course: String) -> String {
        if testRoot != nil, let c = Prefs.d.string(forKey: "testCourseAnswer") { return c }
        let a = askCourseAlert(name: name, course: course)
        NSApp.activate()
        switch a.runEsc() {
        case .alertFirstButtonReturn: return "course"
        case .alertSecondButtonReturn: return "move"
        case NSApplication.ModalResponse(rawValue: NSApplication.ModalResponse.alertThirdButtonReturn.rawValue + 1): return "none"
        default: return "link"
        }
    }

    static func ask(name: String, date: String) -> String {
        if let c = Prefs.fileIntoChoice { return c }
        let a = askAlert(name: name, date: date)
        NSApp.activate()
        // Escape keeps it on the desktop, this once: "Don't ask again" is not saved.
        let r = a.runEsc()
        if r == .cancel { return "link" }
        let choice = r == .alertFirstButtonReturn ? "move" : r == .alertThirdButtonReturn ? "none" : "link"
        if a.suppressionButton?.state == .on {
            Prefs.fileIntoChoice = choice
            Log.write("store: from now on a file dropped on a date is \(choice == "move" ? "moved into it" : choice == "none" ? "left off the calendar" : "linked")")
        }
        return choice
    }

    /// Testing (-snapshotDir): the question drawn, never shown.
    static func drawAsk(to url: URL, name: String, date: String, course: String? = nil) {
        let a = course.map { askCourseAlert(name: name, course: $0) } ?? askAlert(name: name, date: date)
        a.layout()
        guard let v = a.window.contentView?.superview ?? a.window.contentView,
              let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}

/// The shelf (his ask, 21 Dec: "a storage container thing too that you can
/// turn on, where you can put other desktop files in. and you can minimize
/// or whatever to that"): a panel on the screen's right edge, over the
/// desktop and under the windows. Files and folders dropped on it move into
/// ~/Documents/Desk/Shelf (by Finder), so they leave the desktop; a click
/// opens one, a drag takes it back out (Finder moves it where it is
/// dropped). The chevron folds it into a slim tab on the edge, remembered.
/// The glass follows the Mac's light or dark look.
@MainActor
final class ShelfPanel: NSObject {
    let panel: NSPanel
    private let fx = ShelfGlass()
    private let grid = ShelfView()
    private let title = NSTextField(labelWithString: L("Shelf"))
    private let fold = NSButton()
    private let empty = NSTextField(wrappingLabelWithString: L("Drop files here"))
    private let store = DeskStore.shared
    static let openWidth: CGFloat = 196, foldedWidth: CGFloat = 24, height: CGFloat = 380

    override init() {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: Self.openWidth, height: Self.height),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init()
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        // In front of the icons, under every window (as a note "in front").
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 2)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        fx.material = .popover
        fx.state = .active
        fx.blendingMode = .behindWindow
        fx.wantsLayer = true
        fx.layer?.cornerRadius = 14
        fx.layer?.maskedCorners = [.layerMinXMinYCorner, .layerMinXMaxYCorner]
        panel.contentView = fx

        title.font = .systemFont(ofSize: 13, weight: .semibold)
        fold.bezelStyle = .regularSquare
        fold.isBordered = false
        fold.target = self
        fold.action = #selector(toggleFold)
        empty.font = .systemFont(ofSize: 12)
        empty.textColor = .secondaryLabelColor
        empty.alignment = .center
        grid.store = store
        fx.grid = grid
        grid.onDropped = { [weak self] urls in self?.take(urls) }
        for v in [title, fold, empty, grid] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; fx.addSubview(v) }
        NSLayoutConstraint.activate([
            fold.leadingAnchor.constraint(equalTo: fx.leadingAnchor, constant: 4),
            fold.topAnchor.constraint(equalTo: fx.topAnchor, constant: 8),
            fold.widthAnchor.constraint(equalToConstant: 18), fold.heightAnchor.constraint(equalToConstant: 22),
            title.leadingAnchor.constraint(equalTo: fold.trailingAnchor, constant: 4),
            title.centerYAnchor.constraint(equalTo: fold.centerYAnchor),
            grid.leadingAnchor.constraint(equalTo: fx.leadingAnchor, constant: 8),
            grid.trailingAnchor.constraint(equalTo: fx.trailingAnchor, constant: -6),
            grid.topAnchor.constraint(equalTo: fold.bottomAnchor, constant: 8),
            grid.bottomAnchor.constraint(equalTo: fx.bottomAnchor, constant: -8),
            empty.centerYAnchor.constraint(equalTo: fx.centerYAnchor),
            empty.leadingAnchor.constraint(equalTo: fx.leadingAnchor, constant: 26),
            empty.trailingAnchor.constraint(equalTo: fx.trailingAnchor, constant: -16),
        ])
        fx.registerForDraggedTypes([.fileURL])
        let old = store.onChange
        store.onChange = { [weak self] in old?(); self?.reload() }
        NotificationCenter.default.addObserver(self, selector: #selector(place), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        reload()
    }

    func setShown(_ on: Bool) {
        if on {
            place()
            panel.orderFrontRegardless()
            store.refresh(force: true)
        } else { panel.orderOut(nil) }
    }

    @objc private func toggleFold() {
        Prefs.shelfFolded.toggle()
        Log.write("shelf: \(Prefs.shelfFolded ? "folded" : "opened")")
        place()
        reload()
    }

    /// On the right edge of the main screen's usable part, in the middle.
    @objc func place() {
        guard let s = NSScreen.main else { return }
        let vf = s.visibleFrame
        let w = Prefs.shelfFolded ? Self.foldedWidth : Self.openWidth
        let h = min(Self.height, vf.height - 40)
        panel.setFrame(NSRect(x: vf.maxX - w, y: vf.midY - h / 2, width: w, height: h), display: true, animate: false)
    }

    func reload() {
        let folded = Prefs.shelfFolded
        let items = store.shelf
        fold.image = NSImage(systemSymbolName: folded ? "chevron.left" : "chevron.right", accessibilityDescription: folded ? L("Open the shelf") : L("Fold the shelf"))
        fold.toolTip = folded ? L("Open the shelf") : L("Fold the shelf")
        title.isHidden = folded
        grid.isHidden = folded
        empty.isHidden = folded || !items.isEmpty
        grid.items = items
        // A drop on the folded tab still works: it goes on the shelf.
        grid.needsDisplay = true
    }

    /// Files or folders dropped on the shelf (or its folded tab).
    func take(_ urls: [URL]) {
        for u in urls {
            let from = u.deletingLastPathComponent()
            // Already on the shelf: nothing to do.
            if from.standardizedFileURL.path == DeskStore.folder("shelf").standardizedFileURL.path { continue }
            store.moveIn(name: u.lastPathComponent, from: from, date: "shelf") { it in
                if it == nil { NSSound.beep() }
            }
        }
    }

    /// Testing (-snapshotDir): the shelf open and folded, drawn.
    func draw(to url: URL) {
        place()
        reload()
        fx.layoutSubtreeIfNeeded()
        guard let rep = fx.bitmapImageRepForCachingDisplay(in: fx.bounds) else { return }
        fx.cacheDisplay(in: fx.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}

/// The shelf's icons: two across, each the type's picture and the name under
/// it. Takes dropped files, opens one on a click, and gives one to a drag.
@MainActor
final class ShelfView: NSView, NSDraggingSource {
    var store: DeskStore?
    var items: [StoredItem] = [] { didSet { needsDisplay = true } }
    var onDropped: (([URL]) -> Void)?
    private var downAt: NSPoint?
    private var downItem: StoredItem?
    private var dropping = false
    static let cell = NSSize(width: 88, height: 84)

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }
    required init?(coder: NSCoder) { fatalError() }

    private func rect(_ i: Int) -> NSRect {
        NSRect(x: CGFloat(i % 2) * Self.cell.width, y: CGFloat(i / 2) * Self.cell.height, width: Self.cell.width, height: Self.cell.height)
    }
    private func index(at p: NSPoint) -> Int? {
        for i in items.indices where rect(i).contains(p) { return i }
        return nil
    }

    override func draw(_ dirty: NSRect) {
        if dropping {
            NSColor.controlAccentColor.withAlphaComponent(0.15).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 10, yRadius: 10).fill()
        }
        let para = NSMutableParagraphStyle()
        para.alignment = .center
        para.lineBreakMode = .byTruncatingMiddle
        for (i, it) in items.enumerated() {
            let r = rect(i)
            DeskStore.icon(it).draw(in: NSRect(x: r.midX - 24, y: r.minY + 4, width: 48, height: 48))
            let words = (it.label ?? it.name) as NSString
            words.draw(with: NSRect(x: r.minX + 2, y: r.minY + 56, width: r.width - 4, height: 26), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                       attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.labelColor, .paragraphStyle: para])
        }
    }

    // A click opens; a drag gives the file to wherever it is dropped.
    override func mouseDown(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        downAt = p
        downItem = index(at: p).map { items[$0] }
    }
    override func mouseDragged(with e: NSEvent) {
        guard let start = downAt, let it = downItem, let store else { return }
        let p = convert(e.locationInWindow, from: nil)
        guard hypot(p.x - start.x, p.y - start.y) > 4 else { return }
        downAt = nil
        let item = NSDraggingItem(pasteboardWriter: store.url(it) as NSURL)
        let r = items.firstIndex(of: it).map(rect) ?? NSRect(x: p.x - 24, y: p.y - 24, width: 48, height: 48)
        item.setDraggingFrame(NSRect(x: r.midX - 24, y: r.minY + 4, width: 48, height: 48), contents: DeskStore.icon(it))
        beginDraggingSession(with: [item], event: e, source: self)
    }
    override func mouseUp(with e: NSEvent) {
        defer { downAt = nil; downItem = nil }
        guard downAt != nil, let it = downItem, let store else { return }
        _ = store.open(it.id)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [.move, .copy, .generic] : []
    }
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        // Finder moved it out: the shelf lets it go at the next look.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.store?.refresh(force: true) }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard sender.draggingSource as? ShelfView == nil else { return [] }
        dropping = true; needsDisplay = true
        return .move
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { dropping = false; needsDisplay = true }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        dropping = false; needsDisplay = true
        let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        guard !urls.isEmpty else { return false }
        onDropped?(urls)
        return true
    }
}

/// The shelf's glass takes drops too (on the folded tab, or around the icons).
final class ShelfGlass: NSVisualEffectView {
    weak var grid: ShelfView?
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { grid?.draggingEntered(sender) ?? [] }
    override func draggingExited(_ sender: NSDraggingInfo?) { grid?.draggingExited(sender) }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { grid?.performDragOperation(sender) ?? false }
}
