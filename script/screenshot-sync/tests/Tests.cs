static class Tests
{
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    static extern nint SendMessage(nint hWnd, uint msg, nint wp, nint lp);

    static void Check(bool value)
    {
        if (!value) throw new Exception("Assertion failed");
    }

    [STAThread]
    static void Main()
    {
        ApplicationConfiguration.Initialize();
        RunTests().GetAwaiter().GetResult();
        if (Environment.GetEnvironmentVariable("SCREENSHOT_SYNC_TEST_IMAGE") is string image)
        {
            using var window = new PasteWindow { SourceFile = image, Text = "test" };
            Console.WriteLine($"Clipboard test: {SendMessage(window.Handle, 0x802F, 0, 0)}");
        }
        using (var a = new Bitmap(7, 4))
        using (var b = new Bitmap(7, 4, System.Drawing.Imaging.PixelFormat.Format24bppRgb))
        {
            a.SetPixel(6, 3, Color.Blue);
            b.SetPixel(6, 3, Color.Blue);
            Check(PasteWindow.SamePixels(a, b));
            b.SetPixel(6, 3, Color.Red);
            Check(!PasteWindow.SamePixels(a, b));
            Console.WriteLine("PASS: same image across pixel formats, one-pixel mismatch");
        }
        if (File.Exists(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile),
            @"scoop\apps\autohotkey\current\v2\AutoHotkey64.exe")))
        {
            var settings = new Settings();
            using var testHotkeys = new PasteHotkeys();
            testHotkeys.Configure(true, Path.GetFullPath("PastePath.ahk"));
            testHotkeys.Update("one.png", null, settings);
            Check(testHotkeys.State == "");
            testHotkeys.Update("one.png", "one.png", settings);
            Check(testHotkeys.State == "one.png");
            testHotkeys.Update("two.png", "one.png", settings);
            Check(testHotkeys.State == "");
            testHotkeys.Configure(false, "");
            Console.WriteLine("PASS: AutoHotkey startup, pending and completed path state");
        }
        using var stop = new System.Windows.Forms.Timer { Interval = 800 };
        stop.Tick += (_, _) => Application.ExitThread();
        stop.Start();
        var dir = Directory.CreateTempSubdirectory("TraySmoke-");
        try
        {
            var config = Path.Combine(dir.FullName, "smoke.toml");
            File.WriteAllText(config, $"""
                windows = '{dir.FullName}\out'
                linux = '/test'
                clipboard = 'off'
                [[sources]]
                folder = '{dir.FullName}'
                patterns = ['*.png']
                """);
            Program.Run(config);
        }
        finally { dir.Delete(true); }
        Console.WriteLine("PASS: tray startup and shutdown");
    }

    static async Task RunTests()
    {
        var root = Directory.CreateTempSubdirectory("ScreenshotSync-");
        try
        {
            var src = root.CreateSubdirectory("in").FullName;
            var dest = Path.Combine(root.FullName, "out");
            var config = Path.Combine(root.FullName, "test.toml");
            File.WriteAllText(config, $"""
                windows = '{dest}'
                linux = '/home/test/shots/'
                clipboard = 'path'
                [[sources]]
                folder = '{src}'
                patterns = ['screenshot-*.png']
                """);
            var s = Settings.Load(config);
            Check(s.TextFor("a.png") == "/home/test/shots/a.png");
            var other = Path.Combine(root.FullName, "other");
            File.WriteAllText(config, $$"""
                [clipboard]
                format = '@~/shots/{filename}'
                [[destinations]]
                name = 'local'
                windows = '{{dest}}'
                [[destinations]]
                name = 'share'
                windows = '{{other}}'
                [[destinations]]
                name = 'skip'
                windows = '{{src}}'
                enabled = false
                [[sources]]
                folder = '{{src}}'
                patterns = ['screenshot-*.png']
                """);
            s = Settings.Load(config);
            s.QueueFolder = Path.Combine(root.FullName, "queue");
            Check(s.destinations.Length == 2 && s.TextFor("a.png") == "@~/shots/a.png");
            s.clipboard.format = "{filename}";
            Check(s.TextFor("a.png") == "a.png");
            var errors = new List<Exception>();
            var example = Settings.Load("sync.toml");
            Check(example.sources[1].Matches("screenshot-2026-12-03-23-15-22.png"));
            Check(!example.sources[1].Matches("report.png"));
            using var monitor = new MonitorFiles(s, errors.Add);
            async Task<string?> Poll(int ms)
            {
                var end = Environment.TickCount64 + ms;
                do
                {
                    await Task.Delay(80);
                    if (monitor.Tick() is string n) return n;
                } while (Environment.TickCount64 < end);
                return null;
            }
            var file = Path.Combine(src, "Screenshot-A.PNG");
            File.WriteAllText(Path.Combine(src,"report.png"), "ignore");
            File.WriteAllText(file + ".crdownload", "payload");
            Check(await Poll(900) == null);
            File.Move(file + ".crdownload", file);
            var name = await Poll(4000);
            Check(name != null && File.ReadAllText(Path.Combine(dest,name)) == "payload");
            Check(File.Exists(file) && await Poll(900) == null);
            using (var writer = File.Create(Path.Combine(src,"screenshot-b.png")))
            {
                writer.WriteByte(1);
                writer.Flush();
                Check(await Poll(1600) == null && monitor.Count == 2 && errors.Count == 1);
                writer.WriteByte(2);
            }
            var second = await Poll(5000);
            Check(await Poll(900) == null && monitor.Count == 0);
            Check(second != null && new FileInfo(Path.Combine(dest,second)).Length == 2);
            Directory.Move(other, other + ".bak");
            File.WriteAllText(other, "offline");
            File.WriteAllText(Path.Combine(src, "screenshot-c.png"), "third");
            var third = await Poll(4000);
            Check(third != null && File.Exists(Path.Combine(dest, third)));
            Check(await Poll(300) == null && monitor.Count == 1 && errors.Last().Message.Contains("share"));
            File.WriteAllText(Path.Combine(src, "screenshot-d.png"), "fourth");
            var fourth = await Poll(4000);
            Check(monitor.Retrying && !monitor.HasFailures);
            Check(fourth != null && fourth != third);
            File.Delete(other);
            Directory.Move(other + ".bak", other);
            Check(await Poll(4200) == null && monitor.Count == 0);
            Check(!monitor.Retrying && !monitor.HasFailures);
            Check(Directory.GetFiles(dest).Length == 4 && Directory.GetFiles(other).Length == 4);
            foreach (var path in Directory.GetFiles(dest))
                Check(File.ReadAllBytes(path).SequenceEqual(File.ReadAllBytes(Path.Combine(other, Path.GetFileName(path)))));
            await RestartTest(root);
            await ScpTest(root);
            Console.WriteLine("PASS: legacy, templates, filters, rename, lock, fan-out, independent retries, no duplicate clipboard updates");
        }
        finally { root.Delete(true); }
    }
    sealed class Clock : TimeProvider
    {
        public DateTimeOffset Now = DateTimeOffset.UtcNow;
        public override DateTimeOffset GetUtcNow() => Now;
    }

    static async Task RestartTest(DirectoryInfo root)
    {
        var test = root.CreateSubdirectory("restart");
        var input = test.CreateSubdirectory("in").FullName;
        var ready = test.CreateSubdirectory("local").FullName;
        var share = Path.Combine(test.FullName, "share");
        File.WriteAllText(share, "offline");
        var file = Path.Combine(input, "a.png");
        var config = Path.Combine(test.FullName, "sync.toml");
        File.WriteAllText(config, $"""
            [retry]
            initial_interval_seconds = 3
            max_interval_seconds = 5
            max_age_days = 2
            [[sources]]
            folder = '{input}'
            patterns = ['*.png']
            [[destinations]]
            name = 'local'
            windows = '{ready}'
            [[destinations]]
            name = 'remote'
            windows = '{share}'
            """);
        var s = Settings.Load(config);
        var spool = s.QueueFolder = Path.Combine(test.FullName, "queue");
        Check(s.retry.Delay(1).TotalSeconds == 3 && s.retry.Delay(2).TotalSeconds == 5);
        var errors = new List<Exception>();
        var clock = new Clock();
        async Task Pump(MonitorFiles m, Func<bool> stop, bool restored = false)
        {
            for (int i = 0; i < 120; i++)
            {
                await Task.Delay(25);
                if (!restored) clock.Now = clock.Now.AddMilliseconds(40);
                var clip = m.Tick();
                Check(!restored || clip == null);
                if (stop()) return;
            }
            throw new Exception("Queue timed out: " + string.Join(", ", m.Status));
        }
        using (var m = new MonitorFiles(s, errors.Add, time: clock))
        {
            File.WriteAllText(file, "original");
            await Pump(m, () => m.Count == 1 && m.Retrying && m.CanReload);
        }
        Check(errors.Count == 1);
        var name = Path.GetFileName(Directory.GetFiles(ready).Single());
        File.Delete(file);
        File.Delete(Path.Combine(ready, name));
        File.Delete(share);
        Directory.CreateDirectory(share);
        using (var m = new MonitorFiles(s, errors.Add, time: clock))
        {
            Check(m.Tick() == null && m.Count == 1 && m.CanReload);
            clock.Now = clock.Now.AddSeconds(4);
            await Pump(m, () => m.Count == 0, true);
        }
        Check(!Directory.EnumerateFiles(ready).Any() && !Directory.EnumerateFiles(spool).Any());
        Check(File.ReadAllText(Path.Combine(share, name)) == "original");
        var store = new QueueStore(spool, true);
        File.WriteAllText(file, "original");
        Capture Sample(string id) => new(id, clock.Now, [new Delivery("remote", share)]) { Source = file };
        store.Stage(Sample(name)); // Simulate interruption after rename but before acknowledgement.
        using (var m = new MonitorFiles(s, errors.Add, time: clock))
            await Pump(m, () => m.Count == 0, true);
        Check(errors.Count == 1);
        store.Stage(Sample("ss_old.png"));
        s.destinations[1].windows = ready;
        using (var m = new MonitorFiles(s, errors.Add, time: clock))
        {
            Check(m.Tick() == null && m.Count == 1 && m.CanReload);
            clock.Now = clock.Now.AddDays(2);
            Check(m.Tick() == null && m.Count == 0);
        }
        Check(errors.Last().Message.Contains("expired") && !Directory.EnumerateFiles(spool).Any());
        Check(!Directory.EnumerateFiles(ready).Any());
        Console.WriteLine("PASS: restart, deleted original, destination isolation, backoff, crash replay, expiry");
    }
    static async Task ScpTest(DirectoryInfo root)
    {
        var test = root.CreateSubdirectory("ssh");
        var input = test.CreateSubdirectory("in").FullName;
        var share = test.CreateSubdirectory("share").FullName;
        var config = Path.Combine(test.FullName, "sync.toml");
        var toml = $"""
            [[destinations]]
            name = 'share'
            type = 'smb'
            windows = '{share}'
            [[destinations]]
            name = 'remote'
            type = 'scp'
            host = 'linux2'
            path = '/home/test/shots/'
            [[sources]]
            folder = '{input}'
            patterns = ['*.png']
            """;
        foreach (var bad in new[] { toml.Replace("linux2", "-V"), toml.Replace("shots", "shots;exit"),
            toml.Replace("scp", "scpp"), toml.Replace("/home", "home") })
        {
            File.WriteAllText(config, bad);
            try { Settings.Load(config); throw new Exception("Expected invalid configuration"); }
            catch (InvalidDataException) { }
        }
        File.WriteAllText(config, toml);
        var settings = Settings.Load(config);
        settings.QueueFolder = Path.Combine(test.FullName, "spool");
        var remote = settings.destinations[1];
        var calls = new List<System.Diagnostics.ProcessStartInfo>();
        remote.RunCommand = cmd =>
        {
            calls.Add(cmd);
            if (calls.Count == 2) throw new IOException("Offline");
        };
        var clock = new Clock();
        var errors = new List<Exception>();
        var path = Path.Combine(input, "shot.png");
        using (var monitor = new MonitorFiles(settings, errors.Add, time: clock))
        {
            File.WriteAllText(path, "test");
            for (int i = 0; i < 100; i++)
            {
                await Task.Delay(30);
                clock.Now = clock.Now.AddMilliseconds(50);
                monitor.Tick();
                if (monitor.Retrying && monitor.Count == 1 && monitor.CanReload) break;
            }
            Check(monitor.Retrying && monitor.Count == 1 && monitor.CanReload && calls.Count == 2);
        }
        var name = Path.GetFileName(Directory.GetFiles(share).Single());
        var saved = new QueueStore(settings.QueueFolder, true).Restore(errors.Add).Single().Pending.Single();
        Check(saved.Matches(remote) && !saved.Matches(new Destination { type = "scp", name = "remote",
            host = "linux2", path = "/home/test/Shots" }));
        File.Delete(path);
        clock.Now = clock.Now.AddMinutes(3);
        using (var monitor = new MonitorFiles(settings, errors.Add, time: clock))
        {
            for (int i = 0; i < 100 && monitor.Count != 0; i++)
            {
                Check(monitor.Tick() == null);
                await Task.Delay(30);
            }
            Check(monitor.Count == 0 && errors.Count == 1 && calls.Count == 5);
        }
        Check(calls.All(c => !c.UseShellExecute && c.ArgumentList.Contains("BatchMode=yes")
            && c.ArgumentList.Contains("StrictHostKeyChecking=yes") && c.ArgumentList.Contains("ClearAllForwardings=yes")));
        Check(calls[3].FileName.EndsWith("scp.exe") && calls[3].ArgumentList.Last() == $"linux2:/home/test/shots/{name}.part");
        Check(calls[4].FileName.EndsWith("ssh.exe") && calls[4].ArgumentList.Last().Contains("mv -nT"));
        Check(!Directory.EnumerateFiles(settings.QueueFolder).Any());
        var original = "Pictures/Screenshots/スクリーンショット 2026-12-29 001234.png";
        var shot = new Capture("ss_012.png", clock.Now, [new Delivery("remote", remote.Endpoint)]) { Output = original };
        var q = new QueueStore(settings.QueueFolder, true);
        File.WriteAllText(path, "test");
        q.Stage(shot with { Source = path });
        var restored = q.Restore(errors.Add).Single();
        Check(restored.Output == original && !Capture.Valid("../a.png") && !Capture.Valid("a\\b.png"));
        Check(!calls[3].ArgumentList.Contains("-O"));
        remote.legacy_scp = true;
        remote.Copy(q.Payload(restored), restored);
        Check(calls[^2].ArgumentList.Contains("-O") && !calls[^1].ArgumentList.Contains("-O"));
        Check(calls[^2].ArgumentList.Last() == "linux2:/home/test/shots/Pictures/Screenshots/ss_012.png.part");
        Check(calls[^1].ArgumentList.Last().Contains("'" + remote.path + "/" + original + "'"));
        settings.destinations[0].Copy(q.Payload(restored), restored);
        Check(File.ReadAllText(Path.Combine(share, original)) == "test");
        remote.Copy(q.Payload(restored), restored with { Output = "Downloads/screenshot-a'b.png" });
        Check(calls[^1].ArgumentList.Last().Contains(@"a'\''b.png"));
        Console.WriteLine("PASS: mixed SMB/SCP, arguments, simulated offline retry, case-sensitive endpoint and restart");
    }
}
