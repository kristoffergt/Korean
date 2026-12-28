import AppKit
import CoreServices
@preconcurrency import UserNotifications

/// How Finder's `desktop position` numbers relate to the calendar page (the
/// page's (0, 0) is the top left of the calendar window, which covers the
/// main screen's visible frame: the screen minus the menu bar and the Dock).
///
/// NOT YET SEEN ON A REAL DESKTOP. Assumed: the point is the centre of the
/// icon's picture, measured from the top left of the visible frame, so with
/// the Dock on the left Finder's x = 0 is the Dock's right edge. The other
/// reading Finder could have is the whole screen (top left, menu bar and
/// Dock included). Desk.log prints each read's lattice and the extremes of
/// the positions, so the next look can tell. To switch without a build:
///   defaults write com.kristoffergt.desk finderSpace screen    (whole screen)
///   defaults write com.kristoffergt.desk finderOriginX -float 50  (by hand)
///   defaults write com.kristoffergt.desk finderOriginY -float 30
/// and `defaults delete com.kristoffergt.desk gridCalibration` after a change.
enum FinderSpace {
    /// Where Finder's (0, 0) sits in the page's coordinates, negated: a page
    /// point is the Finder point minus this.
    static var origin: CGPoint {
        let d = Prefs.d
        if d.object(forKey: "finderOriginX") != nil || d.object(forKey: "finderOriginY") != nil {
            return CGPoint(x: d.double(forKey: "finderOriginX"), y: d.double(forKey: "finderOriginY"))
        }
        if (d.string(forKey: "finderSpace") == "screen" || (d.string(forKey: "finderSpace") == nil && autoScreen)), let s = NSScreen.main {
            return CGPoint(x: s.visibleFrame.minX - s.frame.minX, y: s.frame.maxY - s.visibleFrame.maxY)
        }
        return .zero
    }
    static var name: String {
        let d = Prefs.d
        if d.object(forKey: "finderOriginX") != nil || d.object(forKey: "finderOriginY") != nil { return "manual" }
        if let set = d.string(forKey: "finderSpace") { return set == "screen" ? "screen" : "visible" }
        return autoScreen ? "screen (from the icons)" : "visible"
    }
    /// Read from the icons (18 Dec, his Mac: Dock on the left, the right
    /// column at x 1374 on a 1440 screen whose usable part is 1389 wide).
    /// Finder lines the icons up from the screen's right edge, so a column
    /// that would stick out past the usable width means Finder counts from
    /// the screen's corner, not from beside the Dock and under the menu bar.
    /// Counting from the wrong corner put every date half a box away from
    /// Finder's grid, so a dropped file stayed on a corner between dates.
    static var autoScreen = false
    static func judge(_ finderXs: [Double], iconSize: Double) {
        guard Prefs.d.string(forKey: "finderSpace") == nil, let s = NSScreen.main, let maxX = finderXs.max() else { return }
        let screen = maxX + iconSize / 2 > s.visibleFrame.width + 4
        if screen != autoScreen {
            autoScreen = screen
            Log.write("files: Finder counts from the \(screen ? "screen's corner" : "usable area's corner") (right column at x \(Int(maxX)), usable width \(Int(s.visibleFrame.width)))")
        }
    }
    static func toPage(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x - origin.x, y: p.y - origin.y) }
    static func toFinder(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + origin.x, y: p.y + origin.y) }
    /// From the top of a grid slot down to the icon picture's top edge.
    /// 7 puts the icon and a two-line name together in the middle of a date
    /// (0.38). It was 14, which hung the name's second line below the box.
    static var iconTopPad: Double { Prefs.d.object(forKey: "iconTopPad") as? Double ?? 7 }
    /// The icon's centre inside a slot whose top left is (x, y).
    static func slotCentre(x: Double, y: Double, slot: CGSize, icon: Double) -> CGPoint {
        CGPoint(x: x + Double(slot.width) / 2, y: y + iconTopPad + icon / 2)
    }
}

/// "Snap files to dates". With the switch on (off at first: it needs the
/// person's OK for Desk to ask Finder, and macOS shows that question only
/// then), every few seconds while the calendar shows, Finder is asked where
/// each desktop icon sits. Each icon is matched to the date under it, the
/// date shows the file's name, and on the morning of a date with files a
/// notification says so. An icon that was just moved (or is new) and landed
/// on a date, or close to one, is put into the nearest free slot of that
/// date, so files dropped on a date line up in it. Icons outside every date
/// are never moved, and the files themselves are never touched or opened.
/// Every move is written to Desk.log.
///
/// Desk 0.19 LINKS files to dates (his ask, 18 Dec: two files on a date
/// that is one slot, a name of its own per date, taken off a date): a link
/// is made when an icon sits on (or is dropped on) a date, and kept when the
/// icon goes off the calendar; dropping it on another date moves the link.
/// A file dropped on a date with no free slot is linked there and its icon
/// goes to the nearest free slot beside the calendar. Each link keeps a
/// bookmark, so a file renamed or moved keeps its link. The links live in
/// Desk's prefs (this Mac's files), with the words shown for each file
/// (label) and the files taken off a date (fileHidden).
@MainActor
final class FileDates {
    static weak var shared: FileDates?
    private let calendar: CalendarController
    private var timer: Timer?
    private var running = false
    /// The icons last read, in the page's coordinates (for the double-click check).
    private(set) var iconRects: [CGRect] = [] { didSet { if iconRects != oldValue { onIcons?() } } }
    /// The icons sit elsewhere now: the calendar's click windows are laid
    /// again (one left out for an icon since gone stayed out, 26 Dec).
    var onIcons: (() -> Void)?
    /// Whether iconRects says where every icon is (the switch is on and Finder has been read).
    var iconsKnown: Bool { timer != nil && haveBaseline }
    /// Where each icon was at the last read (page coordinates). Empty until
    /// the first read after the switch goes on: that read moves nothing.
    private var last: [String: CGPoint] = [:]
    private var haveBaseline = false
    /// Where the page's corner was at the last read: when the Dock or the
    /// screen changes it, every icon's place in the page changes and none
    /// was moved by hand.
    private var lastOrigin: CGPoint?
    /// Icons already on the dates get them once, when the switch goes on for
    /// the first time; after that only a moved icon does (a restart in
    /// another month would date them all again).
    private var firstLink: Bool {
        get { !Prefs.d.bool(forKey: "filesFirstLinked") }
        set { Prefs.d.set(!newValue, forKey: "filesFirstLinked") }
    }
    /// Icons Desk just moved, and where to: a read that finds them there
    /// does not count as the person moving them.
    private var placed: [String: CGPoint] = [:]
    private var loggedLattice = ""
    var onDenied: (() -> Void)?

    /// How far outside a date an icon may land and still be taken into it.
    static let reach = 28.0

    init(calendar: CalendarController) {
        self.calendar = calendar
        Self.shared = self
    }

    /// Where the desktop's files are (a test copy may point elsewhere).
    static var desktopDir: URL {
        if LoginItem.isTestCopy, let t = Prefs.d.string(forKey: "testDesktopDir") { return URL(fileURLWithPath: t, isDirectory: true) }
        return FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
    }
    /// Testing only (a .test copy): a JSON file {name: [x, y]} in Finder's
    /// numbers stands in for Finder, so no real icon is ever read or moved.
    nonisolated static var testIcons: String? {
        Bundle.main.bundleIdentifier?.hasSuffix(".test") == true ? UserDefaults.standard.string(forKey: "testIcons") : nil
    }

    func sync() {
        let on = Prefs.filesOn && Prefs.calendarShown
        if on && timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.read() }
            }
            haveBaseline = false
            if firstLink, !links.isEmpty || !Prefs.fileHidden.isEmpty { firstLink = false }
            takeOffListed()
            last = [:]
            read()
        } else if !on, let t = timer {
            t.invalidate(); timer = nil
            iconRects = []
            last = [:]; placed = [:]; haveBaseline = false
            calendar.send("files", [Any]())
            scheduleReminders()
        }
        DeskStore.shared.keepAdded()
        if Prefs.fileLinks.contains(where: { $0.added == nil }) { Prefs.fileLinks = links }
        if on, timer != nil { push() }
    }

    /// Asks for notifications too, the first time the switch goes on.
    static func askForNotifications() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    // One item Finder cannot place (his log, 18 Dec: "Can't get item 3 of
    // desktop" on every read) used to fail the whole read, so no file was
    // ever known or snapped; each item is now read on its own and a bad one
    // is skipped.
    nonisolated private static let readScript = """
    tell application "Finder"
      set out to ""
      set bad to 0
      set why to ""
      -- All in one question (0.35 s for 43 items); one by one (1.0 s) only
      -- when Finder cannot place one of them.
      try
        set {nms, pts} to {name, desktop position} of every item of desktop
        if (count of nms) is (count of pts) then
          repeat with k from 1 to count of nms
            set p to item k of pts
            set out to out & (item k of nms) & tab & ((item 1 of p) as integer) & tab & ((item 2 of p) as integer) & linefeed
          end repeat
          return out & "#bad" & tab & 0 & tab & (count of nms) & tab
        end if
      end try
      set out to ""
      set nms to name of every item of desktop
      repeat with nm in nms
        try
          set p to desktop position of item (nm as text) of desktop
          set out to out & nm & tab & ((item 1 of p) as integer) & tab & ((item 2 of p) as integer) & linefeed
        on error e
          set bad to bad + 1
          if why is "" then set why to e
        end try
      end repeat
      return out & "#bad" & tab & bad & tab & (count of nms) & tab & why
    end tell
    """

    nonisolated private static func osascript(_ source: String) -> (out: String, err: String, ok: Bool) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", source]
        let out = Pipe(), err = Pipe()
        p.standardOutput = out; p.standardError = err
        var text = "", error = ""
        do {
            try p.run()
            text = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            error = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            p.waitUntilExit()
        } catch { return ("", "\(error)", false) }
        return (text, error, p.terminationStatus == 0)
    }

    /// Whether Desk may send Apple Events to Finder: noErr, -1743 (the
    /// person said no), -1744 (not asked yet), -600 (Finder not running).
    /// With `ask`, macOS shows its "Desk wants to control Finder" prompt and
    /// this waits for the answer, so never call it on the main thread.
    nonisolated static func finderPermission(ask: Bool) -> OSStatus {
        var target = AEAddressDesc()
        let bid = "com.apple.finder"
        let made = bid.withCString { AECreateDesc(DescType(typeApplicationBundleID), $0, bid.utf8.count, &target) }
        guard made == noErr else { return OSStatus(made) }
        defer { AEDisposeDesc(&target) }
        return AEDeterminePermissionToAutomateTarget(&target, AEEventClass(typeWildCard), AEEventID(typeWildCard), ask)
    }

    /// The last failure written to the log, so a repeat every 4 seconds is
    /// not written again.
    private var loggedFailure = ""

    private func logFailure(_ line: String) {
        if line != loggedFailure { loggedFailure = line; Log.write(line) }
    }

    /// Reads left to make right after a drop, until one finds an icon moved.
    private var quick = 0
    private var dropAt = Date.distantPast
    /// Where the pointer let go, in the page (a class there takes the file).
    private var dropPoint: CGPoint?

    /// The mouse was let go after a drag over the desktop: look now, not at
    /// the next 4-second read. Finder may need a moment to place the icon,
    /// so a read that finds nothing moved is followed by another.
    func dropped(at p: NSPoint) {
        guard timer != nil else { return }
        dropPoint = calendar.pagePoint(p)
        quick = 3
        dropAt = Date()
        readSoon(0.08)
    }

    private func readSoon(_ wait: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            MainActor.assumeIsolated { self?.read() }
        }
    }

    /// A read is over: again soon when a drop has not been seen yet.
    private func readDone(moved: Bool) {
        running = false
        guard quick > 0 else { return }
        if moved { Log.write("files: drop seen after \(Int(Date().timeIntervalSince(dropAt) * 1000)) ms") }
        quick = moved ? 0 : quick - 1
        if quick > 0 { readSoon(0.2) }
    }

    private func read() {
        // Paused while Show desktop's cover hides the icons.
        guard !running, calendar.window.isVisible, !DesktopCover.isUp else { return }
        running = true
        DispatchQueue.global(qos: .userInitiated).async {
            // Asking Finder through osascript never brought up the prompt
            // (15 Dec: macOS answered "not decided" every 4 seconds and the
            // switch did nothing). Desk asks macOS itself first.
            var access = Self.testIcons != nil ? noErr : Self.finderPermission(ask: false)
            if access == OSStatus(errAEEventWouldRequireUserConsent) { access = Self.finderPermission(ask: true) }
            guard access == noErr else {
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { self.got("", ok: false, error: "Finder access \(access)\(access == OSStatus(errAEEventNotPermitted) ? " (-1743)" : "")") }
                }
                return
            }
            let r = Self.testIcons.map(Self.stubRead) ?? Self.osascript(Self.readScript)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self.got(r.out, ok: r.ok, error: r.err) }
            }
        }
    }

    private struct Icon { let name: String; let finder: CGPoint; let page: CGPoint }

    private func got(_ text: String, ok: Bool, error: String) {
        guard ok else {
            running = false
            quick = 0
            // -1743: the person said no to Desk controlling Finder.
            if error.contains("-1743") {
                Log.write("files: Finder refused (-1743), switch off")
                loggedFailure = ""
                Prefs.filesOn = false
                sync()
                onDenied?()
            } else {
                logFailure("files: Finder did not answer: \(error.trimmingCharacters(in: .whitespacesAndNewlines))")
            }
            return
        }
        loggedFailure = ""
        var icons: [Icon] = []
        let finder = FinderGrid.read()
        // Which corner Finder counts from, judged before any point is mapped.
        let xs: [Double] = text.split(separator: "\n").compactMap { line in
            let f = line.split(separator: "\t", omittingEmptySubsequences: false)
            return f.count >= 3 && f[0] != "#bad" ? Double(f[1].trimmingCharacters(in: .whitespaces)) : nil
        }
        let wasScreen = FinderSpace.autoScreen
        FinderSpace.judge(xs, iconSize: Double(finder.iconSize))
        if wasScreen != FinderSpace.autoScreen { Prefs.gridCalibration = nil }
        for line in text.split(separator: "\n") {
            let f = line.split(separator: "\t", omittingEmptySubsequences: false)
            // The read's own tally: how many items Finder could not place, of how many, and why.
            if f.first == "#bad" {
                if f.count >= 3, f[1] != "0" { logFailure("files: Finder could not place \(f[1]) of \(f[2]) desktop items: \(f.count > 3 ? String(f[3]) : "")") }
                continue
            }
            guard f.count >= 3, let x = Double(f[1].trimmingCharacters(in: .whitespaces)),
                  let y = Double(f[2].trimmingCharacters(in: .whitespaces)) else { continue }
            let fp = CGPoint(x: x, y: y)
            icons.append(Icon(name: String(f[0]), finder: fp, page: FinderSpace.toPage(fp)))
        }
        let s = finder.iconSize
        iconRects = icons.map { CGRect(x: $0.page.x - s / 2 - 4, y: $0.page.y - s / 2 - 4, width: s + 8, height: s + 8 + finder.textSize * 2.6) }
        logLattice(icons, finder: finder)
        calibrate(icons.map(\.page), finder: finder)

        // A linked file renamed in Finder comes back under its new name:
        // the link follows it, and the icon does not count as a new one.
        let present = Dictionary(icons.map { ($0.name, $0.page) }, uniquingKeysWith: { a, _ in a })
        for (old, new) in followRenames(present: present) {
            if let p = last[old] { last[new] = p } else { last[new] = present[new] }
        }

        // Which icons the person just moved (or are new on the desktop).
        var moved: [Icon] = []
        let shifted = lastOrigin.map { dist($0, FinderSpace.origin) > 0.5 } ?? false
        lastOrigin = FinderSpace.origin
        if shifted { placed = [:] }
        for i in icons {
            if let p = placed[i.name], dist(p, i.page) < 3 { placed[i.name] = nil; continue }
            if let was = last[i.name] {
                if !shifted, dist(was, i.page) > 3 { moved.append(i) }
            } else if haveBaseline {
                moved.append(i)
            }
        }
        last = present
        let first = !haveBaseline
        haveBaseline = true
        if first { Log.write("files: first read, \(icons.count) icons, nothing moved (\(FinderSpace.name) space, origin \(FinderSpace.origin))") }

        calendar.call("return typeof deskCells === 'function' ? deskCells() : null") { [weak self] v in
            guard let self else { return }
            let cells = (v as? [[String: Any]] ?? []).compactMap(Cell.init)
            var final = present
            var moves: [(Icon, CGPoint, String)] = []
            var overflow: [String: String] = [:]
            if Prefs.d.object(forKey: "snapOff") as? Bool != true {
                for i in moved {
                    guard let t = self.target(for: i, cells: cells, icons: final, finder: finder) else { continue }
                    final[i.name] = t.to
                    moves.append((i, t.to, t.date))
                    if t.beside { overflow[i.name] = t.date }
                }
            }
            self.move(moves, beside: overflow)
            if let (name, date) = overflow.first, Prefs.d.bool(forKey: "fileBesideTold") == false {
                Prefs.d.set(true, forKey: "fileBesideTold")
                Log.write("files: told about \(name) beside the calendar")
                Toast.show(String(format: L("The file is on %@. Its icon moved beside the calendar."), Self.dayText(date)), action: L("OK")) {}
            }
            let points: [[String: Any]] = final.map { ["name": $0.key, "x": $0.value.x, "y": $0.value.y] }
            self.calendar.call("return typeof deskDatesAt === 'function' ? deskDatesAt(points) : null", ["points": points]) { [weak self] v in
                guard let self else { return }
                self.readDone(moved: !moved.isEmpty)
                guard let list = v as? [[String: Any]] else { return }
                var dated: [String: String] = [:]
                for f in list { if let n = f["name"] as? String, let d = f["date"] as? String { dated[n] = d } }
                self.lastPoints = final
                let names = Set(moved.map(\.name))
                // Dragged out of a date onto the desktop: look in the date's
                // folder now (28 Dec: its name stayed on the old date for 49 s).
                if DeskStore.shared.items.contains(where: { names.contains($0.name) }) { DeskStore.shared.refresh(force: true) }
                let go = { (course: (id: String, title: String)?) in
                    self.reconcile(dated: dated, dropped: names, beside: overflow, present: final, course: course)
                    self.push()
                }
                guard !names.isEmpty, let p = self.dropPoint, Date().timeIntervalSince(self.dropAt) < 5 else { go(nil); return }
                self.dropPoint = nil
                self.calendar.call("return typeof deskClassAt === 'function' ? deskClassAt(x, y) : null", ["x": p.x, "y": p.y]) { v in
                    let c = v as? [String: Any]
                    go((c?["id"] as? String).map { ($0, c?["title"] as? String ?? "") })
                }
            }
        }
    }

    // MARK: into dates (Desk 0.31)

    /// Dropped on a date and waiting for "Put it in the date?".
    private var asking: Set<String> = []
    private var waiting: [(name: String, date: String, course: (id: String, title: String)?)] = []
    private var askOpen = false

    /// One question at a time; the answer moves the item in (Finder, into
    /// ~/Documents/Desk/<date>) or links it as before.
    private func askNext() {
        guard !askOpen, !waiting.isEmpty else { return }
        let (name, date, course) = waiting.removeFirst()
        askOpen = true
        let choice = course.map { DeskStore.askCourse(name: name, course: DeskStore.courseFolder(id: $0.id, title: $0.title)) } ?? DeskStore.ask(name: name, date: date)
        askOpen = false
        if choice == "course", let course {
            DeskStore.shared.moveToCourse(name: name, id: course.id, title: course.title) { [weak self] final in
                guard let self else { return }
                self.asking.remove(name)
                if let final {
                    self.gone(name)
                    Toast.show(String(format: L("Moved to the course folder: %@"), name.count > 40 ? String(name.prefix(39)) + "\u{2026}" : name), action: L("Undo")) { [weak self] in
                        DeskStore.shared.moveFromCourse(name: final, id: course.id, title: course.title) { ok in
                            if ok { self?.haveBaseline = false } else { self?.sayNotMoved() }
                        }
                    }
                } else { self.sayNotMoved() }
                self.push()
                self.askNext()
            }
        } else if choice == "none" {
            // Its icon stays where it was put; a date it had goes.
            asking.remove(name)
            if links.contains(where: { $0.name == name }) { links.removeAll { $0.name == name }; save(); push() }
            Log.write("files: \(name) left off the calendar")
            askNext()
        } else if date.isEmpty {
            asking.remove(name)
            askNext()
        } else if choice == "move" {
            DeskStore.shared.moveIn(name: name, from: Self.desktopDir, date: date) { [weak self] it in
                guard let self else { return }
                self.asking.remove(name)
                if it != nil {
                    self.gone(name)
                } else { self.sayNotMoved() }
                self.push()
                self.askNext()
            }
        } else {
            asking.remove(name)
            linkNow(name, date)
            askNext()
        }
    }

    /// The item has left the desktop: a link it had goes, and the date takes
    /// clicks where its icon was.
    private func gone(_ name: String) {
        links.removeAll { $0.name == name }
        last[name] = nil
        if let p = lastPoints.removeValue(forKey: name) { iconRects.removeAll { $0.contains(p) } }
        save()
    }

    private func sayNotMoved() {
        Toast.show(DeskStore.shared.refused
            ? L("Desk could not move it. You can allow Desk in System Settings > Privacy & Security > Files and Folders.")
            : L("Desk could not move it. It stays on the desktop."), action: L("OK")) {}
    }

    /// Linked as a drop always was (the answer "Keep it on the desktop").
    private func linkNow(_ name: String, _ date: String) {
        Prefs.fileHidden = Prefs.fileHidden.filter { !$0.hasSuffix("|" + name) }
        if let i = links.firstIndex(where: { $0.name == name }) {
            links[i].date = date
            links[i].label = nil
            links[i].done = false
            links[i].added = DeskStore.today
        } else {
            let url = Self.desktopDir.appendingPathComponent(name)
            let bm = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
            links.append(FileLink(id: UUID().uuidString.lowercased(), name: name, path: url.path, bookmark: bm, date: date,
                                  label: nil, missing: false, dir: url.pathExtension.isEmpty, done: false, added: DeskStore.today))
        }
        Log.write("files: \(name) linked to \(date) (kept on the desktop)")
        save()
        push()
    }

    // MARK: links

    /// Where each icon was at the last read (page points, after any snap).
    private var lastPoints: [String: CGPoint] = [:]
    private var links: [FileLink] = Prefs.fileLinks.map { l in
        var l = l
        if l.added == nil { l.added = DeskStore.today }
        return l
    }
    /// The last link taken off a date, for Undo.
    private var removed: (link: FileLink, hidden: String)?

    private func save() {
        Prefs.fileLinks = links
        var map: [String: String] = [:]
        for l in links where !l.missing { map[l.label ?? l.name] = l.date }
        if map != Prefs.fileDates {
            Prefs.fileDates = map
        }
    }

    /// Whether a link's file is there, and where (bookmark first), updating
    /// its path, kind and bookmark. A file in the Trash counts as gone.
    private func resolve(_ l: inout FileLink) -> URL? {
        var url: URL?
        if let b = l.bookmark {
            var stale = false
            if let u = try? URL(resolvingBookmarkData: b, options: [.withoutUI, .withoutMounting], relativeTo: nil, bookmarkDataIsStale: &stale) {
                url = u
                if stale { l.bookmark = try? u.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) }
            }
        }
        if url == nil { url = URL(fileURLWithPath: l.path) }
        var isDir: ObjCBool = false
        guard let u = url, FileManager.default.fileExists(atPath: u.path, isDirectory: &isDir), !u.path.contains("/.Trash/") else {
            l.missing = true
            return nil
        }
        l.missing = false
        l.path = u.path
        l.dir = isDir.boolValue && u.pathExtension.isEmpty
        return u
    }

    /// Links whose icon is not on the desktop under their name: renamed,
    /// moved away or gone. Returns the renames (old name, new name).
    private func followRenames(present: [String: CGPoint]) -> [(String, String)] {
        var renames: [(String, String)] = []
        let desk = Self.desktopDir.standardizedFileURL.path
        var changed = false
        for i in links.indices where present[links[i].name] == nil {
            let before = links[i]
            if let u = resolve(&links[i]), u.deletingLastPathComponent().standardizedFileURL.path == desk {
                let n = u.lastPathComponent
                if n != links[i].name, present[n] != nil, !links.contains(where: { $0.name == n }) {
                    Log.write("files: \(links[i].name) is now \(n), its link on \(links[i].date) follows")
                    let hid = Prefs.fileHidden.map { $0.hasSuffix("|" + links[i].name) ? String($0.dropLast(links[i].name.count)) + n : $0 }
                    Prefs.fileHidden = hid
                    renames.append((links[i].name, n))
                    links[i].name = n
                }
            }
            if links[i] != before { changed = true }
        }
        if changed { save() }
        return renames
    }

    /// After a read: each icon on a date is linked to it (unless taken off
    /// that date), a dropped icon clears what was taken off, and a file put
    /// beside a full date is linked to the date it was dropped on.
    private func reconcile(dated: [String: String], dropped: Set<String>, beside: [String: String], present: [String: CGPoint], course: (id: String, title: String)? = nil) {
        var hidden = Set(Prefs.fileHidden)
        let hiddenBefore = hidden
        let before = links
        // Desk 0.31: a file or folder just dropped on a date may go INTO it
        // (asked first, unless "Don't ask again" kept an answer). Until the
        // answer it is left alone: neither linked nor moved.
        var dated = dated, beside = beside
        if let course {
            for name in dropped where !asking.contains(name) {
                asking.insert(name)
                waiting.append((name, beside[name] ?? dated[name] ?? "", course))
            }
        } else if Prefs.fileIntoChoice != "link" {
            for name in dropped {
                guard let date = beside[name] ?? dated[name], !asking.contains(name) else { continue }
                if let l = links.first(where: { $0.name == name }), l.date == date { continue }
                asking.insert(name)
                waiting.append((name, date, nil))
            }
        }
        for name in asking { dated[name] = nil; beside[name] = nil }
        if !waiting.isEmpty { DispatchQueue.main.async { [weak self] in self?.askNext() } }
        func link(_ name: String, _ date: String) {
            if let i = links.firstIndex(where: { $0.name == name }) {
                if links[i].date != date {
                    Log.write("files: \(name) moves from \(links[i].date) to \(date)")
                    links[i].date = date
                    links[i].label = nil
                    links[i].done = false
                    links[i].added = DeskStore.today
                }
                return
            }
            let url = Self.desktopDir.appendingPathComponent(name)
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { return }
            let bm = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
            links.append(FileLink(id: UUID().uuidString.lowercased(), name: name, path: url.path, bookmark: bm, date: date,
                                  label: nil, missing: false, dir: isDir.boolValue && url.pathExtension.isEmpty, done: false, added: DeskStore.today))
            Log.write("files: \(name) linked to \(date)")
        }
        for name in dropped where dated[name] != nil || beside[name] != nil {
            hidden = hidden.filter { !$0.hasSuffix("|" + name) }
        }
        // Only an icon the person moved gets another date. The icons stay where
        // they are when the calendar turns to another month, so going by what
        // is under them changed the dates of all of them (until 0.37). The
        // first read links the ones that have no date yet.
        let known = Set(links.map(\.name))
        for (name, date) in dated where (dropped.contains(name) || (firstLink && !known.contains(name))) && !hidden.contains(date + "|" + name) { link(name, date) }
        if firstLink { firstLink = false }
        for (name, date) in beside { link(name, date) }
        // Present icons are there: a link that was gone and came back is whole again.
        for i in links.indices where present[links[i].name] != nil && links[i].missing { _ = resolve(&links[i]) }
        if hidden != hiddenBefore { Prefs.fileHidden = Array(hidden).sorted() }
        if links != before { save() }
    }

    /// The links to the calendar page, with where each icon is; the page
    /// answers with the keys it has no picture for.
    func push(then: (() -> Void)? = nil) {
        guard timer != nil else { then?(); return }
        let store = DeskStore.shared
        store.refresh()
        scheduleReminders()
        var list: [[String: Any]] = links.map { l in
            var d: [String: Any] = ["key": l.id, "name": l.name, "date": l.date, "dir": l.dir, "missing": l.missing, "done": l.done ?? false, "added": l.added ?? ""]
            if let lb = l.label { d["label"] = lb }
            if let p = lastPoints[l.name] { d["x"] = p.x; d["y"] = p.y }
            return d
        }
        // Items moved into dates (Desk 0.31): no icon on the desktop any more.
        for it in store.items where it.date != "shelf" {
            var d: [String: Any] = ["key": "s:" + it.id, "name": it.name, "date": it.date, "dir": it.dir, "missing": it.missing, "stored": true, "done": it.done ?? false, "added": it.added ?? ""]
            if let lb = it.label { d["label"] = lb }
            list.append(d)
        }
        let icons: [[String: Any]] = lastPoints.values.map { ["x": $0.x, "y": $0.y] }
        calendar.call("if (typeof deskSetFiles !== 'function') return null; return deskSetFiles(list, icons, {courses: true});", ["list": list, "icons": icons]) { [weak self] v in
            guard let self, let want = v as? [String], !want.isEmpty else { then?(); return }
            var m: [String: String] = [:]
            for k in want { if let l = self.links.first(where: { $0.id == k }) { m[k] = l.missing ? "" : Self.iconData(l.path) } }
            for k in want where k.hasPrefix("s:") {
                if let it = store.items.first(where: { "s:" + $0.id == k }) { m[k] = DeskStore.iconData(it) }
            }
            self.calendar.call("return typeof deskSetFileIcons === 'function' ? deskSetFileIcons(m) : null", ["m": m]) { _ in then?() }
        }
    }

    /// The file's own Finder picture, 40 pixels (20 points at 2x), as a PNG data URL.
    static func iconData(_ path: String) -> String {
        let img = NSWorkspace.shared.icon(forFile: path)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 40, pixelsHigh: 40, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return "" }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        img.draw(in: NSRect(x: 0, y: 0, width: 40, height: 40))
        NSGraphicsContext.restoreGraphicsState()
        guard let png = rep.representation(using: .png, properties: [:]) else { return "" }
        return "data:image/png;base64," + png.base64EncodedString()
    }

    static func dayText(_ date: String) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        guard let d = f.date(from: date) else { return date }
        let o = DateFormatter(); o.locale = Locale(identifier: Lang.code)
        o.setLocalizedDateFormatFromTemplate("MMMMd")
        return o.string(from: d)
    }

    /// The entry window's file rows: open the file, give it words of its own
    /// on its date (empty = its name again), take it off its date.
    func act(_ a: [String: Any], done: @escaping ([String: Any]) -> Void) {
        let key = a["key"] as? String ?? ""
        if a["action"] as? String == "fileCourse" {
            let c = a["course"] as? [String: Any]
            guard let id = c?["id"] as? String, !id.isEmpty else { done(["ok": false]); return }
            done(["ok": DeskStore.shared.openCourse(id: id, title: c?["title"] as? String ?? "")])
            return
        }
        // An item moved into the date (Desk 0.31): it lives in Desk's folder.
        if key.hasPrefix("s:") {
            let id = String(key.dropFirst(2))
            let store = DeskStore.shared
            guard let it = store.items.first(where: { $0.id == id }) else { done(["ok": false, "reason": "gone"]); return }
            switch a["action"] as? String {
            case "fileOpen": done(["ok": store.open(id)])
            case "fileReveal": done(["ok": store.reveal(id)])
            case "fileTick":
                store.setDone(id, a["done"] as? Bool ?? false)
                push { done(["ok": true]) }
            case "fileLabel":
                var label = (a["label"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if label.count > 200 { label = String(label.prefix(200)) }
                store.setLabel(id, label.isEmpty || label == it.name ? nil : label)
                push { done(["ok": true]) }
            case "fileBack", "fileRemove":
                store.moveBack(id) { [weak self] ok in
                    guard let self else { return }
                    if ok { self.haveBaseline = false }
                    self.push { done(ok ? ["ok": true, "title": it.label ?? it.name] : ["ok": false]) }
                }
            default: done(["ok": false])
            }
            return
        }
        guard let i = links.firstIndex(where: { $0.id == key }) else { done(["ok": false, "reason": "gone"]); return }
        switch a["action"] as? String {
        case "fileOpen":
            guard let u = resolve(&links[i]) else { save(); push(); done(["ok": false, "reason": "gone"]); return }
            Log.write("files: open \(links[i].name)")
            done(["ok": NSWorkspace.shared.open(u)])
        case "fileTick":
            links[i].done = a["done"] as? Bool ?? false
            Log.write("files: \(links[i].name) on \(links[i].date) \(links[i].done == true ? "done" : "open again")")
            save()
            push { done(["ok": true]) }
        case "fileLabel":
            var label = (a["label"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if label.count > 200 { label = String(label.prefix(200)) }
            links[i].label = label.isEmpty || label == links[i].name ? nil : label
            Log.write("files: \(links[i].name) on \(links[i].date) \(links[i].label == nil ? "shows its name" : "has words of its own")")
            save()
            push { done(["ok": true]) }
        case "fileRemove":
            let l = links.remove(at: i)
            let h = l.date + "|" + l.name
            var hidden = Prefs.fileHidden
            if !hidden.contains(h) { hidden.append(h) }
            Prefs.fileHidden = hidden
            removed = (l, h)
            Log.write("files: \(l.name) taken off \(l.date)")
            save()
            push { done(["ok": true, "title": l.label ?? l.name]) }
        default:
            done(["ok": false])
        }
    }

    /// "date|name" entries left in `fileTakeOff` are taken off their dates
    /// once, at the start (dates that turning the month gave files before
    /// 0.38). One that has another date by then keeps it.
    private func takeOffListed() {
        guard let list = Prefs.d.stringArray(forKey: "fileTakeOff") else { return }
        Prefs.d.removeObject(forKey: "fileTakeOff")
        let off = links.map { $0.date + "|" + $0.name }.filter(list.contains)
        guard !off.isEmpty else { return }
        links.removeAll { off.contains($0.date + "|" + $0.name) }
        Prefs.fileHidden = Array(Set(Prefs.fileHidden + off)).sorted()
        Log.write("files: \(off.count) old dates cleared")
        save()
    }

    /// Undo for the last file taken off a date.
    func undoRemove(then: @escaping () -> Void) {
        guard let r = removed else { then(); return }
        removed = nil
        links.removeAll { $0.name == r.link.name }
        links.append(r.link)
        Prefs.fileHidden = Prefs.fileHidden.filter { $0 != r.hidden }
        Log.write("files: \(r.link.name) back on \(r.link.date)")
        save()
        push(then: then)
    }

    /// One date on the page: its rectangle in page coordinates.
    struct Cell {
        let date: String, rect: CGRect
        init?(_ d: [String: Any]) {
            guard let date = d["date"] as? String, let l = d["l"] as? Double, let t = d["t"] as? Double,
                  let w = d["w"] as? Double, let h = d["h"] as? Double else { return nil }
            self.date = date
            rect = CGRect(x: l, y: t, width: w, height: h)
        }
    }

    private func dist(_ a: CGPoint, _ b: CGPoint) -> Double { hypot(Double(a.x - b.x), Double(a.y - b.y)) }

    /// The slot an icon that landed at `i.page` should go to, or nil to
    /// leave it: outside every date (by more than `reach`), already alone in
    /// a slot of its date, or its date full.
    private func target(for i: Icon, cells: [Cell], icons: [String: CGPoint], finder: FinderGrid) -> (to: CGPoint, date: String, beside: Bool)? {
        let p = i.page
        let hit = cells.first(where: { $0.rect.contains(p) })
            ?? cells.filter({ $0.rect.insetBy(dx: -Self.reach, dy: -Self.reach).contains(p) })
                    .min(by: { dist(center($0.rect), p) < dist(center($1.rect), p) })
        guard let cell = hit else { return nil }
        let g = calendar.grid
        let slot = CGSize(width: g.sw, height: g.sh)
        let cols = max(1, Int((Double(cell.rect.width) / g.sw).rounded()))
        let rows = max(1, Int((Double(cell.rect.height) / g.sh).rounded()))
        var slots: [CGRect] = []
        for r in 0..<rows { for c in 0..<cols {
            slots.append(CGRect(x: Double(cell.rect.minX) + Double(c) * g.sw, y: Double(cell.rect.minY) + Double(r) * g.sh, width: g.sw, height: g.sh))
        } }
        let others = icons.filter { $0.key != i.name }.map(\.value)
        let free = slots.filter { s in !others.contains(where: { s.contains($0) }) }
        guard let best = free.min(by: { dist(center($0), p) < dist(center($1), p) }) else {
            // A full date (one slot on his Mac): the file is linked to it and
            // its icon goes to the nearest free slot beside the calendar.
            guard let to = besideSlot(near: p, cells: cells, icons: icons, except: i.name, finder: finder) else {
                Log.write("snap: \(i.name) landed on \(cell.date), no free slot there or beside the calendar, left at \(fmt(i.finder))")
                return (i.page, cell.date, true)
            }
            return (to, cell.date, true)
        }
        let to = FinderSpace.slotCentre(x: Double(best.minX), y: Double(best.minY), slot: slot, icon: finder.iconSize)
        if dist(to, p) < 3 { return nil }
        return (to, cell.date, false)
    }

    /// The free slot of Finder's grid nearest `p` that is clear of the
    /// calendar (its dates and its heading) and of every other icon.
    private func besideSlot(near p: CGPoint, cells: [Cell], icons: [String: CGPoint], except name: String, finder: FinderGrid) -> CGPoint? {
        guard let firstCell = cells.first else { return nil }
        let g = calendar.grid
        let cal = Prefs.gridCalibration
        let sw = cal?["sw"] ?? Double(finder.slot.width), sh = cal?["sh"] ?? Double(finder.slot.height)
        let px = cal?["x"] ?? g.px, py = cal?["y"] ?? g.py
        let size = calendar.window.frame.size
        var block = cells.reduce(firstCell.rect) { $0.union($1.rect) }
        // The month's heading: above the dates (the page gives a short month
        // a heading row of its own), else beside them on the left.
        if block.minY > g.y + 1 { block = block.union(CGRect(x: block.minX, y: g.y, width: block.width, height: block.minY - g.y)) }
        else { block = block.union(CGRect(x: 0, y: block.minY, width: block.minX, height: block.height)) }
        let others = icons.filter { $0.key != name }.map(\.value)
        var best: (CGPoint, Double)?
        var y = py
        while y + sh <= Double(size.height) + 0.5 {
            var x = px
            while x + sw <= Double(size.width) + 0.5 {
                let r = CGRect(x: x, y: y, width: sw, height: sh)
                if !r.insetBy(dx: 2, dy: 2).intersects(block) && !others.contains(where: { r.contains($0) }) {
                    let c = FinderSpace.slotCentre(x: x, y: y, slot: CGSize(width: sw, height: sh), icon: finder.iconSize)
                    let d = dist(c, p)
                    if best == nil || d < best!.1 { best = (c, d) }
                }
                x += sw
            }
            y += sh
        }
        return best?.0
    }

    private func center(_ r: CGRect) -> CGPoint { CGPoint(x: r.midX, y: r.midY) }
    private func fmt(_ p: CGPoint) -> String { "{\(Int(p.x.rounded())), \(Int(p.y.rounded()))}" }

    /// Tells Finder where the icons go, in one script, and logs each move.
    private func move(_ moves: [(Icon, CGPoint, String)], beside: [String: String] = [:]) {
        let moves = moves.filter { dist($0.0.page, $0.1) >= 3 }
        guard !moves.isEmpty else { return }
        func quoted(_ s: String) -> String {
            "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
        }
        var lines = ["tell application \"Finder\""]
        for (i, to, date) in moves {
            let f = FinderSpace.toFinder(to)
            let x = Int(f.x.rounded()), y = Int(f.y.rounded())
            placed[i.name] = CGPoint(x: Double(x) - Double(FinderSpace.origin.x), y: Double(y) - Double(FinderSpace.origin.y))
            last[i.name] = placed[i.name]
            lines.append("  try")
            lines.append("    set desktop position of item \(quoted(i.name)) of desktop to {\(x), \(y)}")
            lines.append("  end try")
            Log.write(beside[i.name] != nil
                ? "snap: \(i.name) landed on \(date), which is full: linked there, icon from \(fmt(i.finder)) to {\(x), \(y)} beside the calendar (Finder coordinates)"
                : "snap: \(i.name) on \(date): from \(fmt(i.finder)) to {\(x), \(y)} (Finder coordinates, \(FinderSpace.name) space)")
            Self.stubMove(i.name, x, y)
        }
        lines.append("end tell")
        let source = lines.joined(separator: "\n")
        if Self.testIcons != nil { return }
        DispatchQueue.global(qos: .utility).async {
            let r = Self.osascript(source)
            if !r.ok { Log.write("snap: Finder said \(r.err.trimmingCharacters(in: .whitespacesAndNewlines))") }
        }
    }

    /// Once per change: the lattice the icons sit on and their extremes, in
    /// Finder's own numbers, beside the screen's frames. This is what tells
    /// whether FinderSpace's reading is right.
    private func logLattice(_ icons: [Icon], finder: FinderGrid) {
        guard !icons.isEmpty, let s = NSScreen.main else { return }
        let xs = icons.map { Double($0.finder.x) }, ys = icons.map { Double($0.finder.y) }
        let line = "lattice: \(icons.count) icons, x \(Int(xs.min()!))...\(Int(xs.max()!)), y \(Int(ys.min()!))...\(Int(ys.max()!)); screen \(Int(s.frame.width))x\(Int(s.frame.height)), visible x \(Int(s.visibleFrame.minX - s.frame.minX)) top \(Int(s.frame.maxY - s.visibleFrame.maxY)) \(Int(s.visibleFrame.width))x\(Int(s.visibleFrame.height)); Finder \(Int(finder.iconSize))/\(Int(finder.spacing))/\(Int(finder.textSize)) \(finder.arrangeBy); space \(FinderSpace.name)"
        if line != loggedLattice { loggedLattice = line; Log.write(line) }
    }

    /// Icons snapped to the grid sit on one lattice: their spacing across and
    /// down is the true slot size, and where they sit fixes where it starts
    /// (in the page's coordinates, so the Dock's side and size are in it).
    private func calibrate(_ pts: [CGPoint], finder: FinderGrid) {
        guard finder.arrangeBy == "grid", pts.count >= 2 else { return }
        func pitch(_ v: [Double], near guess: Double) -> Double? {
            let u = Array(Set(v.map { $0.rounded() })).sorted()
            var steps: [Double] = []
            for i in 1..<max(1, u.count) {
                let d = u[i] - u[i - 1]
                // Neighbouring columns, or two apart.
                if d > guess * 0.7 && d < guess * 1.3 { steps.append(d) }
                else if d > guess * 1.7 && d < guess * 2.3 { steps.append(d / 2) }
            }
            guard !steps.isEmpty else { return nil }
            return steps.sorted()[steps.count / 2]
        }
        /// The phase most points agree on (mod the pitch), so one icon put
        /// down off the grid does not move the whole calendar. Counted round
        /// the circle: his rows sit at 0 and at 110 of a 111 pitch (one point
        /// apart), and counting them as two answers made the calendar jump a
        /// whole row every 4 seconds (his recording, 18 Dec 23:41). Kept in
        /// [-3, pitch - 3) so a phase of 110 reads as -1, next to 0.
        func phase(_ v: [Double], _ pitch: Double) -> Double {
            let ms = v.map { ($0.truncatingRemainder(dividingBy: pitch) + pitch).truncatingRemainder(dividingBy: pitch) }
            func dist(_ a: Double, _ b: Double) -> Double { let d = abs(a - b).truncatingRemainder(dividingBy: pitch); return min(d, pitch - d) }
            var best = 0.0, bestN = -1
            for c in ms {
                let n = ms.filter { dist($0, c) <= 3 }.count
                if n > bestN { bestN = n; best = c }
            }
            // The mean of the agreeing points, taken on the circle.
            let near = ms.filter { dist($0, best) <= 3 }
            var sum = 0.0
            for m in near { var d = m - best; if d > pitch / 2 { d -= pitch } else if d < -pitch / 2 { d += pitch }; sum += d }
            var r = (best + sum / Double(max(1, near.count))).rounded()
            r = (r.truncatingRemainder(dividingBy: pitch) + pitch).truncatingRemainder(dividingBy: pitch)
            return r >= pitch - 3 ? r - pitch : r
        }
        let guess = finder.slot
        let sw = pitch(pts.map { Double($0.x) }, near: Double(guess.width)) ?? Double(guess.width)
        let sh = pitch(pts.map { Double($0.y) }, near: Double(guess.height)) ?? Double(guess.height)
        let x = phase(pts.map { Double($0.x) - sw / 2 }, sw)
        let y = phase(pts.map { Double($0.y) - finder.iconSize / 2 - FinderSpace.iconTopPad }, sh)
        let cal = ["sw": sw, "sh": sh, "x": x, "y": y]
        // Same lattice = no change, a phase compared round its pitch.
        func same(_ k: String, _ a: Double, _ b: Double) -> Bool {
            let p = k == "x" ? sw : k == "y" ? sh : 0
            guard p > 0 else { return abs(a - b) < 2 }
            let d = abs(a - b).truncatingRemainder(dividingBy: p)
            return min(d, p - d) < 3
        }
        if let old = Prefs.gridCalibration, old.allSatisfy({ same($0.key, $0.value, cal[$0.key] ?? 0) }) { return }
        Log.write("calibrate: slot \(Int(sw))x\(Int(sh)), lattice starts at page x \(Int(x)) y \(Int(y)) (was \(Prefs.gridCalibration.map { "\($0)" } ?? "the guess"))")
        Prefs.gridCalibration = cal
        calendar.recalibrated()
    }

    /// What is still to do on each coming date: a notification at 18:00 the
    /// day before and one at 8:00 that day (Desk 0.37). A ticked, gone or
    /// moved file is in neither.
    static func reminders(_ files: [(name: String, date: String)], now: Date) -> [(id: String, title: String, body: String, at: Date)] {
        var byDate: [String: [String]] = [:]
        for f in files { byDate[f.date, default: []].append(f.name) }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        let cal = Calendar.current
        var out: [(id: String, title: String, body: String, at: Date)] = []
        for (date, names) in byDate.sorted(by: { $0.key < $1.key }) {
            guard let d = f.date(from: date), let eve = cal.date(byAdding: .day, value: -1, to: d),
                  let evening = cal.date(bySettingHour: 18, minute: 0, second: 0, of: eve),
                  let morning = cal.date(bySettingHour: 8, minute: 0, second: 0, of: d) else { continue }
            let body = names.sorted().joined(separator: " | ")
            if evening > now { out.append(("deskfile-eve-\(date)", L("Due tomorrow"), body, evening)) }
            if morning > now { out.append(("deskfile-\(date)", L("Due today"), body, morning)) }
        }
        return out
    }

    /// The set last handed to macOS, so a push that changes nothing sends nothing.
    private static var scheduled: String?

    func scheduleReminders() {
        let files = Prefs.filesOn
            ? links.filter { !$0.missing && $0.done != true }.map { ($0.label ?? $0.name, $0.date) }
                + DeskStore.shared.items.filter { $0.date != "shelf" && !$0.missing && $0.done != true }.map { ($0.label ?? $0.name, $0.date) }
            : []
        // macOS keeps at most 64 waiting notifications per app.
        let list = Array(Self.reminders(files.map { (name: $0.0, date: $0.1) }, now: Date()).prefix(60))
        let sig = list.map { "\($0.id)=\($0.body)" }.joined(separator: "\n")
        guard sig != Self.scheduled else { return }
        Self.scheduled = sig
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { reqs in
            let keep = Set(list.map(\.id))
            center.removePendingNotificationRequests(withIdentifiers: reqs.map(\.identifier).filter { $0.hasPrefix("deskfile-") && !keep.contains($0) })
            for r in list {
                let content = UNMutableNotificationContent()
                content.title = r.title
                content.body = r.body
                let when = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: r.at)
                center.add(UNNotificationRequest(identifier: r.id, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false)))
            }
        }
        Log.write("files: \(list.count) reminders waiting")
    }
}

extension FileDates {
    /// Testing: the stand-in Finder's answer, in the read script's format.
    nonisolated static func stubRead(_ path: String) -> (out: String, err: String, ok: Bool) {
        guard let data = FileManager.default.contents(atPath: path),
              let m = try? JSONSerialization.jsonObject(with: data) as? [String: [Double]] else { return ("#bad\t0\t0\t", "", true) }
        var out = ""
        for (n, p) in m.sorted(by: { $0.key < $1.key }) where p.count == 2 { out += "\(n)\t\(Int(p[0]))\t\(Int(p[1]))\n" }
        return (out + "#bad\t0\t\(m.count)\t", "", true)
    }
    /// Testing: a move written into the stand-in instead of Finder.
    static func stubMove(_ name: String, _ x: Int, _ y: Int) {
        guard let path = testIcons, let data = FileManager.default.contents(atPath: path),
              var m = try? JSONSerialization.jsonObject(with: data) as? [String: [Double]] else { return }
        m[name] = [Double(x), Double(y)]
        if let out = try? JSONSerialization.data(withJSONObject: m) { try? out.write(to: URL(fileURLWithPath: path)) }
    }
}

/// One file linked to a date (Desk 0.19).
struct FileLink: Codable, Equatable {
    var id: String
    /// The desktop item's name, as Finder gives it (the icon is found by it).
    var name: String
    var path: String
    var bookmark: Data?
    var date: String
    /// The words the date shows for the file instead of its name.
    var label: String?
    var missing: Bool
    var dir: Bool
    /// As StoredItem's (Desk 0.37).
    var done: Bool? = nil
    var added: String? = nil
}
