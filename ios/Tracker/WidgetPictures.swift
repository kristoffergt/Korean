import SwiftUI
import WidgetKit

#if DEBUG
/// `-TRDrawWidgets YES` at launch draws the Classes, Jobs and Reading
/// widgets at their home screen sizes, dark and light, in English and
/// Korean, from the widgets' sample day, into Documents/WidgetPictures: for
/// looking at them without adding each one to a home screen.
enum WidgetPictures {
    @MainActor
    static func draw() {
        guard UserDefaults.standard.bool(forKey: "TRDrawWidgets"),
              let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        else { return }
        let folder = documents.appendingPathComponent("WidgetPictures", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // 08:40 today: the first sample class starts at 09:00 ("In 20 min").
        let morning = Calendar.current.date(bySettingHour: 8, minute: 40, second: 0, of: Date()) ?? Date()
        let during = morning.addingTimeInterval(3600)
        let small = CGSize(width: 170, height: 170)
        let medium = CGSize(width: 364, height: 170)
        let large = CGSize(width: 364, height: 382)
        for lang in ["en", "ko"] {
            var s = Snapshot.sample
            s.lang = lang
            let books = s.books ?? Snapshot.Books(l: [], y: 0, q: 0)
            let parts: [(String, CGSize, AnyView)] = [
                ("classes-small", small, AnyView(NextClassView(snapshot: s, now: morning))),
                ("classes-small-now", small, AnyView(NextClassView(snapshot: s, now: during))),
                ("classes-medium", medium, AnyView(ClassDayView(snapshot: s, now: during))),
                ("classes-large", large, AnyView(ClassWeekView(snapshot: s, now: during))),
                ("jobs-small", small, AnyView(ApplicationsView(snapshot: s, family: .systemSmall))),
                ("jobs-medium", medium, AnyView(ApplicationsView(snapshot: s, family: .systemMedium))),
                ("jobs-large", large, AnyView(ApplicationsView(snapshot: s, family: .systemLarge))),
                ("closing-small", small, AnyView(ClosingSoonView(snapshot: s, now: morning, small: true))),
                ("closing-medium", medium, AnyView(ClosingSoonView(snapshot: s, now: morning, small: false))),
                ("reading-small", small, AnyView(BookCard(book: books.l[0], lang: lang))),
                ("reading-medium", medium, AnyView(BookList(books: books, lang: lang))),
            ]
            for (name, size, view) in parts {
                for (tone, scheme) in [("dark", ColorScheme.dark), ("light", ColorScheme.light)] {
                    let card = view
                        .padding(13)
                        .frame(width: size.width, height: size.height)
                        .background(Palette.paperDim)
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .environment(\.colorScheme, scheme)
                    let renderer = ImageRenderer(content: card)
                    renderer.scale = 3
                    for _ in 0..<3 {
                        if let png = renderer.uiImage?.pngData() {
                            try? png.write(to: folder.appendingPathComponent("\(name)-\(lang)-\(tone).png"))
                            break
                        }
                    }
                }
            }
        }
    }
}
#endif
