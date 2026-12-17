using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Net.Http;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

record Station(string Id, string Pool, string Name, string Color)
{
    public static Station[] Load(string? path = null)
    {
        var stations = new List<Station>();
        var ids = new HashSet<string>();
        foreach (var line in File.ReadLines(path ?? Path.Combine(AppContext.BaseDirectory, "Stations.txt")))
        {
            var fields = line.Split((char[]?)null, 5, StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);
            if (fields.Length != 5 || !fields[0].All(c => char.IsAsciiLetterOrDigit(c) || c is '_' or '-') ||
                !fields[1].All(char.IsAsciiDigit) || fields[3].Length != 6 ||
                !fields[3].All(char.IsAsciiHexDigit) || !ids.Add(fields[0])) continue;
            stations.Add(new Station(fields[0], fields[1], fields[4], "#" + fields[3]));
        }
        if (stations.Count == 0) throw new InvalidDataException("Stations.txt contains no usable stations.");
        return stations.ToArray();
    }

    public Uri Playlist => new($"https://as-hls-ww-live.akamaized.net/pool_{Pool}/live/ww/{Id}/{Id}.isml/{Id}-audio=320000.m3u8");
}

record FollowedShow(string StationId, string SeriesId, string Name);

record Show(DateTimeOffset Start, DateTimeOffset End, string Title, string Name, string? SeriesId, Uri? Image)
{
    public string Label => $"{Start.LocalDateTime:ddd HH:mm}    {Title}";
}

// A background guide refresh must not supersede the listener's playback choice.
sealed class ReplayLookup
{
    CancellationTokenSource? pending;
    public CancellationToken Begin()
    {
        Cancel();
        pending = new();
        return pending.Token;
    }
    public void Cancel()
    {
        pending?.Cancel();
        pending?.Dispose();
        pending = null;
    }
}

sealed class FollowingLibrary(string path)
{
    bool unreadable, needsBackup;
    string? snapshot;

    public List<FollowedShow> Load()
    {
        if (!File.Exists(path))
        {
            snapshot = null;
            unreadable = needsBackup = false;
            return [];
        }
        unreadable = true;
        snapshot = File.ReadAllText(path);
        using var doc = JsonDocument.Parse(snapshot);
        var entries = new List<FollowedShow>();
        foreach (var row in doc.RootElement.EnumerateArray())
        {
            try
            {
                var show = row.Deserialize<FollowedShow>();
                if (show is { Name.Length: > 0, StationId.Length: > 0, SeriesId.Length: > 0 })
                    entries.Add(show);
            }
            catch (JsonException) { }
        }
        needsBackup = entries.Count != doc.RootElement.GetArrayLength();
        unreadable = false;
        return entries.DistinctBy(s => (s.StationId, s.SeriesId)).ToList();
    }

    public void Save(List<FollowedShow> entries)
    {
        if (unreadable) throw new InvalidDataException("Following file needs recovery.");
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        // Serialise the comparison and replacement across Relay instances.
        using var gate = new FileStream(path + ".lock", FileMode.OpenOrCreate, FileAccess.ReadWrite,
                                        FileShare.None, 1, FileOptions.DeleteOnClose);
        var current = File.Exists(path) ? File.ReadAllText(path) : null;
        if (current != snapshot)
            throw new InvalidDataException("Following changed in another window. Restart Relay to load the latest list.");
        var temp = path + "." + Guid.NewGuid() + ".tmp";
        try
        {
            var saved = JsonSerializer.Serialize(entries);
            File.WriteAllText(temp, saved);
            if (needsBackup) File.Copy(path, path + "." + Guid.NewGuid() + ".bak");
            File.Move(temp, path, snapshot != null);
            snapshot = saved;
            needsBackup = false;
        }
        finally { File.Delete(temp); }
    }
}

sealed class VolumeSetting(string path)
{
    public int Read()
    {
        try
        {
            if (File.Exists(path) && int.TryParse(File.ReadAllText(path), out int level))
                return Math.Clamp(level, 0, 100);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
        return 100;
    }

    public void Save(int level)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        File.WriteAllText(path, Math.Clamp(level, 0, 100).ToString(CultureInfo.InvariantCulture));
    }
}

enum PlayerAction { Toggle, Back, Forward, Live }

static class PlayerShortcuts
{
    public static PlayerAction? Resolve(string key, bool controlOnly, bool editing, bool repeat)
    {
        if (!controlOnly || editing || repeat) return null;
        return key switch
        {
            "P" => PlayerAction.Toggle,
            "Left" => PlayerAction.Back,
            "Right" => PlayerAction.Forward,
            "L" => PlayerAction.Live,
            _ => null
        };
    }
}

sealed class SleepTimer
{
    public DateTimeOffset? Deadline { get; private set; }
    public void Set(DateTimeOffset now, int? minutes) => Deadline = minutes is int m ? now.AddMinutes(m) : null;

    public void Tick(DateTimeOffset now, Action pause)
    {
        if (Deadline is not DateTimeOffset end || now < end) return;
        Deadline = null;
        pause();
    }
}

record Segment(DateTimeOffset Start, Uri Url, TimeSpan Duration);

static class Radio
{
    public static readonly HttpClient Client = new() { Timeout = TimeSpan.FromSeconds(15) };
    static Radio() => Client.DefaultRequestHeaders.UserAgent.ParseAdd("Relay/0.1 (BBC radio player)");

    static TimeZoneInfo London => TimeZoneInfo.FindSystemTimeZoneById("Europe/London");
    static DateTime ScheduleDay(DateTimeOffset now) => TimeZoneInfo.ConvertTime(now, London).Date;

    internal static string ScheduleUrl(Station station, DateTime date) =>
        FormattableString.Invariant($"https://rms.api.bbc.co.uk/v2/broadcasts?service={station.Id}&date={date:yyyy-MM-dd}&limit=100");

    public static DateTimeOffset NextRefresh(DateTimeOffset now)
    {
        var next = now.AddMinutes(10);
        DateTimeOffset midnight = TimeZoneInfo.ConvertTimeToUtc(ScheduleDay(now).AddDays(1), London);
        return next < midnight ? next : midnight;
    }

    public static async Task<Show[]> Schedule(Station station, CancellationToken token, Show[]? cached = null)
    {
        var day = ScheduleDay(DateTimeOffset.UtcNow);
        async Task<List<Show>> Fetch(DateTime date)
        {
            var url = ScheduleUrl(station, date);
            return ParseSchedule(station, await Client.GetStringAsync(url, token));
        }
        return await CombineDays(Fetch(day.AddDays(-1)), Fetch(day), token, cached, day);
    }

    internal static async Task<Show[]> CombineDays(Task<List<Show>> previous, Task<List<Show>> today,
                                                   CancellationToken token, Show[]? cached = null, DateTime? day = null)
    {
        async Task<List<Show>?> Available(Task<List<Show>> request)
        {
            try { return await request; }
            catch (Exception error) when (error is HttpRequestException or JsonException or TaskCanceledException)
            {
                token.ThrowIfCancellationRequested();
                return null;
            }
        }
        var days = await Task.WhenAll(Available(previous), Available(today));
        token.ThrowIfCancellationRequested();
        if (days.All(rows => rows is not { Count: > 0 })) throw new InvalidDataException("Schedule unavailable.");
        // Both BBC days can list the same slot with different programme details.
        // Prefer today's response, then yesterday's, then the missing day's cache.
        var slots = new Dictionary<DateTimeOffset, Show>();
        foreach (var listings in days.OfType<List<Show>>())
            foreach (var show in listings) slots[show.Start] = show;
        if (cached != null && day.HasValue)
        {
            for (int i = 0; i < days.Length; i++)
            {
                if (days[i] is { Count: > 0 }) continue;
                var missing = day.Value.AddDays(i - 1);
                foreach (var show in cached.Where(s => ScheduleDay(s.Start) == missing))
                    slots.TryAdd(show.Start, show);
            }
        }
        return slots.Values.OrderBy(s => s.Start).ToArray();
    }

    public static List<Show> ParseSchedule(Station station, string json)
    {
        using var doc = JsonDocument.Parse(json);
        var shows = new List<Show>();
        static JsonElement Field(JsonElement row, string key) =>
            row.ValueKind == JsonValueKind.Object && row.TryGetProperty(key, out var value) ? value : default;
        static string? Text(JsonElement row, string key) =>
            Field(row, key) is { ValueKind: JsonValueKind.String } value ? value.GetString() : null;
        static bool Timestamp(JsonElement row, string key, out DateTimeOffset time)
        {
            time = default;
            var field = Field(row, key);
            return field.ValueKind == JsonValueKind.String && field.TryGetDateTimeOffset(out time);
        }

        var data = Field(doc.RootElement, "data");
        if (data.ValueKind != JsonValueKind.Array) throw new JsonException("Missing schedule data.");
        foreach (var b in data.EnumerateArray())
        {
            if (Text(b, "service_id") != station.Id || !Timestamp(b, "start", out var start) ||
                !Timestamp(b, "end", out var end) || end <= start) continue;
            var programme = Field(b, "programme");
            var titles = Field(programme, "titles");
            if (Text(titles, "primary") is not { Length: > 0 } name) continue;
            var title = Text(titles, "secondary") is { Length: > 0 } episode ? name + " — " + episode : name;
            string? series = null;
            var parents = Field(programme, "ancestors");
            if (parents.ValueKind == JsonValueKind.Array)
                foreach (var parent in parents.EnumerateArray())
                {
                    var type = Text(parent, "type");
                    if (type is not ("brand" or "series") || Text(parent, "id") is not { Length: > 0 } id) continue;
                    series = id;
                    if (type == "brand") break;
                }
            Uri? image = null;
            var images = Field(programme, "images");
            if (images.ValueKind == JsonValueKind.Array)
                foreach (var art in images.EnumerateArray())
                {
                    if (!Uri.TryCreate(Text(art, "url")?.Replace("{recipe}", "640x360"), UriKind.Absolute, out var uri)
                        || uri.Scheme != "https" || !uri.Host.EndsWith(".bbci.co.uk", StringComparison.OrdinalIgnoreCase)) continue;
                    image = uri;
                    break;
                }
            shows.Add(new(start, end, title, name, series, image));
        }
        return shows;
    }

    public static IEnumerable<Show> Recent(Show[] shows, DateTimeOffset now, string query = "")
    {
        var terms = query.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries);
        var compare = CultureInfo.CurrentCulture.CompareInfo;
        const CompareOptions options = CompareOptions.IgnoreCase | CompareOptions.IgnoreNonSpace;
        var cutoff = now.AddHours(-6);
        for (int i = shows.Length - 1; i >= 0; i--)
        {
            var show = shows[i];
            if (show.Start <= cutoff) yield break;
            if (show.Start <= now && terms.All(term => compare.IndexOf(show.Title, term, options) >= 0))
                yield return show;
        }
    }

    public static Show? Latest(Show[] shows, string series, DateTimeOffset now) =>
        Recent(shows, now).FirstOrDefault(s => s.SeriesId == series);

    public static DateTimeOffset? Skip(DateTimeOffset? position, int seconds, DateTimeOffset now)
    {
        var target = (position ?? now).AddSeconds(seconds);
        return seconds > 0 && target >= now.AddSeconds(-20) ? null : target;
    }

    public static string Delay(double seconds) => seconds switch
    {
        < 35 => "Live",
        < 60 => $"−{(int)seconds} sec behind live",
        _ => $"−{(int)(seconds / 60)} min behind live"
    };

    public static List<Segment> Parse(Uri playlist, string body)
    {
        var parts = new List<Segment>();
        DateTimeOffset? start = null;
        var duration = TimeSpan.Zero;
        bool gap = false;
        foreach (var raw in body.Split('\n'))
        {
            var line = raw.Trim();
            if (line.StartsWith("#EXT-X-PROGRAM-DATE-TIME:"))
                start = DateTimeOffset.Parse(line[(line.IndexOf(':') + 1)..], CultureInfo.InvariantCulture);
            else if (line == "#EXT-X-GAP") gap = true;
            else if (line.StartsWith("#EXTINF:"))
                duration = TimeSpan.FromSeconds(double.Parse(line[8..].Split(',')[0], CultureInfo.InvariantCulture));
            else if (line.Length > 0 && line[0] != '#')
            {
                var url = new Uri(playlist, line);
                if (start == null || duration <= TimeSpan.Zero || url.Scheme != "https" || url.Host != playlist.Host)
                    throw new InvalidDataException("Unexpected BBC stream format.");
                if (!gap) parts.Add(new(start.Value, url, duration));
                gap = false;
                start += duration;
                duration = TimeSpan.Zero;
            }
        }
        if (parts.Count == 0) throw new InvalidDataException("Empty playlist.");
        return parts;
    }

    public static Task<List<Segment>> Load(Station station, CancellationToken token,
        Func<Station, CancellationToken, Task<List<Segment>>>? load = null) =>
        Retry(() => (load ?? LoadOnce)(station, token), token);

    internal static async Task<T> Retry<T>(Func<Task<T>> request, CancellationToken token)
    {
        for (int attempt = 0; ; attempt++)
        {
            token.ThrowIfCancellationRequested();
            try
            {
                var result = await request();
                token.ThrowIfCancellationRequested();
                return result;
            }
            catch (Exception error) when (attempt < 2 && !token.IsCancellationRequested &&
                (error is TaskCanceledException || error is HttpRequestException http &&
                (http.StatusCode == null || (int)http.StatusCode >= 500 || (int)http.StatusCode == 408)))
            {
                await Task.Delay(250 << attempt, token);
            }
        }
    }

    static async Task<List<Segment>> LoadOnce(Station station, CancellationToken token) =>
        Parse(station.Playlist, await Client.GetStringAsync(station.Playlist, token));

    public static double RewindMinutes(List<Segment> parts, DateTimeOffset now) =>
        Math.Clamp((now - parts[0].Start).TotalMinutes, 0, 360);

    public static bool CanStart(List<Segment> parts, DateTimeOffset? target, bool requireStart)
    {
        if (!requireStart || target == null) return true;
        var part = parts[Position(parts, target)];
        return target >= part.Start && target < part.Start + part.Duration;
    }

    public static int Position(List<Segment> parts, DateTimeOffset? target) =>
        target == null ? Math.Max(0, parts.Count - 3) :
        Math.Max(0, parts.FindLastIndex(s => s.Start <= target));
}

// Feed consecutive MPEG-TS segments to VLC. Keep the buffer bounded even when paused.
class Broadcast(Station station, List<Segment> parts, int index,
                Func<Uri, CancellationToken, Task<byte[]>>? fetch = null,
                Func<Station, CancellationToken, Task<List<Segment>>>? reload = null)
{
    public async Task<byte[]> Next(CancellationToken token)
    {
        if (index == parts.Count)
        {
            var last = parts[^1].Start;
            for (int attempt = 0; ; attempt++)
            {
                var updated = await Radio.Load(station, token, reload);
                int next = updated.FindIndex(s => s.Start > last);
                if (next >= 0)
                {
                    parts = updated;
                    index = next;
                    break;
                }
                if (attempt >= 10) throw new IOException("Stream stopped updating.");
                await Task.Delay(1500, token);
            }
        }
        var url = parts[index].Url;
        var audio = await Radio.Retry(async () =>
        {
            var bytes = await (fetch ?? Radio.Client.GetByteArrayAsync)(url, token);
            // The player uses the MPEG-TS demuxer. A successful HTTP response can
            // still contain an error page or end in the middle of a packet.
            const int packet = 188;
            if (bytes.Length < packet * 2 || bytes.Length % packet != 0)
                throw new HttpRequestException("Invalid audio segment.");
            for (int offset = 0; offset < bytes.Length; offset += packet)
                if (bytes[offset] != 0x47) throw new HttpRequestException("Missing MPEG-TS packet boundary.");
            return bytes;
        }, token);
        index++;
        return audio;
    }
}
