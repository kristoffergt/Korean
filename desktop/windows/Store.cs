using System.Diagnostics;
using static Desk.Strings;

namespace Desk;

/// One desktop file or folder moved into a date (Desk 0.31), as the Mac's.
internal sealed class StoredItem
{
    public string Id { get; set; } = "";
    /// Its name in Desk's folder for the date ("Notes (2).pdf" when taken).
    public string Name { get; set; } = "";
    public string Date { get; set; } = "";
    public bool Dir { get; set; }
    public string? Label { get; set; }
    public bool Missing { get; set; }
}

/// Files and folders put INTO dates (his ask, 21 Dec: "you should be able to
/// move folders INTO the dates. So they move to a different folder somewhere
/// on your pc"): Documents\Desk\yyyy-mm-dd\, the same place as on the Mac.
/// Windows asks nothing to move a file, so this is File.Move / Directory.Move.
/// The shelf is Mac only for now.
internal static class DeskStore
{
    public static List<StoredItem> Items = Prefs.StoredItems;
    static string Root => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments), "Desk");
    public static string Folder(string date) => Path.Combine(Root, date == "shelf" ? "Shelf" : date);
    public static string PathOf(StoredItem it) => Path.Combine(Folder(it.Date), it.Name);

    static void Save() => Prefs.StoredItems = Items;

    /// A free name in `dir`: "x (2).pdf" when "x.pdf" is taken (Explorer's way).
    static string FreeName(string name, string dir)
    {
        if (!File.Exists(Path.Combine(dir, name)) && !Directory.Exists(Path.Combine(dir, name))) return name;
        var ext = Path.GetExtension(name);
        var stem = Path.GetFileNameWithoutExtension(name);
        for (var n = 2; n < 500; n++)
        {
            var c = $"{stem} ({n}){ext}";
            if (!File.Exists(Path.Combine(dir, c)) && !Directory.Exists(Path.Combine(dir, c))) return c;
        }
        return name;
    }

    static bool MoveAny(string from, string to)
    {
        if (Directory.Exists(from)) { Directory.Move(from, to); return true; }
        if (File.Exists(from)) { File.Move(from, to); return true; }
        return false;
    }

    /// A desktop item (its full path) into the folder for `date`.
    public static StoredItem? MoveIn(string path, string date)
    {
        try
        {
            var dest = Folder(date);
            Directory.CreateDirectory(dest);
            var name = FreeName(Path.GetFileName(path), dest);
            var dir = Directory.Exists(path);
            if (!MoveAny(path, Path.Combine(dest, name))) return null;
            var it = new StoredItem { Id = Guid.NewGuid().ToString(), Name = name, Date = date, Dir = dir };
            Items.Add(it);
            Save();
            Log.Write($"store: {Path.GetFileName(path)} moved into {date}{(name == Path.GetFileName(path) ? "" : " as " + name)}");
            return it;
        }
        catch (Exception e) { Log.Write($"store: {Path.GetFileName(path)} not moved, {e.Message}"); return null; }
    }

    public static bool MoveBack(string id)
    {
        var it = Items.FirstOrDefault(x => x.Id == id);
        if (it == null) return false;
        try
        {
            var desk = Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory);
            if (!MoveAny(PathOf(it), Path.Combine(desk, FreeName(it.Name, desk)))) return false;
            Items.Remove(it);
            Save();
            Log.Write($"store: {it.Name} moved back to the desktop from {it.Date}");
            return true;
        }
        catch (Exception e) { Log.Write($"store: {it.Name} not moved back, {e.Message}"); return false; }
    }

    public static bool Open(string id)
    {
        var it = Items.FirstOrDefault(x => x.Id == id);
        if (it == null || it.Missing) return false;
        try { Process.Start(new ProcessStartInfo(PathOf(it)) { UseShellExecute = true }); return true; }
        catch (Exception e) { Log.Write($"store: open {it.Name} failed, {e.Message}"); return false; }
    }

    public static bool Reveal(string id)
    {
        var it = Items.FirstOrDefault(x => x.Id == id);
        if (it == null) return false;
        try { Process.Start("explorer.exe", $"/select,\"{PathOf(it)}\""); return true; }
        catch (Exception e) { Log.Write($"store: show {it.Name} failed, {e.Message}"); return false; }
    }

    public static void SetLabel(string id, string? label)
    {
        var it = Items.FirstOrDefault(x => x.Id == id);
        if (it == null) return;
        it.Label = label;
        Save();
    }

    /// Dragged out of its date or deleted in Explorer: off the calendar. One
    /// renamed there is followed (one name gone, one new in the folder). Only
    /// a folder that cannot be read keeps its items, greyed.
    public static void Check()
    {
        var changed = false;
        foreach (var day in Items.GroupBy(x => x.Date).ToList())
        {
            HashSet<string>? names = null;
            try
            {
                names = new DirectoryInfo(Folder(day.Key)).EnumerateFileSystemInfos()
                    .Where(f => (f.Attributes & FileAttributes.Hidden) == 0).Select(f => f.Name).ToHashSet(StringComparer.OrdinalIgnoreCase);
            }
            catch { }
            var gone = day.Where(x => names != null && !names.Contains(x.Name)).ToList();
            var fresh = names?.Where(n => day.All(x => !x.Name.Equals(n, StringComparison.OrdinalIgnoreCase))).ToList();
            foreach (var it in day)
            {
                if (it.Missing != (names == null)) { it.Missing = names == null; changed = true; }
                if (!gone.Contains(it)) continue;
                changed = true;
                if (gone.Count == 1 && fresh!.Count == 1) { Log.Write($"store: {it.Name} is called {fresh[0]} now"); it.Name = fresh[0]; }
                else { Log.Write($"store: {it.Name} is no longer in {it.Date}, off the calendar"); Items.Remove(it); }
            }
        }
        if (changed) Save();
    }

    /// "Put it into the date?" with "Don't ask again" (his words: "It should
    /// ask you, though, if you want to insert it (you can add a "don't ask me
    /// again" thing)"). Answers "move" or "link".
    public static string Ask(string name, string date)
    {
        if (Prefs.FileIntoChoice is string c) return c;
        var move = new TaskDialogButton(L("Put it in the date"));
        var keep = new TaskDialogButton(L("Keep it on the desktop"));
        var page = new TaskDialogPage
        {
            Caption = "Desk",
            Heading = F("Put {0} into the date?", name),
            Text = F("It moves off the desktop into Documents > Desk > {0}. You can still open it from the calendar.", date),
            Buttons = { move, keep },
            DefaultButton = move,
            // Escape closes it: the file stays on the desktop.
            AllowCancel = true,
            Verification = new TaskDialogVerificationCheckBox(L("Don't ask again")),
            Icon = TaskDialogIcon.Information,
        };
        var r = TaskDialog.ShowDialog(page, TaskDialogStartupLocation.CenterScreen);
        var choice = r == move ? "move" : "link";
        // Escape or the cross answers this once only.
        if (page.Verification.Checked && (r == move || r == keep))
        {
            Prefs.FileIntoChoice = choice;
            Log.Write($"store: from now on a file dropped on a date is {(choice == "move" ? "moved into it" : "linked")}");
        }
        return choice;
    }
}
