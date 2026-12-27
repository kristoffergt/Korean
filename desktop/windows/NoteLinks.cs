using System.Text.Json.Nodes;

namespace Desk;

/// A checklist line linked to a to-do (style.todos): ticking either one ticks
/// the other. n is the line's number in the note, d the tick both sides last
/// agreed on. The page compares line, to-do and d and does the ticking
/// (index.html, "Checklist lines linked to to-dos"); Desk only keeps n on its
/// line while the note is edited. The words are never linked.
/// The Mac does the same in NoteLinks.swift: change both.
internal sealed class TodoLink
{
    public string t { get; set; } = "";
    public int n { get; set; }
    public int d { get; set; }

    public TodoLink With(int line, int tick) => new() { t = t, n = line, d = tick };
    public JsonObject Json() => new() { ["t"] = t, ["n"] = n, ["d"] = d };

    public static List<TodoLink>? List(JsonNode? a)
    {
        static int? I(JsonNode? x) => x is JsonValue v ? v.TryGetValue<int>(out var i) ? i : v.TryGetValue<double>(out var f) ? (int)f : null : null;
        if (a is not JsonArray arr) return null;
        var l = new List<TodoLink>();
        foreach (var o in arr.OfType<JsonObject>())
            if (o["t"] is JsonValue tv && tv.TryGetValue<string>(out var t) && I(o["n"]) is int n && n >= 0) l.Add(new TodoLink { t = t, n = n, d = (I(o["d"]) ?? 0) != 0 ? 1 : 0 });
        return l.Count > 0 ? l : null;
    }

    public static string Key(List<TodoLink>? l) => l == null ? "" : string.Join("|", l.Select(x => $"{x.t}:{x.n}:{x.d}"));
}

/// The links of one open note, following its text (\n line ends).
internal sealed class NoteLinks
{
    /// A link whose line went, kept while the note is open: Undo, or the line
    /// pasted back, links it again.
    readonly List<(string t, string words, int d)> lost = new();
    public string[] Lines { get; private set; }

    public NoteLinks(string text) => Lines = text.Split('\n');

    /// 1 ticked, 0 open, null when it is no checklist line.
    public static int? Tick(string line) =>
        line.StartsWith("[ ]", StringComparison.Ordinal) ? 0
        : line.StartsWith("[x]", StringComparison.Ordinal) || line.StartsWith("[X]", StringComparison.Ordinal) ? 1 : null;

    static string Words(string line) => Tick(line) == null ? line : line[3..].Trim();
    static int SameStart(string a, string b) { int i = 0; while (i < a.Length && i < b.Length && a[i] == b[i]) i++; return i; }
    static int SameEnd(string a, string b) { int i = 0; while (i < a.Length && i < b.Length && a[^(i + 1)] == b[^(i + 1)]) i++; return i; }

    /// The text is `text` now: the links on their lines again.
    public List<TodoLink> Follow(string text, List<TodoLink> links)
    {
        string[] a = Lines, b = text.Split('\n');
        Lines = b;
        if (a.SequenceEqual(b) || (links.Count == 0 && lost.Count == 0)) return links;
        // The lines before and after the change keep their links.
        int p = 0, s = 0;
        while (p < a.Length && p < b.Length && a[p] == b[p]) p++;
        while (s < a.Length - p && s < b.Length - p && a[^(s + 1)] == b[^(s + 1)]) s++;
        int endA = a.Length - s, endB = b.Length - s;
        var res = new TodoLink?[links.Count];
        var mine = new List<int>();
        for (var i = 0; i < links.Count; i++)
        {
            var l = links[i];
            if (l.n >= a.Length) continue;
            if (l.n < p) res[i] = l;
            else if (l.n >= endA) res[i] = l.With(l.n + b.Length - a.Length, l.d);
            else mine.Add(i);
        }
        // In between: the line with the same words (ticked, moved), then the
        // same line reworded, then the first part of a line cut in two.
        var used = new HashSet<int>();
        bool Free(int j) => !used.Contains(j) && Tick(b[j]) != null;
        var range = Enumerable.Range(p, Math.Max(0, endB - p)).ToList();
        foreach (var i in mine)
        {
            var w = Words(a[links[i].n]);
            var home = links[i].n;
            var hits = range.Where(j => Free(j) && Words(b[j]) == w).OrderBy(j => Math.Abs(j - home)).ToList();
            if (hits.Count == 0) continue;
            used.Add(hits[0]);
            res[i] = links[i].With(hits[0], links[i].d);
        }
        foreach (var i in mine.Where(i => res[i] == null))
        {
            var old = Words(a[links[i].n]);
            var hit = -1;
            if (endA == endB)
            {
                var j = links[i].n;
                var now = Free(j) ? Words(b[j]) : "";
                if (now.Length > 0 && (SameStart(old, now) > 0 || SameEnd(old, now) > 0)) hit = j;
            }
            else
            {
                foreach (var j in range)
                {
                    var now = Free(j) ? Words(b[j]) : "";
                    if (now.Length > 0 && SameStart(old, now) * 2 >= Math.Min(old.Length, now.Length)) { hit = j; break; }
                }
            }
            if (hit >= 0)
            {
                used.Add(hit);
                res[i] = links[i].With(hit, links[i].d);
            }
            else if (old.Length > 0)
            {
                lost.RemoveAll(l => l.t == links[i].t);
                lost.Add((links[i].t, old, links[i].d));
                if (lost.Count > 100) lost.RemoveAt(0);
            }
        }
        var next = res.OfType<TodoLink>().ToList();
        foreach (var l in lost.ToList())
        {
            var j = range.FindIndex(x => Free(x) && Words(b[x]) == l.words);
            if (j < 0) continue;
            used.Add(range[j]);
            next.Add(new TodoLink { t = l.t, n = range[j], d = l.d });
            lost.Remove(l);
        }
        return next;
    }

    /// --selftest: the edits that must keep, move or drop a link.
    public static void SelfTest()
    {
        const string start = "Plan\n[ ] Pay rent\n[ ] Print slides";
        static List<TodoLink> Two() => new() { new TodoLink { t = "a", n = 1 }, new TodoLink { t = "b", n = 2 } };
        void Is(string what, string want, params string[] texts)
        {
            var k = new NoteLinks(start);
            var l = Two();
            foreach (var x in texts) l = k.Follow(x, l);
            var got = string.Join(" ", l.OrderBy(x => x.n).Select(x => x.t + x.n));
            if (got != want) throw new InvalidOperationException($"note links: {what}: {got}, not {want}");
        }
        Is("a line above", "a2 b3", "New\n" + start);
        Is("the line above gone", "a0 b1", "[ ] Pay rent\n[ ] Print slides");
        Is("ticked", "a1 b2", "Plan\n[x] Pay rent\n[ ] Print slides");
        Is("reworded", "a1 b2", "Plan\n[ ] Pay the rent\n[ ] Print slides");
        Is("a line gone", "b1", "Plan\n[ ] Print slides");
        Is("a line gone and back", "a1 b2", "Plan\n[ ] Print slides", start);
        Is("swapped", "b1 a2", "Plan\n[ ] Print slides\n[ ] Pay rent");
        Is("no checklist line any more", "b2", "Plan\nPay rent\n[ ] Print slides");
        Is("all gone", "", "");
    }
}
