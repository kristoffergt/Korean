import AppIntents
import ImageIO
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import WidgetKit

// The lock screen takes only small widgets, so a bigger calendar goes there
// as the wallpaper itself: a Shortcuts action draws the calendar and to-dos
// over a photo at the phone's own size, and Set Wallpaper Photo puts it on
// the lock screen. A personal automation (Time of Day) keeps it fresh, and
// can show another layout at each time, or take turns between several.

/// How the picture is laid out.
enum LockLayout: String, AppEnum {
    case monthLists, weekDay, yearWeeks, dayLists
    case classDay, tripDay, studyLists, countdownsEvents
    case custom, rotate

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Layout"
    static let caseDisplayRepresentations: [LockLayout: DisplayRepresentation] = [
        .monthLists: "Month and to-do lists",
        .weekDay: "Week and today",
        .yearWeeks: "Year and five weeks",
        .dayLists: "Today and to-do lists",
        .classDay: "Next class and today",
        .tripDay: "Trip countdown and today's plan",
        .studyLists: "Study week and to-do lists",
        .countdownsEvents: "Countdowns and upcoming events",
        .custom: "Build your own",
        .rotate: "A different one each time",
    ]

    /// The turns when none are picked: the first four, as before the others
    /// came, so an automation set up then keeps showing the same ones.
    static let drawn: [LockLayout] = [.monthLists, .weekDay, .yearWeeks, .dayLists]
    /// Every ready-made layout.
    static let ready: [LockLayout] = drawn + [.classDay, .tripDay, .studyLists, .countdownsEvents]

    /// Whether the layout has something of its own to show, for taking
    /// turns: the trip layout needs a trip that is not over, the class one
    /// classes.
    func fits(_ snapshot: Snapshot?, now: Date) -> Bool {
        guard let snapshot, snapshot.signedIn else { return true }
        switch self {
        case .classDay: return !(snapshot.classes ?? []).isEmpty
        case .tripDay:
            guard let trip = snapshot.trip else { return false }
            if case .after = trip.phase(now) { return false }
            return true
        default: return true
        }
    }
}

/// The panels' colours.
enum LockPanels: String, AppEnum {
    case phone, dark, light

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Panels"
    static let caseDisplayRepresentations: [LockPanels: DisplayRepresentation] = [
        .phone: "Match the phone",
        .dark: "Dark",
        .light: "Light",
    ]
}

/// A to-do list on the picture, or none.
enum LockList: String, AppEnum {
    case none, today, tomorrow, week, month, year, upcoming

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "List"
    static let caseDisplayRepresentations: [LockList: DisplayRepresentation] = [
        .none: "None",
        .today: "Today",
        .tomorrow: "Tomorrow",
        .week: "This week",
        .month: "This month",
        .year: "This year",
        .upcoming: "Upcoming",
    ]

    var kind: ListKind? { ListKind(rawValue: rawValue) }
}

/// Build your own: the calendar piece.
enum LockTop: String, AppEnum {
    case month, fiveWeeks, week, year, today, none

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Top piece"
    static let caseDisplayRepresentations: [LockTop: DisplayRepresentation] = [
        .month: "Month and up next",
        .fiveWeeks: "Five weeks",
        .week: "Week",
        .year: "Year",
        .today: "Today",
        .none: "None",
    ]
}

/// Build your own: one more piece.
enum LockPiece: String, AppEnum {
    case none, nextClass, countdowns, tripCountdown, topikCountdown, deadline, events, studyWeek, tripToday

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Extra piece"
    static let caseDisplayRepresentations: [LockPiece: DisplayRepresentation] = [
        .none: "None",
        .nextClass: "Next class",
        .countdowns: "Countdowns",
        .tripCountdown: "Trip countdown",
        .topikCountdown: "TOPIK countdown",
        .deadline: "Next deadline",
        .events: "Upcoming events",
        .studyWeek: "Study time this week",
        .tripToday: "Today's trip plan",
    ]
}

/// Build your own: the order of the pieces, from the top.
enum LockOrder: String, AppEnum {
    case topListsExtra, topExtraLists, extraTopLists, listsTopExtra

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Order"
    static let caseDisplayRepresentations: [LockOrder: DisplayRepresentation] = [
        .topListsExtra: "Top piece, lists, extra",
        .topExtraLists: "Top piece, extra, lists",
        .extraTopLists: "Extra, top piece, lists",
        .listsTopExtra: "Lists, top piece, extra",
    ]
}

/// How much of the photo shows through the panels.
enum LockSeeThrough: String, AppEnum {
    case solid, little, half, lot

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "See-through"
    static let caseDisplayRepresentations: [LockSeeThrough: DisplayRepresentation] = [
        .solid: "Solid",
        .little: "A little",
        .half: "Half",
        .lot: "A lot",
    ]

    var opacity: Double {
        switch self {
        case .solid: 1
        case .little: 0.9
        case .half: 0.72
        case .lot: 0.5
        }
    }
}

enum LockTextSize: String, AppEnum {
    case normal, large

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Text size"
    static let caseDisplayRepresentations: [LockTextSize: DisplayRepresentation] = [
        .normal: "Normal",
        .large: "Large",
    ]

    /// Large draws everything a seventh bigger (so a little less fits).
    var scale: CGFloat { self == .large ? 1.15 : 1 }
}

/// The colour in the site's green's place: today, the tags, the bars and
/// the countdowns. The site's own colours: --on, --edit, the study
/// categories' blue and purple, --seal, and a grey.
enum LockAccent: String, AppEnum {
    case green, gold, blue, purple, red, grey

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Accent color"
    static let caseDisplayRepresentations: [LockAccent: DisplayRepresentation] = [
        .green: "Green",
        .gold: "Gold",
        .blue: "Blue",
        .purple: "Purple",
        .red: "Red",
        .grey: "Grey",
    ]

    var colors: Palette.Accent? {
        switch self {
        case .green: nil
        case .gold: .init(light: 0xA8790A, dark: 0xE0B34D, softLight: 0xEDE3CC, softDark: 0x403825)
        case .blue: .init(light: 0x56789B, dark: 0x93AECB, softLight: 0xDAE1E8, softDark: 0x31373E)
        case .purple: .init(light: 0x86649B, dark: 0xB79ACB, softLight: 0xE3DDE8, softDark: 0x38333E)
        case .red: .init(light: 0xB33B34, dark: 0xE8827A, softLight: 0xEDD5D3, softDark: 0x422E2E)
        case .grey: .init(light: 0x5F6166, dark: 0xB5B7BC, softLight: 0xDFDFE2, softDark: 0x333438)
        }
    }
}

/// Where the panels sit between the clock and the buttons at the bottom.
enum LockPosition: String, AppEnum {
    case fill, high, middle, low

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Position"
    static let caseDisplayRepresentations: [LockPosition: DisplayRepresentation] = [
        .fill: "Fill the space",
        .high: "High",
        .middle: "Middle",
        .low: "Low",
    ]
}

struct MakeLockScreenPicture: AppIntent {
    static let title: LocalizedStringResource = "Make Lock Screen Picture"
    static let description = IntentDescription(
        "Draws your calendar and to-dos as a picture the size of this phone's screen. Hand it to Set Wallpaper Photo to put it on the lock screen."
    )
    static let openAppWhenRun = false

    @Parameter(title: "Layout", default: .monthLists)
    var layout: LockLayout

    @Parameter(title: "Layouts to take turns")
    var rotation: [LockLayout]?

    @Parameter(title: "Photo", supportedContentTypes: [.image])
    var photo: IntentFile?

    @Parameter(title: "Panels", default: .phone)
    var panels: LockPanels

    @Parameter(title: "Room for lock screen widgets", default: true)
    var widgetRow: Bool

    @Parameter(title: "First list", default: .today)
    var firstList: LockList

    @Parameter(title: "Second list", default: .week)
    var secondList: LockList

    @Parameter(title: "Top piece", default: .week)
    var top: LockTop

    @Parameter(title: "Extra piece", default: .countdowns)
    var extra: LockPiece

    @Parameter(title: "Order", default: .topListsExtra)
    var order: LockOrder

    @Parameter(title: "See-through", default: .little)
    var seeThrough: LockSeeThrough

    @Parameter(title: "Text size", default: .normal)
    var textSize: LockTextSize

    @Parameter(title: "Accent color", default: .green)
    var accent: LockAccent

    @Parameter(title: "Position", default: .fill)
    var position: LockPosition

    // What cannot change the picture is not shown: the turns only for "A
    // different one each time", the lists only for a layout that has them,
    // the pieces only for Build your own (and the turns, which may hold it).
    static var parameterSummary: some ParameterSummary {
        Switch(\.$layout) {
            Case(.weekDay) {
                Summary("Make a lock screen picture of \(\.$layout)") {
                    \.$photo
                    \.$panels
                    \.$widgetRow
                    \.$seeThrough
                    \.$textSize
                    \.$accent
                    \.$position
                }
            }
            Case(.yearWeeks) {
                Summary("Make a lock screen picture of \(\.$layout)") {
                    \.$photo
                    \.$panels
                    \.$widgetRow
                    \.$seeThrough
                    \.$textSize
                    \.$accent
                    \.$position
                }
            }
            Case(.classDay) {
                Summary("Make a lock screen picture of \(\.$layout)") {
                    \.$photo
                    \.$panels
                    \.$widgetRow
                    \.$seeThrough
                    \.$textSize
                    \.$accent
                    \.$position
                }
            }
            Case(.tripDay) {
                Summary("Make a lock screen picture of \(\.$layout)") {
                    \.$photo
                    \.$panels
                    \.$widgetRow
                    \.$seeThrough
                    \.$textSize
                    \.$accent
                    \.$position
                }
            }
            Case(.countdownsEvents) {
                Summary("Make a lock screen picture of \(\.$layout)") {
                    \.$photo
                    \.$panels
                    \.$widgetRow
                    \.$seeThrough
                    \.$textSize
                    \.$accent
                    \.$position
                }
            }
            Case(.custom) {
                Summary("Make a lock screen picture of \(\.$layout)") {
                    \.$top
                    \.$firstList
                    \.$secondList
                    \.$extra
                    \.$order
                    \.$photo
                    \.$panels
                    \.$widgetRow
                    \.$seeThrough
                    \.$textSize
                    \.$accent
                    \.$position
                }
            }
            Case(.rotate) {
                Summary("Make a lock screen picture of \(\.$layout)") {
                    \.$rotation
                    \.$photo
                    \.$panels
                    \.$widgetRow
                    \.$firstList
                    \.$secondList
                    \.$top
                    \.$extra
                    \.$order
                    \.$seeThrough
                    \.$textSize
                    \.$accent
                    \.$position
                }
            }
            DefaultCase {
                Summary("Make a lock screen picture of \(\.$layout)") {
                    \.$photo
                    \.$panels
                    \.$widgetRow
                    \.$firstList
                    \.$secondList
                    \.$seeThrough
                    \.$textSize
                    \.$accent
                    \.$position
                }
            }
        }
    }

    init() {}

    /// On the main thread: SwiftUI draws the picture there. The photo is
    /// the one handed in, else the one chosen in the app (`LockPhoto`), else
    /// none. A photo that cannot be read leaves the picture without one
    /// rather than failing the automation.
    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        let now = Date()
        let snapshot = SharedStore.load()
        let drawn = layout == .rotate ? LockTurns.next(from: rotation, snapshot: snapshot, now: now) : layout
        let scheme: ColorScheme
        switch panels {
        case .dark: scheme = .dark
        case .light: scheme = .light
        case .phone: scheme = UIScreen.main.traitCollection.userInterfaceStyle == .dark ? .dark : .light
        }
        let design = LockDesign(layout: drawn, lists: [firstList.kind, secondList.kind].compactMap { $0 },
                                top: top, extra: extra, order: order, seeThrough: seeThrough,
                                textSize: textSize, accent: accent, position: position)
        let background = LockPicture.background(from: photo)
        guard let jpeg = LockPicture.jpeg(design: design, snapshot: snapshot, photo: background,
                                          scheme: scheme, widgetRow: widgetRow, now: now) else {
            throw LockPictureError.notDrawn
        }
        return .result(value: IntentFile(data: jpeg, filename: "lock-screen.jpg", type: .jpeg))
    }
}

enum LockPictureError: Error, CustomLocalizedStringResourceConvertible {
    case notDrawn

    var localizedStringResource: LocalizedStringResource {
        "The picture could not be drawn."
    }
}

/// "A different one each time": the layouts in turn, remembered between
/// runs, so each run of the automation shows the next. A layout with
/// nothing of its own to show (the trip one between trips) passes its turn
/// to the next.
enum LockTurns {
    private static let key = "lockPicture.nextTurn"

    static func next(from chosen: [LockLayout]?, snapshot: Snapshot?, now: Date) -> LockLayout {
        var turns = (chosen ?? []).filter { $0 != .rotate }
        if turns.isEmpty { turns = LockLayout.drawn }
        let start = UserDefaults.standard.integer(forKey: key) % turns.count
        for step in 0..<turns.count {
            let index = (start + step) % turns.count
            if turns[index].fits(snapshot, now: now) {
                UserDefaults.standard.set(index + 1, forKey: key)
                return turns[index]
            }
        }
        UserDefaults.standard.set(start + 1, forKey: key)
        return turns[start]
    }
}

/// Everything the picture is drawn from but the data and the photo.
struct LockDesign {
    var layout: LockLayout
    var lists: [ListKind]
    var top: LockTop = .week
    var extra: LockPiece = .countdowns
    var order: LockOrder = .topListsExtra
    var seeThrough: LockSeeThrough = .little
    var textSize: LockTextSize = .normal
    var accent: LockAccent = .green
    var position: LockPosition = .fill

    /// The pieces from the top, for the layouts drawn from pieces; empty
    /// for the first four, which keep their own drawing.
    var parts: [LockPart] {
        let lists: [LockPart] = self.lists.isEmpty ? [] : [.lists]
        switch layout {
        case .classDay: return [.piece(.nextClass), .top(.today)]
        case .tripDay: return [.piece(.tripCountdown), .piece(.tripToday)]
        case .studyLists: return [.piece(.studyWeek)] + (lists.isEmpty ? [.top(.today)] : lists)
        case .countdownsEvents: return [.piece(.countdowns), .piece(.events)]
        case .custom:
            let top: [LockPart] = self.top == .none ? [] : [.top(self.top)]
            let extra: [LockPart] = self.extra == .none ? [] : [.piece(self.extra)]
            let parts: [LockPart]
            switch order {
            case .topListsExtra: parts = top + lists + extra
            case .topExtraLists: parts = top + extra + lists
            case .extraTopLists: parts = extra + top + lists
            case .listsTopExtra: parts = lists + top + extra
            }
            // Nothing picked at all: the month, rather than an empty picture.
            return parts.isEmpty ? [.top(.month)] : parts
        default: return []
        }
    }
}

/// One panel of a layout drawn from pieces.
enum LockPart: Hashable {
    case top(LockTop)
    case lists
    case piece(LockPiece)

    /// Its height: a set one, or a share of what is left, never below
    /// `least` (what it needs to show anything whole) and up to `cap` while
    /// another piece can take the rest.
    var size: (fixed: CGFloat?, least: CGFloat, cap: CGFloat?) {
        switch self {
        case .top(.month): (nil, 172, 172)
        case .top(.week): (nil, 112, 150)
        case .top(.year): (112, 0, nil)
        case .top(.fiveWeeks): (nil, 200, nil)
        case .top: (nil, 112, nil)
        case .lists: (nil, 96, nil)
        case .piece(.nextClass): (96, 0, nil)
        case .piece(.countdowns), .piece(.tripCountdown), .piece(.topikCountdown), .piece(.deadline): (104, 0, nil)
        case .piece(.studyWeek): (136, 0, nil)
        case .piece: (nil, 104, nil)
        }
    }

    /// The least room the pieces need together, 10 between panels.
    static func least(_ parts: [LockPart]) -> CGFloat {
        parts.reduce(0) { $0 + ($1.size.fixed ?? $1.size.least) } + 10 * CGFloat(max(0, parts.count - 1))
    }

    /// The panels' heights in `total` (10 between panels). Set heights and
    /// each piece's least come first (all made smaller together when they
    /// do not fit), then what is left goes to the others in equal shares,
    /// each up to its cap; when only capped ones are left, past the cap.
    /// With only set heights the panels end before `total`.
    static func heights(_ parts: [LockPart], in total: CGFloat) -> [CGFloat] {
        let room = total - 10 * CGFloat(max(0, parts.count - 1))
        let need = least(parts) - 10 * CGFloat(max(0, parts.count - 1))
        let scale = need > room && need > 0 ? room / need : 1
        var out = parts.map { (($0.size.fixed ?? $0.size.least) * scale).rounded(.down) }
        let flex = parts.indices.filter { parts[$0].size.fixed == nil }
        var left = room - out.reduce(0, +)
        while left >= 1 {
            let below = flex.filter { out[$0] < (parts[$0].size.cap ?? .infinity) }
            let pastCap = !below.contains { parts[$0].size.cap == nil }
            let open = pastCap ? flex : below
            if open.isEmpty { break }
            let share = (left / CGFloat(open.count)).rounded(.down)
            if share < 1 {
                out[open[0]] += left
                break
            }
            for index in open {
                let add = pastCap ? share : min(share, (parts[index].size.cap ?? .infinity) - out[index])
                out[index] += add
                left -= add
            }
        }
        return out
    }
}

// MARK: - The picture

/// Set while one picture is drawn: the panels' see-through amount.
private enum LockDrawing {
    static var panelOpacity: Double = 0.9
}

/// The whole screen: the photo (or the site's own soft green), and the
/// panels in the part of the lock screen nothing else covers, between the
/// clock (and the widget row under it, when room is left for it) and the
/// torch and camera buttons; all of it, or about two thirds of it high, in
/// the middle or low.
struct LockPicture: View {
    let design: LockDesign
    let snapshot: Snapshot?
    let now: Date
    let photo: UIImage?
    let widgetRow: Bool

    var body: some View {
        GeometryReader { geo in
            let top = (geo.size.height * (widgetRow ? 0.405 : 0.31)).rounded()
            let bottom = (geo.size.height * 0.845).rounded()
            let area = bottom - top
            let k = design.textSize.scale
            // High, middle or low: about three quarters of the space, never
            // less than the pieces need to show whole.
            let least = design.parts.isEmpty ? 330 : LockPart.least(design.parts)
            let block = design.position == .fill ? area : min(area, max((area * 0.72).rounded(), least * k))
            // Drawn at 1/k of the size and scaled up: large text, less in it.
            let width = geo.size.width / k
            let parts = design.parts
            let heights = LockPart.heights(parts, in: block / k)
            let inner = parts.isEmpty ? block / k
                : min(block / k, heights.reduce(0, +) + 10 * CGFloat(max(0, parts.count - 1)))
            let used = inner * k
            let shift: CGFloat = {
                switch design.position {
                case .fill, .high: 0
                case .middle: ((area - used) / 2).rounded()
                case .low: area - used
                }
            }()
            ZStack(alignment: .topLeading) {
                ground(geo.size)
                VStack(spacing: 10) {
                    if parts.isEmpty {
                        panels(height: inner, width: width)
                    } else {
                        ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                            Panel(height: heights[index]) {
                                piece(part, height: heights[index] - 26, width: width)
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .frame(width: width, height: inner, alignment: .top)
                .scaleEffect(k, anchor: .topLeading)
                .frame(width: geo.size.width, height: used, alignment: .topLeading)
                .offset(y: top + shift)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
    }

    @ViewBuilder private func ground(_ size: CGSize) -> some View {
        if let photo {
            Image(uiImage: photo)
                .resizable()
                .scaledToFill()
                .frame(width: size.width, height: size.height)
                .clipped()
        } else {
            LinearGradient(colors: [Palette.onSoft, Palette.paper], startPoint: .top, endPoint: .bottom)
                .frame(width: size.width, height: size.height)
        }
    }

    /// Two panels with two columns each split at the same place: half of
    /// what is left inside the panel (16 a side outside it, 13 inside)
    /// after the 1 point line and the 12 on each side of it.
    private func column(_ width: CGFloat) -> CGFloat {
        ((width - 2 * 16 - 2 * 13 - 25) / 2).rounded(.down)
    }

    /// One piece inside its panel, `height` being the room inside it.
    @ViewBuilder private func piece(_ part: LockPart, height: CGFloat, width: CGFloat) -> some View {
        let entry = DayEntry(date: now, snapshot: snapshot)
        let today = DayKey.of(now)
        switch part {
        case .top(.month):
            MonthAndNext(snapshot: snapshot, now: now, height: height, column: column(width))
        case .top(.fiveWeeks):
            MonthView(entry: entry)
        case .top(.week):
            Gate(snapshot: snapshot) { snapshot in
                WeekStrip(snapshot: snapshot, today: today, height: height)
            }
        case .top(.year):
            YearView(entry: entry, size: .systemMedium)
        case .top:
            DayView(entry: entry, size: .systemLarge)
        case .lists:
            ListPair(snapshot: snapshot, lists: design.lists, today: today, height: height, column: column(width))
        case .piece(.nextClass):
            NextClassPiece(snapshot: snapshot, now: now)
        case .piece(.events):
            EventsPiece(snapshot: snapshot, now: now, height: height)
        case .piece(.studyWeek):
            StudyWeekPiece(snapshot: snapshot, now: now)
        case .piece(.tripToday):
            TripPlanPiece(snapshot: snapshot, now: now, height: height)
        case .piece(let kind):
            CountdownPiece(snapshot: snapshot, now: now, kind: kind)
        }
    }

    @ViewBuilder private func panels(height: CGFloat, width: CGFloat) -> some View {
        let entry = DayEntry(date: now, snapshot: snapshot)
        let today = DayKey.of(now)
        let room = height - 10
        let lists = design.lists
        let column = column(width)
        switch design.layout {
        case .weekDay:
            let first = min(150, (room * 0.38).rounded())
            Panel(height: first) {
                Gate(snapshot: snapshot) { snapshot in
                    WeekStrip(snapshot: snapshot, today: today, height: first - 26)
                }
            }
            Panel(height: room - first) {
                DayView(entry: entry, size: .systemLarge)
            }
        case .yearWeeks:
            let first = min(112, (room * 0.3).rounded())
            Panel(height: first) {
                YearView(entry: entry, size: .systemMedium)
            }
            Panel(height: room - first) {
                MonthView(entry: entry)
            }
        case .dayLists:
            if lists.isEmpty {
                Panel(height: height) {
                    DayView(entry: entry, size: .systemLarge)
                }
            } else {
                let first = (room * 0.5).rounded()
                Panel(height: first) {
                    DayView(entry: entry, size: .systemLarge)
                }
                Panel(height: room - first) {
                    ListPair(snapshot: snapshot, lists: lists, today: today, height: room - first - 26, column: column)
                }
            }
        default:
            if lists.isEmpty {
                Panel(height: height) {
                    MonthAndNext(snapshot: snapshot, now: now, height: height - 26, column: column)
                }
            } else {
                let first = min(172, max((room * 0.46).rounded(), room - 96))
                Panel(height: first) {
                    MonthAndNext(snapshot: snapshot, now: now, height: first - 26, column: column)
                }
                Panel(height: room - first) {
                    ListPair(snapshot: snapshot, lists: lists, today: today, height: room - first - 26, column: column)
                }
            }
        }
    }

    /// The screen in points (portrait) and its scale.
    @MainActor
    static var screen: (size: CGSize, scale: CGFloat) {
        let screen = UIScreen.main
        return (CGSize(width: min(screen.bounds.width, screen.bounds.height),
                       height: max(screen.bounds.width, screen.bounds.height)), screen.scale)
    }

    /// The photo for an automation run, read small: the one handed in (from
    /// its file when Shortcuts gives one, so the whole photo never sits in
    /// memory), else the one chosen in the app.
    @MainActor
    static func background(from file: IntentFile?) -> CGImage? {
        let (size, scale) = screen
        let pixels = CGSize(width: size.width * scale, height: size.height * scale)
        if let file {
            if let url = file.fileURL {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                if let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
                   let image = image(from: source, covering: pixels) {
                    return image
                }
            }
            if let source = CGImageSourceCreateWithData(file.data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
               let image = image(from: source, covering: pixels) {
                return image
            }
        }
        return LockPhoto.image(covering: pixels)
    }

    /// The picture as a JPEG at this phone's screen size and scale. A JPEG,
    /// not a PNG: a PNG of a photo at a phone's full resolution is around
    /// 10 MB to hand back to Shortcuts, the JPEG about a tenth of that.
    @MainActor
    static func jpeg(design: LockDesign, snapshot: Snapshot?, photo: CGImage?, scheme: ColorScheme,
                     widgetRow: Bool, now: Date = Date()) -> Data? {
        let (size, scale) = screen
        var design = design
        design.lists = design.lists.reduce(into: [ListKind]()) { if !$0.contains($1) { $0.append($1) } }
        // The accent and the see-through amount hold only while this one is drawn.
        Palette.accent = design.accent.colors
        LockDrawing.panelOpacity = design.seeThrough.opacity
        defer {
            Palette.accent = nil
            LockDrawing.panelOpacity = LockSeeThrough.little.opacity
        }
        let picture = LockPicture(
            design: design,
            snapshot: snapshot,
            now: now,
            photo: photo.map { UIImage(cgImage: $0) },
            widgetRow: widgetRow
        )
        .frame(width: size.width, height: size.height)
        .environment(\.colorScheme, scheme)
        let renderer = ImageRenderer(content: picture)
        renderer.scale = scale
        renderer.proposedSize = ProposedViewSize(size)
        renderer.isOpaque = true
        // The first picture a newly started app draws can come back empty
        // (seen on the simulator: the first of the samples was missing), and
        // a Shortcuts run is exactly that first picture. Each read of
        // `cgImage` draws again.
        for _ in 0..<3 {
            if let image = renderer.cgImage, let data = jpegData(image) { return data }
        }
        return nil
    }

    nonisolated static func jpegData(_ image: CGImage, quality: CGFloat = 0.9) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    #if DEBUG
    /// `-TRDrawLockPictures YES` at launch writes every layout, dark and
    /// light, drawn from the widgets' sample day, into the app's
    /// Documents/LockPictures, for looking at them without Shortcuts: the
    /// ready-made ones, some Build your own mixes, and the look options on a
    /// made-up photo. With a Documents/lock-test-photo.jpg it also runs the
    /// Shortcuts action itself with that photo handed in, then keeps it as
    /// the app's chosen photo and runs it again with none handed in, and
    /// writes the memory used to LockPictures/memory.txt.
    @MainActor
    static func drawSamples() {
        guard UserDefaults.standard.bool(forKey: "TRDrawLockPictures"),
              let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        else { return }
        let folder = documents.appendingPathComponent("LockPictures", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let lists: [ListKind] = [.today, .week]
        var samples: [(String, LockDesign, Bool)] = LockLayout.ready.map {
            ($0.rawValue, LockDesign(layout: $0, lists: lists), false)
        }
        samples += [
            ("custom-week-lists-countdowns", LockDesign(layout: .custom, lists: [.today, .upcoming]), false),
            ("custom-events-lists", LockDesign(layout: .custom, lists: [.today], top: .none, extra: .events,
                                               order: .extraTopLists), false),
            ("custom-year-study", LockDesign(layout: .custom, lists: [], top: .year, extra: .studyWeek,
                                             order: .topExtraLists), false),
            ("custom-lists-today-class", LockDesign(layout: .custom, lists: [.week], top: .today, extra: .nextClass,
                                                    order: .listsTopExtra), false),
            ("custom-fiveweeks-trip", LockDesign(layout: .custom, lists: [], top: .fiveWeeks, extra: .tripToday), false),
            ("custom-month-topik", LockDesign(layout: .custom, lists: [.today], top: .month, extra: .topikCountdown,
                                              order: .extraTopLists), false),
            ("custom-deadline", LockDesign(layout: .custom, lists: [], top: .none, extra: .deadline), false),
            ("look-photo-default", LockDesign(layout: .custom, lists: [.today, .week]), true),
            ("look-half-gold-low", LockDesign(layout: .monthLists, lists: lists, seeThrough: .half, accent: .gold,
                                              position: .low), true),
            ("look-lot-blue-high-large", LockDesign(layout: .weekDay, lists: lists, seeThrough: .lot,
                                                    textSize: .large, accent: .blue, position: .high), true),
            ("look-solid-purple-middle", LockDesign(layout: .custom, lists: [.today], top: .month, extra: .countdowns,
                                                    seeThrough: .solid, accent: .purple, position: .middle), true),
            ("look-red-large", LockDesign(layout: .dayLists, lists: lists, textSize: .large, accent: .red), true),
            ("look-grey-half-low", LockDesign(layout: .countdownsEvents, lists: lists, seeThrough: .half,
                                              accent: .grey, position: .low), true),
            ("look-large-classday", LockDesign(layout: .classDay, lists: lists, textSize: .large, accent: .gold), true),
        ]
        let made = samplePhoto()
        for (name, design, withPhoto) in samples {
            for (theme, scheme) in [("dark", ColorScheme.dark), ("light", ColorScheme.light)] {
                if let jpeg = jpeg(design: design, snapshot: .sample, photo: withPhoto ? made : nil, scheme: scheme,
                                   widgetRow: true) {
                    try? jpeg.write(to: folder.appendingPathComponent("\(name)-\(theme).jpg"))
                }
            }
        }
        // Taking turns skips the trip layout when there is no trip.
        var noTrip = Snapshot.sample
        noTrip.trip = nil
        UserDefaults.standard.set(0, forKey: "lockPicture.nextTurn")
        let turns = (0..<3).map { _ in LockTurns.next(from: [.tripDay, .classDay], snapshot: noTrip, now: Date()).rawValue }
        try? (turns.joined(separator: " ") + "\n").write(to: folder.appendingPathComponent("turns.txt"),
                                                         atomically: true, encoding: .utf8)
        UserDefaults.standard.removeObject(forKey: "lockPicture.nextTurn")
        let test = documents.appendingPathComponent("lock-test-photo.jpg")
        guard FileManager.default.fileExists(atPath: test.path) else { return }
        Task { @MainActor in
            var log = "start \(footprintMB()) MB\n"
            var intent = MakeLockScreenPicture()
            intent.layout = .monthLists
            intent.rotation = nil
            intent.panels = .dark
            intent.widgetRow = true
            intent.firstList = .today
            intent.secondList = .week
            intent.top = .week
            intent.extra = .countdowns
            intent.order = .topListsExtra
            intent.seeThrough = .little
            intent.textSize = .normal
            intent.accent = .green
            intent.position = .fill
            intent.photo = IntentFile(fileURL: test, filename: "lock-test-photo.jpg", type: .jpeg)
            if let picture = try? await intent.perform().value?.data {
                try? picture.write(to: folder.appendingPathComponent("action-handed-photo.jpg"))
                log += "handed in: \(picture.count / 1024) KB, now \(footprintMB()) MB, peak \(peakMB()) MB\n"
            } else {
                log += "handed in: FAILED\n"
            }
            let saved = await LockPhoto.save(from: test)
            log += "kept as the app's photo: \(saved), \(LockPhoto.exists), \(LockPhoto.storedKB()) KB\n"
            intent.photo = nil
            intent.panels = .light
            intent.layout = .custom
            intent.textSize = .large
            intent.accent = .gold
            intent.seeThrough = .half
            intent.position = .low
            if let picture = try? await intent.perform().value?.data {
                try? picture.write(to: folder.appendingPathComponent("action-kept-photo.jpg"))
                log += "kept photo, custom: \(picture.count / 1024) KB, now \(footprintMB()) MB, peak \(peakMB()) MB\n"
            } else {
                log += "kept photo: FAILED\n"
            }
            LockPhoto.clear()
            log += "cleared: \(!LockPhoto.exists)\n"
            try? log.write(to: folder.appendingPathComponent("memory.txt"), atomically: true, encoding: .utf8)
        }
    }

    /// A made-up photo for the samples: a sky, a sun and hills.
    @MainActor
    private static func samplePhoto() -> CGImage? {
        let (size, scale) = screen
        let view = ZStack {
            LinearGradient(colors: [Color(hex: 0x24456F), Color(hex: 0xD9895B), Color(hex: 0xF2C98B)],
                           startPoint: .top, endPoint: .bottom)
            Circle().fill(Color(hex: 0xFFE3A3)).frame(width: 150).offset(x: 90, y: 40)
            Ellipse().fill(Color(hex: 0x3F5E4A)).frame(width: size.width * 1.6, height: 420).offset(x: -80, y: size.height * 0.42)
            Ellipse().fill(Color(hex: 0x2C4436)).frame(width: size.width * 1.4, height: 380).offset(x: 140, y: size.height * 0.5)
            ForEach(0..<6, id: \.self) { index in
                Rectangle().fill(Color.white.opacity(0.18)).frame(width: 18, height: size.height)
                    .offset(x: CGFloat(index) * 70 - size.width / 2 + 30)
            }
        }
        .frame(width: size.width, height: size.height)
        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        renderer.proposedSize = ProposedViewSize(size)
        return renderer.cgImage
    }

    private static func vmInfo() -> task_vm_info_data_t? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info : nil
    }

    static func footprintMB() -> UInt64 { (vmInfo()?.phys_footprint ?? 0) / 1_048_576 }
    static func peakMB() -> Int64 { (vmInfo()?.ledger_phys_footprint_peak ?? 0) / 1_048_576 }
    #endif

    /// Reads a photo at no more pixels than it takes to fill `pixels` (a
    /// phone photo of 24 or 48 MP read whole is 100 to 200 MB). The size is
    /// read from the file's header, and ImageIO decodes straight to the
    /// smaller size.
    nonisolated static func image(from source: CGImageSource, covering pixels: CGSize) -> CGImage? {
        guard CGImageSourceGetCount(source) > 0 else { return nil }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        var width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue ?? 0
        var height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue ?? 0
        if let turn = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue, turn >= 5 {
            swap(&width, &height)
        }
        var longest = max(pixels.width, pixels.height)
        if width > 0, height > 0 {
            let fill = max(pixels.width / width, pixels.height / height)
            longest = min(max(width, height), (max(width, height) * fill).rounded(.up))
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(min(longest, 4096)),
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

/// A panel: the widgets' card, a little see-through over the photo (as
/// much as the action was told).
private struct Panel<Content: View>: View {
    let height: CGFloat
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .padding(13)
            .frame(maxWidth: .infinity)
            .frame(height: height, alignment: .top)
            .background(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(Palette.paperDim.opacity(LockDrawing.panelOpacity))
            )
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}

/// This month beside what is coming up (the Up next widget's medium face).
private struct MonthAndNext: View {
    let snapshot: Snapshot?
    let now: Date
    let height: CGFloat
    /// Each column's width, the same as the lists' under it.
    let column: CGFloat

    var body: some View {
        Gate(snapshot: snapshot) { snapshot in
            HStack(alignment: .top, spacing: 12) {
                MiniMonth(snapshot: snapshot, now: now)
                    .frame(width: column)
                Rectangle().fill(Palette.line).frame(width: 1)
                UpNextList(snapshot: snapshot, now: now, limit: max(1, Int((height - 22) / 19)))
                    .frame(width: column, alignment: .leading)
            }
        }
    }
}

/// The week's seven days, as the Week widget draws them.
private struct WeekStrip: View {
    let snapshot: Snapshot
    let today: String
    let height: CGFloat

    var body: some View {
        let start = Clock.weekStart(of: today, first: snapshot.weekStart)
        let names = Clock.weekdays(lang: snapshot.lang, first: snapshot.weekStart)
        let chips = max(1, Int((height - 38) / 16))
        HStack(spacing: 3) {
            ForEach(0..<7, id: \.self) { index in
                DayCell(snapshot: snapshot, day: DayKey.add(start, days: index), today: today,
                        weekday: names[index], chips: chips)
            }
        }
        .frame(height: height)
    }
}

/// One or two to-do lists side by side.
private struct ListPair: View {
    let snapshot: Snapshot?
    let lists: [ListKind]
    let today: String
    let height: CGFloat
    /// Each column's width when there are two, the same as the month's
    /// above them; one list takes the whole width.
    let column: CGFloat

    var body: some View {
        Gate(snapshot: snapshot) { snapshot in
            HStack(alignment: .top, spacing: 12) {
                ForEach(Array(lists.prefix(2).enumerated()), id: \.offset) { index, kind in
                    if index > 0 { Rectangle().fill(Palette.line).frame(width: 1) }
                    ListColumn(snapshot: snapshot, kind: kind, today: today, height: height)
                        .frame(width: lists.count > 1 ? column : nil)
                        .frame(maxWidth: lists.count > 1 ? nil : .infinity, alignment: .leading)
                }
            }
            .frame(height: height, alignment: .top)
        }
    }
}

// MARK: - The pieces

/// The class going on now, or else the next one, on one line with its time
/// and room.
private struct NextClassPiece: View {
    let snapshot: Snapshot?
    let now: Date

    var body: some View {
        Gate(snapshot: snapshot) { snapshot in
            let lang = snapshot.lang
            if let slot = snapshot.currentOrNextClass(at: now) {
                let on = slot.isOn(at: now)
                let times = Clock.time(slot.start, lang: lang) + " \u{2013} " + Clock.time(slot.end, lang: lang)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .center, spacing: 6) {
                        Text(L10n.t(on ? "classNow" : "classNext", lang))
                            .font(Typo.text(11, .semibold))
                            .foregroundStyle(on ? Palette.on : Palette.inkSoft)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        WordTag(text: on ? L10n.t("classUntil", lang).replacingOccurrences(of: "{t}", with: Clock.time(slot.end, lang: lang))
                                         : ClassWhen.label(slot, now: now, lang: lang), on: on)
                    }
                    Text(slot.course.t)
                        .font(Typo.heading(15))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text([times, slot.course.r].compactMap { $0 }.joined(separator: " | "))
                        .font(Typo.text(11.5, .medium))
                        .foregroundStyle(Palette.inkSoft)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                EmptyNote(text: ClassWhen.none(snapshot, now: now))
            }
        }
    }
}

/// One countdown: what it is, the days (or a phrase such as "Day 2 of 4"),
/// and its name.
private struct Countdown: Identifiable {
    let id: String
    let label: String
    let days: Int?
    let phrase: String?
    let caption: String
}

/// The trip, the TOPIK test day and the next deadline counted down, side
/// by side; or one of them.
private struct CountdownPiece: View {
    let snapshot: Snapshot?
    let now: Date
    let kind: LockPiece

    var body: some View {
        Gate(snapshot: snapshot) { snapshot in
            let lang = snapshot.lang
            let all = countdowns(snapshot)
            if all.isEmpty {
                EmptyNote(text: L10n.t(emptyKey, lang))
            } else {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(Array(all.enumerated()), id: \.element.id) { index, countdown in
                        if index > 0 { Rectangle().fill(Palette.line).frame(width: 1) }
                        tile(countdown, lang: lang, wide: all.count == 1)
                    }
                }
            }
        }
    }

    private var emptyKey: String {
        switch kind {
        case .tripCountdown: "tripNone"
        case .topikCountdown: "lockTopikNone"
        case .deadline: "nothingNext"
        default: "lockNoCountdown"
        }
    }

    private func tile(_ countdown: Countdown, lang: String, wide: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(countdown.label)
                .font(Typo.text(10.5, .semibold))
                .foregroundStyle(Palette.inkSoft)
                .lineLimit(1)
            Spacer(minLength: 0)
            if let days = countdown.days {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(String(days))
                        .font(Typo.number(wide ? 34 : 28, .bold))
                        .foregroundStyle(Palette.on)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Text(L10n.count("tripDays", days, lang))
                        .font(Typo.text(11.5, .semibold))
                        .foregroundStyle(Palette.on)
                        .lineLimit(1)
                }
            } else if let phrase = countdown.phrase {
                Text(phrase)
                    .font(Typo.text(wide ? 18 : 14, .bold))
                    .foregroundStyle(Palette.on)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
            }
            Spacer(minLength: 0)
            Text(countdown.caption)
                .font(Typo.text(12, .medium))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func countdowns(_ snapshot: Snapshot) -> [Countdown] {
        let lang = snapshot.lang
        let today = DayKey.of(now)
        var out: [Countdown] = []
        if kind == .countdowns || kind == .tripCountdown, let trip = snapshot.trip {
            let label = trip.dest.flatMap { $0.isEmpty ? nil : $0 } ?? L10n.t("lockTrip", lang)
            switch trip.phase(now) {
            case .before(let days):
                out.append(Countdown(id: "trip", label: label, days: days, phrase: nil, caption: trip.t))
            case .during(let day, let total):
                out.append(Countdown(id: "trip", label: label, days: nil,
                                     phrase: tripWhenText(.during(day: day, of: total), lang: lang), caption: trip.t))
            case .after:
                break
            }
        }
        if kind == .countdowns || kind == .topikCountdown, let topik = snapshot.topik, topik.d >= today {
            let days = DayKey.diff(today, topik.d)
            let label = topik.n.map { L10n.t("topikNth", lang).replacingOccurrences(of: "{n}", with: String($0)) } ?? "TOPIK"
            out.append(Countdown(id: "topik", label: label, days: days == 0 ? nil : days,
                                 phrase: days == 0 ? L10n.t("today", lang) : nil, caption: L10n.t("lockTestDay", lang)))
        }
        // The nearest to-do or event with a date after today.
        if kind == .countdowns || kind == .deadline,
           let next = snapshot.upcoming(from: now, limit: 60).first(where: { $0.day > today }) {
            out.append(Countdown(id: "due", label: L10n.t("lockDeadline", lang), days: DayKey.diff(today, next.day),
                                 phrase: nil, caption: next.item.title))
        }
        return out
    }
}

/// The events still to come, under their days, with their times.
private struct EventsPiece: View {
    let snapshot: Snapshot?
    let now: Date
    let height: CGFloat

    private enum Line: Identifiable {
        case day(String)
        case event(Upcoming)

        var id: String {
            switch self {
            case .day(let day): "d" + day
            case .event(let pair): pair.id
            }
        }
    }

    var body: some View {
        Gate(snapshot: snapshot) { snapshot in
            let lang = snapshot.lang
            let events = snapshot.upcoming(from: now, limit: 60).filter { $0.item.kind == .event }
            let (lines, shown) = layout(events, room: height - 26)
            VStack(alignment: .leading, spacing: 0) {
                WidgetHead(title: L10n.t("lockEvents", lang))
                    .padding(.bottom, 4)
                if events.isEmpty {
                    EmptyNote(text: L10n.t("nothingNext", lang))
                } else {
                    ForEach(lines) { line in
                        switch line {
                        case .day(let day):
                            Text(dayTitle(day, lang: lang))
                                .font(Typo.text(10.5, .semibold))
                                .foregroundStyle(Palette.inkSoft)
                                .lineLimit(1)
                                .frame(height: 18, alignment: .bottomLeading)
                        case .event(let pair):
                            AgendaRow(item: pair.item, lang: lang)
                                .frame(height: 21)
                        }
                    }
                    if events.count > shown {
                        MoreLine(count: events.count - shown, lang: lang, size: 10.5)
                            .padding(.leading, timeWidth(lang) + 7)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }

    /// As many days and events as fit, keeping a line for "+3 more".
    private func layout(_ events: [Upcoming], room: CGFloat) -> ([Line], Int) {
        var lines: [Line] = []
        var used: CGFloat = 0
        var shown = 0
        var day = ""
        for (index, pair) in events.enumerated() {
            let head: CGFloat = pair.day == day ? 0 : 18
            let more: CGFloat = index < events.count - 1 ? 16 : 0
            if used + head + 21 + more > room { break }
            if pair.day != day {
                lines.append(.day(pair.day))
                day = pair.day
            }
            lines.append(.event(pair))
            used += head + 21
            shown += 1
        }
        return (lines, shown)
    }

    private func dayTitle(_ day: String, lang: String) -> String {
        let today = DayKey.of(now)
        if day == today { return L10n.t("today", lang) }
        if day == DayKey.add(today, days: 1) { return L10n.t("tomorrow", lang) }
        guard let date = DayKey.date(day) else { return day }
        return Clock.format(date, template: "EEEEdMMM", lang: lang)
    }
}

/// This week's study day by day against the daily goal, and the total.
private struct StudyWeekPiece: View {
    let snapshot: Snapshot?
    let now: Date

    var body: some View {
        Gate(snapshot: snapshot) { snapshot in
            let lang = snapshot.lang
            let today = DayKey.of(now)
            let start = Clock.weekStart(of: today, first: snapshot.weekStart)
            let days = (0..<7).map { DayKey.add(start, days: $0) }
            let hours = days.map { $0 <= today ? snapshot.studied(on: $0) : 0 }
            let total = hours.reduce(0, +)
            let goal = snapshot.goal
            let most = max(goal, hours.max() ?? 0, 0.5)
            let names = Clock.weekdays(lang: lang, first: snapshot.weekStart)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(L10n.t("lockStudyWeek", lang))
                        .font(Typo.heading(13))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(Clock.duration(hours: total, lang: lang))
                        .font(Typo.number(15, .bold))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                    if goal > 0 {
                        Text(L10n.t("goalOf", lang).replacingOccurrences(of: "{g}", with: Clock.duration(hours: goal * 7, lang: lang)))
                            .font(Typo.text(10.5, .medium))
                            .foregroundStyle(Palette.inkSoft)
                            .lineLimit(1)
                    }
                }
                HStack(alignment: .bottom, spacing: 8) {
                    ForEach(0..<7, id: \.self) { index in
                        VStack(spacing: 3) {
                            bar(hours[index], most: most, goal: goal, isToday: days[index] == today)
                            Text(names[index])
                                .font(Typo.text(9.5, days[index] == today ? .bold : .medium))
                                .foregroundStyle(days[index] == today ? Palette.ink : Palette.inkSoft)
                                .lineLimit(1)
                        }
                    }
                }
            }
        }
    }

    /// A day's bar on its track, with the goal as a hairline across it.
    private func bar(_ hours: Double, most: Double, goal: Double, isToday: Bool) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Palette.paper)
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Palette.on.opacity(isToday ? 1 : 0.6))
                    .frame(height: hours > 0 ? max(4, geo.size.height * min(1, hours / most)) : 0)
                if goal > 0 {
                    Rectangle()
                        .fill(Palette.inkSoft.opacity(0.6))
                        .frame(height: 1)
                        .offset(y: -geo.size.height * min(1, goal / most) + 0.5)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// Today's stops on the trip in the plan's order, ticked once visited, with
/// the day's bookings; before the trip, its first day.
private struct TripPlanPiece: View {
    let snapshot: Snapshot?
    let now: Date
    let height: CGFloat

    var body: some View {
        Gate(snapshot: snapshot) { snapshot in
            let lang = snapshot.lang
            if let trip = snapshot.tripWithTicks, trip.phase(now) != .after {
                let phase = trip.phase(now)
                let day: String = {
                    if case .before = phase { return trip.d0 }
                    return trip.today(now)
                }()
                let stops = trip.stops(on: day)
                let books = trip.books(on: day)
                let fit = max(1, Int((height - 26) / 22))
                let count = stops.count + books.count
                let room = count > fit ? fit - 1 : count
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .center, spacing: 6) {
                        Text(trip.t)
                            .font(Typo.heading(14))
                            .foregroundStyle(Palette.ink)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(tripWhenText(phase, lang: lang))
                            .font(Typo.text(11, .semibold))
                            .foregroundStyle(Palette.on)
                            .lineLimit(1)
                    }
                    .frame(height: 22)
                    .padding(.bottom, 4)
                    if count == 0 {
                        EmptyNote(text: L10n.t("tripNothingToday", lang))
                    } else {
                        ForEach(Array(stops.prefix(room).enumerated()), id: \.element.id) { index, stop in
                            HStack(spacing: 8) {
                                StopMark(number: index + 1, visited: stop.v)
                                Text(stop.t)
                                    .font(Typo.text(13, .medium))
                                    .foregroundStyle(stop.v ? Palette.inkSoft : Palette.ink)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                if let time = stop.s {
                                    Text(Clock.time(time, lang: lang))
                                        .font(Typo.number(11, .medium))
                                        .foregroundStyle(Palette.inkSoft)
                                        .lineLimit(1)
                                }
                            }
                            .frame(height: 22)
                        }
                        ForEach(books.prefix(max(0, room - stops.count))) { book in
                            HStack(spacing: 8) {
                                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                                    .fill(Palette.inkSoft)
                                    .frame(width: 3, height: 15)
                                    .frame(width: 20)
                                Text("\(book.l) | \(book.t)")
                                    .font(Typo.text(13, .medium))
                                    .foregroundStyle(Palette.ink)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                if let time = book.s {
                                    Text(Clock.time(time, lang: lang))
                                        .font(Typo.number(11, .medium))
                                        .foregroundStyle(Palette.inkSoft)
                                        .lineLimit(1)
                                }
                            }
                            .frame(height: 22)
                        }
                        if count > room {
                            MoreLine(count: count - room, lang: lang, size: 10.5)
                                .padding(.leading, 28)
                        }
                        Spacer(minLength: 0)
                    }
                }
            } else {
                EmptyNote(text: L10n.t("tripNone", lang))
            }
        }
    }
}

// MARK: - The photo chosen in the app

/// One photo kept for the lock screen picture, chosen in the app from Photos
/// (Shortcuts' own Photo field opens Files). It is read once, made just big
/// enough to fill the screen, and kept as a JPEG in the App Group's folder,
/// so an automation run reads a small file. The picker needs no permission
/// to read the photo library: the person hands over only the one photo.
enum LockPhoto {
    private static var url: URL? {
        let base = SharedStore.group.flatMap {
            FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0)
        } ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        return base?.appendingPathComponent("LockScreen", isDirectory: true)
            .appendingPathComponent("photo.jpg")
    }

    static var exists: Bool {
        guard let url else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    /// The kept photo, read to cover `pixels` (it already is about that size).
    static func image(covering pixels: CGSize) -> CGImage? {
        guard let url, exists,
              let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        return LockPicture.image(from: source, covering: pixels)
    }

    static func clear() {
        guard let url else { return }
        try? FileManager.default.removeItem(at: url)
    }

    #if DEBUG
    static func storedKB() -> Int {
        guard let url, let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize else { return 0 }
        return size / 1024
    }
    #endif

    /// Reads the photo at `source` small and keeps it. Off the main thread:
    /// a 48 MP HEIC takes a moment to decode.
    static func save(from source: URL) async -> Bool {
        let (size, scale) = await MainActor.run { LockPicture.screen }
        guard let target = url else { return false }
        let pixels = CGSize(width: size.width * scale, height: size.height * scale)
        return await Task.detached(priority: .userInitiated) {
            guard let reader = CGImageSourceCreateWithURL(source as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
                  let image = LockPicture.image(from: reader, covering: pixels),
                  let data = LockPicture.jpegData(image, quality: 0.9)
            else { return false }
            do {
                try FileManager.default.createDirectory(at: target.deletingLastPathComponent(),
                                                        withIntermediateDirectories: true)
                // Readable while the phone is locked (after the first unlock),
                // since the automation runs then.
                try data.write(to: target, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                return true
            } catch {
                return false
            }
        }.value
    }

    private static var picking: PhotoPick?

    /// Shows the Photos picker; `done` gets whether a photo was kept.
    @MainActor
    static func pick(_ done: @escaping (Bool) -> Void) {
        var configuration = PHPickerConfiguration()
        configuration.filter = .images
        configuration.selectionLimit = 1
        configuration.preferredAssetRepresentationMode = .current
        let picker = PHPickerViewController(configuration: configuration)
        let delegate = PhotoPick { kept in
            picking = nil
            done(kept)
        }
        picking = delegate
        picker.delegate = delegate
        Presenter.present(picker)
    }
}

/// The picker's answer: the chosen photo's file, read and kept.
private final class PhotoPick: NSObject, PHPickerViewControllerDelegate {
    private let done: (Bool) -> Void

    init(done: @escaping (Bool) -> Void) {
        self.done = done
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard let provider = results.first?.itemProvider,
              provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) else {
            done(false)
            return
        }
        let finish = done
        // The file is only there until this handler returns: read it here.
        provider.loadFileRepresentation(forTypeIdentifier: UTType.image.identifier) { file, _ in
            guard let file else {
                Task { @MainActor in finish(false) }
                return
            }
            let copy = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString)
                .appendingPathExtension(file.pathExtension.isEmpty ? "img" : file.pathExtension)
            let copied = (try? FileManager.default.copyItem(at: file, to: copy)) != nil
            Task { @MainActor in
                let kept = copied ? await LockPhoto.save(from: copy) : false
                try? FileManager.default.removeItem(at: copy)
                finish(kept)
            }
        }
    }
}
