namespace Desk;

internal static class Program
{
    /// Started by Windows at login (the Run key adds --login), or again by
    /// an update that installed itself (--quiet): no card then.
    public static bool AtLogin;
    const string MutexName = @"Local\com.kristoffergt.desk";
    const string ShowEventName = @"Local\com.kristoffergt.desk.running";

    [STAThread]
    static int Main(string[] args)
    {
        var selfTest = args.Contains("--selftest");
        AtLogin = args.Contains("--login") || args.Contains("--quiet");
        ApplicationConfiguration.Initialize();
        if (selfTest)
        {
            // The workflow's check: every window and the tray are made
            // offscreen, nothing touches the desktop, the disk or the network.
            try
            {
                Prefs.UseMemoryOnly();
                using var app = new DeskApp(selfTest: true);
                Console.Out.WriteLine("selftest ok");
                Console.Out.Flush();
                return 0;
            }
            catch (Exception e)
            {
                Console.Error.WriteLine("selftest failed: " + e);
                Console.Error.Flush();
                return 1;
            }
        }

        // Started by an update: the old Desk ends first, then this one takes over.
        Updater.WaitForOld(args);

        // One Desk at a time: a second start makes the first one say it is
        // running, then leaves.
        using var mutex = new Mutex(true, MutexName, out var first);
        using var shown = new EventWaitHandle(false, EventResetMode.AutoReset, ShowEventName);
        if (!first)
        {
            shown.Set();
            return 0;
        }
        var ctx = new DeskApp(selfTest: false);
        var ui = SynchronizationContext.Current ?? new WindowsFormsSynchronizationContext();
        var listener = new Thread(() =>
        {
            while (true)
            {
                shown.WaitOne();
                ui.Post(_ => ctx.ShowRunning(opened: true), null);
            }
        }) { IsBackground = true, Name = "Desk second start" };
        listener.Start();
        Application.Run(ctx);
        // Never leave the desktop's icons hidden by Show desktop.
        try { DesktopReveal.RestoreIcons("exit"); } catch { }
        GC.KeepAlive(mutex);
        return 0;
    }
}
