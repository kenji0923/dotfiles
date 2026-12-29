using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Net.NetworkInformation;
using System.Threading;
using System.Windows.Forms;
using Microsoft.Win32;

namespace SshTray
{
    sealed class Tray : ApplicationContext
    {
        readonly string path;
        readonly string ssh = Path.Combine(Environment.SystemDirectory, @"OpenSSH\ssh.exe");
        readonly string logs;
        internal readonly Dictionary<string,Tunnel> tunnels = new Dictionary<string,Tunnel>(StringComparer.OrdinalIgnoreCase);
        readonly ContextMenuStrip menu = new ContextMenuStrip();
        readonly NotifyIcon icon = new NotifyIcon();
        readonly System.Windows.Forms.Timer timer = new System.Windows.Forms.Timer { Interval = 500 };
        string observed, applied, problem;
        Icon shown;
        int iconSize;
        Color badge;
        volatile bool resume, network;
        internal ProcessStartInfo RestartInfo { get; private set; }

        [STAThread]
        static void Main(string[] args)
        {
            ProcessStartInfo restart = null;
            using (var mutex = new Mutex(false, @"Local\Dotfiles.SshTray"))
            {
                try { if (!mutex.WaitOne(0)) return; } catch (AbandonedMutexException) { }
                try
                {
#if NET10_0_OR_GREATER
                    ApplicationConfiguration.Initialize();
#else
                    Application.EnableVisualStyles();
#endif
                    string config = args.Length == 0 ? Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "..", "tunnels.toml") : args[0];
                    using (var app = new Tray(Path.GetFullPath(config)))
                    {
                        Application.Run(app);
                        restart = app.RestartInfo;
                    }
                }
                catch (Exception e) { MessageBox.Show(e.Message, "SSH Tray"); }
                finally { mutex.ReleaseMutex(); }
            }
            // Release the single-instance mutex and all SSH listeners before relaunch.
            if (restart != null)
            {
                try { using (Process.Start(restart)) { } }
                catch (Exception e) { MessageBox.Show(e.Message, "SSH Tray restart failed"); }
            }
        }

        public Tray(string config, string logDirectory = null)
        {
            path = config;
            logs = logDirectory ?? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "SshTray", "logs");
            Directory.CreateDirectory(logs);
            menu.Items.Add("SSH Tray");
            menu.Opening += (s, e) => { RefreshIcon(badge, Desktop.Dpi(Cursor.Position)); BuildMenu(); e.Cancel = false; };
            icon.ContextMenuStrip = menu;
            RefreshIcon(Color.Empty, Desktop.Dpi(null));
            icon.Text = "SSH Tray";
            icon.Visible = true;
            icon.MouseClick += (s, e) => { if (e.Button == MouseButtons.Left) menu.Show(Cursor.Position); };
            SystemEvents.PowerModeChanged += Power;
            NetworkChange.NetworkAvailabilityChanged += Network;
            timer.Tick += (s, e) => Update();
            Load(true);
            timer.Start();
        }

        void Power(object sender, PowerModeChangedEventArgs e)
        {
            if (e.Mode == PowerModes.Resume) resume = true;
        }

        void Network(object sender, NetworkAvailabilityEventArgs e)
        {
            if (e.IsAvailable) network = true;
        }

        internal void Load(bool force)
        {
            try
            {
                string text = File.ReadAllText(path);
                // Wait for two identical reads to avoid applying an editor's partial write.
                if (!force && observed != text) { observed = text; return; }
                if (!force && applied == text) { problem = null; return; }
                observed = text;
                var profiles = Profile.Parse(text);
                var wanted = new Dictionary<string,bool>(StringComparer.OrdinalIgnoreCase);
                foreach (var pair in tunnels.ToArray())
                {
                    Profile next;
                    if (profiles.TryGetValue(pair.Key, out next))
                    {
                        if (next.Arguments == pair.Value.Config.Arguments)
                        {
                            pair.Value.Config = next;
                            continue;
                        }
                        wanted[pair.Key] = pair.Value.Enabled;
                    }
                    pair.Value.Set(false);
                    tunnels.Remove(pair.Key);
                }
                foreach (var pair in profiles)
                {
                    if (tunnels.ContainsKey(pair.Key)) continue;
                    var t = new Tunnel(pair.Value, ssh, logs);
                    if (wanted.ContainsKey(pair.Key)) t.Set(wanted[pair.Key]);
                    tunnels.Add(pair.Key, t);
                }
                applied = text;
                problem = null;
            }
            catch (Exception e)
            {
                if (problem != e.Message || force)
                    icon.ShowBalloonTip(5000, "SSH Tray: config not loaded", e.Message, ToolTipIcon.Warning);
                problem = e.Message;
            }
        }

        void Update()
        {
            Load(false);
            bool wake = resume, online = network;
            resume = network = false;
            DateTime now = DateTime.UtcNow;
            foreach (var t in tunnels.Values)
            {
                if (t.Enabled && t.Config.Reconnect && (wake || (online && !t.Running))) t.Set(true);
                t.Tick(now);
            }
            int up = tunnels.Values.Count(t => t.Connected);
            int active = tunnels.Values.Count(t => t.Enabled);
            bool error = problem != null || tunnels.Values.Any(t => t.HostKeyError ||
                !string.IsNullOrEmpty(t.FailedPorts) || (!t.Enabled && t.LastError != ""));
            string summary = "SSH Tray | " + up + "/" + active + " connected" + (error ? " | error" : "");
            if (icon.Text != summary) icon.Text = summary;
            RefreshIcon(error ? Color.Tomato : up < active ? Color.Gold :
                up > 0 ? Color.SpringGreen : Color.Empty, iconSize * 6);
        }

        void RefreshIcon(Color color, int dpi)
        {
            int size = (dpi + 3) / 6;
            if (shown != null && iconSize == size && badge == color) return;
            Icon old = shown;
            icon.Icon = shown = Desktop.StatusIcon(size, color);
            badge = color;
            iconSize = size;
            if (old != null) old.Dispose();
        }

        internal ContextMenuStrip BuildMenu()
        {
            var previous = menu.Items.Cast<ToolStripItem>().ToArray();
            menu.Items.Clear();
            foreach (var item in previous) item.Dispose();
            if (problem != null) menu.Items.Add("Config error: " + problem).Enabled = false;
            foreach (var t in tunnels.Values)
            {
                var row = new ToolStripMenuItem(t.Config.Name + "    " + t.Status(DateTime.UtcNow));
                row.Checked = t.Enabled;
                // Keep the right-hand arrow available for the detail submenu.
                row.MouseUp += (s, e) => {
                    if (e.Button == MouseButtons.Left && e.X < row.Width - 24 * menu.DeviceDpi / 96)
                    {
                        t.Set(!t.Enabled);
                        menu.Close();
                    }
                };
                row.DropDownItems.Add(t.Enabled ? "Disconnect" : "Connect", null, (s, e) => t.Set(!t.Enabled));
                row.DropDownItems.Add("Reconnect", null, (s, e) => t.Set(true));
                if (t.HostKeyError)
                    row.DropDownItems.Add("Verify host key in terminal...", null, (s, e) => {
                        try
                        {
                            using (Process.Start(new ProcessStartInfo(ssh,
                                "-o ClearAllForwardings=yes -o StrictHostKeyChecking=ask -o BatchMode=no " +
                                t.Config.Host + " exit") { UseShellExecute = true })) { }
                        }
                        catch (Exception ex) { MessageBox.Show(ex.Message, "SSH Tray"); }
                    });
                row.DropDownItems.Add("View log", null, (s, e) => Desktop.Edit(t.LogPath)).Enabled = File.Exists(t.LogPath);
                row.DropDownItems.Add(new ToolStripSeparator());
                row.DropDownItems.Add("Host: " + t.Config.Host).Enabled = false;
                foreach (string rule in t.Config.Rules) row.DropDownItems.Add(rule).Enabled = false;
                if (t.Config.Inherit) row.DropDownItems.Add("Forwards from SSH config").Enabled = false;
                if (!t.Connected && t.LastError != "")
                    row.DropDownItems.Add(t.LastError.Substring(0, Math.Min(90, t.LastError.Length)).Replace("&","&&")).Enabled = false;
                menu.Items.Add(row);
            }
            menu.Items.Add(new ToolStripSeparator());
            menu.Items.Add("Connect all", null, (s, e) => { foreach (var t in tunnels.Values) if (!t.Enabled) t.Set(true); });
            menu.Items.Add("Disconnect all", null, (s, e) => { foreach (var t in tunnels.Values) t.Set(false); });
            menu.Items.Add("Reload config", null, (s, e) => Load(true));
            menu.Items.Add("Edit tunnels.toml", null, (s, e) => Desktop.Edit(path));
            menu.Items.Add("Open logs", null, (s, e) => Process.Start(new ProcessStartInfo(logs) { UseShellExecute = true }));
            menu.Items.Add(new ToolStripSeparator());
            menu.Items.Add("Restart", null, (s, e) => {
                RestartInfo = new ProcessStartInfo(Application.ExecutablePath, "\"" + path + "\"") {
                    UseShellExecute = false
                };
                ExitThread();
            });
            menu.Items.Add("Exit", null, (s, e) => ExitThread());
            return menu;
        }

        protected override void Dispose(bool disposing)
        {
            if (disposing)
            {
                timer.Dispose();
                SystemEvents.PowerModeChanged -= Power;
                NetworkChange.NetworkAvailabilityChanged -= Network;
                foreach (var t in tunnels.Values) t.Set(false);
                icon.Dispose();
                if (shown != null) shown.Dispose();
                menu.Dispose();
            }
            base.Dispose(disposing);
        }
    }
}
