using System;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Runtime.InteropServices;
using System.Windows.Forms;

#if !NET10_0_OR_GREATER
[assembly: System.Runtime.Versioning.TargetFramework(".NETFramework,Version=v4.8")]
#endif

namespace SshTray
{
    static class Desktop
    {
        internal static ProcessStartInfo Editor(string file)
        {
            var command = new ProcessStartInfo { UseShellExecute = false, WorkingDirectory = Path.GetDirectoryName(file) };
            foreach (string name in new[] { "SSH_TRAY_EDITOR", "VISUAL", "EDITOR" })
            {
                string value = Environment.GetEnvironmentVariable(name);
                if (string.IsNullOrWhiteSpace(value)) continue;
                value = Environment.ExpandEnvironmentVariables(value.Trim());
                if (File.Exists(value)) command.FileName = value;
                else
                {
                    bool quoted = value.StartsWith("\"");
                    int end = quoted ? value.IndexOf('"', 1) : value.IndexOf(' ');
                    if (quoted && end < 0) throw new FormatException("Missing closing quote in " + name);
                    command.FileName = end < 0 ? value : value.Substring(0, end).Trim('"');
                    if (end >= 0) command.Arguments = value.Substring(end + 1).Trim() + " ";
                }
                break;
            }
            if (command.FileName.Length == 0)
            {
                command.FileName = Path.Combine(Environment.SystemDirectory, "notepad.exe");
                foreach (string dir in (Environment.GetEnvironmentVariable("PATH") ?? "").Split(';'))
                {
                    string root = dir.Trim().Trim('"');
                    if (root.Length < 3 || root[1] != ':' || root[2] != '\\') continue;
                    string nvim = Path.Combine(root, "nvim.exe");
                    if (File.Exists(nvim)) { command.FileName = nvim; break; }
                }
            }
            command.Arguments += "\"" + file + "\"";
            return command;
        }

        internal static void Edit(string file)
        {
            try { using (Process.Start(Editor(file))) { } }
            catch (Exception e) { MessageBox.Show(e.Message, "SSH Tray editor"); }
        }

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        static extern uint PrivateExtractIcons(string path, int index, int width, int height,
            out IntPtr handle, IntPtr id, uint count, uint flags);
        [DllImport("user32.dll")] static extern bool DestroyIcon(IntPtr handle);
        [DllImport("user32.dll")] static extern IntPtr MonitorFromPoint(Point point, uint flags);
        [DllImport("shcore.dll")] static extern int GetDpiForMonitor(IntPtr monitor, int kind, out uint x, out uint y);
        [DllImport("user32.dll")] static extern uint GetDpiForSystem();

        internal static int Dpi(Point? position)
        {
            uint x, y;
            if (position.HasValue && GetDpiForMonitor(MonitorFromPoint(position.Value, 2), 0, out x, out y) == 0)
                return (int)x;
            return (int)GetDpiForSystem();
        }

        internal static Icon StatusIcon(int size, Color badge)
        {
            IntPtr handle;
            if (PrivateExtractIcons(Application.ExecutablePath, 0, size, size, out handle, IntPtr.Zero, 1, 0) != 1 ||
                handle == IntPtr.Zero) throw new InvalidOperationException("Missing SSH Tray icon");
            try
            {
                using (var source = Icon.FromHandle(handle))
                {
                    if (badge.IsEmpty) return (Icon)source.Clone();
                    using (var image = source.ToBitmap())
                    using (var brush = new SolidBrush(badge))
                    {
                        using (var g = Graphics.FromImage(image))
                        {
                            g.SmoothingMode = System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
                            g.FillEllipse(Brushes.MidnightBlue, size*.48f, size*.48f, size*.55f, size*.55f);
                            g.FillEllipse(brush, size*.55f, size*.55f, size*.44f, size*.44f);
                        }
                        IntPtr painted = image.GetHicon();
                        try { using (var icon = Icon.FromHandle(painted)) return (Icon)icon.Clone(); }
                        finally { DestroyIcon(painted); }
                    }
                }
            }
            finally { DestroyIcon(handle); }
        }
    }
}
