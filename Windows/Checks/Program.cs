using LibVLCSharp.Shared;
using System;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

static void Check(bool ok, string what)
{
    if (!ok) throw new Exception(what);
}

var stations = Station.Load();
Check(stations.Select(s => s.Id).Distinct().Count() == 13, "Station list");
var sample = Radio.Parse(stations[0].Playlist, """
#EXTM3U
#EXT-X-PROGRAM-DATE-TIME:2026-01-02T23:59:59Z
#EXTINF:6.4, no desc
a.ts
#EXTINF:6.4,
b.ts
""");
var boundary = DateTimeOffset.Parse("2026-01-03T00:00:05.400Z");
Check(sample[1].Start == boundary && sample[1].Url.AbsolutePath.EndsWith("/b.ts"), "Segment time and URL");
Check(Radio.Position(sample, boundary.AddMilliseconds(-1)) == 0 && Radio.Position(sample, boundary) == 1, "Seek boundary");
Check(Radio.Position(sample, DateTimeOffset.MinValue) == 0 && Radio.Position(sample, null) == 0, "Short playlist");
Console.WriteLine("Offline checks passed.");
if (!args.Contains("--live")) return;

await Parallel.ForEachAsync(stations, new ParallelOptions { MaxDegreeOfParallelism = 3 }, async (station, token) =>
{
    var parts = await Radio.Load(station, token);
    var shows = await Radio.Schedule(station, token);
    Check(shows.Length > 0 && parts.Count > 10, station.Name);
    var live = Radio.Position(parts, null);
    var earlier = Radio.Position(parts, parts[live].Start.AddMinutes(-30));
    Check(earlier < live, "Rewind");
    foreach (var i in new[] { earlier, live })
    {
        var stream = new Broadcast(station, parts, i);
        var bytes = await stream.Next(token);
        Check(bytes.Length > 188 && bytes[0] == 0x47 && bytes[188] == 0x47, station.Name + " TS data");
    }
    Console.WriteLine($"{station.Name}: {shows.Length} listings, {parts.Count} segments, live and rewind OK");
});

if (!args.Contains("--vlc")) return;
Core.Initialize("/Applications/VLC.app/Contents/MacOS/lib");
using var vlc = new LibVLC("--no-video", "--aout=dummy");
foreach (int minutes in new[] { 0, 30 })
{
    using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(45));
    var parts = await Radio.Load(stations[0], cts.Token);
    int index = Radio.Position(parts, minutes == 0 ? null : parts[^1].Start.AddMinutes(-minutes));
    using var input = new AudioInput(new Broadcast(stations[0], parts, index), cts.Token);
    using var media = new Media(vlc, input);
    media.AddOption(":demux=ts");
    using var player = new MediaPlayer(vlc);
    try
    {
        Check(player.Play(media), "Start");
        while (player.Time < 2000) await Task.Delay(250, cts.Token);
        player.SetPause(true);
        await Task.Delay(600, cts.Token);
        Check(player.State == VLCState.Paused, "Pause");
        player.SetPause(false);
        while (player.Time < (minutes == 0 ? 23000 : 8500)) await Task.Delay(250, cts.Token);
        Check(media.Statistics.DecodedAudio > 0, "Decoded audio");
        Console.WriteLine($"VLC: {minutes} minutes back, pause/resume and decode passed");
    }
    finally { cts.Cancel(); player.Stop(); }
}
