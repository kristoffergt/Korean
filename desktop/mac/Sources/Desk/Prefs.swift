import Foundation

/// Words shown by the app. English is the key and the fallback; the other
/// languages come from Localizable.xcstrings (compiled into the .app by
/// make_app.sh).
func L(_ key: String) -> String {
    Bundle.main.localizedString(forKey: key, value: key, table: nil)
}

/// The language Desk speaks: the one macOS chose for the app from the Mac's
/// preferred languages and the app's eleven (CFBundleLocalizations), in the
/// site's own codes, so the calendar page can be told the same with &lang=.
enum Lang {
    static let all = ["en", "ko", "ja", "vi", "zh-Hans", "zh-Hant", "fr", "de", "es", "id", "ms"]

    static let code: String = {
        let pick = Bundle.main.preferredLocalizations.first ?? Locale.preferredLanguages.first ?? "en"
        return siteCode(pick)
    }()

    /// "zh-Hant", "zh-TW", "zh_HK", "ja-JP", "in" ... -> one of `all`, else "en".
    static func siteCode(_ tag: String) -> String {
        let t = tag.replacingOccurrences(of: "_", with: "-")
        let parts = t.split(separator: "-").map { String($0) }
        let lang = (parts.first ?? "en").lowercased()
        if lang == "zh" {
            let rest = parts.dropFirst().map { $0.lowercased() }
            if rest.contains("hant") || rest.contains("tw") || rest.contains("hk") || rest.contains("mo") { return "zh-Hant" }
            return "zh-Hans"
        }
        if lang == "in" { return "id" }
        return all.contains(lang) ? lang : "en"
    }

    /// Dates in Desk's language: the Mac's own locale (its region's habits)
    /// when it is in that language, otherwise the language itself.
    static var locale: Locale {
        let cur = Locale.current
        if siteCode(cur.identifier) == code { return cur }
        return Locale(identifier: code)
    }
}

/// Everything the app remembers on this Mac.
enum Prefs {
    static let d = UserDefaults.standard

    /// The site. `defaults write com.kristoffergt.desk baseURL http://127.0.0.1:8787/`
    /// points the app at a local copy for testing.
    static var baseURL: URL {
        if let s = d.string(forKey: "baseURL"), let u = URL(string: s), u.scheme != nil { return u }
        return URL(string: "https://kristoffergt.com/")!
    }

    /// The calendar's buttons folded into the one chevron by the title (0.30).
    static var toolsFolded: Bool {
        get { d.bool(forKey: "toolsFolded") }
        set { d.set(newValue, forKey: "toolsFolded") }
    }
    static var calendarOn: Bool {
        get { d.object(forKey: "calendarOn") as? Bool ?? true }
        set { d.set(newValue, forKey: "calendarOn") }
    }
    /// "Snap files to dates" (once "Read which file sits on which date": the
    /// same switch under the same key, now also moving icons into dates).
    static var filesOn: Bool {
        get { d.bool(forKey: "filesOn") }
        set { d.set(newValue, forKey: "filesOn") }
    }
    /// "Show sticky notes" (on unless switched off; the old key, inverted).
    static var notesOn: Bool {
        get { d.object(forKey: "notesAllHidden") as? Bool != true }
        set { d.set(!newValue, forKey: "notesAllHidden") }
    }
    /// "Hide everything": the calendar, every note and every widget put
    /// away at once, their own switches untouched (kept across restarts).
    /// Notes setting (his ask, 18 Dec): ✕ deletes the note (with Undo)
    /// instead of only closing it. Off unless chosen.
    static var deleteNoteOnClose: Bool {
        get { d.bool(forKey: "deleteNoteOnClose") }
        set { d.set(newValue, forKey: "deleteNoteOnClose") }
    }
    static var allHidden: Bool {
        get { d.bool(forKey: "allHidden") }
        set { d.set(newValue, forKey: "allHidden") }
    }
    /// What shows: a switch that is on, while everything is not hidden.
    static var calendarShown: Bool { calendarOn && !allHidden }
    static var notesShown: Bool { notesOn && !allHidden }
    /// One id per Mac, so each Mac keeps its own place for every note.
    static var deviceId: String {
        if let s = d.string(forKey: "deviceId") { return s }
        let s = UUID().uuidString.lowercased()
        d.set(s, forKey: "deviceId")
        return s
    }
    /// Which file sat on which date when the icons were last read: name -> yyyy-mm-dd.
    static var fileDates: [String: String] {
        get { d.dictionary(forKey: "fileDates") as? [String: String] ?? [:] }
        set { d.set(newValue, forKey: "fileDates") }
    }
    /// Files linked to dates (Desk 0.19): made when an icon lands on a date,
    /// kept when the icon goes off the calendar, moved when it lands on
    /// another date. JSON of [FileLink].
    static var fileLinks: [FileLink] {
        get { (d.data(forKey: "fileLinks")).flatMap { try? JSONDecoder().decode([FileLink].self, from: $0) } ?? [] }
        set { d.set(try? JSONEncoder().encode(newValue), forKey: "fileLinks") }
    }
    /// "date|name" for a file taken off a date while its icon still sits
    /// there: no link is made for it there until the icon is dropped again.
    static var fileHidden: [String] {
        get { d.stringArray(forKey: "fileHidden") ?? [] }
        set { d.set(newValue, forKey: "fileHidden") }
    }
    /// A measured Finder grid (slot width/height, where the lattice starts),
    /// learned from real icon positions; nil until the icons have been read.
    static var gridCalibration: [String: Double]? {
        get { d.dictionary(forKey: "gridCalibration") as? [String: Double] }
        set { d.set(newValue, forKey: "gridCalibration") }
    }
}

/// Desk's own record of what it did, for the next look at a problem:
/// ~/Library/Logs/Desk.log (Console.app shows it under Log Reports). Every
/// double-click's decision, every icon it moves and every calendar sync go
/// here. Kept under about a megabyte: the older half goes when it grows past.
enum Log {
    private static let queue = DispatchQueue(label: "desk.log")
    static let url: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/Desk.log")

    static func write(_ line: String) {
        let stamp = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withInternetDateTime])
        // A test copy (bundle id ending ".test") marks its lines.
        let test = Bundle.main.bundleIdentifier?.hasSuffix(".test") == true ? "TEST " : ""
        let text = "\(stamp) \(test)\(line)\n"
        queue.async {
            let fm = FileManager.default
            if !fm.fileExists(atPath: url.path) {
                try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                fm.createFile(atPath: url.path, contents: nil)
            }
            if let size = (try? fm.attributesOfItem(atPath: url.path))?[.size] as? Int, size > 1_000_000,
               let data = try? Data(contentsOf: url) {
                try? data.suffix(from: data.count / 2).write(to: url)
            }
            guard let h = try? FileHandle(forWritingTo: url) else { return }
            h.seekToEndOfFile()
            h.write(Data(text.utf8))
            try? h.close()
        }
    }
}

extension Prefs {
    /// The Mac calendars chosen for the sync (EKCalendar.calendarIdentifier).
    static var macCalendarIds: [String] {
        get { d.stringArray(forKey: "macCalendarIds") ?? [] }
        set { d.set(newValue, forKey: "macCalendarIds") }
    }
    static var lastSync: Date? {
        get { d.object(forKey: "macLastSync") as? Date }
        set { d.set(newValue, forKey: "macLastSync") }
    }
    /// The ✕ on the calendar's "Sign in" box: it stays away on this Mac
    /// (the menu's Sign in is still there).
    static var signInBoxHidden: Bool {
        get { d.bool(forKey: "signInBoxHidden") }
        set { d.set(newValue, forKey: "signInBoxHidden") }
    }
    static var lastSyncError: String? {
        get { d.string(forKey: "macLastSyncError") }
        set { d.set(newValue, forKey: "macLastSyncError") }
    }
}

/// The Show desktop shortcut (Desk's settings): on by default, Control-Shift-
/// Command-S until changed. The modifiers are Carbon's (controlKey, ...).
extension Prefs {
    static var showDesktopKeyOn: Bool {
        get { d.object(forKey: "showDesktopKeyOn") as? Bool ?? true }
        set { d.set(newValue, forKey: "showDesktopKeyOn") }
    }
    static var showDesktopKey: HotKeys.Combo {
        get {
            let code = d.object(forKey: "showDesktopKeyCode") as? Int ?? 1 /* kVK_ANSI_S */
            let mods = d.object(forKey: "showDesktopKeyMods") as? Int ?? Int(HotKeys.deskMods)
            return HotKeys.Combo(keyCode: code, mods: UInt32(mods))
        }
        set {
            d.set(newValue.keyCode, forKey: "showDesktopKeyCode")
            d.set(Int(newValue.mods), forKey: "showDesktopKeyMods")
        }
    }
    /// The last registration of the shortcut failed (another app holds it).
    static var showDesktopKeyTaken: Bool {
        get { d.bool(forKey: "showDesktopKeyTaken") }
        set { d.set(newValue, forKey: "showDesktopKeyTaken") }
    }
}

/// The calendar's look (Desk settings, 0.21): layout glass | lines | minimal,
/// opacity 0.05 to 1 (0.62 = the glass boxes as they always were), theme
/// auto | light | dark. Sent to the page as 'look'.
extension Prefs {
    struct Look: Equatable {
        var layout = "glass"
        var opacity = 0.62
        var theme = "auto"
        /// Month or Week (0.27), switched on the calendar or in Desk settings.
        var mode = "month"
        /// The buttons by the title folded away (0.30): its own pref, so Desk
        /// settings' copy of the look never puts it back.
        var dict: [String: Any] { ["layout": layout, "opacity": opacity, "theme": theme, "mode": mode, "folded": Prefs.toolsFolded] }
    }
    static var look: Look {
        get {
            var l = Look()
            if let s = d.string(forKey: "calLayout"), ["glass", "lines", "minimal"].contains(s) { l.layout = s }
            if let o = d.object(forKey: "calOpacity") as? Double { l.opacity = min(1, max(0.05, o)) }
            if let s = d.string(forKey: "calTheme"), ["auto", "light", "dark"].contains(s) { l.theme = s }
            if let s = d.string(forKey: "calView"), ["month", "week"].contains(s) { l.mode = s }
            return l
        }
        set {
            d.set(newValue.layout, forKey: "calLayout")
            d.set(newValue.opacity, forKey: "calOpacity")
            d.set(newValue.theme, forKey: "calTheme")
            d.set(newValue.mode, forKey: "calView")
        }
    }
}

/// Where the calendar sits (Desk 0.31, his ask 21 Dec: "decide its
/// position"): side centre | left | right | custom (c0 slots from the left),
/// r0 slots down from the top, cols x rows slots per date (0 = as big as fits).
extension Prefs {
    struct Place: Equatable, Codable {
        var side = "centre"
        var c0 = 0
        var r0 = 0
        var cols = 0
        var rows = 0
    }
    static var place: Place {
        get { d.data(forKey: "calPlace").flatMap { try? JSONDecoder().decode(Place.self, from: $0) } ?? Place() }
        set { d.set(try? JSONEncoder().encode(newValue), forKey: "calPlace") }
    }
    /// A file or folder dropped on a date (Desk 0.31): nil = ask, "move" =
    /// into Desk's folder for the date, "link" = linked, left on the desktop.
    static var fileIntoChoice: String? {
        get { d.string(forKey: "fileIntoChoice") }
        set { if let v = newValue { d.set(v, forKey: "fileIntoChoice") } else { d.removeObject(forKey: "fileIntoChoice") } }
    }
    /// Files and folders moved into dates or onto the shelf (Desk 0.31).
    static var storedItems: [StoredItem] {
        get { (d.data(forKey: "storedItems")).flatMap { try? JSONDecoder().decode([StoredItem].self, from: $0) } ?? [] }
        set { d.set(try? JSONEncoder().encode(newValue), forKey: "storedItems") }
    }
    /// Course id -> its folder's name in Documents > Desk > Courses (0.37).
    static var courseFolders: [String: String] {
        get { d.dictionary(forKey: "courseFolders") as? [String: String] ?? [:] }
        set { d.set(newValue, forKey: "courseFolders") }
    }
    /// The shelf at the screen's edge (Desk 0.31): off until switched on.
    static var shelfOn: Bool {
        get { d.bool(forKey: "shelfOn") }
        set { d.set(newValue, forKey: "shelfOn") }
    }
    static var shelfFolded: Bool {
        get { d.bool(forKey: "shelfFolded") }
        set { d.set(newValue, forKey: "shelfFolded") }
    }
}
