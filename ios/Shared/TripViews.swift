import SwiftUI
import WidgetKit

/// "Starts in 12 days", "Day 2 of 4", or that it is over (as the page says it).
func tripWhenText(_ phase: TripPhase, lang: String) -> String {
    switch phase {
    case .before(let days):
        return L10n.count("tripStartsIn", days, lang)
    case .during(let day, let total):
        return L10n.t("tripDayOf", lang)
            .replacingOccurrences(of: "{n}", with: String(day))
            .replacingOccurrences(of: "{total}", with: String(total))
    case .after:
        return L10n.t("tripEnded", lang)
    }
}

// MARK: - Today's plan

/// Today's stops on the trip in the plan's order, each with its tick (only
/// for someone who may change the plan), the next one with Directions; the
/// small size is the next stop alone, and pressing it opens the directions.
struct TripTodayView: View {
    let entry: DayEntry
    /// Drawn outside a widget (Desk's desktop widgets): the size to draw as.
    var size: WidgetFamily?
    @Environment(\.widgetFamily) private var widgetFamily
    private var family: WidgetFamily { size ?? widgetFamily }

    var body: some View {
        let trip = entry.snapshot?.tripWithTicks
        let next = trip?.next(entry.date)
        Gate(snapshot: entry.snapshot) { snapshot in
            if let trip {
                content(trip, next: next, lang: snapshot.lang)
            } else {
                EmptyNote(text: L10n.t("tripNone", snapshot.lang))
            }
        }
        .widgetURL(link(trip, next: next))
    }

    private func link(_ trip: Snapshot.Trip?, next: Snapshot.Stop?) -> URL {
        // A switch, not ==: accessoryInline does not exist on the Mac (Desk).
        switch family {
        case .systemSmall, .accessoryRectangular, .accessoryInline:
            if let trip, let next { return WidgetLink.directions(next, dest: trip.dest) }
        default:
            break
        }
        return WidgetLink.trip(trip?.id)
    }

    @ViewBuilder
    private func content(_ trip: Snapshot.Trip, next: Snapshot.Stop?, lang: String) -> some View {
        let phase = trip.phase(entry.date)
        let day = trip.today(entry.date)
        let stops = trip.stops(on: day)
        let note: String = {
            if case .during = phase {
                return L10n.t(stops.isEmpty ? "tripNothingToday" : "tripAllVisited", lang)
            }
            return tripWhenText(phase, lang: lang)
        }()
        switch family {
        case .accessoryInline:
            if let next {
                Text([next.t, next.s.map { Clock.time($0, lang: lang) }].compactMap { $0 }.joined(separator: " | "))
            } else {
                Text("\(trip.t) | \(tripWhenText(phase, lang: lang))")
            }
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Text(next == nil ? trip.t : "\(L10n.t("today", lang)) | \(L10n.t("tripNext", lang))")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(next?.t ?? note)
                    .font(next == nil ? .caption : .headline)
                    .lineLimit(2)
                    .widgetAccentable()
                if let time = next?.s {
                    Text(Clock.time(time, lang: lang))
                        .font(.caption)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .systemSmall:
            VStack(alignment: .leading, spacing: 3) {
                Text(trip.t)
                    .font(Typo.heading(13))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                Text(tripWhenText(phase, lang: lang))
                    .font(Typo.text(10.5, .medium))
                    .foregroundStyle(Palette.inkSoft)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let next {
                    Text("\(L10n.t("today", lang)) | \(L10n.t("tripNext", lang))")
                        .font(Typo.text(10, .bold))
                        .foregroundStyle(Palette.on)
                        .lineLimit(1)
                        .widgetAccentable()
                    Text(next.t)
                        .font(Typo.text(15, .semibold))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(3)
                        .minimumScaleFactor(0.8)
                    HStack(spacing: 6) {
                        if let time = next.s {
                            Text(Clock.time(time, lang: lang))
                                .font(Typo.number(11, .semibold))
                                .foregroundStyle(Palette.ink)
                        }
                        Text(L10n.t("tripDirections", lang))
                            .font(Typo.text(10.5, .semibold))
                            .foregroundStyle(Palette.on)
                            .widgetAccentable()
                    }
                    .lineLimit(1)
                } else {
                    Text(note)
                        .font(Typo.text(12, .medium))
                        .foregroundStyle(Palette.inkSoft)
                        .lineLimit(4)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        default:
            list(trip, phase: phase, stops: stops, next: next, note: note, lang: lang)
        }
    }

    private func list(_ trip: Snapshot.Trip, phase: TripPhase, stops: [Snapshot.Stop], next: Snapshot.Stop?, note: String, lang: String) -> some View {
        let books = trip.books(on: trip.today(entry.date))
        let open = stops.filter { !$0.v }.count
        return GeometryReader { geo in
            let rowHeight: CGFloat = 24
            let bookRows = min(books.count, family == .systemLarge ? 3 : 1)
            let room = geo.size.height - 30 - CGFloat(bookRows) * 17
            let fit = max(1, Int(room / rowHeight))
            let shown = stops.count > fit ? Array(stops.prefix(fit - 1)) : stops
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center, spacing: 6) {
                    Text(trip.t)
                        .font(Typo.heading(14))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(tripWhenText(phase, lang: lang))
                        .font(Typo.text(10.5, .medium))
                        .foregroundStyle(Palette.inkSoft)
                        .lineLimit(1)
                    if open > 0 { CountPill(count: open) }
                }
                .frame(height: 22)
                .padding(.bottom, 4)
                ForEach(books.prefix(bookRows)) { book in
                    HStack(spacing: 4) {
                        Text([book.l, book.s.map { Clock.time($0, lang: lang) }].compactMap { $0 }.joined(separator: " "))
                            .font(Typo.text(10.5, .semibold))
                            .foregroundStyle(Palette.ink)
                        Text(book.t)
                            .font(Typo.text(10.5, .medium))
                            .foregroundStyle(Palette.inkSoft)
                    }
                    .lineLimit(1)
                    .frame(height: 17)
                }
                if stops.isEmpty {
                    EmptyNote(text: note)
                } else {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { index, stop in
                        row(stop, number: index + 1, trip: trip, isNext: stop.id == next?.id, lang: lang)
                            .frame(height: rowHeight)
                    }
                    if stops.count > shown.count {
                        MoreLine(count: stops.count - shown.count, lang: lang)
                            .padding(.leading, 28)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private func row(_ stop: Snapshot.Stop, number: Int, trip: Snapshot.Trip, isNext: Bool, lang: String) -> some View {
        HStack(spacing: 7) {
            if trip.edit {
                Button(intent: ToggleTripStopIntent(stop: stop.id, visited: !stop.v)) {
                    StopMark(number: number, visited: stop.v)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.t(stop.v ? "tripVisited" : "tripMarkVisited", lang))
            } else {
                StopMark(number: number, visited: stop.v)
                    .frame(width: 22, height: 22)
            }
            Text(stop.t)
                .font(Typo.text(13, isNext ? .semibold : .medium))
                .foregroundStyle(stop.v ? Palette.inkSoft : Palette.ink)
                .strikethrough(stop.v, color: Palette.inkSoft)
                .lineLimit(1)
            Spacer(minLength: 4)
            if let time = stop.s {
                Text(Clock.time(time, lang: lang))
                    .font(Typo.number(10.5))
                    .foregroundStyle(Palette.inkSoft)
                    .lineLimit(1)
            }
            if isNext {
                Link(destination: WidgetLink.directions(stop, dest: trip.dest)) {
                    Text(L10n.t("tripDirections", lang))
                        .font(Typo.text(10.5, .semibold))
                        .lineLimit(1)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .foregroundStyle(.white)
                        .background(Capsule().fill(Palette.celadon))
                        .widgetAccentable()
                }
            }
        }
    }
}

/// A stop's mark, as the plan draws its pins: the number in a circle, a
/// check filled with the "on" green once visited.
struct StopMark: View {
    let number: Int
    let visited: Bool

    var body: some View {
        ZStack {
            Circle()
                .fill(visited ? Palette.on : Palette.paper)
            Circle()
                .strokeBorder(visited ? Palette.on : Palette.inkSoft, lineWidth: 1.3)
            if visited {
                Path { path in
                    path.move(to: CGPoint(x: 5.6, y: 10.2))
                    path.addLine(to: CGPoint(x: 8.6, y: 13.2))
                    path.addLine(to: CGPoint(x: 14.6, y: 6.8))
                }
                .stroke(Palette.paper, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                .frame(width: 20, height: 20)
            } else {
                Text(String(number))
                    .font(Typo.number(10, .bold))
                    .foregroundStyle(Palette.ink)
            }
        }
        .frame(width: 20, height: 20)
        .widgetAccentable(visited)
    }
}

// MARK: - Trip countdown

/// The days until the next trip on its cover picture (the site's card when
/// it has none); during the trip, which day it is.
struct TripCountdownView: View {
    let entry: DayEntry
    /// Drawn outside a widget (Desk's desktop widgets): the size to draw as.
    var size: WidgetFamily?
    @Environment(\.widgetFamily) private var widgetFamily
    private var family: WidgetFamily { size ?? widgetFamily }
    @Environment(\.showsWidgetContainerBackground) private var showsBackground

    var body: some View {
        let trip = entry.snapshot?.trip
        let lang = entry.snapshot?.lang ?? L10n.lang(nil)
        let picture = family == .systemSmall || family == .systemMedium ? TripCover.image(for: trip) : nil
        Group {
            if let picture {
                inner(trip: trip, lang: lang, onPicture: showsBackground)
                    .padding(13)
                    .containerBackground(for: .widget) {
                        ZStack {
                            Color.black
                            Image(uiImage: picture)
                                .resizable()
                                .scaledToFill()
                            LinearGradient(colors: [.black.opacity(0.05), .black.opacity(0.62)], startPoint: .top, endPoint: .bottom)
                        }
                    }
            } else {
                Card { inner(trip: trip, lang: lang, onPicture: false) }
            }
        }
        .widgetURL(WidgetLink.trip(trip?.id))
    }

    @ViewBuilder
    private func inner(trip: Snapshot.Trip?, lang: String, onPicture: Bool) -> some View {
        Gate(snapshot: entry.snapshot) { _ in
            if let trip {
                figures(trip, lang: lang, onPicture: onPicture)
            } else {
                EmptyNote(text: L10n.t("tripNone", lang))
            }
        }
    }

    @ViewBuilder
    private func figures(_ trip: Snapshot.Trip, lang: String, onPicture: Bool) -> some View {
        let phase = trip.phase(entry.date)
        let ink: Color = onPicture ? .white : Palette.ink
        let soft: Color = onPicture ? .white.opacity(0.82) : Palette.inkSoft
        switch family {
        case .accessoryCircular:
            VStack(spacing: -1) {
                switch phase {
                case .before(let days):
                    Text(String(days))
                        .font(.system(size: days > 99 ? 15 : 20, weight: .bold).monospacedDigit())
                        .minimumScaleFactor(0.6)
                    Text(L10n.count("tripDays", days, lang))
                        .font(.system(size: 9, weight: .semibold))
                case .during(let day, let total):
                    Text("\(day)/\(total)")
                        .font(.system(size: 16, weight: .bold).monospacedDigit())
                        .minimumScaleFactor(0.6)
                case .after:
                    // Over: a drawn check (no text marks, as on the site).
                    Path { path in
                        path.move(to: CGPoint(x: 3, y: 10))
                        path.addLine(to: CGPoint(x: 8, y: 15))
                        path.addLine(to: CGPoint(x: 17, y: 5))
                    }
                    .stroke(style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
                    .frame(width: 20, height: 20)
                }
            }
            .widgetAccentable()
        case .accessoryInline:
            Text("\(trip.t) | \(tripWhenText(phase, lang: lang))")
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Text(trip.t)
                    .font(.headline)
                    .lineLimit(1)
                    .widgetAccentable()
                Text(tripWhenText(phase, lang: lang))
                    .font(.caption)
                    .lineLimit(1)
                if let dest = trip.dest, !dest.isEmpty {
                    Text(dest)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        default:
            VStack(alignment: .leading, spacing: 2) {
                if let dest = trip.dest, !dest.isEmpty {
                    Text(dest)
                        .font(Typo.text(11, .semibold))
                        .foregroundStyle(soft)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                switch phase {
                case .before(let days):
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(String(days))
                            .font(Typo.number(family == .systemSmall ? 38 : 44, .bold))
                            .foregroundStyle(ink)
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                        Text(L10n.count("tripDays", days, lang))
                            .font(Typo.text(13, .semibold))
                            .foregroundStyle(ink)
                    }
                    .widgetAccentable()
                default:
                    Text(tripWhenText(phase, lang: lang))
                        .font(Typo.text(15, .bold))
                        .foregroundStyle(ink)
                        .lineLimit(2)
                        .widgetAccentable()
                }
                Text(trip.t)
                    .font(Typo.heading(family == .systemSmall ? 14 : 16))
                    .foregroundStyle(ink)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }
}
