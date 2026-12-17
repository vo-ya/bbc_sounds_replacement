using LibVLCSharp.Shared;
using System;
using System.Linq;
using System.IO;
using System.Globalization;
using System.Threading;
using System.Threading.Tasks;

static void Check(bool ok, string what)
{
    if (!ok) throw new Exception(what);
}

static byte[] TransportStream(byte marker)
{
    var bytes = new byte[188 * 2];
    bytes[0] = bytes[188] = 0x47;
    bytes[1] = marker;
    return bytes;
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
var gapped = Radio.Parse(stations[0].Playlist, """
#EXTM3U
#EXT-X-PROGRAM-DATE-TIME:2026-01-02T23:59:59Z
#EXTINF:6.4,
a.ts
#EXTINF:6.4,
#EXT-X-GAP
missing.ts
#EXT-X-PROGRAM-DATE-TIME:2026-01-03T00:00:20Z
#EXTINF:6.4,
b.ts
""");
var afterGap = DateTimeOffset.Parse("2026-01-03T00:00:20Z");
Check(!Radio.CanStart(gapped, boundary, true), "Do not replay a missing segment");
Check(!Radio.CanStart(gapped, afterGap.AddSeconds(-1), true), "Do not replay across a timestamp gap");
Check(Radio.CanStart(gapped, boundary.AddMilliseconds(-1), true) && Radio.CanStart(gapped, afterGap, true),
      "Both sides of the gap remain playable");
Check(gapped.Count == 2 && gapped[Radio.Position(gapped, afterGap)].Url.AbsolutePath.EndsWith("/b.ts"),
      "Omit unavailable segment URLs");
var originalCulture = CultureInfo.CurrentCulture;
try
{
    CultureInfo.CurrentCulture = CultureInfo.GetCultureInfo("th-TH");
    Check(Radio.ScheduleUrl(stations[0], boundary.UtcDateTime.Date).Contains("date=2026-01-03&"),
          "Use Gregorian BBC dates with a Buddhist system calendar");
}
finally { CultureInfo.CurrentCulture = originalCulture; }
foreach (var midnight in new[] { "2026-01-03T00:00:00Z", "2026-06-01T23:00:00Z",
                                  "2026-03-29T23:00:00Z", "2026-10-26T00:00:00Z" })
{
    var londonStart = DateTimeOffset.Parse(midnight);
    Check(Radio.NextRefresh(londonStart.AddMinutes(-3)) == londonStart, "Refresh at London midnight");
    Check(Radio.NextRefresh(londonStart) == londonStart.AddMinutes(10), "Normal refresh interval");
}
Check(sample[1].Start == boundary && sample[1].Url.AbsolutePath.EndsWith("/b.ts"), "Segment time and URL");
Check(Radio.Position(sample, boundary.AddMilliseconds(-1)) == 0 && Radio.Position(sample, boundary) == 1, "Seek boundary");
Check(Radio.Position(sample, DateTimeOffset.MinValue) == 0 && Radio.Position(sample, null) == 0, "Short playlist");
int connections = 0;
var connected = await Radio.Load(stations[0], default, (station, _) =>
{
    Check(station == stations[0], "Retry the requested station");
    if (++connections == 1) throw new System.Net.Http.HttpRequestException("Outage", null, System.Net.HttpStatusCode.ServiceUnavailable);
    return Task.FromResult(sample);
});
Check(connected == sample && connections == 2, "Retry first connection after a 503");
int deniedConnections = 0;
try
{
    await Radio.Load(stations[0], default, (_, _) =>
    {
        deniedConnections++;
        throw new System.Net.Http.HttpRequestException("Denied", null, System.Net.HttpStatusCode.Forbidden);
    });
}
catch (System.Net.Http.HttpRequestException) { }
Check(deniedConnections == 1, "Do not retry denied initial requests");
try
{
    await Radio.Load(stations[0], new CancellationToken(true), (_, _) => throw new Exception("Unexpected fetch"));
    throw new Exception("Missing cancellation");
}
catch (OperationCanceledException) { }
int requests = 0;
var retry = new Broadcast(stations[0], sample, 0, (url, _) =>
{
    if (++requests == 1) throw new System.Net.Http.HttpRequestException();
    return Task.FromResult(TransportStream((byte)(url == sample[0].Url ? 1 : 2)));
});
Check((await retry.Next(default))[1] == 1 && (await retry.Next(default))[1] == 2 && requests == 3, "Retry without skipping");
using (var cancelled = new CancellationTokenSource())
{
    var late = new TaskCompletionSource<byte[]>(TaskCreationOptions.RunContinuationsAsynchronously);
    var started = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
    var switched = new Broadcast(stations[0], sample, 0, (_, _) =>
    {
        started.TrySetResult();
        return late.Task;
    });
    using var input = new AudioInput(switched, cancelled.Token);
    var buffer = System.Runtime.InteropServices.Marshal.AllocHGlobal(32);
    System.Runtime.InteropServices.Marshal.WriteByte(buffer, 0x55);
    var read = Task.Run(() => input.Read(buffer, 32));
    try
    {
        await started.Task.WaitAsync(TimeSpan.FromSeconds(3));
        cancelled.Cancel();
        late.SetResult(TransportStream(7));
        Check(await read == 0 && System.Runtime.InteropServices.Marshal.ReadByte(buffer) == 0x55,
              "Never deliver data from a cancelled station to the native buffer");
    }
    finally
    {
        cancelled.Cancel();
        late.TrySetCanceled();
        await read;
        System.Runtime.InteropServices.Marshal.FreeHGlobal(buffer);
    }
}
int payloads = 0;
var damaged = new Broadcast(stations[0], sample, 0, (url, _) =>
{
    Check(url == sample[0].Url, "Keep the same segment on invalid audio");
    return Task.FromResult(++payloads switch
    {
        1 => "<html>Service unavailable</html>"u8.ToArray(),
        2 => TransportStream(1)[..^1],
        _ => TransportStream(2)
    });
});
Check((await damaged.Next(default)).SequenceEqual(TransportStream(2)) && payloads == 3, "Retry invalid segment bodies");
var corruptTail = TransportStream(4).Concat(new byte[188]).ToArray();
int replacedTail = 0;
var damagedPacket = new Broadcast(stations[0], sample, 0, (url, _) =>
{
    Check(url == sample[0].Url, "Retry the segment with a missing packet boundary");
    return Task.FromResult(++replacedTail == 1 ? corruptTail : TransportStream(5));
});
Check((await damagedPacket.Next(default)).SequenceEqual(TransportStream(5)) && replacedTail == 2,
      "Corrupt later packets must not reach VLC");
int invalid = 0;
var broken = new Broadcast(stations[0], sample, 0, (_, _) =>
{
    invalid++;
    return Task.FromResult(new byte[188 * 2]);
});
try { await broken.Next(default); throw new Exception("Accepted invalid data"); }
catch (System.Net.Http.HttpRequestException) { }
Check(invalid == 3, "Bounded retries on persistent corruption");
requests = 0;
var denied = new Broadcast(stations[0], sample, 0, (_, _) =>
{
    requests++;
    throw new System.Net.Http.HttpRequestException("Denied", null, System.Net.HttpStatusCode.Forbidden);
});
try { await denied.Next(default); } catch (System.Net.Http.HttpRequestException) { }
try { await denied.Next(new CancellationToken(true)); } catch (OperationCanceledException) { }
Check(requests == 1, "No retry for denied or cancelled streams");
int refreshes = 0;
var nextSegment = new Segment(boundary.AddSeconds(6.4), new Uri(stations[0].Playlist, "c.ts"), TimeSpan.FromSeconds(6.4));
var rolling = new Broadcast(stations[0], sample, 1,
    (url, _) => Task.FromResult(TransportStream((byte)(url == nextSegment.Url ? 3 : 2))),
    (_, _) =>
    {
        if (++refreshes == 1) throw new System.Net.Http.HttpRequestException("Temporary outage");
        return Task.FromResult(new[] { sample[1], nextSegment }.ToList());
    });
Check((await rolling.Next(default))[1] == 2 && (await rolling.Next(default))[1] == 3 && refreshes == 2,
      "Continue at the first new segment after a transient playlist outage");
try { await rolling.Next(new CancellationToken(true)); throw new Exception("Cancellation ignored"); }
catch (OperationCanceledException) { }
Check(refreshes == 2, "Cancellation prevents another playlist request");
Check(Radio.RewindMinutes(sample, sample[0].Start.AddMinutes(42)) == 42, "Short rewind window");
Check(Radio.RewindMinutes(sample, sample[0].Start.AddHours(8)) == 360, "Rewind cap");
Check(!Radio.CanStart(sample, sample[0].Start.AddSeconds(-1), true), "Expired replay");
Check(Radio.CanStart(sample, sample[0].Start, true) && Radio.CanStart(sample, null, false), "Available replay");
var schedule = Radio.ParseSchedule(stations[0], """
{"data":[null, {}, {"service_id":"bbc_radio_fourfm","start":"bad"},
 {"service_id":"bbc_radio_fourfm","start":"2026-01-02T23:00:00Z","end":"2026-01-02T22:00:00Z","programme":{"titles":{"primary":"Invalid"}}},
 {"service_id":"bbc_radio_fourfm","start":"2026-01-02T23:00:00Z","end":"2026-01-03T00:01:00Z",
  "programme":{"titles":{"primary":"News","secondary":"Tonight"},
  "ancestors":[null,{"type":"series","id":"a"},{"type":"brand","id":"b"}],
  "images":[null,{"url":123},{"url":"https://invalid.example/cover.jpg"},{"url":"https://ichef.bbci.co.uk/images/ic/{recipe}/cover.jpg"}]}},
 {"service_id":"bbc_radio_fourfm","start":"2026-01-03T00:01:00Z","end":"2026-01-03T00:30:00Z",
  "programme":{"titles":{"primary":"Music"}}}
]}
""").ToArray();
Check(schedule.Length == 2, "Malformed rows isolated");
Check(schedule[0].Name == "News" && schedule[0].Title == "News — Tonight" && schedule[0].SeriesId == "b", "Follow brand");
Check(schedule[0].Image?.AbsolutePath == "/images/ic/640x360/cover.jpg", "Artwork sizing");
Check(schedule[1].Image == null && schedule[1].SeriesId == null, "Missing metadata");
Check(Radio.Latest(schedule, "b", boundary) == schedule[0] && Radio.Latest(schedule, "b", boundary.AddHours(6)) == null, "Following replay window");
var folder = Directory.CreateTempSubdirectory();
try
{
    var directory = Path.Combine(folder.FullName, "Stations.txt");
    File.WriteAllLines(directory, ["  one   002   A   00aAcc   Radio One  ", "", "malformed",
        "bad 123 B XX0000 Invalid", "one 123 C 000000 Duplicate", "bad/ID 123 D 123456 Wrong",
        "two\t1234\tE\t112233\tRadio Two", "other bad G 123456 Wrong"]);
    var usable = Station.Load(directory);
    Check(usable.Length == 2 && usable[0] == new Station("one", "002", "Radio One", "#00aAcc")
          && usable[1].Name == "Radio Two", "Keep valid stations in a damaged list");
    File.WriteAllText(directory, "broken");
    try { Station.Load(directory); throw new Exception("Empty directory accepted"); }
    catch (InvalidDataException e) { Check(e.Message.Contains("Stations.txt"), "Identify the damaged file"); }
    string path = Path.Combine(folder.FullName, "Following.json");
    var volumePath = Path.Combine(folder.FullName, "volume");
    var volume = new VolumeSetting(volumePath);
    Check(volume.Read() == 100, "Default volume");
    foreach (int level in new[] { 0, 37, 100 })
    {
        volume.Save(level);
        Check(new VolumeSetting(volumePath).Read() == level, "Restore saved volume");
    }
    File.WriteAllText(volumePath, "-10");
    Check(volume.Read() == 0, "Clamp invalid volume");
    var library = new FollowingLibrary(path);
    library.Save([new("radio", "brand", "Show")]);
    var secondWindow = new FollowingLibrary(path);
    var stale = secondWindow.Load();
    library.Save([new("radio", "brand", "Show"), new("radio", "new", "Second")]);
    var newest = File.ReadAllText(path);
    try { secondWindow.Save(stale); throw new Exception("Overwrote another instance's follows"); }
    catch (InvalidDataException) { }
    Check(File.ReadAllText(path) == newest, "Keep newer changes to Following");
    Check(secondWindow.Load().Count == 2, "Reload newer changes");
    secondWindow.Save(stale);
    var valid = File.ReadAllText(path);
    File.WriteAllText(path, "[null,{},42," + valid.Substring(1));
    var recovered = library.Load();
    library.Save(recovered);
    Check(recovered.Single().Name == "Show" && folder.GetFiles("*.bak").Length == 1, "Recover valid entries");
    File.WriteAllText(path, "[");
    try { library.Load(); } catch (System.Text.Json.JsonException) { }
    try { library.Save([]); } catch (InvalidDataException) { }
    Check(File.ReadAllText(path) == "[", "Preserve damaged file");
}
finally { folder.Delete(true); }
foreach (var (key, expected) in new[] { ("P", PlayerAction.Toggle), ("Left", PlayerAction.Back),
                                        ("Right", PlayerAction.Forward), ("L", PlayerAction.Live) })
{
    Check(PlayerShortcuts.Resolve(key, true, false, false) == expected, "Transport shortcut " + key);
    Check(PlayerShortcuts.Resolve(key, true, true, false) == null, "Editing shortcut preserved");
    Check(PlayerShortcuts.Resolve(key, true, false, true) == null, "Ignore auto repeat");
    Check(PlayerShortcuts.Resolve(key, false, false, false) == null, "Require Control");
}
var timer = new SleepTimer();
int pauses = 0;
timer.Set(boundary, 15);
timer.Set(boundary, 30);
timer.Tick(boundary.AddMinutes(15), () => pauses++);
Check(pauses == 0, "Timer replacement");
timer.Tick(boundary.AddMinutes(30), () => pauses++);
timer.Tick(boundary.AddMinutes(31), () => pauses++);
Check(pauses == 1 && timer.Deadline == null, "One pause per deadline");
timer.Set(boundary, 60);
timer.Set(boundary, null);
timer.Tick(boundary.AddHours(2), () => pauses++);
Check(pauses == 1, "Cancelled timer");
var lookup = new ReplayLookup();
var oldChoice = lookup.Begin();
var lastChoice = lookup.Begin();
Check(oldChoice.IsCancellationRequested && !lastChoice.IsCancellationRequested, "Latest replay wins");
lookup.Cancel();
lookup.Cancel();
Check(lastChoice.IsCancellationRequested, "Playback command supersedes replay");
Check(Radio.Recent(schedule, boundary, " TONIGHT ").Single().Name == "News", "Subtitle search");
var searchRows = new[] { schedule[0] with { Title = "News — Café debate" } };
Check(Radio.Recent(searchRows, boundary, "  debate  NEWS cafe ").SingleOrDefault() == searchRows[0],
      "Match words across title and subtitle without accents");
Check(!Radio.Recent(searchRows, boundary, "news weather").Any(), "Require every word");
Check(Radio.Recent(searchRows, boundary, "  ").Count() == 1, "Whitespace search");
Check(!Radio.Recent(searchRows, boundary.AddHours(6), "news cafe").Any(), "Multi-word search respects expiry");
Check(!Radio.Recent(schedule, boundary, "Music").Any(), "Search respects broadcast times");
Check(!Radio.Recent(schedule, boundary.AddHours(6), "News").Any(), "Search respects expiry");
var back = Radio.Skip(boundary.AddMinutes(-5), -30, boundary);
var twice = Radio.Skip(back, -30, boundary.AddSeconds(1));
Check(twice == boundary.AddMinutes(-6), "Rapid rewind builds on previous request");
Check(Radio.Skip(twice, 30, boundary) == back, "Opposite skip cancels");
Check(Radio.Skip(boundary.AddSeconds(-45), 30, boundary) == null, "Forward to live");
var expiry = schedule[0].Start.AddHours(6);
Check(Radio.Recent(schedule, expiry.AddTicks(-1)).SequenceEqual(schedule.Reverse()), "Before expiry");
Check(Radio.Recent(schedule, expiry).Single() == schedule[1] && Radio.Latest(schedule, "b", expiry) == null, "Exact expiry");
Check(Radio.Recent(schedule, boundary).Single() == schedule[0], "Exclude future broadcasts");
Check(Radio.Delay(34) == "Live" && Radio.Delay(35).Contains("35 sec") && Radio.Delay(735).Contains("12 min"), "Delay labels");
var outage = Task.FromException<System.Collections.Generic.List<Show>>(new System.Net.Http.HttpRequestException());
var available = Task.FromResult(schedule.ToList());
Check((await Radio.CombineDays(outage, available, default)).SequenceEqual(schedule), "Partial schedule");
var corrected = schedule[1] with { Title = "Corrected" };
var partialGuide = await Radio.CombineDays(outage, Task.FromResult(new[] { corrected }.ToList()),
    default, schedule, boundary.UtcDateTime.Date);
Check(partialGuide.SequenceEqual(new[] { schedule[0], corrected }), "Reuse only the failed day");
var crossover = schedule[0] with { Title = "Updated across midnight" };
var overlap = await Radio.CombineDays(outage, Task.FromResult(new[] { crossover, corrected }.ToList()),
    default, schedule, boundary.UtcDateTime.Date);
Check(overlap.SequenceEqual(new[] { crossover, corrected }) && Radio.Latest(overlap, "b", boundary) == crossover,
      "Fresh cross-midnight listing supersedes the cached start");
var liveOverlap = await Radio.CombineDays(available, Task.FromResult(new[] { corrected }.ToList()),
    default, schedule, boundary.UtcDateTime.Date);
Check(liveOverlap.SequenceEqual(new[] { schedule[0], corrected }), "Updated guide wins over yesterday's duplicate");
var staleToday = await Radio.CombineDays(Task.FromResult(new[] { corrected }.ToList()), outage,
    default, schedule, boundary.UtcDateTime.Date);
Check(staleToday.Single() == corrected, "A cached day cannot overwrite fresh data");
var emptyDay = Task.FromResult(new System.Collections.Generic.List<Show>());
Check((await Radio.CombineDays(available, emptyDay, default, schedule, boundary.UtcDateTime.Date)).Length == 2,
      "Empty day does not duplicate cached broadcasts");
try { await Radio.CombineDays(outage, outage, default); throw new Exception("Outage ignored"); }
catch (System.IO.InvalidDataException) { }
try { await Radio.CombineDays(available, outage, new CancellationToken(true)); throw new Exception("Cancellation ignored"); }
catch (OperationCanceledException) { }
Console.WriteLine("Offline checks passed.");
if (args is ["--segment-vlc", var segmentPath])
{
    Core.Initialize("/Applications/VLC.app/Contents/MacOS/lib");
    using var engine = new LibVLC("--no-video", "--aout=dummy");
    var fixture = File.ReadAllBytes(segmentPath);
    int reads = 0;
    var source = new Broadcast(stations[0], sample, 0,
        (_, _) => Task.FromResult(++reads switch
        {
            1 => "<html>Offline</html>"u8.ToArray(),
            2 => corruptTail,
            _ => fixture
        }),
        (_, _) => throw new IOException("End of fixture"));
    using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(10));
    using var input = new AudioInput(source, timeout.Token);
    using var media = new Media(engine, input);
    media.AddOption(":demux=ts");
    using var playback = new MediaPlayer(engine);
    try
    {
        Check(playback.Play(media), "Start local stream");
        while (playback.Time < 1000) await Task.Delay(100, timeout.Token);
        Check(reads >= 3 && media.Statistics.DecodedAudio > 0, "Decode audio after rejected response");
        Console.WriteLine("VLC decoded the replacement segment.");
    }
    finally { timeout.Cancel(); playback.Stop(); }
}
if (args is ["--timer-vlc", var audioPath])
{
    Core.Initialize("/Applications/VLC.app/Contents/MacOS/lib");
    using var engine = new LibVLC("--no-video", "--aout=dummy");
    using var audio = new Media(engine, audioPath, FromType.FromPath);
    using var playback = new MediaPlayer(engine);
    Check(playback.Play(audio), "Timer test playback");
    using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(10));
    while (playback.State != VLCState.Playing) await Task.Delay(50, timeout.Token);
    timer.Set(boundary, 15);
    timer.Tick(boundary.AddMinutes(15), () => playback.SetPause(true));
    while (playback.State != VLCState.Paused) await Task.Delay(50, timeout.Token);
    Console.WriteLine("VLC sleep pause passed");
}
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
    Console.WriteLine($"{station.Name}: {shows.Length} listings, {shows.Count(s => s.Image != null)} covers, {shows.Count(s => s.SeriesId != null)} followable, {parts.Count} segments, live and rewind OK");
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
