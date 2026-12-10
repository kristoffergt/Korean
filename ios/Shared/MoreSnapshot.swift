import Foundation

// MARK: - Classes, jobs and books in the widgets' data

extension Snapshot {
    /// One of your classes this semester (signed up or locked in; the page
    /// picks them).
    struct Course: Codable, Equatable, Hashable, Identifiable {
        var id: String
        var t: String
        /// The course code, ISC6901-01.
        var c: String?
        /// The classroom.
        var r: String?
        /// First and last day, YYYY-MM-DD, when the course has them.
        var a: String?
        var b: String?
        /// Its meetings: the weekday (0 Sunday) and the times, HH:MM.
        var m: [Meeting]
        /// The exams still ahead.
        var x: [Exam]?

        struct Meeting: Codable, Equatable, Hashable {
            var w: Int
            var s: String
            var f: String
        }

        struct Exam: Codable, Equatable, Hashable {
            /// "mid" or "fin".
            var k: String
            var d: String
        }
    }

    /// Where your applications stand.
    struct Jobs: Codable, Equatable, Hashable {
        var n: Counts
        /// The ones still going: interviews and assignments first, then
        /// offers, then the latest applied.
        var l: [Application]

        /// How many are applied, at interview, at assignment, offered, rejected.
        struct Counts: Codable, Equatable, Hashable {
            var a: Int
            var i: Int
            var w: Int
            var o: Int
            var r: Int

            var active: Int { a + i + w + o }
        }

        struct Application: Codable, Equatable, Hashable, Identifiable {
            var id: String
            var co: String
            var r: String?
            /// applied, interview, withdrawn (the page calls it Assignment), offer.
            var s: String
            var d: String?
        }
    }

    /// A CDC posting that closes soon (the Yonsei job board).
    struct Posting: Codable, Equatable, Hashable, Identifiable {
        var id: String
        var t: String
        var co: String?
        /// The closing day, YYYY-MM-DD.
        var d: String
    }

    /// The books you are reading.
    struct Books: Codable, Equatable, Hashable {
        var l: [Book]
        /// Finished this year.
        var y: Int
        /// Waiting to be read.
        var q: Int

        struct Book: Codable, Equatable, Hashable, Identifiable {
            var id: String
            var t: String
            var a: String?
            /// Pages read, and pages in all (0 when the book has no count).
            var p: Int
            var n: Int

            var fraction: Double { n > 0 ? min(1, Double(p) / Double(n)) : 0 }
        }
    }
}

// MARK: - A class on a day

/// One meeting of a class on one day.
struct ClassSlot: Identifiable, Hashable {
    let course: Snapshot.Course
    /// YYYY-MM-DD, and the times HH:MM.
    let day: String
    let start: String
    let end: String

    var id: String { course.id + "@" + day + start }
    var startDate: Date? { Clock.date(day, start) }
    var endDate: Date? { Clock.date(day, end) }

    func isOn(at now: Date) -> Bool {
        guard let a = startDate, let b = endDate else { return false }
        return a <= now && now < b
    }
}

extension Snapshot {
    /// The classes on a day: every course that meets on that weekday and
    /// runs on that day, earliest first.
    func classes(on day: String) -> [ClassSlot] {
        guard let classes, let date = DayKey.date(day) else { return [] }
        let weekday = Calendar.current.component(.weekday, from: date) - 1
        var out: [ClassSlot] = []
        for course in classes {
            if let a = course.a, day < a { continue }
            if let b = course.b, day > b { continue }
            for meeting in course.m where meeting.w == weekday {
                out.append(ClassSlot(course: course, day: day, start: meeting.s, end: meeting.f))
            }
        }
        return out.sorted { $0.start == $1.start ? $0.course.t < $1.course.t : $0.start < $1.start }
    }

    /// The class going on now, or else the next one, within a week.
    func currentOrNextClass(at now: Date) -> ClassSlot? {
        let today = DayKey.of(now)
        for days in 0..<8 {
            for slot in classes(on: DayKey.add(today, days: days)) {
                if let end = slot.endDate, end > now { return slot }
            }
        }
        return nil
    }

    /// The day a list of classes shows: today while one is still to come or
    /// going on, else the next day with classes, within a week.
    func classDay(at now: Date) -> (day: String, slots: [ClassSlot])? {
        let today = DayKey.of(now)
        for days in 0..<8 {
            let day = DayKey.add(today, days: days)
            let slots = classes(on: day)
            if slots.isEmpty { continue }
            if days == 0, !slots.contains(where: { ($0.endDate ?? .distantPast) > now }) { continue }
            return (day, slots)
        }
        return nil
    }

    /// The first day of a course that has not started yet (between
    /// semesters, the widget says when classes begin).
    func classesBegin(after today: String) -> String? {
        classes?.compactMap(\.a).filter { $0 > today }.min()
    }

    /// The exams in the next two months, soonest first.
    func exams(from today: String) -> [(course: Course, exam: Course.Exam)] {
        let last = DayKey.add(today, days: 60)
        var out: [(course: Course, exam: Course.Exam)] = []
        for course in classes ?? [] {
            for exam in course.x ?? [] where exam.d >= today && exam.d <= last {
                out.append((course, exam))
            }
        }
        return out.sorted { $0.exam.d < $1.exam.d }
    }

    /// When a class widget has to be drawn again today and tomorrow: each
    /// start and end, and every five minutes in the hour before a start, so
    /// "In 25 min" counts down.
    func classMoments(after now: Date) -> [Date] {
        let today = DayKey.of(now)
        var dates: [Date] = []
        for days in 0..<2 {
            for slot in classes(on: DayKey.add(today, days: days)) {
                guard let start = slot.startDate, let end = slot.endDate else { continue }
                dates.append(start)
                dates.append(end)
                for minutes in stride(from: 60, to: 0, by: -5) {
                    dates.append(start.addingTimeInterval(TimeInterval(-minutes * 60)))
                }
            }
        }
        return dates.filter { $0 > now }
    }
}
