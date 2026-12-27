import Foundation

/// A checklist line linked to a to-do (style.todos): ticking either one ticks
/// the other. n is the line's number in the note, d the tick both sides last
/// agreed on. The page compares line, to-do and d and does the ticking
/// (index.html, "Checklist lines linked to to-dos"); Desk only keeps n on its
/// line while the note is edited. The words are never linked.
/// Windows does the same in NoteLinks.cs: change both.
struct TodoLink: Codable, Equatable {
    var t: String, n: Int, d: Int
    init(t: String, n: Int, d: Int) { self.t = t; self.n = n; self.d = d }
    init?(_ x: Any) {
        guard let x = x as? [String: Any], let t = x["t"] as? String, let n = (x["n"] as? NSNumber)?.intValue, n >= 0 else { return nil }
        self.t = t; self.n = n; d = ((x["d"] as? NSNumber)?.intValue ?? 0) != 0 ? 1 : 0
    }
    var dict: [String: Any] { ["t": t, "n": n, "d": d] }
}

/// The links of one open note, following its text.
struct NoteLinks {
    /// A link whose line went, kept while the note is open: Undo, or the line
    /// pasted back, links it again.
    struct Lost { var t: String, words: String, d: Int }
    private(set) var lines: [String]
    private var lost: [Lost] = []

    init(text: String) { lines = Self.split(text) }

    static func split(_ s: String) -> [String] { s.components(separatedBy: "\n") }

    /// 1 ticked, 0 open, nil when it is no checklist line.
    static func tick(_ line: String) -> Int? {
        if line.hasPrefix("[ ]") { return 0 }
        return line.hasPrefix("[x]") || line.hasPrefix("[X]") ? 1 : nil
    }
    private static func words(_ line: String) -> String {
        tick(line) == nil ? line : String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
    }
    private static func sameStart(_ a: String, _ b: String) -> Int { zip(a, b).prefix { $0 == $1 }.count }

    /// The text is `text` now: the links on their lines again.
    mutating func follow(_ text: String, _ links: [TodoLink]) -> [TodoLink] {
        let a = lines, b = Self.split(text)
        lines = b
        guard a != b, !links.isEmpty || !lost.isEmpty else { return links }
        // The lines before and after the change keep their links.
        var p = 0
        while p < a.count, p < b.count, a[p] == b[p] { p += 1 }
        var s = 0
        while s < a.count - p, s < b.count - p, a[a.count - 1 - s] == b[b.count - 1 - s] { s += 1 }
        let endA = a.count - s, endB = b.count - s
        var out: [TodoLink?] = links.map { l in
            var l = l
            if l.n >= a.count { return nil }
            if l.n < p { return l }
            if l.n >= endA { l.n += b.count - a.count; return l }
            return nil
        }
        var used = Set<Int>()
        // In between: the line with the same words (ticked, moved), then the
        // same line reworded, then the first part of a line cut in two.
        let mine = links.indices.filter { links[$0].n >= p && links[$0].n < endA }
        func free(_ j: Int) -> Bool { !used.contains(j) && Self.tick(b[j]) != nil }
        for i in mine {
            let w = Self.words(a[links[i].n]), home = links[i].n
            guard let j = (p..<max(p, endB)).filter({ free($0) && Self.words(b[$0]) == w }).min(by: { abs($0 - home) < abs($1 - home) }) else { continue }
            used.insert(j)
            out[i] = TodoLink(t: links[i].t, n: j, d: links[i].d)
        }
        for i in mine where out[i] == nil {
            let old = Self.words(a[links[i].n])
            var hit: Int?
            if endA == endB {
                let j = links[i].n
                let new = free(j) ? Self.words(b[j]) : ""
                if !new.isEmpty, Self.sameStart(old, new) > 0 || Self.sameStart(String(old.reversed()), String(new.reversed())) > 0 { hit = j }
            } else {
                hit = (p..<max(p, endB)).first { j in
                    let new = free(j) ? Self.words(b[j]) : ""
                    return !new.isEmpty && Self.sameStart(old, new) * 2 >= min(old.count, new.count)
                }
            }
            if let j = hit {
                used.insert(j)
                out[i] = TodoLink(t: links[i].t, n: j, d: links[i].d)
            } else if !old.isEmpty {
                lost.removeAll { $0.t == links[i].t }
                lost.append(Lost(t: links[i].t, words: old, d: links[i].d))
                if lost.count > 100 { lost.removeFirst() }
            }
        }
        var back: [TodoLink] = []
        for l in lost where p < endB {
            guard let j = (p..<endB).first(where: { free($0) && Self.words(b[$0]) == l.words }) else { continue }
            used.insert(j)
            back.append(TodoLink(t: l.t, n: j, d: l.d))
        }
        lost.removeAll { l in back.contains { $0.t == l.t } }
        return out.compactMap { $0 } + back
    }
}
