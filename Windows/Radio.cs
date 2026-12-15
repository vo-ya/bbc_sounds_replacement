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
    public static Station[] Load() =>
        File.ReadLines(Path.Combine(AppContext.BaseDirectory, "Stations.txt"))
            .Select(line => line.Split(' ', 5))
            .Select(f => new Station(f[0], f[1], f[4], "#" + f[3])).ToArray();

    public Uri Playlist => new($"https://as-hls-ww-live.akamaized.net/pool_{Pool}/live/ww/{Id}/{Id}.isml/{Id}-audio=320000.m3u8");
}

record FollowedShow(string StationId, string SeriesId, string Name);

record Show(DateTimeOffset Start, DateTimeOffset End, string Title, string Name, string? SeriesId, Uri? Image)
{
    public string Label => $"{Start.LocalDateTime:ddd HH:mm}    {Title}";
}

record Segment(DateTimeOffset Start, Uri Url);

static class Radio
{
    public static readonly HttpClient Client = new() { Timeout = TimeSpan.FromSeconds(15) };
    static Radio() => Client.DefaultRequestHeaders.UserAgent.ParseAdd("Relay/0.1 (BBC radio player)");

    public static async Task<Show[]> Schedule(Station station, CancellationToken token)
    {
        var london = TimeZoneInfo.FindSystemTimeZoneById("Europe/London");
        var day = TimeZoneInfo.ConvertTime(DateTimeOffset.UtcNow, london).Date;
        async Task<List<Show>> Fetch(DateTime date)
        {
            var url = $"https://rms.api.bbc.co.uk/v2/broadcasts?service={station.Id}&date={date:yyyy-MM-dd}&limit=100";
            return ParseSchedule(station, await Client.GetStringAsync(url, token));
        }
        return await CombineDays(Fetch(day.AddDays(-1)), Fetch(day), token);
    }

    internal static async Task<Show[]> CombineDays(Task<List<Show>> previous, Task<List<Show>> today,
                                                   CancellationToken token)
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
        var rows = days.OfType<List<Show>>().SelectMany(d => d).Distinct().OrderBy(s => s.Start).ToArray();
        if (rows.Length == 0) throw new InvalidDataException("Schedule unavailable.");
        return rows;
    }

    public static List<Show> ParseSchedule(Station station, string json)
    {
        using var doc = JsonDocument.Parse(json);
        var shows = new List<Show>();
        foreach (var b in doc.RootElement.GetProperty("data").EnumerateArray())
        {
            if (b.GetProperty("service_id").GetString() != station.Id) continue;
            var programme = b.GetProperty("programme");
            var titles = programme.GetProperty("titles");
            var name = titles.GetProperty("primary").GetString() ?? station.Name;
            var title = name;
            if (titles.TryGetProperty("secondary", out var sub) && sub.GetString() is { Length: > 0 } episode)
                title += " — " + episode;
            string? series = null;
            if (programme.TryGetProperty("ancestors", out var parents) && parents.ValueKind == JsonValueKind.Array)
                foreach (var parent in parents.EnumerateArray())
                {
                    if (!parent.TryGetProperty("type", out var type) || type.GetString() is not ("brand" or "series")
                        || !parent.TryGetProperty("id", out var id)) continue;
                    series = id.GetString();
                    if (type.GetString() == "brand") break;
                }
            Uri? image = null;
            if (programme.TryGetProperty("images", out var images) && images.ValueKind == JsonValueKind.Array &&
                images.GetArrayLength() > 0 && images[0].TryGetProperty("url", out var url) &&
                Uri.TryCreate(url.GetString()?.Replace("{recipe}", "640x360"), UriKind.Absolute, out var uri)
                && uri.Scheme == "https" && uri.Host.EndsWith(".bbci.co.uk", StringComparison.OrdinalIgnoreCase))
                image = uri;
            shows.Add(new(b.GetProperty("start").GetDateTimeOffset(), b.GetProperty("end").GetDateTimeOffset(),
                          title, name, series, image));
        }
        return shows;
    }

    public static Show? Latest(Show[] shows, string series, DateTimeOffset now) =>
        shows.LastOrDefault(s => s.SeriesId == series && s.Start <= now && s.Start > now.AddHours(-6));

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
        foreach (var raw in body.Split('\n'))
        {
            var line = raw.Trim();
            if (line.StartsWith("#EXT-X-PROGRAM-DATE-TIME:"))
                start = DateTimeOffset.Parse(line[(line.IndexOf(':') + 1)..], CultureInfo.InvariantCulture);
            else if (line.StartsWith("#EXTINF:"))
                duration = TimeSpan.FromSeconds(double.Parse(line[8..].Split(',')[0], CultureInfo.InvariantCulture));
            else if (line.Length > 0 && line[0] != '#')
            {
                var url = new Uri(playlist, line);
                if (start == null || duration <= TimeSpan.Zero || url.Scheme != "https" || url.Host != playlist.Host)
                    throw new InvalidDataException("Unexpected BBC stream format.");
                parts.Add(new(start.Value, url));
                start += duration;
                duration = TimeSpan.Zero;
            }
        }
        if (parts.Count == 0) throw new InvalidDataException("Empty playlist.");
        return parts;
    }

    public static async Task<List<Segment>> Load(Station station, CancellationToken token) =>
        Parse(station.Playlist, await Client.GetStringAsync(station.Playlist, token));

    public static int Position(List<Segment> parts, DateTimeOffset? target) =>
        target == null ? Math.Max(0, parts.Count - 3) :
        Math.Max(0, parts.FindLastIndex(s => s.Start <= target));
}

// Feed consecutive MPEG-TS segments to VLC. Keep the buffer bounded even when paused.
class Broadcast(Station station, List<Segment> parts, int index)
{
    public async Task<byte[]> Next(CancellationToken token)
    {
        if (index == parts.Count)
        {
            var last = parts[^1].Start;
            for (int attempt = 0; ; attempt++)
            {
                parts = await Radio.Load(station, token);
                index = parts.FindIndex(s => s.Start > last);
                if (index >= 0) break;
                if (attempt >= 10) throw new IOException("Stream stopped updating.");
                await Task.Delay(1500, token);
            }
        }
        var audio = await Radio.Client.GetByteArrayAsync(parts[index].Url, token);
        index++;
        return audio;
    }
}
