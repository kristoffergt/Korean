import SwiftUI
import WidgetKit

// MARK: - Small pieces the class, job and reading widgets share

/// A word in a capsule: "Now", "In 25 min", "Closes today". The "on" green
/// for something going on right now, otherwise the paper with a line.
struct WordTag: View {
    let text: String
    var on: Bool = false
    var size: CGFloat = 10.5

    var body: some View {
        Text(text)
            .font(Typo.text(size, .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .foregroundStyle(on ? Palette.on : Palette.ink)
            .background(Capsule().fill(on ? Palette.onSoft : Palette.paper))
            .overlay(Capsule().strokeBorder(on ? Color.clear : Palette.line, lineWidth: 1))
            .widgetAccentable()
    }
}

/// How far through something is, as a ring.
struct ProgressRing: View {
    let fraction: Double
    var width: CGFloat = 5

    var body: some View {
        ZStack {
            Circle().stroke(Palette.line, lineWidth: width)
            Circle()
                .trim(from: 0, to: max(0.001, min(1, fraction)))
                .stroke(Palette.on, style: StrokeStyle(lineWidth: width, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .opacity(fraction > 0 ? 1 : 0)
                .widgetAccentable()
        }
    }
}

/// A heading line with an optional count at the end, as the to-do list has.
struct WidgetHead: View {
    let title: String
    var count: Int? = nil

    var body: some View {
        HStack(alignment: .center, spacing: 6) {
            Text(title)
                .font(Typo.heading(14))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
            Spacer(minLength: 0)
            if let count, count > 0 { CountPill(count: count) }
        }
        .frame(height: 22)
    }
}

/// "12:00 – 15:00", "12:00 PM – 3:00 PM".
private func timeRange(_ slot: ClassSlot, _ lang: String) -> String {
    Clock.time(slot.start, lang: lang) + " \u{2013} " + Clock.time(slot.end, lang: lang)
}

/// "Today", "Tomorrow", or the day's name and date.
private func dayTitle(_ day: String, now: Date, lang: String) -> String {
    let today = DayKey.of(now)
    if day == today { return L10n.t("today", lang) }
    if day == DayKey.add(today, days: 1) { return L10n.t("tomorrow", lang) }
    guard let date = DayKey.date(day) else { return day }
    return Clock.format(date, template: "EEEEdMMM", lang: lang)
}

// MARK: - Classes

enum ClassWhen {
    /// When a class is, next to its time: "Now", "In 25 min" in the last
    /// hour, "Today", "Tomorrow", or the weekday.
    static func label(_ slot: ClassSlot, now: Date, lang: String) -> String {
        if slot.isOn(at: now) { return L10n.t("classNow", lang) }
        let today = DayKey.of(now)
        if slot.day == today {
            if let start = slot.startDate {
                let minutes = Int((start.timeIntervalSince(now) / 60).rounded(.up))
                if minutes <= 60 { return L10n.count("classInMin", max(1, minutes), lang) }
            }
            return L10n.t("today", lang)
        }
        if slot.day == DayKey.add(today, days: 1) { return L10n.t("tomorrow", lang) }
        guard let date = DayKey.date(slot.day) else { return slot.day }
        return Clock.format(date, template: "EEEE", lang: lang)
    }

    /// Nothing this week: when classes begin, or that there are none.
    static func none(_ snapshot: Snapshot, now: Date) -> String {
        let lang = snapshot.lang
        if let begin = snapshot.classesBegin(after: DayKey.of(now)), let day = Clock.shortDate(begin, lang: lang) {
            return L10n.t("classesBegin", lang).replacingOccurrences(of: "{d}", with: day)
        }
        return L10n.t("classesNone", lang)
    }
}

/// The Classes widget: the next class (small), the day's classes (medium),
/// the week's timetable with the exams coming up (large), and the next
/// class on the Lock Screen.
struct ClassesView: View {
    let entry: DayEntry
    /// Drawn outside a widget (Desk's desktop widgets): the size to draw as.
    var size: WidgetFamily?
    @Environment(\.widgetFamily) private var widgetFamily
    private var family: WidgetFamily { size ?? widgetFamily }

    var body: some View {
        Gate(snapshot: entry.snapshot) { snapshot in
            switch family {
            case .accessoryRectangular:
                ClassLockView(snapshot: snapshot, now: entry.date, inline: false)
            case .accessoryInline:
                ClassLockView(snapshot: snapshot, now: entry.date, inline: true)
            case .systemSmall:
                NextClassView(snapshot: snapshot, now: entry.date)
            case .systemLarge:
                ClassWeekView(snapshot: snapshot, now: entry.date)
            default:
                ClassDayView(snapshot: snapshot, now: entry.date)
            }
        }
        .widgetURL(WidgetLink.tab("yonsei", "courses"))
    }
}

struct NextClassView: View {
    let snapshot: Snapshot
    let now: Date

    var body: some View {
        let lang = snapshot.lang
        if let slot = snapshot.currentOrNextClass(at: now) {
            let on = slot.isOn(at: now)
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.t(on ? "classNow" : "classNext", lang))
                    .font(Typo.text(11, .semibold))
                    .foregroundStyle(on ? Palette.on : Palette.inkSoft)
                    .lineLimit(1)
                Text(slot.course.t)
                    .font(Typo.heading(15))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(3)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                Text(timeRange(slot, lang))
                    .font(Typo.number(12, .semibold))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if let room = slot.course.r {
                    Text(room)
                        .font(Typo.text(11, .medium))
                        .foregroundStyle(Palette.inkSoft)
                        .lineLimit(1)
                }
                WordTag(text: on ? L10n.t("classUntil", lang).replacingOccurrences(of: "{t}", with: Clock.time(slot.end, lang: lang))
                                 : ClassWhen.label(slot, now: now, lang: lang), on: on)
                    .padding(.top, 2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            EmptyNote(text: ClassWhen.none(snapshot, now: now))
        }
    }
}

struct ClassRow: View {
    let slot: ClassSlot
    let now: Date
    let lang: String

    var body: some View {
        let on = slot.isOn(at: now)
        let past = (slot.endDate ?? .distantFuture) <= now
        let sub = [slot.course.r, slot.course.c].compactMap { $0 }.joined(separator: " | ")
        HStack(spacing: 8) {
            VStack(alignment: .trailing, spacing: 0) {
                Text(Clock.time(slot.start, lang: lang))
                    .font(Typo.number(11.5, .semibold))
                    .foregroundStyle(Palette.ink)
                Text(Clock.time(slot.end, lang: lang))
                    .font(Typo.number(9.5))
                    .foregroundStyle(Palette.inkSoft)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(width: lang == "en" ? 54 : 38, alignment: .trailing)
            RoundedRectangle(cornerRadius: 1.5)
                .fill(on ? Palette.on : Palette.line)
                .frame(width: 3)
                .padding(.vertical, 3)
                .widgetAccentable()
            VStack(alignment: .leading, spacing: 1) {
                Text(slot.course.t)
                    .font(Typo.text(13, .semibold))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                if !sub.isEmpty {
                    Text(sub)
                        .font(Typo.text(10.5, .medium))
                        .foregroundStyle(Palette.inkSoft)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if on { WordTag(text: L10n.t("classNow", lang), on: true, size: 9.5) }
        }
        .opacity(past ? 0.45 : 1)
    }
}

struct ClassDayView: View {
    let snapshot: Snapshot
    let now: Date

    var body: some View {
        let lang = snapshot.lang
        if let picked = snapshot.classDay(at: now) {
            GeometryReader { geo in
                let rowHeight: CGFloat = 31
                let fit = max(1, Int((geo.size.height - 26) / rowHeight))
                let slots = picked.slots
                let shown = slots.count > fit ? Array(slots.prefix(fit - 1)) : slots
                VStack(alignment: .leading, spacing: 0) {
                    WidgetHead(title: dayTitle(picked.day, now: now, lang: lang), count: slots.count)
                        .padding(.bottom, 4)
                    ForEach(shown) { slot in
                        ClassRow(slot: slot, now: now, lang: lang)
                            .frame(height: rowHeight)
                    }
                    if slots.count > shown.count {
                        MoreLine(count: slots.count - shown.count, lang: lang)
                            .padding(.leading, lang == "en" ? 65 : 49)
                    }
                    Spacer(minLength: 0)
                }
            }
        } else {
            EmptyNote(text: ClassWhen.none(snapshot, now: now))
        }
    }
}

/// The week's timetable: Monday to Friday (Saturday when a class meets
/// then), from the first class's hour to the last one's, today's column
/// tinted with a line at the time; under it the exams coming up. At the
/// weekend it shows the week ahead.
struct ClassWeekView: View {
    let snapshot: Snapshot
    let now: Date

    private struct Block: Identifiable {
        let slot: ClassSlot
        let column: Int
        let lane: Int
        let lanes: Int
        var id: String { slot.id }
    }

    var body: some View {
        let lang = snapshot.lang
        let today = DayKey.of(now)
        let weekday = Calendar.current.component(.weekday, from: now) // 1 Sunday
        var monday = DayKey.add(today, days: -((weekday + 5) % 7))
        let saturdayClass = { (monday: String) in !snapshot.classes(on: DayKey.add(monday, days: 5)).isEmpty }
        if weekday == 1 || (weekday == 7 && !saturdayClass(monday)) { monday = DayKey.add(monday, days: 7) }
        let count = saturdayClass(monday) ? 6 : 5
        let days = (0..<count).map { DayKey.add(monday, days: $0) }
        let perDay = days.map { snapshot.classes(on: $0) }
        let all = perDay.flatMap { $0 }
        let exams = snapshot.exams(from: today)
        return VStack(alignment: .leading, spacing: 6) {
            WidgetHead(title: L10n.t(monday > today ? "classesNextWeek" : "classesWeek", lang), count: all.count)
            if all.isEmpty {
                EmptyNote(text: ClassWhen.none(snapshot, now: now))
            } else {
                grid(days: days, perDay: perDay, today: today, lang: lang)
            }
            if !exams.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(exams.prefix(all.isEmpty ? 6 : 2).enumerated()), id: \.offset) { _, item in
                        examRow(item.course, item.exam, today: today, lang: lang)
                    }
                }
                .padding(.top, 2)
            }
        }
    }

    /// A course's name short enough for a timetable cell: the initials of its
    /// words with numbers kept ("International Political Economy" is "IPE",
    /// "Advanced Korean 3" is "AK3"); a Korean name keeps its first four letters.
    static func short(_ title: String) -> String {
        let text = title.trimmingCharacters(in: .whitespaces)
        if text.count <= 7 { return text }
        if text.unicodeScalars.contains(where: { (0xAC00...0xD7A3).contains($0.value) }) { return String(text.prefix(4)) }
        let skip: Set<String> = ["and", "of", "the", "to", "in", "for", "on", "a", "an", "&", "with"]
        var out = ""
        for part in text.split(whereSeparator: { $0 == " " || $0 == "-" || $0 == "/" || $0 == "," }) {
            let word = String(part).trimmingCharacters(in: CharacterSet(charactersIn: "():"))
            if word.isEmpty || skip.contains(word.lowercased()) { continue }
            if word.allSatisfy({ $0.isNumber }) || (word.count <= 3 && word == word.uppercased() && word.contains(where: { $0.isLetter })) {
                out += word
            } else if let letter = word.first(where: { $0.isLetter }) {
                out += String(letter).uppercased()
            }
        }
        return out.isEmpty ? String(text.prefix(6)) : String(out.prefix(6))
    }

    /// A room the same way: "New Millennium Hall 610" is "NMH 610".
    static func shortRoom(_ room: String) -> String {
        let text = room.trimmingCharacters(in: .whitespaces)
        if text.count <= 8 { return text }
        if text.unicodeScalars.contains(where: { (0xAC00...0xD7A3).contains($0.value) }) { return text }
        var letters = "", numbers: [String] = []
        for part in text.split(separator: " ") {
            let word = String(part)
            if word.contains(where: { $0.isNumber }) { numbers.append(word) }
            else if let letter = word.first(where: { $0.isLetter }) { letters += String(letter).uppercased() }
        }
        return ([letters] + numbers).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func hours(_ time: String) -> Double {
        let parts = time.split(separator: ":").compactMap { Double($0) }
        return parts.count >= 2 ? parts[0] + parts[1] / 60 : 0
    }

    @ViewBuilder
    private func grid(days: [String], perDay: [[ClassSlot]], today: String, lang: String) -> some View {
        let all = perDay.flatMap { $0 }
        let first = floor(all.map { hours($0.start) }.min() ?? 9)
        let last = ceil(all.map { hours($0.end) }.max() ?? 18)
        let span = max(1, last - first)
        let blocks: [Block] = perDay.enumerated().flatMap { column, slots in
            slots.map { slot in
                let peers = slots.filter { hours($0.start) < hours(slot.end) && hours(slot.start) < hours($0.end) }
                return Block(slot: slot, column: column, lane: peers.firstIndex(of: slot) ?? 0, lanes: max(1, peers.count))
            }
        }
        let weekdays = Clock.weekdays(lang: lang, first: 1)
        GeometryReader { geo in
            let hourColumn: CGFloat = 17
            let head: CGFloat = 15
            let width = (geo.size.width - hourColumn) / CGFloat(days.count)
            let perHour = (geo.size.height - head) / CGFloat(span)
            ZStack(alignment: .topLeading) {
                ForEach(0...Int(span), id: \.self) { i in
                    Rectangle()
                        .fill(Palette.line)
                        .frame(width: geo.size.width - hourColumn, height: 0.5)
                        .offset(x: hourColumn, y: head + CGFloat(i) * perHour)
                    if i < Int(span) {
                        Text("\(Int(first) + i)")
                            .font(Typo.number(8.5))
                            .foregroundStyle(Palette.inkSoft)
                            .frame(width: hourColumn - 3, alignment: .trailing)
                            .offset(y: head + CGFloat(i) * perHour + 1)
                    }
                }
                ForEach(Array(days.enumerated()), id: \.offset) { column, day in
                    let isToday = day == today
                    if isToday {
                        RoundedRectangle(cornerRadius: 5)
                            .fill(Palette.onSoft.opacity(0.55))
                            .frame(width: width - 2, height: geo.size.height)
                            .offset(x: hourColumn + CGFloat(column) * width + 1)
                    }
                    Text(weekdays[column % 7])
                        .font(Typo.text(9.5, .bold))
                        .foregroundStyle(isToday ? Palette.on : Palette.inkSoft)
                        .frame(width: width, height: head)
                        .offset(x: hourColumn + CGFloat(column) * width)
                }
                // Under the classes: during one, its filled block already says "now".
                if let column = days.firstIndex(of: today) {
                    let at = hours(Clock.hm(now))
                    if at > first && at < last {
                        Rectangle()
                            .fill(Palette.on)
                            .frame(width: width - 2, height: 1.5)
                            .offset(x: hourColumn + CGFloat(column) * width + 1, y: head + CGFloat(at - first) * perHour)
                    }
                }
                ForEach(blocks) { block in
                    let on = block.slot.isOn(at: now)
                    let laneWidth = (width - 3) / CGFloat(block.lanes)
                    let top = head + CGFloat(hours(block.slot.start) - first) * perHour
                    let height = max(12, CGFloat(hours(block.slot.end) - hours(block.slot.start)) * perHour - 2)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(Self.short(block.slot.course.t))
                            .font(Typo.text(9.5, .bold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        if let room = block.slot.course.r, height > 30 {
                            Text(Self.shortRoom(room))
                                .font(Typo.text(8, .medium))
                                .opacity(0.8)
                                .lineLimit(1)
                        }
                    }
                    .foregroundStyle(on ? Palette.paper : Palette.ink)
                    .padding(.horizontal, 3)
                    .padding(.vertical, 2)
                    .frame(width: laneWidth - 1, height: height, alignment: .topLeading)
                    .background(RoundedRectangle(cornerRadius: 4).fill(on ? Palette.on : Palette.paper))
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Palette.on.opacity(on ? 0 : 0.55), lineWidth: 1))
                    .offset(x: hourColumn + CGFloat(block.column) * width + 1.5 + CGFloat(block.lane) * laneWidth, y: top + 1)
                    .widgetAccentable()
                }
            }
        }
    }

    private func examRow(_ course: Snapshot.Course, _ exam: Snapshot.Course.Exam, today: String, lang: String) -> some View {
        let days = DayKey.diff(today, exam.d)
        let when = days == 0 ? L10n.t("today", lang) : days == 1 ? L10n.t("tomorrow", lang) : L10n.count("daysLeft", days, lang)
        return HStack(spacing: 6) {
            Text(L10n.t(exam.k == "mid" ? "examMid" : "examFin", lang))
                .font(Typo.text(10.5, .bold))
                .foregroundStyle(Palette.ink)
            Text(course.t)
                .font(Typo.text(10.5, .medium))
                .foregroundStyle(Palette.inkSoft)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text((Clock.shortDate(exam.d, lang: lang) ?? exam.d) + " | " + when)
                .font(Typo.number(10))
                .foregroundStyle(days <= 7 ? Palette.ink : Palette.inkSoft)
                .lineLimit(1)
        }
    }
}

/// The next class on the Lock Screen.
struct ClassLockView: View {
    let snapshot: Snapshot
    let now: Date
    let inline: Bool

    var body: some View {
        let lang = snapshot.lang
        if let slot = snapshot.currentOrNextClass(at: now) {
            let when = ClassWhen.label(slot, now: now, lang: lang)
            if inline {
                Text("\(Clock.time(slot.start, lang: lang)) \(slot.course.t)")
            } else {
                VStack(alignment: .leading, spacing: 1) {
                    Text(when)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(slot.course.t)
                        .font(.headline)
                        .lineLimit(1)
                        .widgetAccentable()
                    Text([timeRange(slot, lang), slot.course.r].compactMap { $0 }.joined(separator: " | "))
                        .font(.caption)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            Text(ClassWhen.none(snapshot, now: now))
                .font(.caption)
        }
    }
}

// MARK: - Jobs

enum JobStatus {
    static func key(_ status: String) -> String {
        switch status {
        case "interview": return "jobInterview"
        case "withdrawn": return "jobAssignment"
        case "offer": return "jobOffer"
        case "rejected": return "jobRejected"
        default: return "jobApplied"
        }
    }
}

/// The Jobs widget: where your applications stand, or (chosen in its
/// settings) the CDC postings that close soonest.
struct JobsView: View {
    let entry: DayEntry
    let closing: Bool
    /// Drawn outside a widget (Desk's desktop widgets): the size to draw as.
    var size: WidgetFamily?
    @Environment(\.widgetFamily) private var widgetFamily
    private var family: WidgetFamily { size ?? widgetFamily }

    var body: some View {
        Gate(snapshot: entry.snapshot) { snapshot in
            if closing {
                ClosingSoonView(snapshot: snapshot, now: entry.date, small: family == .systemSmall)
            } else {
                ApplicationsView(snapshot: snapshot, family: family)
            }
        }
        .widgetURL(WidgetLink.tab("jobs", closing ? "jobboard" : "applications"))
    }
}

struct ApplicationsView: View {
    let snapshot: Snapshot
    let family: WidgetFamily

    var body: some View {
        let lang = snapshot.lang
        if let jobs = snapshot.jobs, jobs.n.active + jobs.n.r > 0 {
            switch family {
            case .systemSmall: small(jobs, lang)
            case .systemLarge: large(jobs, lang)
            default: medium(jobs, lang)
            }
        } else {
            EmptyNote(text: L10n.t("jobsNone", lang))
        }
    }

    private func rows(_ n: Snapshot.Jobs.Counts) -> [(key: String, count: Int, active: Bool)] {
        [("jobApplied", n.a, true), ("jobInterview", n.i, true), ("jobAssignment", n.w, true), ("jobOffer", n.o, true), ("jobRejected", n.r, false)]
    }

    private func bigNumber(_ jobs: Snapshot.Jobs, _ lang: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(jobs.n.active)")
                .font(Typo.number(30, .bold))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(L10n.t("jobsActive", lang))
                .font(Typo.text(11, .semibold))
                .foregroundStyle(Palette.inkSoft)
                .lineLimit(1)
        }
    }

    private func small(_ jobs: Snapshot.Jobs, _ lang: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L10n.t("jobsTitle", lang))
                .font(Typo.heading(13))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
            bigNumber(jobs, lang)
            Spacer(minLength: 0)
            ForEach(rows(jobs.n).filter { $0.active && $0.key != "jobApplied" && $0.count > 0 }.prefix(3), id: \.key) { row in
                HStack(spacing: 5) {
                    Circle().fill(Palette.on).frame(width: 6, height: 6).widgetAccentable()
                    Text(L10n.t(row.key, lang))
                        .font(Typo.text(11, .medium))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    Text("\(row.count)")
                        .font(Typo.number(11, .bold))
                        .foregroundStyle(Palette.ink)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// Each status with its count and a bar against the largest.
    private func pipeline(_ jobs: Snapshot.Jobs, _ lang: String, rowHeight: CGFloat) -> some View {
        let all = rows(jobs.n)
        let most = max(1, all.map(\.count).max() ?? 1)
        return VStack(spacing: 0) {
            ForEach(all, id: \.key) { row in
                HStack(spacing: 7) {
                    Text(L10n.t(row.key, lang))
                        .font(Typo.text(11, .medium))
                        .foregroundStyle(row.active ? Palette.ink : Palette.inkSoft)
                        .lineLimit(1)
                        .frame(width: 74, alignment: .leading)
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Palette.paper)
                            Capsule()
                                .fill(row.active ? Palette.on : Palette.inkSoft.opacity(0.45))
                                .frame(width: row.count > 0 ? max(geo.size.height, geo.size.width * CGFloat(row.count) / CGFloat(most)) : 0)
                                .widgetAccentable()
                        }
                    }
                    .frame(height: 6)
                    Text("\(row.count)")
                        .font(Typo.number(11, .bold))
                        .foregroundStyle(row.active ? Palette.ink : Palette.inkSoft)
                        .frame(width: 24, alignment: .trailing)
                }
                .frame(height: rowHeight)
            }
        }
    }

    private func medium(_ jobs: Snapshot.Jobs, _ lang: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.t("jobsTitle", lang))
                    .font(Typo.heading(13))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(2)
                bigNumber(jobs, lang)
                Spacer(minLength: 0)
            }
            .frame(width: 92, alignment: .leading)
            pipeline(jobs, lang, rowHeight: 22)
                .frame(maxHeight: .infinity, alignment: .center)
        }
    }

    private func large(_ jobs: Snapshot.Jobs, _ lang: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(L10n.t("jobsTitle", lang))
                    .font(Typo.heading(14))
                    .foregroundStyle(Palette.ink)
                Spacer(minLength: 0)
                // Korean, Japanese and Chinese put the word first ("진행 중 13").
                Text(["ko", "ja", "zh-hans", "zh-hant"].contains(lang.lowercased())
                     ? "\(L10n.t("jobsActive", lang)) \(jobs.n.active)"
                     : "\(jobs.n.active) \(L10n.t("jobsActive", lang))")
                    .font(Typo.number(11.5, .semibold))
                    .foregroundStyle(Palette.inkSoft)
            }
            pipeline(jobs, lang, rowHeight: 19)
            Rectangle().fill(Palette.line).frame(height: 1).padding(.vertical, 2)
            GeometryReader { geo in
                let rowHeight: CGFloat = 32
                let fit = max(1, Int(geo.size.height / rowHeight))
                let list = jobs.l
                let shown = list.count > fit ? Array(list.prefix(fit - 1)) : list
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(shown) { job in
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(job.co)
                                    .font(Typo.text(13, .semibold))
                                    .foregroundStyle(Palette.ink)
                                    .lineLimit(1)
                                if let role = job.r {
                                    Text(role)
                                        .font(Typo.text(10.5, .medium))
                                        .foregroundStyle(Palette.inkSoft)
                                        .lineLimit(1)
                                }
                            }
                            Spacer(minLength: 4)
                            WordTag(text: L10n.t(JobStatus.key(job.s), lang), on: job.s != "applied", size: 9.5)
                        }
                        .frame(height: rowHeight)
                    }
                    if list.count > shown.count {
                        MoreLine(count: list.count - shown.count, lang: lang)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }
}

struct ClosingSoonView: View {
    let snapshot: Snapshot
    let now: Date
    let small: Bool

    private func when(_ post: Snapshot.Posting, today: String, lang: String, long: Bool) -> String {
        let days = DayKey.diff(today, post.d)
        if days <= 0 { return L10n.t(long ? "closesToday" : "today", lang) }
        if days == 1 { return L10n.t(long ? "closesTomorrow" : "tomorrow", lang) }
        // Two days or more here, so these have no singular.
        return L10n.t(long ? "closesIn" : "inDays", lang).replacingOccurrences(of: "{n}", with: String(days))
    }

    var body: some View {
        let lang = snapshot.lang
        let today = DayKey.of(now)
        if let board = snapshot.board {
            let posts = board.filter { $0.d >= today }
            if posts.isEmpty {
                EmptyNote(text: L10n.t("boardNone", lang))
            } else if small, let post = posts.first {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.t("boardTitle", lang))
                        .font(Typo.text(11, .semibold))
                        .foregroundStyle(Palette.inkSoft)
                        .lineLimit(1)
                    Text(post.t)
                        .font(Typo.heading(14))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(4)
                        .minimumScaleFactor(0.8)
                    if let company = post.co {
                        Text(company)
                            .font(Typo.text(11, .medium))
                            .foregroundStyle(Palette.inkSoft)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    WordTag(text: when(post, today: today, lang: lang, long: true), on: DayKey.diff(today, post.d) <= 1)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                GeometryReader { geo in
                    let rowHeight: CGFloat = 32
                    let fit = max(1, Int((geo.size.height - 26) / rowHeight))
                    let shown = Array(posts.prefix(fit))
                    VStack(alignment: .leading, spacing: 0) {
                        WidgetHead(title: L10n.t("boardTitle", lang))
                            .padding(.bottom, 4)
                        ForEach(shown) { post in
                            HStack(spacing: 9) {
                                Text(when(post, today: today, lang: lang, long: false))
                                    .font(Typo.number(10.5, .bold))
                                    .foregroundStyle(DayKey.diff(today, post.d) <= 1 ? Palette.on : Palette.inkSoft)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                                    .frame(width: 54, alignment: .leading)
                                    .widgetAccentable()
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(post.t)
                                        .font(Typo.text(12.5, .semibold))
                                        .foregroundStyle(Palette.ink)
                                        .lineLimit(1)
                                    if let company = post.co {
                                        Text(company)
                                            .font(Typo.text(10.5, .medium))
                                            .foregroundStyle(Palette.inkSoft)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                            .frame(height: rowHeight)
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
        } else {
            EmptyNote(text: L10n.t("boardOff", lang))
        }
    }
}

// MARK: - Reading

/// The Reading widget: the book you are reading (small, and round on the
/// Lock Screen), or up to three with how far you are (medium).
struct ReadingView: View {
    let entry: DayEntry
    /// Drawn outside a widget (Desk's desktop widgets): the size to draw as.
    var size: WidgetFamily?
    @Environment(\.widgetFamily) private var widgetFamily
    private var family: WidgetFamily { size ?? widgetFamily }

    var body: some View {
        Gate(snapshot: entry.snapshot) { snapshot in
            let lang = snapshot.lang
            let books = snapshot.books?.l ?? []
            switch family {
            case .accessoryCircular:
                if let book = books.first, book.n > 0 {
                    Gauge(value: book.fraction) {
                        Text("")
                    } currentValueLabel: {
                        Text("\(Int((book.fraction * 100).rounded()))%")
                            .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    }
                    .gaugeStyle(.accessoryCircularCapacity)
                } else {
                    Text("\u{2013}")
                }
            case .accessoryRectangular:
                if let book = books.first {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.t("readingTitle", lang))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text(book.t)
                            .font(.headline)
                            .lineLimit(1)
                            .widgetAccentable()
                        if book.n > 0 {
                            Gauge(value: book.fraction) { Text("") }
                                .gaugeStyle(.accessoryLinearCapacity)
                        }
                    }
                } else {
                    Text(L10n.t("readingNone", lang)).font(.caption)
                }
            case .systemSmall:
                if let book = books.first {
                    BookCard(book: book, lang: lang)
                } else {
                    EmptyNote(text: L10n.t("readingNone", lang))
                }
            default:
                if books.isEmpty {
                    EmptyNote(text: L10n.t("readingNone", lang))
                } else {
                    BookList(books: snapshot.books!, lang: lang)
                }
            }
        }
        .widgetURL(WidgetLink.tab("reading", "books"))
    }
}

private func pagesText(_ book: Snapshot.Books.Book, _ lang: String) -> String {
    if book.n > 0 {
        return L10n.t("pageOf", lang).replacingOccurrences(of: "{p}", with: String(book.p)).replacingOccurrences(of: "{n}", with: String(book.n))
    }
    return L10n.t("pageAt", lang).replacingOccurrences(of: "{p}", with: String(book.p))
}

struct BookCard: View {
    let book: Snapshot.Books.Book
    let lang: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if book.n > 0 {
                ZStack {
                    ProgressRing(fraction: book.fraction, width: 5)
                    Text("\(Int((book.fraction * 100).rounded()))%")
                        .font(Typo.number(11.5, .bold))
                        .foregroundStyle(Palette.ink)
                }
                .frame(width: 46, height: 46)
            } else {
                Text(L10n.t("readingTitle", lang))
                    .font(Typo.text(11, .semibold))
                    .foregroundStyle(Palette.inkSoft)
            }
            Spacer(minLength: 0)
            Text(book.t)
                .font(Typo.heading(14))
                .foregroundStyle(Palette.ink)
                .lineLimit(3)
                .minimumScaleFactor(0.8)
            if let author = book.a {
                Text(author)
                    .font(Typo.text(11, .medium))
                    .foregroundStyle(Palette.inkSoft)
                    .lineLimit(1)
            }
            Text(pagesText(book, lang))
                .font(Typo.number(10.5))
                .foregroundStyle(Palette.inkSoft)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct BookList: View {
    let books: Snapshot.Books
    let lang: String

    var body: some View {
        let shown = Array(books.l.prefix(3))
        let foot = [books.y > 0 ? L10n.count("booksYear", books.y, lang) : nil,
                    // "{n} to read" has no noun after the number to inflect.
                    books.q > 0 ? L10n.t("booksQueue", lang).replacingOccurrences(of: "{n}", with: String(books.q)) : nil]
            .compactMap { $0 }.joined(separator: " | ")
        VStack(alignment: .leading, spacing: 6) {
            WidgetHead(title: L10n.t("readingTitle", lang), count: books.l.count > 1 ? books.l.count : nil)
            ForEach(shown) { book in
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(book.t)
                            .font(Typo.text(13, .semibold))
                            .foregroundStyle(Palette.ink)
                            .lineLimit(1)
                        if let author = book.a, shown.count < 3 {
                            Text(author)
                                .font(Typo.text(10.5, .medium))
                                .foregroundStyle(Palette.inkSoft)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Text(book.n > 0 ? "\(Int((book.fraction * 100).rounded()))%" : pagesText(book, lang))
                            .font(Typo.number(11, .bold))
                            .foregroundStyle(Palette.ink)
                            .lineLimit(1)
                    }
                    if book.n > 0 {
                        ProgressCapsule(fraction: book.fraction)
                            .frame(height: 6)
                    }
                }
            }
            Spacer(minLength: 0)
            if !foot.isEmpty {
                Text(foot)
                    .font(Typo.text(10.5, .medium))
                    .foregroundStyle(Palette.inkSoft)
                    .lineLimit(1)
            }
        }
    }
}
