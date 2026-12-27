using System.Runtime.InteropServices;

namespace Desk;

/// Desk's shortcuts from anywhere: Ctrl+Alt+D hides or shows everything,
/// Ctrl+Alt+C the calendar, Ctrl+Alt+N the sticky notes, Ctrl+Alt+S shows the
/// desktop, Ctrl+Alt+T is quick add (these two can be turned off and changed
/// in Desk's settings)
/// (RegisterHotKey on a hidden window). The Mac uses Control-Shift-Command
/// (Control-Option is VoiceOver's); Narrator's keys are Caps Lock and Insert,
/// so Ctrl+Alt stays.
internal sealed class HotKeys : NativeWindow, IDisposable
{
    [DllImport("user32.dll", SetLastError = true)] static extern bool RegisterHotKey(IntPtr hWnd, int id, uint modifiers, uint vk);
    [DllImport("user32.dll")] static extern bool UnregisterHotKey(IntPtr hWnd, int id);
    public const uint MOD_ALT = 0x1, MOD_CONTROL = 0x2, MOD_SHIFT = 0x4, MOD_WIN = 0x8;
    const uint MOD_NOREPEAT = 0x4000;
    public readonly record struct Combo(uint Mods, uint Key);

    readonly Dictionary<int, Action> actions = new();
    readonly Dictionary<int, Combo> combos = new();
    readonly Dictionary<int, (Combo, Action)> paused = new();

    public HotKeys() => CreateHandle(new CreateParams());

    public void Register(int id, char key, Action action) => Register(id, new Combo(MOD_CONTROL | MOD_ALT, key), action);

    /// Registers (or moves) a hot key. False when Windows refused it
    /// (another program holds it); the failure is logged.
    public bool Register(int id, Combo c, Action action)
    {
        Unregister(id);
        actions[id] = action;
        combos[id] = c;
        if (RegisterHotKey(Handle, id, c.Mods | MOD_NOREPEAT, c.Key)) return true;
        Log.Write($"hotkey {id}: {Label(c)} not registered ({Marshal.GetLastWin32Error()})");
        return false;
    }

    public void Unregister(int id)
    {
        if (combos.Remove(id)) UnregisterHotKey(Handle, id);
        actions.Remove(id);
    }

    /// While the settings window records a new shortcut, Desk's own keys let
    /// the presses through to it; then they come back as they were.
    public void PauseAll()
    {
        foreach (var (id, c) in combos) if (actions.TryGetValue(id, out var a)) paused[id] = (c, a);
        foreach (var id in combos.Keys.ToList()) Unregister(id);
    }

    public void ResumeAll()
    {
        var p = paused.ToList();
        paused.Clear();
        foreach (var (id, (c, a)) in p) Register(id, c, a);
    }

    /// Whether a combination is free: not one of Desk's other keys, and
    /// accepted by a trial registration (another program may hold it).
    public bool IsFree(Combo c, int except)
    {
        if (combos.Any(kv => kv.Key != except && kv.Value == c)) return false;
        if (paused.Any(kv => kv.Key != except && kv.Value.Item1 == c)) return false;
        const int trial = 99;
        if (!RegisterHotKey(Handle, trial, c.Mods | MOD_NOREPEAT, c.Key)) return false;
        UnregisterHotKey(Handle, trial);
        return true;
    }

    /// "Ctrl+Alt+S", as Windows writes shortcuts.
    public static string Label(Combo c)
    {
        var s = "";
        if ((c.Mods & MOD_CONTROL) != 0) s += "Ctrl+";
        if ((c.Mods & MOD_ALT) != 0) s += "Alt+";
        if ((c.Mods & MOD_SHIFT) != 0) s += "Shift+";
        if ((c.Mods & MOD_WIN) != 0) s += "Win+";
        var k = (Keys)c.Key;
        var name = k switch
        {
            >= Keys.D0 and <= Keys.D9 => ((char)('0' + (k - Keys.D0))).ToString(),
            >= Keys.NumPad0 and <= Keys.NumPad9 => "Num " + (k - Keys.NumPad0),
            Keys.Next => "PageDown",
            Keys.Prior => "PageUp",
            Keys.Return => "Enter",
            Keys.Back => "Backspace",
            Keys.OemMinus => "-",
            Keys.Oemplus => "=",
            Keys.Oemcomma => ",",
            Keys.OemPeriod => ".",
            _ => k.ToString(),
        };
        return s + name;
    }

    protected override void WndProc(ref Message m)
    {
        const int WM_HOTKEY = 0x312;
        if (m.Msg == WM_HOTKEY && actions.TryGetValue(m.WParam.ToInt32(), out var a)) a();
        base.WndProc(ref m);
    }

    public void Dispose()
    {
        foreach (var id in combos.Keys.ToList()) UnregisterHotKey(Handle, id);
        DestroyHandle();
    }
}
