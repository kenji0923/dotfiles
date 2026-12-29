using System.Diagnostics;

// Expose only the latest text to the companion, without touching the clipboard.
sealed class PasteHotkeys : IDisposable
{
    readonly PasteWindow owner = new() { ShowInTaskbar = false };
    internal string State => owner.Text;
    Process? helper;
    string? pending;

    public void Configure(bool enabled, string script)
    {
        owner.Text = "";
        pending = null;
        if (!enabled) { Stop(); return; }
        if (helper is { HasExited: false }) return;
        string home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        string scoop = Environment.GetEnvironmentVariable("SCOOP") ?? Path.Combine(home, "scoop");
        var exe = new[] {
            Path.Combine(scoop, @"apps\autohotkey\current\v2\AutoHotkey64.exe"),
            Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), @"AutoHotkey\v2\AutoHotkey64.exe")
        }.FirstOrDefault(File.Exists) ?? throw new FileNotFoundException("Install AutoHotkey v2 for private mode.");
        if (!File.Exists(script)) throw new FileNotFoundException(script);
        var start = new ProcessStartInfo(exe) { UseShellExecute = false, CreateNoWindow = true };
        foreach (var arg in new[] { "/ErrorStdOut", script, owner.Handle.ToString(), Environment.ProcessId.ToString() })
            start.ArgumentList.Add(arg);
        helper = Process.Start(start) ?? throw new IOException("Cannot start AutoHotkey");
        if (helper.WaitForExit(200)) throw new IOException("Screenshot hotkeys failed to start");
    }

    public void Update(string? newest, string? completed, Settings settings, string? source = null)
    {
        if (helper == null) return;
        if (newest != pending)
        {
            owner.SourceFile = source;
            pending = newest;
            owner.Text = "";
        }
        if (completed != null && completed == pending)
            owner.Text = settings.TextFor(completed);
    }

    void Stop()
    {
        if (helper is { HasExited: false }) helper.Kill();
        helper?.Dispose();
        helper = null;
    }

    public void Dispose() { owner.Dispose(); Stop(); }
}
