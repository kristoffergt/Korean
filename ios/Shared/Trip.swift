import AppIntents
import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif
import WidgetKit

// MARK: - The trip in the widgets' data

extension Snapshot {
    /// The trip running now, or else the next one to start (the page picks
    /// it): its days, its stops from today to the last day, and the
    /// bookings that begin or end on those days.
    struct Trip: Codable, Equatable, Hashable {
        var id: String
        var t: String
        var dest: String?
        /// First and last day, YYYY-MM-DD.
        var d0: String
        var d1: String
        /// The destination's time zone (IANA), when the trip has one: "today"
        /// and the stops' times are the destination's.
        var tz: String?
        /// The cover picture's public address; the app keeps a small copy of
        /// it in the App Group for the widgets.
        var cover: String?
        /// The reader may change the plan (ticks are offered only then).
        var edit: Bool = false
        var stops: [Stop] = []
        var books: [Book] = []
    }

    /// A stop, in the plan's order within its day.
    struct Stop: Codable, Equatable, Hashable, Identifiable {
        var id: String
        var t: String
        var d: String
        /// Start time, HH:mm, and how long it takes (minutes).
        var s: String?
        var m: Int?
        /// Visited.
        var v: Bool = false
        var la: Double?
        var lo: Double?
        /// Google's place id.
        var p: String?
    }

    /// A booking's start or end on a day ("Check-in 15:00 Hotel ...").
    struct Book: Codable, Equatable, Hashable, Identifiable {
        var id: String
        /// What happens, in the page's language ("Check-in", "Departs").
        var l: String
        var t: String
        var d: String
        var s: String?
    }
}

extension Snapshot.Trip {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        t = try c.decodeIfPresent(String.self, forKey: .t) ?? ""
        dest = try c.decodeIfPresent(String.self, forKey: .dest)
        d0 = try c.decode(String.self, forKey: .d0)
        d1 = try c.decode(String.self, forKey: .d1)
        tz = try c.decodeIfPresent(String.self, forKey: .tz)
        cover = try c.decodeIfPresent(String.self, forKey: .cover)
        edit = try c.decodeIfPresent(Bool.self, forKey: .edit) ?? false
        stops = try c.decodeIfPresent([Snapshot.Stop].self, forKey: .stops) ?? []
        books = try c.decodeIfPresent([Snapshot.Book].self, forKey: .books) ?? []
    }
}

extension Snapshot.Stop {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        t = try c.decodeIfPresent(String.self, forKey: .t) ?? ""
        d = try c.decode(String.self, forKey: .d)
        s = try c.decodeIfPresent(String.self, forKey: .s)
        m = try c.decodeIfPresent(Int.self, forKey: .m)
        v = try c.decodeIfPresent(Bool.self, forKey: .v) ?? false
        la = try c.decodeIfPresent(Double.self, forKey: .la)
        lo = try c.decodeIfPresent(Double.self, forKey: .lo)
        p = try c.decodeIfPresent(String.self, forKey: .p)
    }
}

extension Snapshot.Book {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        l = try c.decodeIfPresent(String.self, forKey: .l) ?? ""
        t = try c.decodeIfPresent(String.self, forKey: .t) ?? ""
        d = try c.decode(String.self, forKey: .d)
        s = try c.decodeIfPresent(String.self, forKey: .s)
    }
}

/// Where a trip stands on a given moment.
enum TripPhase: Equatable {
    /// Starts in this many days (1 = tomorrow).
    case before(Int)
    /// Day `day` of `of`.
    case during(day: Int, of: Int)
    case after
}

extension Snapshot.Trip {
    /// The phone's calendar, moved to the destination's time zone.
    var calendar: Calendar {
        var calendar = Calendar.current
        if let tz, let zone = TimeZone(identifier: tz) { calendar.timeZone = zone }
        return calendar
    }

    /// Today at the destination.
    func today(_ now: Date) -> String { DayKey.of(now, calendar: calendar) }

    func phase(_ now: Date) -> TripPhase {
        let day = today(now)
        if day < d0 { return .before(max(1, DayKey.diff(day, d0))) }
        if day > d1 { return .after }
        return .during(day: DayKey.diff(d0, day) + 1, of: DayKey.diff(d0, d1) + 1)
    }

    func stops(on day: String) -> [Snapshot.Stop] { stops.filter { $0.d == day } }

    func books(on day: String) -> [Snapshot.Book] {
        books.filter { $0.d == day }.sorted { ($0.s ?? "00:00") < ($1.s ?? "00:00") }
    }

    /// What the plan's Today card calls next: the first stop not yet visited
    /// that has not ended (one with no time always counts), or else the first
    /// one not yet visited.
    func next(_ now: Date) -> Snapshot.Stop? {
        let open = stops(on: today(now)).filter { !$0.v }
        let parts = calendar.dateComponents([.hour, .minute], from: now)
        let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        return open.first { stop in
            guard let start = Self.minutes(stop.s) else { return true }
            return start + (stop.m ?? 0) >= minute
        } ?? open.first
    }

    /// The moments today when "next" moves on: each stop's end.
    func moments(after now: Date) -> [Date] {
        let day = today(now)
        guard let start = DayKey.date(day, calendar: calendar) else { return [] }
        return stops(on: day).compactMap { stop in
            guard let begin = Self.minutes(stop.s) else { return nil }
            let at = start.addingTimeInterval(TimeInterval((begin + (stop.m ?? 0)) * 60 + 60))
            return at > now ? at : nil
        }
    }

    static func minutes(_ hhmm: String?) -> Int? {
        guard let hhmm else { return nil }
        let parts = hhmm.split(separator: ":").compactMap { Int($0) }
        return parts.count >= 2 ? parts[0] * 60 + parts[1] : nil
    }
}

extension Snapshot {
    /// The trip with the ticks made on a widget and not yet sent laid over it,
    /// so a tick shows at once and never flips back while it waits.
    var tripWithTicks: Trip? {
        guard var trip else { return nil }
        let waiting = TripTicks.load()
        guard !waiting.isEmpty else { return trip }
        for i in trip.stops.indices {
            if let tick = waiting.last(where: { $0.id == trip.stops[i].id }) { trip.stops[i].v = tick.v }
        }
        return trip
    }
}

// MARK: - Links

extension WidgetLink {
    /// The trip's plan in the app.
    static func trip(_ id: String?) -> URL {
        var parts = URLComponents()
        parts.scheme = "kristoffergt"
        parts.host = "go"
        var query = [URLQueryItem(name: "go", value: "trip")]
        if let id { query.append(URLQueryItem(name: "trip", value: id)) }
        parts.queryItems = query
        return parts.url ?? todos()
    }

    /// Directions to a stop: the app opens Google Maps with the stop as the
    /// destination (the app builds the Maps address itself from these).
    static func directions(_ stop: Snapshot.Stop, dest: String?) -> URL {
        var parts = URLComponents()
        parts.scheme = "kristoffergt"
        parts.host = "directions"
        var query: [URLQueryItem] = []
        if let la = stop.la, let lo = stop.lo {
            query.append(URLQueryItem(name: "ll", value: "\(la),\(lo)"))
        } else {
            query.append(URLQueryItem(name: "q", value: [stop.t, dest].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")))
        }
        if let p = stop.p, !p.isEmpty { query.append(URLQueryItem(name: "pid", value: p)) }
        parts.queryItems = query
        return parts.url ?? trip(nil)
    }
}

/// The Google Maps address for a `kristoffergt://directions` link (the app
/// opens it; nothing else is accepted from the link).
enum Directions {
    static func mapsURL(from link: URL) -> URL? {
        let items = URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? {
            items.first { $0.name == name }?.value?.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var destination: String?
        if let ll = value("ll") {
            let numbers = ll.split(separator: ",").compactMap { Double($0) }
            if numbers.count == 2, abs(numbers[0]) <= 90, abs(numbers[1]) <= 180 {
                destination = "\(numbers[0]),\(numbers[1])"
            }
        }
        if destination == nil, let q = value("q"), !q.isEmpty { destination = String(q.prefix(300)) }
        guard let destination else { return nil }
        var maps = URLComponents(string: "https://www.google.com/maps/dir/")
        var query = [URLQueryItem(name: "api", value: "1"), URLQueryItem(name: "destination", value: destination)]
        if let pid = value("pid"), !pid.isEmpty, pid.count <= 300,
           pid.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }) {
            query.append(URLQueryItem(name: "destination_place_id", value: pid))
        }
        maps?.queryItems = query
        return maps?.url
    }
}

// MARK: - Ticks made on a widget

/// A stop ticked (or unticked) on the Today's plan widget. The widget cannot
/// reach the server, so the tick waits in the App Group; the app hands it to
/// the page the next time it is open, the page sends it, and the app drops it
/// once the page says it went through.
enum TripTicks {
    struct Tick: Codable, Equatable {
        var id: String
        var v: Bool
        /// When it was made (ms since 1970): two ticks of one stop are told
        /// apart by it, and the later one wins.
        var at: Double
    }

    static let key = "tripTicks.v1"

    static func load() -> [Tick] {
        guard let data = SharedStore.defaults?.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([Tick].self, from: data)) ?? []
    }

    private static func store(_ ticks: [Tick]) {
        guard let defaults = SharedStore.defaults else { return }
        if ticks.isEmpty {
            defaults.removeObject(forKey: key)
        } else if let data = try? JSONEncoder().encode(ticks) {
            defaults.set(data, forKey: key)
        }
    }

    /// One waiting tick per stop: a new one replaces the stop's last.
    static func add(stop: String, visited: Bool) {
        var ticks = load().filter { $0.id != stop }
        ticks.append(Tick(id: stop, v: visited, at: (Date().timeIntervalSince1970 * 1000).rounded()))
        store(Array(ticks.suffix(100)))
    }

    /// The ones the page has sent (matched by stop and time, so a newer tick
    /// of the same stop made meanwhile stays).
    static func remove(_ sent: [Tick]) {
        let ticks = load().filter { tick in !sent.contains { $0.id == tick.id && $0.at == tick.at } }
        store(ticks)
    }
}

/// The tick on a stop of the Today's plan widget.
struct ToggleTripStopIntent: AppIntent {
    static let title: LocalizedStringResource = "Mark a stop as visited"
    static let isDiscoverable = false

    @Parameter(title: "Stop")
    var stop: String

    @Parameter(title: "Visited")
    var visited: Bool

    init() {}

    init(stop: String, visited: Bool) {
        self.stop = stop
        self.visited = visited
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        TripTicks.add(stop: stop, visited: visited)
        WidgetCenter.shared.reloadTimelines(ofKind: TripKinds.today)
        return .result()
    }
}

enum TripKinds {
    static let today = "TripToday"
    static let countdown = "TripCountdown"
}

// MARK: - The cover picture

/// A small copy of the trip's cover in the App Group (a widget cannot load a
/// picture from the network while it draws).
enum TripCover {
    private static let file = "trip-cover.jpg"
    private static let sourceKey = "tripCover.source"

    private static var fileURL: URL? {
        guard let group = SharedStore.group,
              let folder = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
        else { return nil }
        return folder.appendingPathComponent(file)
    }

    /// The picture, for the trip whose cover it is.
    static func image(for trip: Snapshot.Trip?) -> UIImage? {
        guard let cover = trip?.cover, !cover.isEmpty,
              SharedStore.defaults?.string(forKey: sourceKey) == cover,
              let url = fileURL
        else { return nil }
        return UIImage(contentsOfFile: url.path)
    }

    /// The app, on each snapshot: fetch the cover when it changed, or remove
    /// the copy when the trip has none. True when the widgets should redraw.
    static func sync(_ cover: String?) async -> Bool {
        guard let defaults = SharedStore.defaults, let url = fileURL else { return false }
        let had = defaults.string(forKey: sourceKey)
        guard let cover, !cover.isEmpty else {
            if had == nil { return false }
            try? FileManager.default.removeItem(at: url)
            defaults.removeObject(forKey: sourceKey)
            return true
        }
        if had == cover, FileManager.default.fileExists(atPath: url.path) { return false }
        // Only the site's own public pictures (the page sends no other).
        guard let source = URL(string: cover), source.scheme == "https",
              source.host?.hasSuffix(".supabase.co") == true,
              let (data, response) = try? await URLSession.shared.data(from: source),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let picture = UIImage(data: data),
              let small = shrink(picture, longest: 900).jpegData(compressionQuality: 0.8),
              (try? small.write(to: url, options: .atomic)) != nil
        else { return false }
        defaults.set(cover, forKey: sourceKey)
        return true
    }

    private static func shrink(_ image: UIImage, longest: CGFloat) -> UIImage {
        let size = image.size
        let scale = min(1, longest / max(size.width, size.height, 1))
        let target = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }
}
