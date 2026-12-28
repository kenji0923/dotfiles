using System;
using System.Collections.Concurrent;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;

namespace SshTray
{
    // All state changes run on the UI thread. Only stderr is read asynchronously.
    sealed class Tunnel
    {
        public Profile Config;
        public readonly string LogPath;
        public bool Enabled { get; private set; }
        public bool Connected { get; private set; }
        public bool Running { get { return child != null; } }
        public DateTime RetryAt { get; private set; }
        public string LastError = "";
        public bool HostKeyError { get { return LastError.Contains("Host key verification failed"); } }
        public string FailedPorts { get; private set; }
        readonly string executable;
        Process child;
        IntPtr job;
        ConcurrentQueue<string> messages;
        DateTime since;
        int failures;
        static readonly int[] Delays = { 3, 5, 10, 30, 60 };

        public Tunnel(Profile config, string ssh, string logs)
        {
            Config = config;
            executable = ssh;
            LogPath = Path.Combine(logs, "ssh-" + config.Name + ".log");
            Enabled = config.AutoStart;
        }

        public string Status(DateTime now)
        {
            if (HostKeyError) return "Verify host key";
            if (!string.IsNullOrEmpty(FailedPorts)) return "Cannot bind: " + FailedPorts;
            if (!Enabled) return LastError == "" ? "Off" : "Stopped";
            if (Connected) return "Connected  " + (now - since).ToString(@"d\.hh\:mm\:ss");
            if (Running) return "Connecting";
            return "Retry in " + Math.Max(0, Math.Ceiling((RetryAt - now).TotalSeconds)) + "s";
        }

        void Log(string message)
        {
            try
            {
                var file = new FileInfo(LogPath);
                if (file.Exists && file.Length > 512 * 1024)
                {
                    File.Delete(LogPath + ".1");
                    File.Move(LogPath, LogPath + ".1");
                }
                File.AppendAllText(LogPath, DateTime.Now.ToString("s") + "  " + message + Environment.NewLine);
            }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
        }

        public void Set(bool on)
        {
            Close();
            Enabled = on;
            failures = 0;
            FailedPorts = "";
            LastError = "";
            RetryAt = DateTime.MinValue;
            if (!on) Log("Disabled");
        }

        void Close()
        {
            Connected = false;
            if (job != IntPtr.Zero) { ProcessJob.CloseHandle(job); job = IntPtr.Zero; }
            if (child == null) return;
            try
            {
                if (!child.HasExited) child.Kill();
                child.WaitForExit(500);
            }
            catch (InvalidOperationException) { }
            catch (System.ComponentModel.Win32Exception e) { Log(e.Message); }
            child.Dispose();
            child = null;
        }

        void Fail(DateTime now, string reason)
        {
            Close();
            LastError = reason;
            Enabled = Config.Reconnect;
            int seconds = Delays[Math.Min(failures++, Delays.Length - 1)];
            RetryAt = now.AddSeconds(seconds);
            Log(reason + (Enabled ? " / retry in " + seconds + "s" : " / stopped"));
        }

        public void Tick(DateTime now)
        {
            if (!Enabled) return;
            if (!Running)
            {
                if (now < RetryAt) return;
                try
                {
                    Log("Starting " + Config.Host);
                    var queue = messages = new ConcurrentQueue<string>();
                    child = new Process { StartInfo = new ProcessStartInfo(executable, Config.Arguments) {
                        CreateNoWindow = true, UseShellExecute = false, RedirectStandardError = true,
                        RedirectStandardInput = true
                    }};
                    child.ErrorDataReceived += (s, e) => { if (e.Data != null) queue.Enqueue(e.Data); };
                    child.Start();
                    job = ProcessJob.Attach(child);
                    child.StandardInput.Close();
                    child.BeginErrorReadLine();
                    since = now;
                    LastError = "";
                    FailedPorts = "";
                }
                catch (Exception e) { Fail(now, e.Message); }
                return;
            }

            bool exited = child.HasExited;
            if (exited && job != IntPtr.Zero)
            {
                ProcessJob.CloseHandle(job);
                job = IntPtr.Zero;
            }
            // Wait for the final asynchronous stderr callback on quick SSH failures.
            if (exited) child.WaitForExit();
            string line;
            int budget = exited ? int.MaxValue : 512;
            while (budget-- > 0 && messages.TryDequeue(out line))
            {
                if (line.StartsWith("debug1: Entering interactive session") && !Connected)
                {
                    Connected = true;
                    since = now;
                    Log("Connected");
                }
                if (!line.StartsWith("debug") && line.Trim().Length > 0)
                {
                    Log(line);
                    const string marker = "cannot listen to port: ";
                    int index = line.IndexOf(marker, StringComparison.Ordinal);
                    ushort port;
                    if (index >= 0 && ushort.TryParse(line.Substring(index + marker.Length), out port))
                        FailedPorts += (string.IsNullOrEmpty(FailedPorts) ? "" : ", ") + port;
                    if (line.StartsWith("bind [") || !LastError.StartsWith("bind ["))
                        LastError = line;
                }
            }
            if (Connected && (now - since).TotalSeconds >= 60) failures = 0;
            if (exited) Fail(now, "ssh exit " + child.ExitCode + " " + LastError);
            else if (!Connected && (now - since).TotalSeconds > 90) Fail(now, "Connection timed out");
        }
    }

    // A separate kill-on-close job also covers ProxyJump descendants.
    static class ProcessJob
    {
        [DllImport("kernel32.dll", SetLastError=true)]
        static extern IntPtr CreateJobObject(IntPtr attributes, string name);
        [DllImport("kernel32.dll", SetLastError=true)]
        static extern bool SetInformationJobObject(IntPtr job, int kind, IntPtr data, int length);
        [DllImport("kernel32.dll", SetLastError=true)]
        static extern bool AssignProcessToJobObject(IntPtr job, IntPtr process);
        [DllImport("kernel32.dll")]
        public static extern bool CloseHandle(IntPtr handle);

        public static IntPtr Attach(Process process)
        {
            IntPtr handle = CreateJobObject(IntPtr.Zero, null);
            if (handle == IntPtr.Zero) throw new System.ComponentModel.Win32Exception();
            // JOBOBJECT_EXTENDED_LIMIT_INFORMATION, BasicLimitInformation.LimitFlags
            int size = IntPtr.Size == 8 ? 144 : 112;
            IntPtr data = Marshal.AllocHGlobal(size);
            try
            {
                Marshal.Copy(new byte[size], 0, data, size);
                Marshal.WriteInt32(data, 16, 0x2000);
                if (!SetInformationJobObject(handle, 9, data, size) ||
                    !AssignProcessToJobObject(handle, process.Handle))
                    throw new System.ComponentModel.Win32Exception();
                return handle;
            }
            catch { CloseHandle(handle); throw; }
            finally { Marshal.FreeHGlobal(data); }
        }
    }
}
