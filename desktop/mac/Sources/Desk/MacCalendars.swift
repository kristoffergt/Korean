import AppKit
@preconcurrency import EventKit

/// The Mac's own calendars (iCloud, Google, Exchange: whatever accounts are
/// in System Settings > Internet Accounts) on kristoffergt.com, both ways.
///
/// A sync reads the chosen calendars' events from 60 days back to a year
/// ahead (each repeat of a series is one event) and writes them into the
/// account's `events` through the page, matched by the Mac's own id
/// (`ext_source` 'mac', `ext_id`), so a second sync updates and removes
/// instead of adding twice. To-dos are not read. An event that came from a
/// Mac calendar and was changed or deleted on the site goes back to its Mac
/// calendar at the next sync. When both sides changed, the newer one wins
/// (the site row's updated_at against the Mac's lastModifiedDate).
///
/// What was last agreed for each event (its fields' fingerprint) is kept on
/// this Mac, per account, in Application Support/Desk: a side whose fields
/// differ from it is the side that changed. The calendar permission is asked
/// only when the person opens "Mac calendars..." from the menu.
@MainActor
final class MacCalendars {
    let store = EKEventStore()
    private let calendar: CalendarController
    private var timer: Timer?
    private var debounce: Timer?
    private var running = false
    private var again = false

    static let daysBack = 60, daysAhead = 365

    init(calendar: CalendarController) {
        self.calendar = calendar
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.changedOnMac() }
        }
    }

    static var access: EKAuthorizationStatus { EKEventStore.authorizationStatus(for: .event) }
    static var allowed: Bool { access == .fullAccess }
    var ready: Bool { Self.allowed && !Prefs.macCalendarIds.isEmpty }

    /// Every 15 minutes while Desk runs, and soon after a change on the Mac.
    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 15 * 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sync(reason: "every 15 minutes") }
        }
    }

    private func changedOnMac() {
        guard ready else { return }
        debounce?.invalidate()
        debounce = Timer.scheduledTimer(withTimeInterval: 20, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.sync(reason: "a change on the Mac") }
        }
    }

    /// Asks for the calendar permission only if macOS has not asked yet.
    func askAccess(_ done: @escaping (Bool) -> Void) {
        guard Self.access == .notDetermined else { done(Self.allowed); return }
        store.requestFullAccessToEvents { ok, _ in
            DispatchQueue.main.async { done(ok) }
        }
    }

    func calendars() -> [EKCalendar] {
        store.calendars(for: .event).sorted {
            ($0.source.title, $0.title) < ($1.source.title, $1.title)
        }
    }

    // MARK: one event, in the site's own words

    struct Fields: Equatable {
        var title: String, date: String
        var time: String?, endDate: String?, endTime: String?, location: String?

        var fp: String { [title, date, time ?? "", endDate ?? "", endTime ?? "", location ?? ""].joined(separator: "\u{1f}") }

        static func clean(_ s: String?) -> String? {
            let t = (s ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : String(t.prefix(500))
        }

        init(title: String, date: String, time: String?, endDate: String?, endTime: String?, location: String?) {
            self.title = Self.clean(title) ?? "-"
            self.date = date
            self.time = time
            self.endDate = endDate == date ? nil : endDate
            self.endTime = time == nil ? nil : endTime
            self.location = Self.clean(location)
        }

        init?(site r: [String: Any]) {
            guard let date = r["event_date"] as? String else { return nil }
            self.init(title: r["title"] as? String ?? "", date: date, time: r["event_time"] as? String,
                      endDate: r["event_end_date"] as? String, endTime: r["event_end_time"] as? String,
                      location: r["location"] as? String)
        }

        init(ek e: EKEvent) {
            let cal = Calendar.current
            let start = e.startDate ?? Date()
            var end = e.endDate ?? start
            if end < start { end = start }
            if e.isAllDay {
                let last = end > start ? cal.startOfDay(for: end.addingTimeInterval(-1)) : start
                self.init(title: e.title ?? "", date: Day.key(start), time: nil, endDate: Day.key(max(last, cal.startOfDay(for: start))),
                          endTime: nil, location: e.location)
            } else {
                // An end at midnight belongs to the day before, at its last minute.
                var endDay = end, endTime = Day.hm(end)
                if end > start && endTime == "00:00" && !cal.isDate(end, inSameDayAs: start) {
                    endDay = end.addingTimeInterval(-60); endTime = "23:59"
                }
                self.init(title: e.title ?? "", date: Day.key(start), time: Day.hm(start), endDate: Day.key(endDay),
                          endTime: endTime, location: e.location)
            }
        }

        func apply(to e: EKEvent) {
            guard let day = Day.date(date) else { return }
            let last = endDate.flatMap(Day.date) ?? day
            if let time {
                let start = Day.at(day, time)
                var end = Day.at(last, endTime ?? time)
                if endTime == nil || end <= start { end = endTime == nil ? start.addingTimeInterval(3600) : max(end, start) }
                e.isAllDay = false
                e.startDate = start
                e.endDate = end
            } else {
                e.isAllDay = true
                e.startDate = day
                e.endDate = last.addingTimeInterval(86399)
            }
            e.title = title
            e.location = location
        }

        func page(_ extra: [String: Any]) -> [String: Any] {
            var d: [String: Any] = ["title": title, "date": date, "time": time ?? "", "end_date": endDate ?? "",
                                    "end_time": endTime ?? "", "location": location ?? ""]
            for (k, v) in extra { d[k] = v }
            return d
        }
    }

    enum Day {
        static let f: DateFormatter = {
            let f = DateFormatter()
            f.calendar = Calendar(identifier: .gregorian)
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy-MM-dd"
            return f
        }()
        static func key(_ d: Date) -> String { f.string(from: d) }
        static func date(_ k: String) -> Date? { f.date(from: k) }
        static func hm(_ d: Date) -> String {
            let c = Calendar.current.dateComponents([.hour, .minute], from: d)
            return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
        }
        static func at(_ day: Date, _ hm: String) -> Date {
            let p = hm.split(separator: ":").compactMap { Int($0) }
            var c = Calendar.current.dateComponents([.year, .month, .day], from: day)
            c.hour = p.first ?? 0; c.minute = p.count > 1 ? p[1] : 0
            return Calendar.current.date(from: c) ?? day
        }
        static let utc: DateFormatter = {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = TimeZone(identifier: "UTC")
            f.dateFormat = "yyyyMMdd'T'HHmm"
            return f
        }()
        static func iso(_ s: Any?) -> Date? {
            guard let s = s as? String else { return nil }
            let a = ISO8601DateFormatter()
            a.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let d = a.date(from: s) { return d }
            a.formatOptions = [.withInternetDateTime]
            return a.date(from: s)
        }
        static func isoString(_ d: Date) -> String { ISO8601DateFormatter().string(from: d) }
    }

    /// The Mac's id for one event. A one-off event keeps its id when it moves;
    /// each repeat of a series gets the date it was first meant for, which
    /// stays the same when that one repeat is moved.
    static func extId(_ e: EKEvent) -> String {
        let base = (e.calendarItemExternalIdentifier as String?).flatMap { $0.isEmpty ? nil : $0 } ?? e.calendarItemIdentifier
        if e.hasRecurrenceRules || e.isDetached {
            return base + "|" + Day.utc.string(from: e.occurrenceDate ?? e.startDate)
        }
        return base
    }

    static func hex(_ c: CGColor?) -> String {
        guard let c, let n = NSColor(cgColor: c)?.usingColorSpace(.sRGB) else { return "#4F7563" }
        return String(format: "#%02X%02X%02X", Int(n.redComponent * 255), Int(n.greenComponent * 255), Int(n.blueComponent * 255))
    }

    // MARK: what was last agreed, per account, on this Mac

    struct Rec: Codable { var id: String?; var fp: String; var gone: Bool? }

    private func recordsURL(_ user: String) -> URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Desk", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let safe = user.filter { $0.isLetter || $0.isNumber || $0 == "-" }
        return dir.appendingPathComponent("mac-calendar-sync-\(safe).json")
    }
    private func loadRecords(_ user: String) -> [String: Rec] {
        guard let d = try? Data(contentsOf: recordsURL(user)) else { return [:] }
        return (try? JSONDecoder().decode([String: Rec].self, from: d)) ?? [:]
    }
    private func saveRecords(_ r: [String: Rec], _ user: String) {
        if let d = try? JSONEncoder().encode(r) { try? d.write(to: recordsURL(user), options: .atomic) }
    }

    // MARK: the sync

    func sync(reason: String, done: ((String?) -> Void)? = nil) {
        guard Self.allowed else { done?(L("Desk may not read your calendars.")); return }
        // With every calendar unticked a sync still runs once, to take their events off the site.
        guard !Prefs.macCalendarIds.isEmpty || reason == "calendars chosen" else { done?(nil); return }
        guard calendar.signedIn else { Log.write("sync (\(reason)): skipped, not signed in"); done?(L("Sign in from the menu bar first.")); return }
        if running { again = true; done?(nil); return }
        running = true
        Log.write("sync (\(reason)): start")
        calendar.call("return typeof deskExtRows === 'function' ? await deskExtRows() : {ok:false, reason:'old'}") { [weak self] v in
            guard let self else { return }
            let r = v as? [String: Any]
            guard r?["ok"] as? Bool == true, let user = r?["user"] as? String, let rows = r?["rows"] as? [[String: Any]] else {
                let why = (r?["reason"] as? String) ?? "no answer from the page"
                let code = (r?["code"] as? String) ?? ""
                Log.write("sync: site read failed (\(why) \(code))")
                // 42703: a column the database does not have yet (the migration).
                let msg = code == "42703" || why == "old" ? L("The site is not ready for this yet.") : L("That could not be saved. Try again.")
                self.finish(error: msg, done)
                return
            }
            self.diff(rows: rows, user: user, done: done)
        }
    }

    private func finish(error: String?, _ done: ((String?) -> Void)?) {
        running = false
        Prefs.lastSyncError = error
        if error == nil { Prefs.lastSync = Date() }
        done?(error)
        if again { again = false; sync(reason: "a change during the last sync") }
    }

    private struct Mac { let ev: EKEvent; let f: Fields; let ext: String; let modified: Date }

    private func diff(rows: [[String: Any]], user: String, done: ((String?) -> Void)?) {
        let chosen = Set(Prefs.macCalendarIds)
        let cals = store.calendars(for: .event).filter { chosen.contains($0.calendarIdentifier) }
        let present = Set(cals.map(\.calendarIdentifier))
        let today = Calendar.current.startOfDay(for: Date())
        let from = Calendar.current.date(byAdding: .day, value: -Self.daysBack, to: today)!
        let to = Calendar.current.date(byAdding: .day, value: Self.daysAhead + 1, to: today)!
        let fromKey = Day.key(from), toKey = Day.key(to)

        var mac: [String: Mac] = [:]
        var perCal: [String: Int] = [:]
        if !cals.isEmpty {
            for e in store.events(matching: store.predicateForEvents(withStart: from, end: to, calendars: cals)) {
                let ext = Self.extId(e)
                if mac[ext] != nil { continue }
                mac[ext] = Mac(ev: e, f: Fields(ek: e), ext: ext, modified: e.lastModifiedDate ?? e.creationDate ?? .distantPast)
                perCal[e.calendar.calendarIdentifier, default: 0] += 1
            }
        }
        var site: [String: [String: Any]] = [:]
        var dupes: [String] = []
        for r in rows {
            guard let ext = r["ext_id"] as? String, let id = r["id"] as? String else { continue }
            if site[ext] != nil { dupes.append(id); continue }
            site[ext] = r
        }
        var sitePerCal: [String: Int] = [:]
        for r in site.values {
            if let c = r["ext_calendar"] as? String, let d = r["event_date"] as? String, d >= fromKey, d < toKey { sitePerCal[c, default: 0] += 1 }
        }
        // A chosen calendar that comes back empty while the site has its
        // events (an account still loading, offline): nothing of it is
        // removed this time.
        let shaky = Set(cals.map(\.calendarIdentifier).filter { (perCal[$0] ?? 0) == 0 && (sitePerCal[$0] ?? 0) > 0 })
        if !shaky.isEmpty { Log.write("sync: \(shaky.count) calendars came back empty, nothing of them removed this time") }

        let old = loadRecords(user)
        var recs: [String: Rec] = [:]
        var inserts: [[String: Any]] = [], updates: [[String: Any]] = [], deletes: [String] = dupes
        var macSaves: [(Mac, Fields, String)] = [], macRemoves: [Mac] = []
        var insertFp: [String: String] = [:], updateFp: [String: String] = [:]

        func insert(_ m: Mac) {
            inserts.append(m.f.page(["ext_id": m.ext, "ext_calendar": m.ev.calendar.calendarIdentifier,
                                     "ext_updated": Day.isoString(m.modified), "color": Self.hex(m.ev.calendar.cgColor)]))
            insertFp[m.ext] = m.f.fp
        }
        func update(_ m: Mac, _ f: Fields, _ id: String) {
            updates.append(f.page(["id": id, "ext_id": m.ext, "ext_calendar": m.ev.calendar.calendarIdentifier,
                                   "ext_updated": Day.isoString(m.modified)]))
            updateFp[m.ext] = f.fp
        }

        for (ext, m) in mac {
            let rec = old[ext]
            if let s = site[ext], let id = s["id"] as? String, let sf = Fields(site: s) {
                if sf == m.f {
                    recs[ext] = Rec(id: id, fp: m.f.fp)
                    if (s["ext_calendar"] as? String) != m.ev.calendar.calendarIdentifier { update(m, m.f, id) }
                    continue
                }
                let macChanged = rec == nil || rec!.fp != m.f.fp
                var siteChanged = rec != nil && rec!.fp != sf.fp
                let siteAt = Day.iso(s["updated_at"])
                if rec == nil, let su = siteAt, let eu = Day.iso(s["ext_updated"]), su > eu.addingTimeInterval(5) {
                    // No record on this Mac: edited on the site after its import.
                    siteChanged = true
                }
                var siteWins = siteChanged && (!macChanged || (siteAt ?? .distantPast) > m.modified)
                if siteWins && !m.ev.calendar.allowsContentModifications {
                    Log.write("sync: \"\(m.f.title)\" changed on the site, but its Mac calendar takes no changes: the Mac's version stays")
                    siteWins = false
                }
                if siteWins { macSaves.append((m, sf, id)) } else { update(m, m.f, id); recs[ext] = rec }
            } else if let rec, rec.id != nil || rec.gone == true {
                // On the site before, gone from it now: deleted on the site.
                if rec.fp == m.f.fp {
                    if m.ev.calendar.allowsContentModifications && rec.gone != true { macRemoves.append(m) }
                    else { recs[ext] = Rec(id: nil, fp: m.f.fp, gone: true) }
                } else {
                    insert(m) // changed on the Mac since: the Mac is newer
                }
            } else {
                insert(m)
            }
        }
        for (ext, s) in site where mac[ext] == nil {
            guard let id = s["id"] as? String else { continue }
            let c = s["ext_calendar"] as? String ?? ""
            let d = s["event_date"] as? String ?? ""
            if !chosen.contains(c) { deletes.append(id); continue }          // calendar unticked
            if d < fromKey || d >= toKey || !present.contains(c) || shaky.contains(c) {
                if let r = old[ext] { recs[ext] = r }                        // outside what was read: kept
                continue
            }
            deletes.append(id)                                               // deleted on the Mac
        }

        // The site's changes go to the Mac first.
        var macWrote = 0, macRemoved = 0
        for (m, sf, id) in macSaves {
            sf.apply(to: m.ev)
            do {
                try store.save(m.ev, span: .thisEvent, commit: false)
                macWrote += 1
                Log.write("sync: to the Mac: \"\(sf.title)\" on \(sf.date) (\(m.ev.calendar.title))")
                let back = Fields(ek: m.ev)
                if back != sf { update(m, back, id) } else { recs[m.ext] = Rec(id: id, fp: back.fp) }
            } catch {
                Log.write("sync: the Mac refused \"\(sf.title)\": \(error.localizedDescription); the Mac's version stays")
                m.ev.reset()
                update(m, m.f, id)
            }
        }
        for m in macRemoves {
            do {
                try store.remove(m.ev, span: .thisEvent, commit: false)
                macRemoved += 1
                Log.write("sync: deleted on the site, removed from the Mac: \"\(m.f.title)\" on \(m.f.date) (\(m.ev.calendar.title))")
            } catch {
                Log.write("sync: the Mac refused to remove \"\(m.f.title)\": \(error.localizedDescription)")
                recs[m.ext] = Rec(id: nil, fp: m.f.fp, gone: true)
            }
        }
        if macWrote + macRemoved > 0 {
            do { try store.commit() } catch { Log.write("sync: Mac calendar commit failed: \(error.localizedDescription)") }
        }

        let change: [String: Any] = ["inserts": inserts, "updates": updates, "deletes": deletes]
        if inserts.isEmpty && updates.isEmpty && deletes.isEmpty {
            saveRecords(recs, user)
            Log.write("sync: done, \(mac.count) on the Mac, nothing new on the site; \(macWrote) written to the Mac, \(macRemoved) removed")
            finish(error: nil, done)
            return
        }
        calendar.call("return typeof deskSyncApply === 'function' ? await deskSyncApply(ch) : {ok:false, reason:'old'}", ["ch": change]) { [weak self] v in
            guard let self else { return }
            let r = v as? [String: Any]
            guard r?["ok"] as? Bool == true else {
                Log.write("sync: site write failed (\(r?["reason"] ?? "no answer"))")
                // Records stay as they were, so the next sync tries again.
                self.saveRecords(old.merging(recs) { _, b in b }, user)
                self.finish(error: L("That could not be saved. Try again."), done)
                return
            }
            let ok = r?["done"] as? [String: [String: Any]] ?? [:]
            for (ext, fp) in insertFp { if let id = ok[ext]?["id"] as? String { recs[ext] = Rec(id: id, fp: fp) } }
            for (ext, fp) in updateFp {
                if let id = ok[ext]?["id"] as? String { recs[ext] = Rec(id: id, fp: fp) }
                else if let o = old[ext] { recs[ext] = o }
            }
            self.saveRecords(recs, user)
            let failed = (r?["failed"] as? [Any])?.count ?? 0
            Log.write("sync: done, \(mac.count) on the Mac; site +\(inserts.count) ~\(updates.count) -\(deletes.count) (\(failed) refused); \(macWrote) written to the Mac, \(macRemoved) removed")
            self.finish(error: failed > 0 ? L("Some events could not be saved.") : nil, done)
        }
    }
}

/// "Mac calendars...": which calendars go to the site.
@MainActor
final class CalendarsPanel: NSObject, NSWindowDelegate {
    private static var open: CalendarsPanel?
    private let panel: NSPanel
    private let sync: MacCalendars
    private var boxes: [(NSButton, String)] = []

    static func show(sync: MacCalendars) {
        if let o = open { NSApp.activate(); o.panel.makeKeyAndOrderFront(nil); return }
        let p = CalendarsPanel(sync: sync)
        open = p
        p.panel.center()
        NSApp.activate()
        p.panel.makeKeyAndOrderFront(nil)
    }

    private init(sync: MacCalendars) {
        self.sync = sync
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 420),
                        styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init()
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.title = L("Mac calendars")
        panel.delegate = self

        let chosen = Set(Prefs.macCalendarIds)
        let list = NSStackView()
        list.orientation = .vertical
        list.alignment = .leading
        list.spacing = 6
        var lastSource = ""
        for c in sync.calendars() {
            if c.source.title != lastSource {
                lastSource = c.source.title
                let h = NSTextField(labelWithString: lastSource)
                h.font = .boldSystemFont(ofSize: 12)
                h.textColor = .secondaryLabelColor
                list.addArrangedSubview(h)
            }
            let b = NSButton(checkboxWithTitle: c.title, target: nil, action: nil)
            b.state = chosen.contains(c.calendarIdentifier) ? .on : .off
            let dot = NSView(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
            dot.wantsLayer = true
            dot.layer?.cornerRadius = 5
            dot.layer?.backgroundColor = c.cgColor
            dot.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([dot.widthAnchor.constraint(equalToConstant: 10), dot.heightAnchor.constraint(equalToConstant: 10)])
            list.addArrangedSubview(NSStackView(views: [dot, b]))
            boxes.append((b, c.calendarIdentifier))
        }
        if boxes.isEmpty { list.addArrangedSubview(NSTextField(labelWithString: L("No calendars on this Mac yet."))) }
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        let doc = FlippedView()
        doc.addSubview(list)
        list.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            list.leadingAnchor.constraint(equalTo: doc.leadingAnchor, constant: 4),
            list.topAnchor.constraint(equalTo: doc.topAnchor, constant: 4),
            list.trailingAnchor.constraint(lessThanOrEqualTo: doc.trailingAnchor),
            doc.bottomAnchor.constraint(equalTo: list.bottomAnchor, constant: 4),
        ])
        doc.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = doc
        NSLayoutConstraint.activate([doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor)])

        let help = NSTextField(wrappingLabelWithString: L("Google calendars show here once your Google account is in System Settings > Internet Accounts."))
        help.font = .systemFont(ofSize: 11)
        help.textColor = .secondaryLabelColor
        let cancel = NSButton(title: L("Cancel"), target: self, action: #selector(cancelPressed))
        cancel.keyEquivalent = "\u{1b}"
        cancel.contentTintColor = .systemRed
        let save = NSButton(title: L("Save"), target: self, action: #selector(savePressed))
        save.keyEquivalent = "\r"
        save.bezelColor = .systemGreen
        let buttons = NSStackView(views: [NSView(), cancel, save])
        let stack = NSStackView(views: [scroll, help, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 16, bottom: 14, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            scroll.widthAnchor.constraint(equalToConstant: 328),
            scroll.heightAnchor.constraint(equalToConstant: 300),
            help.widthAnchor.constraint(equalToConstant: 328),
            buttons.widthAnchor.constraint(equalToConstant: 328),
        ])
        panel.contentView = content
    }

    @objc private func cancelPressed() { panel.close() }

    @objc private func savePressed() {
        let ids = boxes.filter { $0.0.state == .on }.map(\.1)
        let before = Set(Prefs.macCalendarIds)
        Prefs.macCalendarIds = ids
        Log.write("calendars: \(ids.count) chosen")
        panel.close()
        if !ids.isEmpty || !before.isEmpty { sync.sync(reason: "calendars chosen") }
    }

    func windowWillClose(_ notification: Notification) {
        if CalendarsPanel.open === self { CalendarsPanel.open = nil }
    }
}

final class FlippedView: NSView { override var isFlipped: Bool { true } }
