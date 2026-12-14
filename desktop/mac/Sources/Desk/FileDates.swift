import AppKit
@preconcurrency import UserNotifications

/// "This document should be done on this date": with the switch on (off at
/// first: it needs the person's OK for Desk to ask Finder, and macOS shows
/// that question only then), every few seconds while the calendar shows,
/// Finder is asked where each desktop icon sits. Each icon is matched to the
/// date under it, the date shows the file's name, and on the morning of a
/// date with files a notification says so. Files are never moved or opened.
@MainActor
final class FileDates {
    private let calendar: CalendarController
    private var timer: Timer?
    private var running = false
    /// The icons last read, in the page's coordinates (for the double-click check).
    private(set) var iconRects: [CGRect] = []
    var onDenied: (() -> Void)?

    init(calendar: CalendarController) { self.calendar = calendar }

    func sync() {
        let on = Prefs.filesOn && Prefs.calendarOn
        if on && timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.read() }
            }
            read()
        } else if !on, let t = timer {
            t.invalidate(); timer = nil
            iconRects = []
            calendar.send("files", [Any]())
        }
    }

    /// Asks for notifications too, the first time the switch goes on.
    static func askForNotifications() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    nonisolated private static let script = """
    tell application "Finder"
      set out to ""
      repeat with i in (every item of desktop)
        set p to desktop position of i
        set out to out & (name of i) & tab & (item 1 of p) & tab & (item 2 of p) & linefeed
      end repeat
      return out
    end tell
    """

    private func read() {
        guard !running, calendar.window.isVisible else { return }
        running = true
        DispatchQueue.global(qos: .utility).async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            p.arguments = ["-e", Self.script]
            let out = Pipe(), err = Pipe()
            p.standardOutput = out; p.standardError = err
            var text = "", error = ""
            do {
                try p.run()
                text = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                error = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                p.waitUntilExit()
            } catch { }
            let status = p.isRunning ? 0 : p.terminationStatus
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self.got(text, ok: status == 0, error: error) }
            }
        }
    }

    private func got(_ text: String, ok: Bool, error: String) {
        running = false
        guard ok else {
            // -1743: the person said no to Desk controlling Finder.
            if error.contains("-1743") {
                Prefs.filesOn = false
                sync()
                onDenied?()
            }
            return
        }
        var points: [[String: Any]] = []
        var rects: [CGRect] = []
        let finder = FinderGrid.read()
        for line in text.split(separator: "\n") {
            let f = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard f.count >= 3, let x = Double(f[1].trimmingCharacters(in: .whitespaces)),
                  let y = Double(f[2].trimmingCharacters(in: .whitespaces)) else { continue }
            // Finder gives the icon's centre, measured from the top left of the
            // space under the menu bar, the page's own coordinates.
            points.append(["name": String(f[0]), "x": x, "y": y])
            let s = finder.iconSize
            rects.append(CGRect(x: x - s / 2 - 4, y: y - s / 2 - 4, width: s + 8, height: s + 8 + finder.textSize * 2.6))
        }
        iconRects = rects
        calibrate(points.map { CGPoint(x: $0["x"] as! Double, y: $0["y"] as! Double) }, finder: finder)
        calendar.call("""
            if (typeof deskDatesAt !== 'function') return null;
            const list = deskDatesAt(points).filter(p => p.date);
            deskSetFiles(list);
            return list;
            """, ["points": points]) { [weak self] v in
            guard let list = v as? [[String: Any]] else { return }
            var map: [String: String] = [:]
            for f in list { if let n = f["name"] as? String, let d = f["date"] as? String { map[n] = d } }
            if map != Prefs.fileDates {
                Prefs.fileDates = map
                self?.scheduleMornings(map)
            }
        }
    }

    /// Icons snapped to the grid sit on one lattice: their spacing across and
    /// down is the true slot size, and where they sit fixes where it starts.
    private func calibrate(_ pts: [CGPoint], finder: FinderGrid) {
        guard finder.arrangeBy == "grid", pts.count >= 2 else { return }
        func pitch(_ v: [Double], near guess: Double) -> Double? {
            let u = Array(Set(v.map { $0.rounded() })).sorted()
            var steps: [Double] = []
            for i in 1..<max(1, u.count) { let d = u[i] - u[i - 1]; if d > guess * 0.7 && d < guess * 1.3 { steps.append(d) } }
            guard !steps.isEmpty else { return nil }
            return steps.sorted()[steps.count / 2]
        }
        let guess = finder.slot
        let sw = pitch(pts.map { Double($0.x) }, near: Double(guess.width)) ?? Double(guess.width)
        let sh = pitch(pts.map { Double($0.y) }, near: Double(guess.height)) ?? Double(guess.height)
        let p0 = pts[0]
        let x = (Double(p0.x) - sw / 2).truncatingRemainder(dividingBy: sw)
        let y = (Double(p0.y) - finder.iconSize / 2 - 14).truncatingRemainder(dividingBy: sh)
        let cal = ["sw": sw, "sh": sh, "x": x < 0 ? x + sw : x, "y": y < 0 ? y + sh : y]
        if let old = Prefs.gridCalibration, old.allSatisfy({ abs(($0.value) - (cal[$0.key] ?? 0)) < 2 }) { return }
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
