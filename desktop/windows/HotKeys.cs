using System.Runtime.InteropServices;

namespace Desk;

/// Desk's shortcuts from anywhere: Ctrl+Alt+D hides or shows everything,
/// Ctrl+Alt+C the calendar, Ctrl+Alt+N the sticky notes (RegisterHotKey on
/// a hidden window). The Mac uses Control-Shift-Command (Control-Option is
/// VoiceOver's); Narrator's keys are Caps Lock and Insert, so Ctrl+Alt stays.
internal sealed class HotKeys : NativeWindow, IDisposable
{
    [DllImport("user32.dll")] static extern bool RegisterHotKey(IntPtr hWnd, int id, uint modifiers, uint vk);
    [DllImport("user32.dll")] static extern bool UnregisterHotKey(IntPtr hWnd, int id);
    const uint MOD_ALT = 0x1, MOD_CONTROL = 0x2, MOD_NOREPEAT = 0x4000;
    readonly Dictionary<int, Action> actions = new();

    public HotKeys() => CreateHandle(new CreateParams());

    public void Register(int id, char key, Action action)
    {
        actions[id] = action;
        if (!RegisterHotKey(Handle, id, MOD_CONTROL | MOD_ALT | MOD_NOREPEAT, key))
            Log.Write($"hotkey {id}: not registered ({Marshal.GetLastWin32Error()})");
    }

    protected override void WndProc(ref Message m)
    {
        const int WM_HOTKEY = 0x312;
        if (m.Msg == WM_HOTKEY && actions.TryGetValue(m.WParam.ToInt32(), out var a)) a();
        base.WndProc(ref m);
    }

    public void Dispose()
    {
        foreach (var id in actions.Keys) UnregisterHotKey(Handle, id);
        DestroyHandle();
    }
}
