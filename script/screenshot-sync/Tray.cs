using System.Diagnostics;

static class Program
{
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    static extern bool DestroyIcon(IntPtr handle);

    static Icon Badge(Icon source, Brush color)
    {
        using var bitmap = source.ToBitmap();
        using (var g = Graphics.FromImage(bitmap))
        {
            g.SmoothingMode = System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
            g.ScaleTransform(bitmap.Width / 32f, bitmap.Height / 32f);
            g.FillEllipse(Brushes.MidnightBlue, 15, 15, 17, 17);
            g.FillEllipse(color, 17, 17, 13, 13);
        }
        var handle = bitmap.GetHicon();
        try { using var icon = Icon.FromHandle(handle); return (Icon)icon.Clone(); }
        finally { DestroyIcon(handle); }
    }

    [STAThread]
    static void Main(string[] args)
    {
        ApplicationConfiguration.Initialize();
        using var mutex = new Mutex(true, @"Local\Dotfiles.ScreenshotSync", out bool first);
        if (!first) return;
        var folder = Path.GetFullPath(Path.Combine(AppContext.BaseDirectory, ".."));
        var config = args.Length > 0 ? Path.GetFullPath(args[0]) : Path.Combine(folder, "sync.toml");
        if (Path.GetFileName(config) == "sync.toml" && File.Exists(Path.ChangeExtension(config, "local.toml")))
            config = Path.ChangeExtension(config, "local.toml");
        try { Run(config); }
        catch (Exception e) { MessageBox.Show(e.Message, "Screenshot Sync"); }
    }

    internal static void Run(string config)
    {
        var log = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
            "ScreenshotSync", "sync.log");
        Directory.CreateDirectory(Path.GetDirectoryName(log)!);
        using var menu = new ContextMenuStrip();
        using var normal = Icon.ExtractIcon(Application.ExecutablePath, 0, 32)
            ?? throw new InvalidOperationException("Missing Screenshot Sync icon");
        using var waiting = Badge(normal, Brushes.Gold);
        using var failed = Badge(normal, Brushes.Tomato);
        bool appError = false;
        using var icon = new NotifyIcon { Icon = normal, Text = "Screenshot Sync",
            ContextMenuStrip = menu, Visible = true };
        using var timer = new System.Windows.Forms.Timer { Interval = 250 };
        var status = menu.Items.Add("Watching");
        status.Enabled = false;
        string? last = null;
        var settings = Settings.Load(config);
        void Error(Exception e)
        {
            appError = true;
            icon.Icon = failed;
            status.Text = "Error — view log";
            Log(e);
        }
        void Log(Exception e)
        {
            try
            {
                if (File.Exists(log) && new FileInfo(log).Length > 524288)
                    File.Move(log, log + ".old", true);
                File.AppendAllText(log, $"{DateTime.Now:s} {e.Message}\n");
            }
            catch { icon.ShowBalloonTip(4000, "Screenshot Sync", e.Message, ToolTipIcon.Error); }
        }
        var errors = new System.Collections.Concurrent.ConcurrentQueue<Exception>();
        using var hotkeys = new PasteHotkeys();
        void Configure(Settings s) => hotkeys.Configure(s.clipboard.enabled && s.clipboard.mode == "private",
            Path.GetFullPath(Path.Combine(AppContext.BaseDirectory, "..", "PastePath.ahk")));
        Configure(settings);
        var current = new MonitorFiles(settings, errors.Enqueue, Log);
        var targets = new ToolStripMenuItem("Destinations");
        menu.Items.Add(targets);
        targets.DropDownOpening += (_, _) =>
        {
            targets.DropDownItems.Clear();
            foreach (var line in current.Status) targets.DropDownItems.Add(line).Enabled = false;
        };
        void CopyText(string? text)
        {
            if (text == null) return;
            try { Clipboard.SetDataObject(text, true, 10, 60); }
            catch (Exception e) { Error(e); }
        }
        var recopy = menu.Items.Add("Copy last (template)", null, (_, _) =>
            CopyText(settings.TextFor(last!)));
        recopy.Enabled = false;
        void Edit(string path) => Process.Start("notepad.exe", "\"" + path + "\"");
        menu.Items.Add("Edit " + Path.GetFileName(config), null, (_, _) => Edit(config));
        menu.Items.Add("View log", null, (_, _) =>
        {
            if (File.Exists(log)) Edit(log);
            else MessageBox.Show("No errors logged.", "Screenshot Sync");
        });
        var reload = menu.Items.Add("Reload settings", null, (_, _) =>
        {
            try
            {
                var updated = Settings.Load(config);
                var next = new MonitorFiles(updated, errors.Enqueue, Log);
                try { Configure(updated); }
                catch { next.Dispose(); throw; }
                current.Dispose();
                current = next;
                settings = updated;
                recopy.Enabled = false;
                appError = false;
                status.Text = "Watching";
                icon.Icon = normal;
            }
            catch (Exception e) { Error(e); }
        });
        menu.Items.Add("Exit", null, (_, _) => Application.ExitThread());
        timer.Tick += (_, _) =>
        {
            reload.Enabled = false;
            try
            {
                while (errors.TryDequeue(out var ex)) Error(ex);
                var name = current.Tick();
                hotkeys.Update(current.Newest, name, settings, current.NewestSource);
                if (name != null)
                {
                    last = name;
                    recopy.Enabled = true;
                    if (!appError) status.Text = "Last copy " + DateTime.Now.ToString("T");
                    if (settings.clipboard.enabled && settings.clipboard.mode == "system") CopyText(settings.TextFor(name));
                }
            }
            catch (Exception e) { Error(e); }
            finally
            {
                reload.Enabled = current.CanReload;
                var tip = current.Count == 0 ? "Screenshot Sync" : $"Screenshot Sync — {current.Count} pending";
                if (icon.Text != tip) icon.Text = tip;
                var nextIcon = appError || current.HasFailures ? failed : current.Retrying ? waiting : normal;
                if (icon.Icon != nextIcon) icon.Icon = nextIcon;
            }
        };
        timer.Start();
        try { Application.Run(); }
        finally { current.Dispose(); icon.Visible = false; }
    }
}
