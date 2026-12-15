import Foundation

/// Words shown by the app. English is the key and the fallback; the other
/// languages come from Localizable.xcstrings (compiled into the .app by
/// make_app.sh).
func L(_ key: String) -> String {
    Bundle.main.localizedString(forKey: key, value: key, table: nil)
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
    static var lastSyncError: String? {
        get { d.string(forKey: "macLastSyncError") }
        set { d.set(newValue, forKey: "macLastSyncError") }
    }
}
