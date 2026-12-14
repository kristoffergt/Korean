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
    case monthLists, weekDay, yearWeeks, dayLists, rotate

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Layout"
    static let caseDisplayRepresentations: [LockLayout: DisplayRepresentation] = [
        .monthLists: "Month and to-do lists",
        .weekDay: "Week and today",
        .yearWeeks: "Year and five weeks",
        .dayLists: "Today and to-do lists",
        .rotate: "A different one each time",
    ]

    static let drawn: [LockLayout] = [.monthLists, .weekDay, .yearWeeks, .dayLists]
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

    // What cannot change the picture is not shown: the turns only for "A
    // different one each time", the lists only for a layout that has them.
    static var parameterSummary: some ParameterSummary {
        Switch(\.$layout) {
            Case(.weekDay) {
                Summary("Make a lock screen picture of \(\.$layout)") {
                    \.$photo
                    \.$panels
                    \.$widgetRow
                }
            }
            Case(.yearWeeks) {
                Summary("Make a lock screen picture of \(\.$layout)") {
                    \.$photo
                    \.$panels
                    \.$widgetRow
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
                }
            }
            DefaultCase {
                Summary("Make a lock screen picture of \(\.$layout)") {
                    \.$photo
                    \.$panels
                    \.$widgetRow
                    \.$firstList
                    \.$secondList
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
        let drawn = layout == .rotate ? LockTurns.next(from: rotation) : layout
        let scheme: ColorScheme
        switch panels {
        case .dark: scheme = .dark
        case .light: scheme = .light
        case .phone: scheme = UIScreen.main.traitCollection.userInterfaceStyle == .dark ? .dark : .light
        }
        let lists = [firstList.kind, secondList.kind].compactMap { $0 }
        let background = LockPicture.background(from: photo)
        guard let jpeg = LockPicture.jpeg(layout: drawn, snapshot: SharedStore.load(), photo: background,
                                          scheme: scheme, widgetRow: widgetRow, lists: lists) else {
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
/// runs, so each run of the automation shows the next.
enum LockTurns {
    private static let key = "lockPicture.nextTurn"

    static func next(from chosen: [LockLayout]?) -> LockLayout {
        var turns = (chosen ?? []).filter { $0 != .rotate }
        if turns.isEmpty { turns = LockLayout.drawn }
        let index = UserDefaults.standard.integer(forKey: key) % turns.count
        UserDefaults.standard.set(index + 1, forKey: key)
        return turns[index]
    }
}

// MARK: - The picture

/// The whole screen: the photo (or the site's own soft green), and the
/// panels in the part of the lock screen nothing else covers, between the
/// clock (and the widget row under it, when room is left for it) and the
/// torch and camera buttons.
struct LockPicture: View {
    let layout: LockLayout
    let snapshot: Snapshot?
    let now: Date
    let photo: UIImage?
    let widgetRow: Bool
    let lists: [ListKind]

    var body: some View {
        GeometryReader { geo in
            let top = (geo.size.height * (widgetRow ? 0.405 : 0.31)).rounded()
            let bottom = (geo.size.height * 0.845).rounded()
            ZStack(alignment: .topLeading) {
                ground(geo.size)
                VStack(spacing: 10) {
                    panels(height: bottom - top, width: geo.size.width)
                }
                .padding(.horizontal, 16)
                .frame(width: geo.size.width, height: bottom - top)
                .offset(y: top)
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

    @ViewBuilder private func panels(height: CGFloat, width: CGFloat) -> some View {
        let entry = DayEntry(date: now, snapshot: snapshot)
        let today = DayKey.of(now)
        let room = height - 10
        // Two panels with two columns each split at the same place: half of
        // what is left inside the panel (16 a side outside it, 13 inside)
        // after the 1 point line and the 12 on each side of it.
        let column = ((width - 2 * 16 - 2 * 13 - 25) / 2).rounded(.down)
        switch layout {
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
        case .monthLists, .rotate:
            if lists.isEmpty {
                Panel(height: height) {
                    MonthAndNext(snapshot: snapshot, now: now, height: height - 26, column: column)
                }
            } else {
                let first = min(172, (room * 0.46).rounded())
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
    static func jpeg(layout: LockLayout, snapshot: Snapshot?, photo: CGImage?, scheme: ColorScheme,
                     widgetRow: Bool, lists: [ListKind], now: Date = Date()) -> Data? {
        let (size, scale) = screen
        let picture = LockPicture(
            layout: layout,
            snapshot: snapshot,
            now: now,
            photo: photo.map { UIImage(cgImage: $0) },
            widgetRow: widgetRow,
            lists: lists.reduce(into: [ListKind]()) { if !$0.contains($1) { $0.append($1) } }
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
    /// Documents/LockPictures, for looking at them without Shortcuts. With a
    /// Documents/lock-test-photo.jpg it also runs the Shortcuts action itself
    /// with that photo handed in, then keeps it as the app's chosen photo
    /// and runs it again with none handed in, and writes the memory used to
    /// LockPictures/memory.txt.
    @MainActor
    static func drawSamples() {
        guard UserDefaults.standard.bool(forKey: "TRDrawLockPictures"),
              let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        else { return }
        let folder = documents.appendingPathComponent("LockPictures", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for layout in LockLayout.drawn {
            for (name, scheme) in [("dark", ColorScheme.dark), ("light", ColorScheme.light)] {
                if let jpeg = jpeg(layout: layout, snapshot: .sample, photo: nil, scheme: scheme,
                                   widgetRow: true, lists: [.today, .week]) {
                    try? jpeg.write(to: folder.appendingPathComponent("\(layout.rawValue)-\(name).jpg"))
                }
            }
        }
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
            if let picture = try? await intent.perform().value?.data {
                try? picture.write(to: folder.appendingPathComponent("action-kept-photo.jpg"))
                log += "kept photo: \(picture.count / 1024) KB, now \(footprintMB()) MB, peak \(peakMB()) MB\n"
            } else {
                log += "kept photo: FAILED\n"
            }
            LockPhoto.clear()
            log += "cleared: \(!LockPhoto.exists)\n"
            try? log.write(to: folder.appendingPathComponent("memory.txt"), atomically: true, encoding: .utf8)
        }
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

/// A panel: the widgets' card, a little see-through over the photo.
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
                    .fill(Palette.paperDim.opacity(0.9))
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
