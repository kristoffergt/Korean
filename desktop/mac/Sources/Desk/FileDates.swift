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
    /// Read from ~/Desktop/.DS_Store on his Mac (first row centre 46 with
    /// 64-point icons): 46 - 32 = 14.
    static var iconTopPad: Double { Prefs.d.object(forKey: "iconTopPad") as? Double ?? 14 }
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
@MainActor
final class FileDates {
    private let calendar: CalendarController
    private var timer: Timer?
    private var running = false
    /// The icons last read, in the page's coordinates (for the double-click check).
    private(set) var iconRects: [CGRect] = []
    /// Whether iconRects says where every icon is (the switch is on and Finder has been read).
    var iconsKnown: Bool { timer != nil && haveBaseline }
    /// Where each icon was at the last read (page coordinates). Empty until
    /// the first read after the switch goes on: that read moves nothing.
    private var last: [String: CGPoint] = [:]
    private var haveBaseline = false
    /// Icons Desk just moved, and where to: a read that finds them there
    /// does not count as the person moving them.
    private var placed: [String: CGPoint] = [:]
    private var loggedLattice = ""
    var onDenied: (() -> Void)?

    /// How far outside a date an icon may land and still be taken into it.
    static let reach = 28.0

    init(calendar: CalendarController) { self.calendar = calendar }

    func sync() {
        let on = Prefs.filesOn && Prefs.calendarShown
        if on && timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.read() }
            }
            haveBaseline = false
            last = [:]
            read()
        } else if !on, let t = timer {
            t.invalidate(); timer = nil
            iconRects = []
            last = [:]; placed = [:]; haveBaseline = false
            calendar.send("files", [Any]())
        }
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

    private func read() {
        // Paused while Show desktop's cover hides the icons.
        guard !running, calendar.window.isVisible, !DesktopCover.isUp else { return }
        running = true
        DispatchQueue.global(qos: .utility).async {
            // Asking Finder through osascript never brought up the prompt
            // (15 Dec: macOS answered "not decided" every 4 seconds and the
            // switch did nothing). Desk asks macOS itself first.
            var access = Self.finderPermission(ask: false)
            if access == OSStatus(errAEEventWouldRequireUserConsent) { access = Self.finderPermission(ask: true) }
            guard access == noErr else {
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { self.got("", ok: false, error: "Finder access \(access)\(access == OSStatus(errAEEventNotPermitted) ? " (-1743)" : "")") }
                }
                return
            }
            let r = Self.osascript(Self.readScript)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self.got(r.out, ok: r.ok, error: r.err) }
            }
        }
    }

    private struct Icon { let name: String; let finder: CGPoint; let page: CGPoint }

    private func got(_ text: String, ok: Bool, error: String) {
        guard ok else {
            running = false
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

        // Which icons the person just moved (or are new on the desktop).
        var moved: [Icon] = []
        for i in icons {
            if let p = placed[i.name], dist(p, i.page) < 3 { placed[i.name] = nil; continue }
            if let was = last[i.name] {
                if dist(was, i.page) > 3 { moved.append(i) }
            } else if haveBaseline {
                moved.append(i)
            }
        }
        last = Dictionary(icons.map { ($0.name, $0.page) }, uniquingKeysWith: { a, _ in a })
        let first = !haveBaseline
        haveBaseline = true
        if first { Log.write("files: first read, \(icons.count) icons, nothing moved (\(FinderSpace.name) space, origin \(FinderSpace.origin))") }

        calendar.call("return typeof deskCells === 'function' ? deskCells() : null") { [weak self] v in
            guard let self else { return }
            let cells = (v as? [[String: Any]] ?? []).compactMap(Cell.init)
            var final = Dictionary(icons.map { ($0.name, $0.page) }, uniquingKeysWith: { a, _ in a })
            var moves: [(Icon, CGPoint, String)] = []
            if Prefs.d.object(forKey: "snapOff") as? Bool != true {
                for i in moved {
                    guard let (to, date) = self.target(for: i, cells: cells, icons: final, finder: finder) else { continue }
                    final[i.name] = to
                    moves.append((i, to, date))
                }
            }
            self.move(moves)
            let points: [[String: Any]] = final.map { ["name": $0.key, "x": $0.value.x, "y": $0.value.y] }
            self.calendar.call("""
                if (typeof deskDatesAt !== 'function') return null;
                const list = deskDatesAt(points).filter(p => p.date);
                deskSetFiles(list);
                return list;
                """, ["points": points]) { [weak self] v in
                self?.running = false
                guard let list = v as? [[String: Any]] else { return }
                var map: [String: String] = [:]
                for f in list { if let n = f["name"] as? String, let d = f["date"] as? String { map[n] = d } }
                if map != Prefs.fileDates {
                    Prefs.fileDates = map
                    self?.scheduleMornings(map)
                }
            }
        }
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
    private func target(for i: Icon, cells: [Cell], icons: [String: CGPoint], finder: FinderGrid) -> (CGPoint, String)? {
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
            Log.write("snap: \(i.name) landed on \(cell.date), no free slot there, left at \(fmt(i.finder))")
            return nil
        }
        let to = FinderSpace.slotCentre(x: Double(best.minX), y: Double(best.minY), slot: slot, icon: finder.iconSize)
        if dist(to, p) < 3 { return nil }
        return (to, cell.date)
    }

    private func center(_ r: CGRect) -> CGPoint { CGPoint(x: r.midX, y: r.midY) }
    private func fmt(_ p: CGPoint) -> String { "{\(Int(p.x.rounded())), \(Int(p.y.rounded()))}" }

    /// Tells Finder where the icons go, in one script, and logs each move.
    private func move(_ moves: [(Icon, CGPoint, String)]) {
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
            Log.write("snap: \(i.name) on \(date): from \(fmt(i.finder)) to {\(x), \(y)} (Finder coordinates, \(FinderSpace.name) space)")
        }
        lines.append("end tell")
        let source = lines.joined(separator: "\n")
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

    /// One notification at 8 in the morning of each coming date that has files.
    private func scheduleMornings(_ map: [String: String]) {
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { reqs in
            let old = reqs.map(\.identifier).filter { $0.hasPrefix("deskfile-") }
            center.removePendingNotificationRequests(withIdentifiers: old)
            var byDate: [String: [String]] = [:]
            for (name, date) in map { byDate[date, default: []].append(name) }
            let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
            let today = f.string(from: Date())
            for (date, names) in byDate where date >= today {
                guard let d = f.date(from: date) else { continue }
                var c = Calendar.current.dateComponents([.year, .month, .day], from: d)
                c.hour = 8; c.minute = 0
                let content = UNMutableNotificationContent()
                content.title = L("Due today")
                content.body = names.sorted().joined(separator: " | ")
                let req = UNNotificationRequest(identifier: "deskfile-\(date)", content: content,
                                                trigger: UNCalendarNotificationTrigger(dateMatching: c, repeats: false))
                center.add(req)
            }
        }
    }
}
