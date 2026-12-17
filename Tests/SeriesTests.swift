import Foundation
import AppKit
import AVFoundation

actor ScheduleProbe {
    var active = 0, peak = 0, calls = 0
    func load(_ day:Date, listings:[Date:Show]) async throws -> [Show] {
        active += 1
        calls += 1
        peak = max(peak,active)
        defer { active -= 1 }
        try await Task.sleep(for:.milliseconds(150))
        return listings[day].map { [$0] } ?? []
    }
}

@main struct SeriesTests {
    @MainActor static func main() async throws {
        precondition(Radio.liveDelay(length:3600,position:3570.01) == nil)
        precondition(Radio.liveDelay(length:3600,position:3570) == "0:30 behind live")
        precondition(Radio.liveDelay(length:7200,position:30) == "1:59:30 behind live")
        let origin = ISO8601DateFormatter().date(from:"2026-01-01T00:00:00Z")!
        let playlist = ["#EXT-X-PROGRAM-DATE-TIME:2026-01-01T00:00:00Z","#EXTINF:4,","a.ts","#EXTINF:8,","b.ts","#EXTINF:6,","c.ts"]
        precondition(Recorder.interrupted("IO error: Connection reset by peer"))
        precondition(Recorder.interrupted("Stream ends prematurely at 42"))
        precondition(!Recorder.interrupted("HTTP error 403 Forbidden. Connection reset by peer"))
        precondition(!Recorder.interrupted("No space left on device"))
        let stream = Station.all[0].url
        for status in [403,503] {
            var attempts = 0
            do {
                let lines = try await Recorder.playlist(stream) { _ in
                    attempts += 1
                    let response = HTTPURLResponse(url:stream,statusCode:attempts == 1 ? status : 200,
                                                   httpVersion:nil,headerFields:nil)!
                    return (Data("#EXT-X-PROGRAM-DATE-TIME:2026-04-30T10:00:00Z".utf8),response)
                }
                precondition(status == 503 && attempts == 2 && lines.count == 1)
            } catch {
                precondition(status == 403 && attempts == 1 && error.localizedDescription.contains("denied"))
            }
        }
        let stopped = Task {
            try await Recorder.playlist(stream) { _ in
                withUnsafeCurrentTask { $0?.cancel() }
                throw URLError(.timedOut)
            }
        }
        do { _ = try await stopped.value; preconditionFailure() } catch is CancellationError {}
        let middle = try Recorder.startPoint(playlist,at:origin.addingTimeInterval(10))
        precondition(middle.index == -2 && middle.skip == 6)
        let boundary = try Recorder.startPoint(playlist,at:origin.addingTimeInterval(12))
        precondition(boundary.index == -1 && boundary.skip == 0)
        precondition((try? Recorder.startPoint([playlist[0],"#EXTINF:nan,","a.ts"],at:origin)) == nil)
        precondition((try? Recorder.startPoint([playlist[0],"#EXT-X-GAP","#EXTINF:4,","a.ts"],at:origin)) == nil)
        let livePoint = try Recorder.startPoint(playlist,at:origin.addingTimeInterval(25))
        precondition(livePoint.index == -1 && livePoint.skip == 13)
        let gap = ["#EXT-X-PROGRAM-DATE-TIME:2026-01-01T00:00:00Z","#EXTINF:4,","a.ts",
                   "#EXT-X-PROGRAM-DATE-TIME:2026-01-01T00:00:10.500Z","#EXTINF:8,","b.ts","#EXTINF:6,","c.ts"]
        let resumedPoint = try Recorder.startPoint(gap,at:origin.addingTimeInterval(12))
        precondition(resumedPoint.index == -2 && resumedPoint.skip == 1.5)
        precondition((try? Recorder.startPoint(gap,at:origin.addingTimeInterval(5))) == nil)
        let iso = ISO8601DateFormatter()
        for (stamp,hours) in [("2026-03-29T22:30:00Z",23),("2026-10-25T23:30:00Z",25)] {
            let days = Show.scheduleDays(around:iso.date(from:stamp)!)
            precondition(days.count == 3 && days[1] < days[0])
            precondition(days[2].timeIntervalSince(days[0]) == Double(hours * 3600))
        }
        let now = Date()
        func airing(_ pid:String,_ episode:String,_ seconds:Double,_ station:String = "bbc_radio_fourfm") -> Show {
            Show(pid:pid,service_id:station,start:now.addingTimeInterval(seconds),end:now.addingTimeInterval(seconds+600),
                 programme:.init(id:episode,ancestors:[.init(type:"brand",id:"abc")],
                                 titles:.init(primary:pid,secondary:"Café debate"),images:nil,synopses:nil))
        }
        let first = airing("1","a",60)
        precondition(first.containerID == "abc" && first.seriesID == "bbc_radio_fourfm:abc")
        precondition(first.matches("  CAFE ") && first.matches("1") && first.matches("   "))
        precondition(!first.matches("weather"))
        precondition(first.matches("  debate  1 cafe ") && !first.matches("1 weather"))
        let second = airing("2","b",90)
        let rows = [airing("0","past",-30),first,second,airing("3","a",120),airing("4","c",90,"bbc_6music")]
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let json = String(decoding:try encoder.encode(first),as:UTF8.self)
        let mixed = Data(#"{"data":[null,{},\#(json)]}"#.utf8)
        let decoded = try Show.decodeSchedule(mixed,station:Station.all[0])
        precondition(decoded.map(\.id) == [first.id])
        precondition((try? Show.decodeSchedule(mixed,station:Station.all[1])) == nil)
        let partialGuide = Data(#"""
        {"data":[{"pid":"live","service_id":"bbc_radio_fourfm","start":"2026-07-01T12:00:00Z",
         "end":"2026-07-01T13:00:00Z","programme":{"id":"","titles":{"primary":"News","secondary":42},
         "ancestors":[null,{"type":"brand","id":""},{"type":"brand","id":"brand"}],
         "images":[{},null,{"url":"bad"},{"url":"https://ichef.bbci.co.uk/{recipe}/art.jpg"}],"synopses":[]}},
         {"pid":"missing","service_id":"bbc_radio_fourfm","start":"2026-07-01T13:00:00Z",
          "end":"2026-07-01T14:00:00Z","programme":{"titles":{}}}]}
        """#.utf8)
        let usable = try Show.decodeSchedule(partialGuide,station:Station.all[0])
        precondition(usable.count == 1 && usable[0].title == "News" && usable[0].episodeID == "live")
        precondition(usable[0].containerID == "brand" && usable[0].image?.path == "/640x360/art.jpg")
        let restoredShow = try JSONDecoder().decode(Show.self,from:JSONEncoder().encode(usable[0]))
        precondition(restoredShow.seriesID == usable[0].seriesID && restoredShow.image == usable[0].image)
        let fractional = Data(#"""
        {"data":[{"pid":"f","service_id":"bbc_radio_fourfm","start":"2026-07-01T13:00:00.125+01:00",
        "end":"2026-07-01T13:01:00Z","programme":{"titles":{"primary":"Time"}}},
        {"pid":"bad","service_id":"bbc_radio_fourfm","start":"2026-02-30T00:00:00Z","end":"2026-07-01T14:00:00Z",
         "programme":{"titles":{"primary":"Invalid"}}},
        {"pid":"trailing","service_id":"bbc_radio_fourfm","start":"2026-07-01T12:00:00Zbad","end":"2026-07-01T14:00:00Z",
         "programme":{"titles":{"primary":"Invalid"}}}]}
        """#.utf8)
        let precise = try Show.decodeSchedule(fractional,station:Station.all[0])
        precondition(precise.count == 1 && precise[0].end.timeIntervalSince(precise[0].start) == 3659.875)
        let suite = "RelayTests." + UUID().uuidString
        let prefs = UserDefaults(suiteName:suite)!
        defer { prefs.removePersistentDomain(forName:suite) }
        let background = Radio(preferences:prefs)
        let watcher = ScheduleProbe()
        background.watchRecordings { _,day in
            try await watcher.load(day,listings:[Show.scheduleDays(around:now)[0]:first])
        }
        background.subscribe(first,limit:0)
        for _ in 0..<100 where background.queue.isEmpty { try await Task.sleep(for:.milliseconds(20)) }
        precondition(background.queue.map(\.id) == [first.id])
        background.subscriptions = []
        precondition(background.recordingScan == nil)
        let requests = await watcher.calls
        precondition(requests == 3)
        let radio = Radio(preferences:prefs)
#if RELAY_TESTS
        precondition(first.file.deletingLastPathComponent().standardizedFileURL == Radio.folder.standardizedFileURL)
        try Data().write(to:first.file)
        do {
            _ = try await Recorder.save(first)
            preconditionFailure("An empty file is not a saved broadcast")
        } catch { precondition(error.localizedDescription.contains("existing")) }
        precondition(FileManager.default.fileExists(atPath:first.file.path))
        radio.refresh()
        precondition(!radio.files.contains { $0.standardizedFileURL == first.file.standardizedFileURL })
        try FileManager.default.removeItem(at:first.file)
        try FileManager.default.createDirectory(at:first.file,withIntermediateDirectories:false)
        do {
            _ = try await Recorder.save(first)
            preconditionFailure("An audio-named directory must not count as a recording")
        } catch { precondition(error.localizedDescription.contains("existing")) }
        try FileManager.default.removeItem(at:first.file)
        try Data([1]).write(to:first.file)
        radio.refresh()
        precondition(radio.files.contains { $0.standardizedFileURL == first.file.standardizedFileURL })
        try FileManager.default.removeItem(at:first.file)
#endif
        radio.shows = [rows[0]]
        radio.playing = Station.all[0]
        radio.query = "old filter"
        radio.upcoming = true
        radio.station = Station.all[2]
        precondition(radio.query.isEmpty && !radio.upcoming && radio.shows.isEmpty)
        precondition(radio.programme(at:now)?.id == rows[0].id)
        radio.files = [first.file.deletingPathExtension().appendingPathExtension("M4A")]
        precondition(radio.recording(for:first)?.pathExtension == "M4A" && radio.recording(for:second) == nil)
        radio.files.removeAll()
        precondition(radio.recording(for:first) == nil)
        let pin = Station.all.last!
        radio.togglePin(pin)
        precondition(radio.stationChoices.first == pin && radio.playing == Station.all[0] && radio.station == Station.all[2])
        precondition(Radio(preferences:prefs).stationChoices == radio.stationChoices)
        radio.togglePin(pin)
        precondition(radio.stationChoices == Station.all)
        let dayStart = Show.scheduleDays(around:rows[0].start)[0]
        let yesterday = airing("night","night",dayStart.timeIntervalSince(now) - 1800)
        await radio.loadPlaybackDay(Station.all[0],date:yesterday.start) { _,_ in [yesterday] }
        precondition(radio.programme(at:yesterday.start)?.id == yesterday.id)
        precondition(radio.programme(at:now)?.id == rows[0].id)
        await radio.loadPlaybackDay(Station.all[0],date:now) { _,_ in
            radio.playing = Station.all[1]
            return []
        }
        radio.playing = Station.all[0]
        precondition(radio.programme(at:now)?.id == rows[0].id)
        radio.pending = now.addingTimeInterval(-3600)
        precondition(radio.programme(at:radio.listeningDate) == nil)
        radio.pending = nil
        radio.playing = nil
        let reopenedStation = Radio(preferences:prefs)
        precondition(reopenedStation.station == Station.all[2] && reopenedStation.player.currentItem == nil)
        prefs.set("no-longer-listed",forKey:"selectedStation")
        precondition(Radio(preferences:prefs).station == Station.all[0])
        radio.station = Station.all[0]
        let catalogue = Catalogue(defaults:prefs)
        catalogue.toggleShow("show",title:"Show")
        radio.openMainWindow(catalogue)
        precondition(radio.onDemand && catalogue.section == .following)
        radio.onDemand = false
        radio.openMainWindow(catalogue)
        precondition(!radio.onDemand)
        radio.library = true
        catalogue.section = .results
        radio.openMainWindow(catalogue)
        precondition(radio.library && catalogue.section == .results)
        radio.library = false
        radio.volume = 0.95
        radio.adjustVolume(up:true)
        radio.adjustVolume(up:true)
        precondition(radio.volume == 1 && radio.player.volume == 1)
        for _ in 0..<21 { radio.adjustVolume(up:false) }
        precondition(radio.volume == 0 && radio.player.isMuted)
        radio.toggleMute()
        precondition(radio.volume == 0.05 && !radio.player.isMuted)
        radio.volume = 0.25
        radio.toggleMute()
        let mutedRestart = Radio(preferences:prefs)
        precondition(mutedRestart.muted && mutedRestart.player.isMuted && mutedRestart.volume == 0.25)
        mutedRestart.toggleMute()
        precondition(!mutedRestart.player.isMuted && mutedRestart.volume == 0.25)
        mutedRestart.toggleMute()
        mutedRestart.volume = 0.3
        precondition(!Radio(preferences:prefs).muted)
        radio.volume = 0.25
        radio.toggleMute()
        precondition(radio.player.isMuted && radio.player.volume == 0.25)
        radio.toggleMute()
        precondition(!radio.player.isMuted && radio.player.volume == 0.25)
        precondition(Radio(preferences:prefs).player.volume == 0.25)
        radio.volume = 0
        precondition(radio.muted && radio.player.isMuted)
        let silent = Radio(preferences:prefs)
        precondition(silent.muted && silent.player.volume == 0)
        silent.toggleMute()
        precondition(!silent.muted && !silent.player.isMuted && silent.volume == 0.25)
        radio.volume = 0.5
        precondition(!radio.muted && radio.player.volume == 0.5)
        let item = try JSONDecoder().decode(Listing.self,from:Data(#"{"id":"episode","titles":{"primary":"News"}}"#.utf8))
        radio.listen(item)
        precondition(radio.resolving == item.id)
        radio.listen(item)
        precondition(radio.resolving == nil)
        radio.wantsPlay = true
        radio.listen(item)
        radio.toggle()
        await Task.yield()
        precondition(!radio.wantsPlay && radio.resolving == nil && radio.message == nil)
        let days = Show.scheduleDays(around:now)
        let audioURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at:audioURL) }
        let format = AVAudioFormat(standardFormatWithSampleRate:8000,channels:1)!
        let buffer = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:80000)!
        buffer.frameLength = buffer.frameCapacity
        try AVAudioFile(forWriting:audioURL,settings:format.settings).write(from:buffer)
        let complete = await Recorder.completeAudio(audioURL,seconds:10)
        let short = await Recorder.completeAudio(audioURL,seconds:12)
        precondition(complete && !short)
        radio.player.isMuted = true
        radio.play(file:audioURL)
        for _ in 0..<100 where radio.player.timeControlStatus != .playing {
            try await Task.sleep(for:.milliseconds(50))
        }
        precondition(radio.player.rate > 0)
        let playingFile = radio.player.currentItem
        radio.selectRecording(audioURL)
        precondition(!radio.wantsPlay && radio.player.currentItem === playingFile)
        radio.selectRecording(audioURL)
        precondition(radio.wantsPlay && radio.player.currentItem === playingFile)
        radio.setSleepTimer(minutes:15)
        radio.setSleepTimer(minutes:nil)
        radio.tick(at:now.addingTimeInterval(1000))
        precondition(radio.player.rate > 0)
        radio.setSleepTimer(minutes:30)
        let originalDeadline = radio.sleepDeadline!
        radio.extendSleepTimer(at:originalDeadline.addingTimeInterval(-1))
        precondition(radio.sleepDeadline == originalDeadline.addingTimeInterval(900))
        radio.tick(at:originalDeadline)
        precondition(radio.wantsPlay && radio.player.rate > 0)
        let extendedDeadline = radio.sleepDeadline!
        radio.extendSleepTimer(at:extendedDeadline)
        radio.tick(at:extendedDeadline)
        radio.extendSleepTimer()
        precondition(!radio.wantsPlay && radio.player.rate == 0 && radio.sleepDeadline == nil)
        radio.toggle()
        radio.tick(at:now.addingTimeInterval(2000))
        precondition(radio.wantsPlay)
        precondition(elapsed(3599) == "59:59" && elapsed(3661) == "1:01:01")
        precondition(elapsed(.infinity) == "–:––")
        radio.drag = 5
        precondition(radio.spokenPosition == "0:05 of 0:10")
        radio.drag = nil
        radio.seek(5)
        try await Task.sleep(for:.milliseconds(250))
        radio.toggle()
        let resumed = Radio(preferences:prefs)
        resumed.player.isMuted = true
        resumed.play(file:audioURL)
        for _ in 0..<60 where resumed.position < 4.8 {
            try await Task.sleep(for:.milliseconds(50))
            resumed.tick()
        }
        precondition(resumed.position >= 4.8 && resumed.position < 6)
        resumed.seek(9)
        try await Task.sleep(for:.milliseconds(250))
        resumed.toggle()
        precondition(prefs.dictionary(forKey:"playbackProgress")?.isEmpty == true)
        let episodeRadio = Radio(automaticUpdates:true,preferences:prefs)
        episodeRadio.player.isMuted = true
        episodeRadio.play(remote:(item,audioURL))
        for _ in 0..<60 where episodeRadio.length == 0 {
            try await Task.sleep(for:.milliseconds(50))
        }
        episodeRadio.seek(5)
        try await Task.sleep(for:.milliseconds(250))
        NotificationCenter.default.post(name:NSApplication.willTerminateNotification,object:nil)
        let quitPosition = Radio(preferences:prefs).resumePosition(.episode(item.id))
        precondition((4.8...6).contains(quitPosition ?? 0))
        episodeRadio.toggle()
        let playlistRadio = Radio(preferences:prefs)
        playlistRadio.player.isMuted = true
        let list = try ["alpha","beta","gamma"].map { id in
            try JSONDecoder().decode(Listing.self,from:Data(#"{"id":"\#(id)","titles":{"primary":"Show"}}"#.utf8))
        }
        playlistRadio.queueNext(list[1])
        precondition(playlistRadio.upNext.isEmpty)
        playlistRadio.playAll(list) { _ in audioURL }
        await playlistRadio.streamRequest?.value
        let currentSource = playlistRadio.player.currentItem
        playlistRadio.queueNext(list[0])
        playlistRadio.queueNext(list[2])
        playlistRadio.queueNext(list[2],series:"parent")
        precondition(playlistRadio.player.currentItem === currentSource && playlistRadio.upNext.map(\.id) == ["gamma","beta"])
        playlistRadio.playNext()
        await playlistRadio.streamRequest?.value
        precondition(playlistRadio.episode?.id == "gamma" && playlistRadio.episodeContainer == "parent")
        precondition(playlistRadio.upNext.map(\.id) == ["beta"])
        playlistRadio.sleepAfterEpisode()
        playlistRadio.removeQueuedEpisode("beta")
        precondition(playlistRadio.upNext.isEmpty && !playlistRadio.sleepAtEpisodeEnd && playlistRadio.wantsPlay)
        playlistRadio.stopPlayback()
        catalogue.toggleSaved(list[1])
        playlistRadio.playAll(list) { _ in audioURL }
        await playlistRadio.streamRequest?.value
        let sourceBeforeRemoval = playlistRadio.player.currentItem
        playlistRadio.removeQueuedEpisode("alpha")
        playlistRadio.removeQueuedEpisode("beta")
        precondition(playlistRadio.upNext.map(\.id) == ["gamma"] && catalogue.savedEpisodes.first?.id == "beta")
        precondition(playlistRadio.player.currentItem === sourceBeforeRemoval && playlistRadio.wantsPlay)
        playlistRadio.playNext()
        await playlistRadio.streamRequest?.value
        precondition(playlistRadio.episode?.id == "gamma" && playlistRadio.upNext.isEmpty)
        playlistRadio.stopPlayback()
        playlistRadio.playAll(list) { _ in audioURL }
        await playlistRadio.streamRequest?.value
        for _ in 0..<100 where playlistRadio.length == 0 { try await Task.sleep(for:.milliseconds(20)) }
        playlistRadio.setSleepTimer(minutes:15)
        playlistRadio.sleepAfterEpisode()
        precondition(playlistRadio.sleepAtEpisodeEnd && playlistRadio.sleepDeadline == nil)
        playlistRadio.seek(9.5)
        for _ in 0..<100 where playlistRadio.wantsPlay {
            try await Task.sleep(for:.milliseconds(25))
            playlistRadio.tick()
        }
        precondition(!playlistRadio.wantsPlay && !playlistRadio.sleepAtEpisodeEnd && playlistRadio.upNext.isEmpty)
        precondition(playlistRadio.episode?.id == "alpha" && playlistRadio.resolving == nil)
        var played = [String]()
        var transition: CheckedContinuation<URL,Never>?
        playlistRadio.playAll(list) { episode in
            played.append(episode.id)
            if episode.id == "beta" { return await withCheckedContinuation { transition = $0 } }
            return audioURL
        }
        await playlistRadio.streamRequest?.value
        for _ in 0..<100 where playlistRadio.length == 0 { try await Task.sleep(for:.milliseconds(30)) }
        playlistRadio.toggle()
        playlistRadio.tick()
        precondition(played == ["alpha"] && playlistRadio.upNext.count == 2)
        playlistRadio.sleepAfterEpisode()
        playlistRadio.setSleepTimer(minutes:nil)
        precondition(!playlistRadio.sleepAtEpisodeEnd && playlistRadio.upNext.count == 2)
        playlistRadio.seek(9.4)
        playlistRadio.toggle()
        for _ in 0..<100 where played.count == 1 {
            try await Task.sleep(for:.milliseconds(30))
            playlistRadio.tick()
        }
        precondition(playlistRadio.waitingForEpisode && playlistRadio.resolving == "beta")
        precondition(playlistRadio.transportLabel == "Cancel loading")
        let queuedRequest = playlistRadio.streamRequest
        playlistRadio.playOrPause()
        transition?.resume(returning:audioURL)
        await queuedRequest?.value
        precondition(playlistRadio.player.currentItem == nil && !playlistRadio.wantsPlay && playlistRadio.resolving == nil)
        precondition(playlistRadio.upNext.isEmpty)
        playlistRadio.playAll(Array(list.dropFirst())) { episode in
            if episode.id == "gamma" { played.append(episode.id) }
            return audioURL
        }
        await playlistRadio.streamRequest?.value
        precondition(played == ["alpha","beta"] && playlistRadio.upNext.first?.id == "gamma")
        playlistRadio.playNext()
        playlistRadio.playNext()
        await playlistRadio.streamRequest?.value
        precondition(played == ["alpha","beta","gamma"] && playlistRadio.upNext.isEmpty)
        playlistRadio.playAll(list) { _ in audioURL }
        await playlistRadio.streamRequest?.value
        let uninterrupted = playlistRadio.player.currentItem
        playlistRadio.listen(item) { _ in audioURL }
        playlistRadio.listen(item) { _ in audioURL }
        precondition(playlistRadio.resolving == nil && playlistRadio.upNext.count == 2)
        playlistRadio.listen(item) { _ in throw URLError(.timedOut) }
        await playlistRadio.streamRequest?.value
        precondition(playlistRadio.player.currentItem === uninterrupted && playlistRadio.wantsPlay)
        precondition(playlistRadio.upNext.map(\.id) == ["beta","gamma"])
        playlistRadio.listen(item) { _ in audioURL }
        await playlistRadio.streamRequest?.value
        precondition(playlistRadio.episode?.id == item.id && playlistRadio.upNext.isEmpty)
        playlistRadio.playAll(list) { _ in audioURL }
        await playlistRadio.streamRequest?.value
        let currentBeforeStop = playlistRadio.player.currentItem
        playlistRadio.stopAfterCurrent()
        precondition(playlistRadio.upNext.isEmpty && playlistRadio.player.currentItem === currentBeforeStop && playlistRadio.wantsPlay)
        playlistRadio.playAll(list) { _ in audioURL }
        await playlistRadio.streamRequest?.value
        playlistRadio.play(file:audioURL)
        precondition(playlistRadio.upNext.isEmpty)
        playlistRadio.player.pause()
        let retryList = try ["local-test","second","third"].map { id in
            try JSONDecoder().decode(Listing.self,from:Data(#"{"id":"\#(id)","titles":{"primary":"Saved"}}"#.utf8))
        }
        var attempts = [String]()
        playlistRadio.playAll(retryList) { episode in
            attempts.append(episode.id)
            return audioURL
        }
        await playlistRadio.streamRequest?.value
        NotificationCenter.default.post(name:AVPlayerItem.failedToPlayToEndTimeNotification,
                                        object:playlistRadio.player.currentItem!)
        for _ in 0..<100 where playlistRadio.retry == nil { try await Task.sleep(for:.milliseconds(10)) }
        precondition(playlistRadio.retry != nil)
        playlistRadio.playOrPause()
        await playlistRadio.streamRequest?.value
        precondition(playlistRadio.episode?.id == "local-test" && playlistRadio.upNext.map(\.id) == ["second","third"])
        playlistRadio.playNext()
        await playlistRadio.streamRequest?.value
        precondition(attempts == ["local-test","local-test","second"] && playlistRadio.upNext.first?.id == "third")
        playlistRadio.stopPlayback()
        let scrubbing = Radio(preferences:prefs)
        var delayed: CheckedContinuation<URL,Never>?
        scrubbing.listen(item) { _ in await withCheckedContinuation { delayed = $0 } }
        let request = scrubbing.streamRequest
        for _ in 0..<100 where delayed == nil { try await Task.sleep(for:.milliseconds(10)) }
        precondition(delayed != nil && scrubbing.waitingForEpisode)
        scrubbing.playOrPause()
        delayed?.resume(returning:audioURL)
        await request?.value
        precondition(scrubbing.player.currentItem == nil && !scrubbing.waitingForEpisode && !scrubbing.wantsPlay)
        scrubbing.player.isMuted = true
        for paused in [false,true] {
            scrubbing.play(remote:(item,audioURL))
            for _ in 0..<100 where scrubbing.length == 0 {
                try await Task.sleep(for:.milliseconds(50))
            }
            if paused { scrubbing.toggle() }
            scrubbing.seek(3.375)
            scrubbing.tick()
            try await Task.sleep(for:.milliseconds(250))
            precondition(scrubbing.position >= 3.37 && scrubbing.position < 4.5)
            if paused { precondition(abs(scrubbing.position - 3.375) < 0.01) }
            precondition((scrubbing.player.rate > 0) == !paused, "Respect play intent when overriding resume")
        }
        scrubbing.play(file:audioURL,fromBeginning:true)
        for _ in 0..<100 where scrubbing.length == 0 { try await Task.sleep(for:.milliseconds(20)) }
        scrubbing.toggle()
        scrubbing.seek(-30)
        try await Task.sleep(for:.milliseconds(120))
        precondition(scrubbing.position < 0.01 && scrubbing.player.rate == 0)
        scrubbing.seek(scrubbing.length + 30)
        try await Task.sleep(for:.milliseconds(120))
        precondition(scrubbing.position >= 9.99 && !scrubbing.wantsPlay)
        scrubbing.toggle()
        try await Task.sleep(for:.milliseconds(100))
        precondition(scrubbing.position < 1 && scrubbing.player.rate > 0)
        scrubbing.toggle()
        scrubbing.seek(9.8)
        try await Task.sleep(for:.milliseconds(120))
        scrubbing.toggle()
        try await Task.sleep(for:.milliseconds(70))
        precondition(scrubbing.position >= 9.8, "A deliberate seek just before the end should play the tail")
        scrubbing.player.pause()
        // Use a real seekable item with the live player's fallback broadcast clock.
        let replay = Radio(preferences:prefs)
        replay.player.isMuted = true
        func prepareReplay(_ secondsBehind:Double) async throws {
            replay.playing = Station.all[0]
            replay.pending = now.addingTimeInterval(-secondsBehind)
            replay.wantsPlay = true
            replay.player.replaceCurrentItem(with:AVPlayerItem(url:audioURL))
            for _ in 0..<100 where replay.length == 0 || replay.player.currentItem?.status != .readyToPlay {
                try await Task.sleep(for:.milliseconds(50))
            }
            precondition(replay.length > 0)
            replay.tick(at:now)
        }
        try await prepareReplay(60)
        precondition(replay.message?.contains("rewind window") == true && replay.player.currentItem == nil)
        precondition(replay.pending == nil && replay.playing == nil && !replay.wantsPlay)
        replay.message = nil
        try await prepareReplay(25)
        try await Task.sleep(for:.milliseconds(250))
        precondition(replay.position >= 4.8 && replay.position < 6 && replay.player.rate > 0 && replay.message == nil)
        replay.toggle()
        replay.pending = now.addingTimeInterval(-60)
        replay.seek(2)
        replay.tick(at:now)
        try await Task.sleep(for:.milliseconds(200))
        precondition(replay.pending == nil && replay.message == nil && replay.player.rate == 0)
        precondition(abs(replay.position - 2) < 0.1)
        // Complete a slow episode lookup even after the listener chooses Go Live.
        var response: CheckedContinuation<URL,Never>?
        replay.toggle()
        replay.listen(item) { _ in await withCheckedContinuation { response = $0 } }
        let lookup = replay.streamRequest
        for _ in 0..<100 where response == nil { try await Task.sleep(for:.milliseconds(10)) }
        precondition(response != nil)
        replay.returnToLive()
        response?.resume(returning:audioURL)
        await lookup?.value
        precondition(replay.playing == Station.all[0] && replay.episode == nil && replay.resolving == nil && replay.wantsPlay)
        replay.player.pause()
        let bedtime = airing("bedtime","evening",-610)
        replay.shows = [bedtime]
        replay.pending = bedtime.start
        replay.sleepAfterProgramme()
        replay.extendSleepTimer()
        precondition(replay.sleepProgrammeEnd == bedtime.end && replay.sleepDeadline == nil)
        replay.pending = nil
        replay.tick(at:now)
        precondition(replay.wantsPlay && replay.sleepProgrammeEnd == bedtime.end)
        replay.wantsPlay = false
        replay.tick(at:now.addingTimeInterval(120))
        precondition(replay.sleepProgrammeEnd == bedtime.end)
        replay.wantsPlay = true
        replay.tick(at:now.addingTimeInterval(120))
        precondition(replay.sleepProgrammeEnd == nil && !replay.wantsPlay)
        replay.pending = bedtime.start
        replay.sleepAfterProgramme()
        replay.play(file:audioURL)
        precondition(replay.sleepProgrammeEnd == nil)
        replay.player.pause()
        let connecting = Radio(preferences:prefs)
        connecting.player.isMuted = true
        connecting.playing = Station.all[0]
        connecting.pending = now.addingTimeInterval(-1800)
        connecting.wantsPlay = true
        connecting.returnToLive()
        precondition(connecting.pending == nil && connecting.wantsPlay)
        connecting.player.pause()
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
        radio.player.isMuted = true
        radio.play(file:missing)
        radio.drag = 15
        for _ in 0..<100 where radio.player.currentItem?.status != .failed {
            try await Task.sleep(for:.milliseconds(50))
        }
        precondition(radio.player.currentItem?.status == .failed)
        radio.tick()
        precondition(radio.player.currentItem == nil && radio.local == nil && radio.drag == nil)
        precondition(!radio.wantsPlay && radio.message != nil)
        radio.playOrPause()
        precondition(radio.local == missing && radio.playing == nil)
        radio.player.pause()
        let retryPlayer = Radio(preferences:prefs)
        retryPlayer.player.isMuted = true
        var tries = 0
        retryPlayer.listen(item,container:"series") { _ in
            tries += 1
            if tries == 1 { throw URLError(.timedOut) }
            return audioURL
        }
        await retryPlayer.streamRequest?.value
        precondition(retryPlayer.transportLabel == "Retry playback")
        retryPlayer.playOrPause()
        await retryPlayer.streamRequest?.value
        precondition(tries == 2 && retryPlayer.message == nil && retryPlayer.episode?.id == item.id && retryPlayer.episodeContainer == "series")
        retryPlayer.player.pause()
        let stopping = Radio(preferences:prefs)
        stopping.player.isMuted = true
        stopping.jobs = [first]
        stopping.play(file:audioURL,fromBeginning:true)
        for _ in 0..<100 where stopping.length == 0 { try await Task.sleep(for:.milliseconds(20)) }
        stopping.seek(4)
        try await Task.sleep(for:.milliseconds(200))
        var slow: CheckedContinuation<URL,Never>?
        stopping.listen(item) { _ in await withCheckedContinuation { slow = $0 } }
        let slowRequest = stopping.streamRequest
        for _ in 0..<100 where slow == nil { try await Task.sleep(for:.milliseconds(5)) }
        precondition(slow != nil)
        stopping.setSleepTimer(minutes:30)
        stopping.stopPlayback()
        slow?.resume(returning:audioURL)
        await slowRequest?.value
        precondition(!stopping.wantsPlay && stopping.player.currentItem == nil && stopping.sleepDeadline == nil)
        precondition(stopping.queue.count == 1 && (stopping.resumePosition(.file(audioURL)) ?? 0) >= 4)
        stopping.jobs = []
        stopping.forgetPosition(.file(audioURL))
        let speed = Radio(preferences:prefs)
        speed.player.isMuted = true
        speed.setPlaybackSpeed(1.5)
        precondition(speed.player.defaultRate == 1 && Radio(preferences:prefs).playbackSpeed == 1.5)
        speed.play(file:audioURL)
        for _ in 0..<100 where speed.player.timeControlStatus != .playing {
            try await Task.sleep(for:.milliseconds(50))
            speed.tick()
        }
        precondition(speed.player.rate == 1.5)
        speed.setPlaybackSpeed(2)
        let start = speed.position
        try await Task.sleep(for:.milliseconds(600))
        precondition(speed.player.rate == 2 && speed.position - start > 0.9)
        speed.playOrPause()
        speed.setPlaybackSpeed(0.75)
        speed.setPlaybackSpeed(0)
        precondition(speed.player.rate == 0 && speed.playbackSpeed == 0.75)
        speed.playOrPause()
        precondition(speed.player.rate == 0.75)
        speed.play(remote:(item,audioURL))
        for _ in 0..<100 where speed.player.timeControlStatus != .playing {
            try await Task.sleep(for:.milliseconds(50))
            speed.tick()
        }
        precondition(speed.player.rate == 0.75 && speed.position > 3)
        speed.toggle()
        prefs.set(["episode:kept":90.0,"episode:broken":"missing","episode:invalid":Double.infinity,
                   "file:" + audioURL.lastPathComponent:-1.0] as [String:Any],forKey:"playbackProgress")
        let damagedProgress = Radio(preferences:prefs)
        precondition(damagedProgress.resumePosition(.episode("kept")) == 90)
        precondition(damagedProgress.resumePosition(.episode("invalid")) == nil)
        damagedProgress.player.isMuted = true
        damagedProgress.play(file:audioURL)
        precondition(damagedProgress.player.rate > 0)
        for _ in 0..<100 where damagedProgress.length == 0 { try await Task.sleep(for:.milliseconds(50)) }
        damagedProgress.toggle()
        precondition(prefs.dictionary(forKey:"playbackProgress")?.keys.sorted() == ["episode:kept"])
        let fileKey = "file:" + audioURL.lastPathComponent
        let episodeKey = "episode:" + item.id
        for restart in [false,true] {
            prefs.set([fileKey:5.0,episodeKey:6.0],forKey:"playbackProgress")
            let choice = Radio(preferences:prefs)
            choice.player.isMuted = true
            precondition(choice.resumePosition(.file(audioURL)) == 5 && choice.resumePosition(.episode(item.id)) == 6)
            choice.listen(item,fromBeginning:restart) { _ in throw URLError(.timedOut) }
            await choice.streamRequest?.value
            precondition(choice.message?.contains("Try again") == true && choice.resumePosition(.episode(item.id)) == 6)
            func checkStart(_ expected:Double) async throws {
                for _ in 0..<100 where choice.player.timeControlStatus != .playing {
                    try await Task.sleep(for:.milliseconds(50))
                    choice.tick()
                }
                precondition(choice.player.rate > 0 && abs(choice.position - expected) < 1)
                choice.toggle()
            }
            choice.listen(item,fromBeginning:restart) { _ in audioURL }
            await choice.streamRequest?.value
            precondition(choice.resumePosition(.episode(item.id)) == nil)
            try await checkStart(restart ? 0 : 6)
            choice.play(file:audioURL,fromBeginning:restart)
            try await checkStart(restart ? 0 : 5)
            let reopened = Radio(preferences:prefs)
            precondition((reopened.resumePosition(.file(audioURL)) == nil) == restart)
            precondition((reopened.resumePosition(.episode(item.id)) == nil) == restart)
        }
        let cached = airing("cached","a",days[0].timeIntervalSince(now) + 3600)
        let fresh = airing("fresh","b",days[2].timeIntervalSince(now) + 3600)
        let probe = ScheduleProbe()
        let began = ContinuousClock.now
        await radio.load { _,day in try await probe.load(day,listings:[days[0]:cached,days[2]:fresh]) }
        let peak = await probe.peak
        print("Guide fetch:",began.duration(to:.now),"peak requests:",peak)
        precondition(peak == 3 && radio.shows.map(\.pid) == ["cached","fresh"] && !radio.loading)
        let gate = AsyncStream<Void>.makeStream()
        radio.shows = []
        let earlier = Task {
            await radio.load { _,day in
                if day == days[0] {
                    for await _ in gate.stream { }
                    return [cached]
                }
                return day == days[2] ? [fresh] : []
            }
        }
        for _ in 0..<100 where radio.shows.isEmpty { try await Task.sleep(for:.milliseconds(10)) }
        precondition(radio.shows.map(\.pid) == ["fresh"] && radio.loading)
        radio.station = Station.all[1]
        await radio.load { _,_ in [] }
        radio.station = Station.all[0]
        await radio.load { _,_ in [] }
        gate.continuation.finish()
        await earlier.value
        precondition(radio.shows.isEmpty && !radio.loading)
        radio.shows = [cached,rows[4]]
        await radio.load { _,day in
            if day == days[0] { throw URLError(.timedOut) }
            return day == days[2] ? [fresh] : []
        }
        precondition(radio.shows.map(\.pid) == ["cached","fresh"] && !radio.loading)
        precondition(radio.scheduleNotice != nil)
        await radio.load { _,_ in throw URLError(.notConnectedToInternet) }
        precondition(radio.shows.count == 2 && radio.scheduleNotice != nil)
        radio.shows = []
        await radio.load { _,_ in throw URLError(.notConnectedToInternet) }
        precondition(radio.scheduleNotice?.contains("unavailable") == true)
        await radio.load { _,day in day == days[0] ? [cached] : [] }
        precondition(radio.shows.map(\.pid) == ["cached"] && radio.scheduleNotice == nil)
        radio.station = Station.all[2]
        radio.station = Station.all[0]
        await radio.load(preferCache:true) { _,_ in preconditionFailure("Unexpected network request on guide revisit") }
        precondition(radio.shows.map(\.id) == [cached.id] && !radio.loading)
        radio.query = "News"
        radio.upcoming = true
        let sourceBeforeRefresh = radio.player.currentItem
        await radio.load { _,day in day == days[0] ? [fresh] : [] }
        precondition(radio.shows.map(\.id) == [fresh.id])
        await radio.load { _,_ in throw URLError(.timedOut) }
        precondition(radio.shows.map(\.id) == [fresh.id] && radio.scheduleNotice != nil)
        precondition(radio.query == "News" && radio.upcoming && radio.player.currentItem === sourceBeforeRefresh)
        radio.query = ""
        radio.upcoming = false
        var sub = Subscription(id:first.seriesID,title:first.title,service:first.service_id,since:now,limit:7)
        var rescheduled = sub
        let moved = airing("new","a",1800)
        let otherDay = airing("tomorrow","d",86400)
        let scanner = Radio(preferences:prefs)
        var pending = sub
        pending.pending = [otherDay]
        let music = rows[4]
        scanner.subscriptions = [pending,Subscription(id:music.seriesID,title:music.title,service:music.service_id,since:now,limit:0)]
        let scans = ScheduleProbe()
        let scanStart = ContinuousClock.now
        await scanner.scan { station,day in
            let show = station.id == music.service_id ? music : first
            let fetched = try await scans.load(day,listings:[days[0]:show])
            if day == days[2] { throw URLError(.timedOut) }
            return fetched
        }
        let scanPeak = await scans.peak
        let calls = await scans.calls
        print("Series scan:",scanStart.duration(to:.now),"peak requests:",scanPeak,"calls:",calls)
        precondition(scanPeak == 4 && calls == 6)
        precondition(scanner.queue.map(\.id) == [first.id,music.id,otherDay.id])
        let cancelledScan = Task {
            await scanner.scan { _,_ in
                try? await Task.sleep(for:.seconds(1))
                return [second]
            }
        }
        try await Task.sleep(for:.milliseconds(30))
        cancelledScan.cancel()
        await cancelledScan.value
        precondition(scanner.queue.map(\.id) == [first.id,music.id,otherDay.id])
        let persistedScan = Radio(preferences:prefs)
        precondition(persistedScan.queue.map(\.id) == scanner.queue.map(\.id))
        scanner.active = [first.id]
        scanner.unsubscribe(first.seriesID)
        precondition(scanner.queue.contains { $0.id == first.id })
        precondition(!scanner.queue.contains { $0.id == otherDay.id })
        scanner.finish(first,created:false)
        precondition(!scanner.queue.contains { $0.id == first.id })
        scanner.subscriptions = []
        scanner.jobs = [first,second,music]
        precondition(scanner.estimatedBytes == 72_000_000)
        scanner.active = [second.id]
        let revised = airing("1","a",600)
        let activeChange = airing("2","b",700)
        await scanner.scan { station,day in
            guard station.id == first.service_id else { throw URLError(.timedOut) }
            return day == days[0] ? [revised,activeChange] : []
        }
        let afterScan = Radio(preferences:prefs)
        precondition(scanner.recordingScheduleFailures == [music.service_id])
        await scanner.scan { _,_ in [] }
        precondition(scanner.recordingScheduleFailures.isEmpty)
        precondition(afterScan.jobs.map(\.start) == [revised.start,second.start,music.start], "Update scheduled times only")
        scanner.jobs = []
        precondition(scanner.estimatedBytes == 0)
        let booking = Radio(preferences:prefs)
        booking.jobs = []
        booking.subscriptions = []
        booking.schedule(first)
        booking.schedule(first)
        booking.active.insert(first.id)
        booking.cancel(first)
        precondition(booking.queue.count == 1)
        booking.active.remove(first.id)
        booking.cancel(first)
        precondition(booking.queue.isEmpty)
        booking.shows = [first]
        booking.subscribe(first,limit:0)
        booking.schedule(first)
        precondition(booking.queue.count == 1 && booking.jobs.isEmpty)
        booking.subscriptions = []
#if RELAY_TESTS
        let corrected = airing("m0123456","revised",60)
        let originalFile = Radio.folder.appendingPathComponent("Original - name - m0123456.M4A")
        try Data([42]).write(to:originalFile)
        booking.refresh()
        precondition(booking.recording(for:corrected)?.lastPathComponent == originalFile.lastPathComponent)
        precondition(booking.recording(for:airing("0123456","other",60)) == nil)
        booking.schedule(corrected)
        precondition(booking.jobs.isEmpty)
        booking.files.append(Radio.folder.appendingPathComponent("Other - m0123456.m4a"))
        precondition(booking.recording(for:corrected) == nil)
        booking.files.append(corrected.file)
        precondition(booking.recording(for:corrected) == corrected.file)
        try FileManager.default.removeItem(at:originalFile)
        booking.refresh()
        precondition(booking.recording(for:corrected) == nil)
        try Data([42]).write(to:first.file)
        booking.schedule(first)
        precondition(booking.jobs.isEmpty && booking.recording(for:first) != nil)
        try FileManager.default.removeItem(at:first.file)
        booking.schedule(first)
        precondition(booking.jobs.count == 1)
        booking.jobs = []
#endif
        let missed = rows[0]
        scanner.finish(missed,created:false,failure:"Disconnected")
        precondition(scanner.failedRecordings.first?.reason == "Disconnected")
        scanner.retryRecording(missed)
        scanner.retryRecording(missed)
        precondition(scanner.queue.map(\.id) == [missed.id] && scanner.failedRecordings.isEmpty)
        scanner.finish(missed,created:false,failure:"Unavailable")
        scanner.now = now.addingTimeInterval(21600)
        scanner.retryRecording(missed)
        precondition(scanner.jobs.isEmpty && scanner.failedRecordings.count == 1)
        let replacement = Show(pid:"replacement",service_id:first.service_id,start:now,end:second.end,
            programme:.init(id:"unrelated",ancestors:nil,titles:.init(primary:"Other",secondary:nil),
                            images:nil,synopses:nil))
        rescheduled.pending = [first,second,otherDay]
        rescheduled.update([replacement,moved],manual:[],active:[second.id],now:now)
        precondition(rescheduled.pending.map(\.pid) == ["2","new","tomorrow"], "Record the new slot, keep active and unconfirmed jobs")
        rescheduled.update([airing("local","a",1800,"bbc_6music")],manual:[],active:[second.id],now:now)
        precondition(rescheduled.pending.map(\.pid) == ["2","new","tomorrow"])
        radio.jobs = [first,first,airing("bad","a",30,"unknown")]
        let stored = String(decoding:prefs.data(forKey:"queue")!,as:UTF8.self)
        prefs.set(Data(("[null,{}," + stored.dropFirst()).utf8),forKey:"queue")
        sub.pending = [first,second,rows[4]]
        var damagedRules = try JSONSerialization.jsonObject(with:JSONEncoder().encode(sub)) as! [String:Any]
        damagedRules["pending"] = [NSNull()] + (damagedRules["pending"] as! [Any])
        damagedRules["copies"] = [["invalid":true]]
        damagedRules["seen"] = ["old",42] as [Any]
        damagedRules["skipped"] = ["skip",NSNull()] as [Any]
        prefs.set(try JSONSerialization.data(withJSONObject:[damagedRules]),forKey:"subscriptions")
        let repaired = Radio(preferences:prefs)
        precondition(repaired.subscriptions.first?.seen == ["old"] && repaired.subscriptions.first?.skipped == ["skip"])
        precondition(repaired.queue.map(\.id) == [first.id,second.id])
        radio.subscriptions = [sub,sub]
        let recovered = Radio(preferences:prefs)
        precondition(recovered.jobs.map(\.id) == [first.id])
        precondition(recovered.queue.map(\.id) == [first.id,second.id])
        precondition(recovered.isQueued(first) && recovered.isQueued(second))
        precondition(recovered.subscriptions.count == 1)
        let names = ["The Café Show","Daily News","Café News"].map { URL(fileURLWithPath:"/tmp/\($0).m4a") }
        recovered.files = names
        recovered.recordingQuery = " news  CAFE "
        precondition(recovered.matchingFiles == [names[2]] && recovered.queue.count == 2)
        recovered.files = Array(names.prefix(2))
        precondition(recovered.matchingFiles.isEmpty && recovered.files.count == 2)
        recovered.recordingQuery = ""
        precondition(recovered.matchingFiles == recovered.files)
        recovered.cancel(second)
        precondition(recovered.isQueued(first) && !recovered.isQueued(second))
        sub.pending = []
        sub.update(rows,manual:[second],active:[],now:now)
        precondition(sub.pending.map(\.pid) == ["1"])
        sub = try JSONDecoder().decode(Subscription.self,from:JSONEncoder().encode(sub))
        sub.seen.insert("a")
        sub.skipped.insert(second.id)
        sub.update(rows,manual:[],active:[],now:now)
        precondition(sub.pending.isEmpty)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:folder) }
        try FileManager.default.createDirectory(at:folder.appendingPathComponent("Folder.m4a"),withIntermediateDirectories:false)
        for name in ["News.M4A","Archive.m4a",".partial.m4a","notes.txt"] {
            try Data([1]).write(to:folder.appendingPathComponent(name))
        }
        let blocked = folder.appendingPathComponent("blocked")
        try Data([42]).write(to:blocked)
        radio.refresh(in:blocked)
        precondition(radio.libraryError != nil)
        let intact = try Data(contentsOf:blocked)
        precondition(intact == Data([42]))
        try FileManager.default.removeItem(at:blocked)
        radio.refresh(in:blocked)
        precondition(radio.libraryError == nil && FileManager.default.fileExists(atPath:blocked.path))
        let news = folder.appendingPathComponent("News.M4A")
        try FileManager.default.setAttributes([.modificationDate:Date().addingTimeInterval(60)],ofItemAtPath:news.path)
        radio.refresh(in:folder,recorder:nil)
        precondition(!radio.recorderAvailable && radio.files.count == 2)
        radio.refresh(in:folder,recorder:"/opt/homebrew/bin/ffmpeg")
        precondition(radio.recorderAvailable)
        radio.recordingQuery = "e"
        precondition(radio.matchingFiles.map(\.lastPathComponent) == ["News.M4A","Archive.m4a"])
        precondition(radio.fileDetails[radio.matchingFiles[0]]?.contains(" · ") == true)
        try Data(count:2048).write(to:folder.appendingPathComponent("Archive.m4a"))
        radio.refresh(in:folder)
        radio.recordingOrder = .largest
        precondition(radio.matchingFiles.map(\.lastPathComponent) == ["Archive.m4a","News.M4A"])
        let reopenedFiles = Radio(preferences:prefs)
        reopenedFiles.refresh(in:folder)
        precondition(reopenedFiles.recordingOrder == .largest && reopenedFiles.files == radio.files)
        radio.recordingQuery = "News"
        radio.recordingOrder = .name
        precondition(radio.matchingFiles.first?.lastPathComponent == "News.M4A")
        radio.recordingQuery = ""
        precondition(radio.matchingFiles.first?.lastPathComponent == "Archive.m4a")
        radio.recordingOrder = .newest
        precondition(radio.files.first?.lastPathComponent == "News.M4A")
        precondition(Show.recordingName(title:"News",pid:"abc") == "News - abc.m4a")
        for title in [".Hidden","A/B:C",String(repeating:"🎶",count:70)] {
            let filename = Show.recordingName(title:title,pid:"broadcast")
            precondition(!filename.hasPrefix(".") && !filename.contains("/") && filename.utf8.count <= 255)
            let testFile = folder.appendingPathComponent(filename)
            try Data().write(to:testFile)
            let visible = try FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil,options:.skipsHiddenFiles)
            precondition(visible.contains { $0.lastPathComponent == filename })
        }
        for i in 0..<32 {
            let url = folder.appendingPathComponent("\(i).m4a")
            try Data().write(to:url)
            if i != 0 { sub.copies.append(.init(url,start:now.addingTimeInterval(Double(i)))!) }
        }
        sub = try JSONDecoder().decode(Subscription.self,from:JSONEncoder().encode(sub))
        var damaged = sub
        damaged.limit = 1
        var removals = [URL]()
        try damaged.prune(in:folder) { removals.append($0) }
        precondition(removals.isEmpty, "Unexpected retention limits must not delete recordings")
        radio.subscriptions = [damaged]
        precondition(Radio(preferences:prefs).subscriptions.first?.limit == 0)
        damaged = sub
        damaged.copies.append(damaged.copies.last!)
        let nested = folder.appendingPathComponent("other.m4a")
        try FileManager.default.createDirectory(at:nested,withIntermediateDirectories:false)
        let outside = nested.appendingPathComponent("outside.m4a")
        try Data().write(to:outside)
        let link = folder.appendingPathComponent("link.m4a")
        try FileManager.default.createSymbolicLink(at:link,withDestinationURL:outside)
        let replaced = folder.appendingPathComponent("replaced.m4a")
        try Data().write(to:replaced)
        damaged.copies.append(.init(replaced,start:now)!)
        try FileManager.default.setAttributes([.creationDate:now.addingTimeInterval(-86400)],ofItemAtPath:replaced.path)
        for unsafe in [nested,outside,link] {
            damaged.copies.append(.init(unsafe,start:now)!)
        }
        damaged.limit = 30
        try damaged.prune(in:folder) { removals.append($0) }
        precondition(removals.map(\.lastPathComponent) == ["1.m4a"])
        precondition(damaged.copies.first?.url.lastPathComponent == "31.m4a")
        for limit in [0,30,14,7] {
            sub.limit = limit
            try sub.prune(in:folder) { try FileManager.default.removeItem(at:$0) }
            precondition(sub.copies.count == (limit == 0 ? 31 : limit))
            precondition(FileManager.default.fileExists(atPath:folder.appendingPathComponent("0.m4a").path))
        }
        precondition(sub.copies.last?.url.lastPathComponent == "25.m4a")
        print("Series tests passed")
    }
}
