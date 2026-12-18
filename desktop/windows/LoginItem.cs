using Microsoft.Win32;

namespace Desk;

/// "Open at login" (on unless switched off): Desk's value under
/// HKCU\Software\Microsoft\Windows\CurrentVersion\Run, written again at each
/// start so it follows Desk.exe when the file moves.
internal static class LoginItem
{
    const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
    const string Name = "Desk";

    static string Command => "\"" + Environment.ProcessPath + "\" --login";

    public static bool IsOn
    {
        get
        {
            if (Prefs.Memory) return Prefs.OpenAtLogin;
            try
            {
                using var k = Registry.CurrentUser.OpenSubKey(RunKey);
                return k?.GetValue(Name) is string;
            }
            catch { return false; }
        }
    }

    public static void Launch() => Apply(Prefs.OpenAtLogin, "launch");

    public static void Apply(bool on, string reason)
    {
        if (Prefs.Memory || Environment.ProcessPath == null) return;
        try
        {
            using var k = Registry.CurrentUser.CreateSubKey(RunKey, true);
            var before = k.GetValue(Name) as string;
            if (on && before != Command) k.SetValue(Name, Command);
            if (!on && before != null) k.DeleteValue(Name, false);
            var after = k.GetValue(Name) as string;
            if (before != after || reason != "launch")
                Log.Write($"login item: {(before == null ? "off" : "on")} -> {(after == null ? "off" : "on")} ({reason}, {Environment.ProcessPath})");
        }
        catch (Exception e)
        {
            Log.Write($"login item: not changed ({reason}): {e.Message}");
        }
    }
}
