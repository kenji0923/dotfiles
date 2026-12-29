using System.Text.Json;
using System.Text.Json.Serialization;

public sealed class RetryOptions
{
    public bool enabled { get; set; } = true;
    public bool persistent { get; set; } = true;
    public int initial_interval_seconds { get; set; } = 1;
    public int max_interval_seconds { get; set; } = 300;
    public int max_age_days { get; set; } = 7;

    public void Validate()
    {
        if (initial_interval_seconds < 1 || max_interval_seconds < initial_interval_seconds ||
            max_interval_seconds > 86400 || max_age_days is < 1 or > 3650)
            throw new InvalidDataException("retry: require 1 <= initial_interval_seconds <= max_interval_seconds <= 86400 and 1 <= max_age_days <= 3650");
    }

    public TimeSpan Delay(int attempts) => TimeSpan.FromSeconds(Math.Min(max_interval_seconds,
        (long)initial_interval_seconds << Math.Clamp(attempts - 1, 0, 17)));
}

sealed record Delivery(string Target, string Folder)
{
    public int Attempts { get; set; }
    public DateTimeOffset LastFailure { get; set; }
    public bool Matches(Destination d) => Target.Equals(d.name, StringComparison.OrdinalIgnoreCase)
        && Folder.Equals(d.Endpoint, d.type == "scp" ? StringComparison.Ordinal : StringComparison.OrdinalIgnoreCase);
}

sealed record Capture(string Name, DateTimeOffset Created, List<Delivery> Pending)
{
    // Name is always a unique spool ID, even when two files share the same basename.
    public string Output { get; init; } = Name;
    public static bool ValidFolder(string value) => value.Split('/').All(part =>
        part is not ("." or ".." or "") && System.Text.RegularExpressions.Regex.IsMatch(part, @"\A[A-Za-z0-9_.-]+\z"));
    public static bool Valid(string value)
    {
        var slash = value.LastIndexOf('/');
        var file = value[(slash + 1)..];
        return (slash < 0 || ValidFolder(value[..slash])) && file.IndexOfAny(Path.GetInvalidFileNameChars()) < 0
            && !file.Any(char.IsControl) && Path.GetExtension(file).ToLowerInvariant() is ".png" or ".jpg" or ".jpeg" or ".webp";
    }
    [JsonIgnore] public long Order { get; init; } // Restored captures never update the clipboard.
    [JsonIgnore] public string Source { get; init; } = "";
}

// One snapshot and one atomically replaced receipt per screenshot. No network I/O here.
sealed class QueueStore(string folder, bool persistent)
{
    public string Payload(Capture c) => persistent ? Path.Combine(folder, c.Name + ".bin") : c.Source;
    string Receipt(Capture c) => Path.Combine(folder, c.Name + ".json");

    public void Stage(Capture c)
    {
        using var input = File.Open(c.Source, FileMode.Open, FileAccess.Read, FileShare.Read);
        if (input.Length == 0) throw new IOException("Empty image");
        if (!persistent) return;
        Directory.CreateDirectory(folder);
        var path = Payload(c);
        using (var output = File.Create(path))
        {
            input.CopyTo(output);
            output.Flush(true);
        }
        Save(c);
    }

    public void Save(Capture c)
    {
        if (!persistent) return;
        var file = Receipt(c);
        if (c.Pending.Count == 0)
        {
            File.Delete(file);
            File.Delete(Payload(c));
            return;
        }
        using (var output = File.Create(file + ".tmp"))
        {
            JsonSerializer.Serialize(output, c);
            output.Flush(true);
        }
        File.Move(file + ".tmp", file, true);
    }

    public List<Capture> Restore(Action<Exception> error)
    {
        var result = new List<Capture>();
        if (!persistent || !Directory.Exists(folder)) return result;
        foreach (var file in Directory.EnumerateFiles(folder, "ss_*.json"))
        {
            try
            {
                var c = JsonSerializer.Deserialize<Capture>(File.ReadAllBytes(file));
                if (c == null || c.Name + ".json" != Path.GetFileName(file) || c.Pending == null || c.Output == null || !Capture.Valid(c.Output) ||
                    c.Pending.Any(p => p?.Target == null || p.Folder == null) || !File.Exists(Payload(c)))
                    throw new InvalidDataException("Invalid queue item or missing snapshot");
                result.Add(c);
            }
            catch (Exception e) { error(new IOException($"{file}: {e.Message}", e)); }
        }
        // Interrupted staging or cleanup never leaves an untracked image indefinitely.
        foreach (var path in Directory.EnumerateFiles(folder, "ss_*.bin"))
            if (!File.Exists(Path.ChangeExtension(path, ".json"))) File.Delete(path);
        foreach (var path in Directory.EnumerateFiles(folder, "ss_*.json.tmp")) File.Delete(path);
        return result.OrderBy(c => c.Created).ToList();
    }
}
