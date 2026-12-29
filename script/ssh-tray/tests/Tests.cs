using System;
using System.Diagnostics;
using System.IO;
using System.Threading;
using SshTray;

class Tests
{
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    static extern IntPtr GetThreadDpiAwarenessContext();
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    static extern bool AreDpiAwarenessContextsEqual(IntPtr a, IntPtr b);

    static void Check(bool ok, string test)
    {
        if (!ok) throw new Exception(test);
        Console.WriteLine("PASS " + test);
    }

    static void Reject(string text)
    {
        try { Profile.Parse(text); }
        catch (FormatException) { return; }
        throw new Exception("Invalid config accepted");
    }

    [STAThread]
    static int Main(string[] args)
    {
        if (args.Length > 0)
        {
            if (args.Length == 1 && args[0].EndsWith("restart test.toml"))
                return File.Exists(args[0]) && Profile.Parse(File.ReadAllText(args[0])).ContainsKey("test") ? 0 : 1;
            if (args[args.Length - 1] == "busy")
            {
                Console.Error.WriteLine("bind [127.0.0.1]:8000: Permission denied");
                Console.Error.WriteLine("channel_setup_fwd_listener_tcpip: cannot listen to port: 8000");
                Console.Error.WriteLine("channel_setup_fwd_listener_tcpip: cannot listen to port: 8001");
                Console.Error.WriteLine("Could not request local forwarding.");
                return 255;
            }
            if (args[args.Length - 1] == "unknown-key")
            {
                Console.Error.WriteLine("Host key verification failed.");
                return 255;
            }
            Console.Error.WriteLine("debug1: Entering interactive session.");
            Thread.Sleep(args[args.Length - 1] == "drop" ? 700 : 30000);
            return 255;
        }

        Tunnel t = null;
        try
        {
            Console.WriteLine("Runtime " + Environment.Version);
#if NET10_0_OR_GREATER
            ApplicationConfiguration.Initialize();
#else
            System.Windows.Forms.Application.EnableVisualStyles();
#endif
            foreach (int size in new[] { 16, 20, 24, 32, 48 })
                using (var icon = Desktop.StatusIcon(size, System.Drawing.Color.SpringGreen))
                    Check(icon.Width == size, "icon size " + size);
            string file = Path.GetFullPath("bin/file name.toml");
            Console.WriteLine("Editor: " + Desktop.Editor(file).FileName);
            Environment.SetEnvironmentVariable("SSH_TRAY_EDITOR", "\"C:\\Program Files\\nvim.exe\" -u NONE");
            var editor = Desktop.Editor(file);
            Check(editor.FileName == @"C:\Program Files\nvim.exe" && editor.Arguments == "-u NONE \"" + file + "\"", "editor path and arguments");
            string prefix = "[test]\nhost=\"drop\"\nautostart=true\n";
            string rules = "dynamic=[\"1080\"]\nlocal=[\n\"127.0.0.1:8080:localhost:80\", # comment\n]\nremote=[\"9000:localhost:22\"]";
            Profile p = Profile.Parse(prefix + rules)["test"];
            Check(p.Arguments.Contains("-D 127.0.0.1:1080 -L 127.0.0.1:8080:localhost:80 -R 127.0.0.1:9000:localhost:22"), "forwarding arguments");
            foreach (string bad in new [] { "dynamic=[\"65536\"]", "dynamic=[\"0.0.0.0:22\"]", "dynamic=[\"22\"",
                "dynamic=[\"22 -v\"]", "host=\"override\"", "reconect=true", "dynamic=[\"1\"]\n[TEST]" }) Reject(prefix + bad);
            Reject("[bad]\nhost=\"-V\"\ndynamic=[\"22\"]");
            Check(true, "invalid profiles rejected");
            var profiles = Profile.Parse(File.ReadAllText("tunnels.toml"));
            Check(profiles.Count > 0, "current config");
            var ssh = Path.Combine(Environment.SystemDirectory, @"OpenSSH\ssh.exe");
            foreach (var actual in profiles.Values)
            {
                using (var probe = Process.Start(new ProcessStartInfo(ssh, "-F none -G " + actual.Arguments) {
                    UseShellExecute = false, RedirectStandardOutput = true, RedirectStandardError = true }))
                {
                    string dump = probe.StandardOutput.ReadToEnd();
                    string diagnostic = probe.StandardError.ReadToEnd();
                    probe.WaitForExit();
                    int count = System.Text.RegularExpressions.Regex.Matches(dump, @"(?m)^(local|dynamic|remote)forward ").Count;
                    Check(probe.ExitCode == 0 && count == actual.Rules.Count,
                        actual.Name + " OpenSSH -G: " + count + " forwards " + diagnostic.Trim());
                }
            }
            var info = new ProcessStartInfo(ssh, "-F none -G " + p.Arguments) {
                UseShellExecute = false, RedirectStandardOutput = true, RedirectStandardError = true };
            using (var check = Process.Start(info))
            {
                string output = check.StandardOutput.ReadToEnd();
                string error = check.StandardError.ReadToEnd();
                check.WaitForExit();
                Check(check.ExitCode == 0 && output.Contains("batchmode yes") && output.Contains("1080"), "OpenSSH -G " + error.Trim());
            }
            var exe = Process.GetCurrentProcess().MainModule.FileName;
            t = new Tunnel(p, exe, "bin");
            var now = DateTime.UtcNow;
            t.Tick(now);
            for (int i = 0; i < 40 && t.Running && !t.Connected; i++) { Thread.Sleep(50); t.Tick(now); }
            Check(t.Connected, "auto-connect " + t.LastError);
            Thread.Sleep(900);
            t.Tick(now);
            Check(!t.Running && t.Enabled && t.RetryAt == now.AddSeconds(3), "disconnect and backoff " + t.LastError);
            t.Tick(now.AddSeconds(2));
            Check(!t.Running, "retry delay");
            t.Tick(now.AddSeconds(3));
            Check(t.Running, "retry");
            t.Set(false);
            t.Tick(now.AddMinutes(5));
            Check(!t.Running && !t.Enabled, "manual stop cancels retries");
            p.Reconnect = false;
            t.Set(true);
            t.Tick(now);
            Thread.Sleep(1200);
            t.Tick(now);
            Check(!t.Enabled && !t.Running, "reconnect=false");
            t = new Tunnel(Profile.Parse(prefix.Replace("drop", "unknown-key") + rules)["test"], exe, "bin");
            t.Tick(now);
            for (int i = 0; i < 60 && t.Running; i++) { Thread.Sleep(50); t.Tick(now); }
            Check(t.HostKeyError && !t.Connected && t.Enabled, "host key failure is visible while retrying");
            t.Set(false);
            t = new Tunnel(Profile.Parse(prefix.Replace("drop", "busy") + rules)["test"], exe, "bin");
            t.Tick(now);
            for (int i = 0; i < 60 && t.Running; i++) { Thread.Sleep(50); t.Tick(now); }
            Check(t.Status(now).Contains("8000, 8001") && t.LastError.Contains("Permission denied"),
                "preserve port numbers and bind error");
            t.Set(false);
            string path = Path.GetFullPath("bin/restart test.toml");
            ProcessStartInfo restart;
            string disabled = prefix.Replace("true", "false") + rules;
            File.WriteAllText(path, disabled);
            using (var app = new Tray(path, Path.GetFullPath("bin")))
            {
                app.BuildMenu();
                Check(AreDpiAwarenessContextsEqual(GetThreadDpiAwarenessContext(), new IntPtr(-4)), "PerMonitorV2");
                var first = app.tunnels["test"];
                File.WriteAllText(path, disabled + "\n# comment");
                app.Load(false);
                app.Load(false);
                Check(first == app.tunnels["test"], "unchanged tunnel retained");
                File.WriteAllText(path, disabled.Replace("1080", "1081"));
                app.Load(false);
                Check(first == app.tunnels["test"], "debounce");
                app.Load(false);
                Check(first != app.tunnels["test"] && !app.tunnels["test"].Enabled, "reload and preserve Off");
                var items = app.BuildMenu().Items;
                var action = items[items.Count - 2];
                Check(action.Text == "Restart" && items[items.Count - 1].Text == "Exit", "Restart above Exit");
                using (var click = new System.Windows.Forms.Timer { Interval = 50 })
                {
                    click.Tick += (s, e) => { click.Stop(); action.PerformClick(); };
                    click.Start();
                    System.Windows.Forms.Application.Run(app);
                }
                restart = app.RestartInfo;
            }
            using (var next = Process.Start(restart))
            {
                Check(next.WaitForExit(5000) && next.ExitCode == 0, "relaunch with same config including spaces");
            }
            return 0;
        }
        catch (Exception e) { Console.Error.WriteLine(e); return 1; }
        finally { if (t != null) t.Set(false); }
    }
}
