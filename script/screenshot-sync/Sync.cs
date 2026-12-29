using System.Collections.Concurrent;
using System.IO.Enumeration;
using Tomlyn;

public sealed class Source
{
    public string folder { get; set; } = "";
    public bool preserve_name { get; set; }
    public string subfolder { get; set; } = "";
    public string[] patterns { get; set; } = [];

    public bool Matches(string name) =>
        Path.GetExtension(name).ToLowerInvariant() is ".png" or ".jpg" or ".jpeg" or ".webp"
        && patterns.Any(p => FileSystemName.MatchesSimpleExpression(p, name, true));
}

public sealed class Destination
{
    public string name { get; set; } = "";
    public string type { get; set; } = "local";
    public bool legacy_scp { get; set; }
    public string host { get; set; } = "";
    public string path { get; set; } = "";
    public string windows { get; set; } = "";
    internal string Endpoint => type == "scp" ? $"scp://{host}{path}" : windows;
    internal Action<System.Diagnostics.ProcessStartInfo> RunCommand = Scp.Run;
    public bool enabled { get; set; } = true;

    internal void Copy(string path, Capture shot)
    {
        var name = shot.Output;
        if (!Capture.Valid(name)) throw new InvalidDataException("Invalid output filename");
        if (type == "scp")
        {
            Scp.Upload(this, path, shot, RunCommand);
            return;
        }
        using var input = File.Open(path, FileMode.Open, FileAccess.Read, FileShare.Read);
        if (input.Length == 0) throw new IOException("Empty file: " + path);
        var target = Path.Combine(windows, name);
        Directory.CreateDirectory(Path.GetDirectoryName(target)!);
        if (File.Exists(target))
        {
            // The process may have exited after the rename but before recording success.
            using var existing = File.OpenRead(target);
            if (existing.Length == input.Length && System.Security.Cryptography.SHA256.HashData(input)
                .SequenceEqual(System.Security.Cryptography.SHA256.HashData(existing))) return;
            throw new IOException("Different file already exists: " + target);
        }
        var temp = Path.Combine(Path.GetDirectoryName(target)!, shot.Name + ".part");
        var output = new FileStream(temp, FileMode.Create, FileAccess.Write, FileShare.None);
        try
        {
            using (output) input.CopyTo(output);
            File.Move(temp, target);
        }
        catch { File.Delete(temp); throw; }
    }
}

public sealed class ClipboardOptions
{
    public string mode { get; set; } = "system";
    public bool enabled { get; set; } = true;
    public string format { get; set; } = "{filename}";
}

public sealed class Settings
{
    public RetryOptions retry { get; set; } = new();
    internal string QueueFolder { get; set; } = "";
    public ClipboardOptions clipboard { get; set; } = new();
    public Destination[] destinations { get; set; } = [];
    public Source[] sources { get; set; } = [];

    public string TextFor(string name) => clipboard.format.Replace("{filename}", name);

    // Keep existing private sync.local.toml files working.
    static Settings Parse(string text)
    {
        var table = TomlSerializer.Deserialize<Tomlyn.Model.TomlTable>(text)!;
        if (!table.ContainsKey("windows")) return TomlSerializer.Deserialize<Settings>(text)!;
        if (table.ContainsKey("destinations")) throw new InvalidDataException("Mixed settings formats");
        var old = TomlSerializer.Deserialize<Legacy>(text)!;
        if (!old.linux.StartsWith('/') || old.clipboard is not ("path" or "filename" or "off"))
            throw new InvalidDataException("Check linux and clipboard");
        return new Settings {
            sources = old.sources, retry = old.retry,
            destinations = [new Destination { name = "default", windows = old.windows }],
            clipboard = new ClipboardOptions {
                enabled = old.clipboard != "off",
                format = old.clipboard == "filename" ? "{filename}" : old.linux.TrimEnd('/') + "/{filename}"
            }
        };
    }

    public sealed class Legacy
    {
        public string windows { get; set; } = "";
        public RetryOptions retry { get; set; } = new();
        public string linux { get; set; } = "";
        public string clipboard { get; set; } = "path";
        public Source[] sources { get; set; } = [];
    }

    public static Settings Load(string file)
    {
        var s = Parse(File.ReadAllText(file));
        s.retry.Validate();
        var key = System.Text.Encoding.UTF8.GetBytes(Path.GetFullPath(file).ToUpperInvariant());
        s.QueueFolder = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
            "ScreenshotSync", "queue", Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(key))[..24]);
        static string Expand(string path)
        {
            path = Environment.ExpandEnvironmentVariables(path);
            if (!Path.IsPathFullyQualified(path)) throw new InvalidDataException("Absolute path required: " + path);
            return Path.TrimEndingDirectorySeparator(Path.GetFullPath(path));
        }
        s.clipboard.format = Environment.ExpandEnvironmentVariables(s.clipboard.format);
        if (s.clipboard.mode is not ("system" or "private") || s.clipboard.format.Any(char.IsControl))
            throw new InvalidDataException("Check clipboard.mode and format");
        var literal = s.clipboard.format.Replace("{filename}", "");
        if (!s.clipboard.format.Contains("{filename}") || literal.IndexOfAny(['{','}']) >= 0)
            throw new InvalidDataException("Use {filename} in clipboard.format");
        s.destinations = s.destinations.Where(d => d.enabled).ToArray();
        if (s.sources.Length == 0 || s.destinations.Length == 0)
            throw new InvalidDataException("Specify sources and at least one enabled destination");
        var paths = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var remote = new HashSet<string>(StringComparer.Ordinal);
        var names = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (var d in s.destinations)
        {
            if (d.type == "scp") Scp.Validate(d);
            else if (d.type is "local" or "smb" && d.host == "" && d.path == "")
                d.windows = Expand(d.windows);
            else throw new InvalidDataException("Check destination type and fields: " + d.name);
            if (string.IsNullOrWhiteSpace(d.name) || !names.Add(d.name) ||
                !(d.type == "scp" ? remote : paths).Add(d.Endpoint))
                throw new InvalidDataException("Check destination name and path: " + d.name);
        }
        foreach (var src in s.sources)
        {
            src.folder = Expand(src.folder);
            if (src.subfolder.Length != 0 && !Capture.ValidFolder(src.subfolder))
                throw new InvalidDataException("Invalid relative subfolder: " + src.subfolder);
            foreach (var dest in s.destinations.Where(d => d.type != "scp"))
                if (s.sources.Any(other => string.Equals(Expand(other.folder),
                    Path.GetFullPath(Path.Combine(dest.windows, src.subfolder)), StringComparison.OrdinalIgnoreCase)))
                    throw new InvalidDataException("Output directory must not be watched");
            if (!Directory.Exists(src.folder)) throw new DirectoryNotFoundException(src.folder);
            if (src.patterns.Length == 0 || paths.Contains(src.folder))
                throw new InvalidDataException("Check patterns and destination for " + src.folder);
        }
        return s;
    }
}

sealed class MonitorFiles : IDisposable
{
    readonly List<FileSystemWatcher> watchers = [];
    readonly ConcurrentQueue<(Source source, string path)> changes = new();
    readonly Action<Exception> report;
    readonly RetryOptions retry;
    readonly QueueStore store;
    readonly List<Capture> queue;
    readonly TimeProvider clock;
    readonly Dictionary<string, Incoming> incoming = new(StringComparer.OrdinalIgnoreCase);
    record Incoming(Capture Shot, DateTimeOffset Due, int Attempts = 0);
    Incoming? staging;
    Task? stageTask;
    readonly HashSet<Capture> dirty = [];
    DateTimeOffset nextSave;
    sealed class Worker(Destination target)
    {
        public readonly Destination Target = target;
        public Task? Copy;
        public Capture? Active;
        public int Failed;
        public string Status = "Ready";
    }
    readonly Worker[] workers;
    long sequence, lastSuccess;
    public string? NewestSource { get; private set; }
    public string? Newest { get; private set; }
    public int Count => queue.Sum(c => c.Pending.Count) + (incoming.Count + (staging == null ? 0 : 1)) * workers.Length;
    public bool CanReload => changes.IsEmpty && incoming.Count == 0 && staging == null && dirty.Count == 0
        && workers.All(w => w.Active == null) && (retry.persistent || queue.Count == 0);
    public bool HasFailures => workers.Any(w => w.Failed > 0);
    public bool Retrying => queue.Any(c => c.Order == 0 || c.Pending.Any(p => p.Attempts > 0))
        || incoming.Values.Any(i => i.Attempts > 0);
    public IEnumerable<string> Status => workers.Select(w =>
    {
        var pending = queue.SelectMany(c => c.Pending).Where(p => p.Matches(w.Target)).ToArray();
        var state = pending.Any(p => p.Attempts > 0) ? "Retrying" : w.Status;
        return $"{w.Target.name} [{w.Target.type}] — {state} ({pending.Length} pending, {w.Failed} failed)";
    });

    public MonitorFiles(Settings settings, Action<Exception> error, Action<Exception>? transferError = null,
        TimeProvider? time = null)
    {
        clock = time ?? TimeProvider.System;
        report = transferError ?? error;
        retry = settings.retry;
        store = new QueueStore(settings.QueueFolder, retry.persistent);
        queue = store.Restore(error);
        workers = settings.destinations.Select(d => new Worker(d)).ToArray();
        try
        {
            foreach (var src in settings.sources)
            {
                var watcher = new FileSystemWatcher(src.folder)
                {
                    NotifyFilter = NotifyFilters.FileName | NotifyFilters.LastWrite | NotifyFilters.Size
                };
                watchers.Add(watcher);
                void Changed(object sender, FileSystemEventArgs e)
                {
                    if (e.Name != null && src.Matches(e.Name)) changes.Enqueue((src, e.FullPath));
                }
                watcher.Created += Changed;
                watcher.Renamed += Changed;
                watcher.Changed += Changed;
                watcher.Error += (_, e) => error(e.GetException());
                watcher.EnableRaisingEvents = true;
            }
        }
        catch { Dispose(); throw; }
    }

    bool Expired(Capture c, DateTimeOffset now) => now - c.Created >= TimeSpan.FromDays(retry.max_age_days);

    void StageChanges(DateTimeOffset now)
    {
        while (changes.TryDequeue(out var change))
        {
            var (src, path) = change;
            var name = $"ss_{DateTime.Now:yyyyMMdd_HHmmss_fff}_{Guid.NewGuid().ToString("N")[..8]}{Path.GetExtension(path).ToLowerInvariant()}";
            var output = (src.subfolder == "" ? "" : src.subfolder + "/") +
                (src.preserve_name ? Path.GetFileName(path) : name);
            NewestSource = path;
            Newest = output;
            var shot = new Capture(name, now, workers.Select(w => new Delivery(w.Target.name, w.Target.Endpoint)).ToList())
                { Source = path, Order = ++sequence, Output = output };
            incoming[path] = new(shot, now.AddMilliseconds(600));
        }
        if (stageTask is { IsCompleted: false }) return;
        if (staging is Incoming item)
        {
            staging = null;
            var shot = item.Shot;
            if (stageTask!.Exception?.GetBaseException() is Exception ex)
            {
                if (!incoming.ContainsKey(shot.Source) && !Expired(shot, now) && retry.enabled && ex is not FileNotFoundException)
                    incoming[shot.Source] = item with { Attempts = item.Attempts + 1, Due = now + retry.Delay(item.Attempts + 1) };
                report(new IOException($"Staging {shot.Source}: {ex.Message}", ex));
            }
            else queue.Add(shot);
        }
        var next = incoming.Values.FirstOrDefault(i => i.Due <= now);
        if (next == null) return;
        incoming.Remove(next.Shot.Source);
        if (Expired(next.Shot, now)) return;
        staging = next;
        stageTask = Task.Run(() => store.Stage(next.Shot));
    }

    // Each destination has one independent I/O task. Only the timer edits receipts.
    public string? Tick()
    {
        var now = clock.GetUtcNow();
        StageChanges(now);
        string? latest = null;
        foreach (var w in workers)
        {
            if (w.Copy is { IsCompleted: false } || w.Active is not Capture done) continue;
            var p = done.Pending.Single(d => d.Matches(w.Target));
            if (w.Copy!.Exception?.GetBaseException() is Exception ex)
            {
                bool again = retry.enabled && !Expired(done, now) && ex is IOException or UnauthorizedAccessException;
                if (again) { p.Attempts++; p.LastFailure = now; }
                else { done.Pending.Remove(p); w.Failed++; }
                w.Status = again ? "Retrying" : "Failed";
                report(new IOException($"{p.Target} ({w.Status}) {done.Output}: {ex.Message}", ex));
            }
            else
            {
                done.Pending.Remove(p);
                w.Status = "Copied " + DateTime.Now.ToString("T");
                if (done.Order > lastSuccess && now - done.Created < TimeSpan.FromMinutes(1))
                {
                    lastSuccess = done.Order;
                    latest = done.Output;
                }
            }
            dirty.Add(done);
            w.Active = null;
            w.Copy = null;
        }
        foreach (var c in queue.Where(c => Expired(c, now) && !workers.Any(w => w.Active == c)))
        {
            foreach (var p in c.Pending)
            {
                var w = workers.FirstOrDefault(w => p.Matches(w.Target));
                if (w != null) { w.Failed++; w.Status = "Expired"; }
                report(new IOException($"{p.Target} (expired) {c.Output}"));
            }
            c.Pending.Clear();
            dirty.Add(c);
        }
        queue.RemoveAll(c => c.Pending.Count == 0);
        if (dirty.Count > 0 && now >= nextSave)
        {
            nextSave = now.AddSeconds(2);
            foreach (var shot in dirty.ToArray())
            {
                store.Save(shot);
                dirty.Remove(shot);
            }
            nextSave = now;
        }
        foreach (var w in workers)
        {
            if (w.Active != null) continue;
            var next = queue.FirstOrDefault(c => !Expired(c, now) && c.Pending.Any(p => p.Matches(w.Target)
                && (p.Attempts == 0 || now - p.LastFailure >= retry.Delay(p.Attempts))));
            if (next == null) continue;
            w.Status = "Copying";
            w.Active = next;
            w.Copy = Task.Run(() => w.Target.Copy(store.Payload(next), next));
        }
        return latest;
    }

    public void Dispose()
    {
        foreach (var w in watchers) w.Dispose();
        // Finish only local staging. SMB may be unavailable indefinitely.
        if (stageTask != null) try { stageTask.GetAwaiter().GetResult(); } catch (Exception e) { report(e); }
    }
}
