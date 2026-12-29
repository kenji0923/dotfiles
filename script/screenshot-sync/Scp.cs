using System.ComponentModel;
using System.Diagnostics;
using System.Text.RegularExpressions;

static class Scp
{
    // SCP uses SFTP on current Windows OpenSSH. Restrict names to a safe subset
    // shared by SCP and the remote shell; aliases also support custom ports.
    public static void Validate(Destination d)
    {
        if (!Regex.IsMatch(d.host, @"\A(?:[a-zA-Z0-9_][a-zA-Z0-9_.-]*@)?[a-zA-Z0-9_][a-zA-Z0-9_.-]*\z") ||
            !Regex.IsMatch(d.path, @"\A/[\p{L}\p{N}._/-]+\z") ||
            d.path.Split('/').Any(s => s is "." or "..") || d.path.Contains("//") || d.windows != "")
            throw new InvalidDataException($"Check SCP host and absolute path for {d.name}");
        d.path = d.path.TrimEnd('/');
    }

    public static void Upload(Destination d, string source, Capture shot, Action<ProcessStartInfo> run)
    {
        var name = shot.Name;
        if (!Regex.IsMatch(name, @"\Ass_[A-Za-z0-9_-]+\.(png|jpe?g|webp)\z"))
            throw new IOException("Invalid upload filename");
        using var input = File.Open(source, FileMode.Open, FileAccess.Read, FileShare.Read);
        if (input.Length == 0) throw new IOException("Empty image");
        // The SCP argument uses an ASCII spool ID. Quote the original name only for SSH.
        var slash = shot.Output.LastIndexOf('/');
        var folder = slash < 0 ? d.path : d.path + "/" + shot.Output[..slash];
        var target = (d.path + "/" + shot.Output).Replace("'", "'\\''");
        var temp = $"{folder}/{name}.part";
        // Pin both programs to the Windows installation, not a working directory or PATH.
        var ssh = Path.Combine(Environment.SystemDirectory, "OpenSSH", "ssh.exe");
        var scp = Path.Combine(Environment.SystemDirectory, "OpenSSH", "scp.exe");
        ProcessStartInfo Command(string exe, params string[] args)
        {
            var info = new ProcessStartInfo(exe) {
                UseShellExecute = false, CreateNoWindow = true,
                RedirectStandardInput = true, RedirectStandardOutput = true, RedirectStandardError = true
            };
            info.ArgumentList.Add(exe == ssh ? "-T" : "-B");
            if (exe == scp && d.legacy_scp) info.ArgumentList.Add("-O");
            foreach (var option in new[] { "BatchMode=yes", "ConnectTimeout=10", "ClearAllForwardings=yes",
                "ForwardAgent=no", "StrictHostKeyChecking=yes", "ServerAliveInterval=15", "ServerAliveCountMax=2" })
            {
                info.ArgumentList.Add("-o");
                info.ArgumentList.Add(option);
            }
            foreach (var arg in args) info.ArgumentList.Add(arg);
            return info;
        }
        run(Command(ssh, d.host, $"mkdir -p -- '{folder}'"));
        run(Command(scp, Path.GetFullPath(source), $"{d.host}:{temp}"));
        // GNU mv -n can return either success or failure for a skipped rename.
        // A retry after an interrupted acknowledgement must not replace an existing image.
        run(Command(ssh, d.host, $"if test -f '{target}'; then " +
            $"cmp -s -- '{temp}' '{target}' && rm -- '{temp}'; " +
            $"else mv -nT -- '{temp}' '{target}' && test ! -e '{temp}'; fi"));
    }

    public static void Run(ProcessStartInfo info)
    {
        var tool = Path.GetFileName(info.FileName);
        try
        {
            using var proc = Process.Start(info) ?? throw new IOException("Failed to start " + tool);
            proc.StandardInput.Close();
            var stderr = proc.StandardError.ReadToEndAsync();
            var stdout = proc.StandardOutput.BaseStream.CopyToAsync(Stream.Null);
            if (!proc.WaitForExit(120_000))
            {
                proc.Kill(entireProcessTree: true);
                throw new IOException(tool + " timed out");
            }
            if (proc.ExitCode != 0)
            {
                var message = stderr.Wait(1000) ? stderr.Result.Trim() : "";
                throw new IOException($"{tool} exit {proc.ExitCode}: {message}");
            }
        }
        catch (Win32Exception ex) { throw new IOException($"{tool}: {ex.Message}", ex); }
    }
}
