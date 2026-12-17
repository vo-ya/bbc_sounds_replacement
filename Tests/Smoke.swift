import AVFoundation
import Foundation
@main struct Smoke {
    @MainActor static func main() async throws {
        precondition(Radio.folder.deletingLastPathComponent().standardizedFileURL == Bundle.main.bundleURL.resolvingSymlinksInPath().standardizedFileURL)
        print("Test recording library",Radio.folder.path)
        let suite = "RelaySmoke." + UUID().uuidString
        defer { UserDefaults.standard.removePersistentDomain(forName:suite) }
        let r = Radio(preferences:UserDefaults(suiteName:suite)!)
        var failures = [String]()
        for station in Station.all {
            do {
                let shows = try await Show.schedule(station,day:Date())
                print(station.name,shows.count)
            } catch {
                failures.append(station.name)
                print(station.name,error.localizedDescription)
            }
        }
        await r.load()
        guard let current = r.current else {
            print("Missing current schedule for",r.station.name)
            exit(1)
        }
        print(current.title,r.recent.count,r.future.count,current.image as Any)
        r.player.isMuted = true
        let date = Date().addingTimeInterval(-3600)
        r.play(r.station,from:date)
        for _ in 0..<16 {
            try await Task.sleep(for:.milliseconds(500))
            r.tick()
        }
        print("Replay",r.length,r.position,r.clock.timeIntervalSince(date),r.player.rate)
        guard r.player.rate > 0, r.length > 3600, abs(r.clock.timeIntervalSince(date)) < 30 else {
            print("Rewind failed",r.message ?? "check the live clock and seekable range")
            exit(1)
        }
        r.toggle()
        let target = r.clock.addingTimeInterval(-373.3)
        r.seek(r.position - 373.3)
        for _ in 0..<60 where abs(r.clock.timeIntervalSince(target)) > 0.5 {
            try await Task.sleep(for:.milliseconds(100))
        }
        print("Paused live seek error",r.clock.timeIntervalSince(target))
        precondition(abs(r.clock.timeIntervalSince(target)) <= 0.5)
        let test = Show(pid:UUID().uuidString,service_id:r.station.id,start:date,end:date.addingTimeInterval(12),programme:current.programme)
        try await Recorder.save(test)
        defer { try? FileManager.default.removeItem(at:test.file) }
        let duplicate = try await Recorder.save(test)
        precondition(!duplicate)
        let metadata = try await AVURLAsset(url:test.file).load(.commonMetadata)
        var tags = [String:String]()
        for tag in metadata {
            if let key = tag.commonKey { tags[key.rawValue] = try await tag.load(.stringValue) }
        }
        print("Recording metadata",tags)
        precondition(tags[AVMetadataKey.commonKeyArtist.rawValue] == "BBC " + r.station.name)
        precondition(tags[AVMetadataKey.commonKeyAlbumName.rawValue] == test.title)
        r.play(file:test.file)
        try await Task.sleep(for:.seconds(3))
        precondition(r.recordingTitle == tags[AVMetadataKey.commonKeyTitle.rawValue])
        precondition(r.recordingSource == (r.recordingTitle == test.title ? "BBC " + r.station.name : test.title))
        print("Saved",r.length,r.position,r.player.rate)
        precondition(r.position > 0 && r.length > 11)
        let start = Date().addingTimeInterval(3)
        let job = Show(pid:UUID().uuidString,service_id:r.station.id,start:start,end:start.addingTimeInterval(10),programme:current.programme)
        r.shows = [job]
        r.subscribe(job,limit:7)
        precondition(r.queue.map(\.id) == [job.id])
        defer { try? FileManager.default.removeItem(at:job.file) }
        for _ in 0..<90 {
            r.tick()
            if r.queue.isEmpty { break }
            try await Task.sleep(for:.seconds(1))
        }
        print("Scheduled",r.message ?? "OK",r.files.contains { $0.standardizedFileURL == job.file.standardizedFileURL })
        precondition(r.files.contains { $0.standardizedFileURL == job.file.standardizedFileURL })
        precondition(r.subscriptions.first?.copies.first?.url == job.file)
        r.subscriptions = []
        if !failures.isEmpty {
            print("Missing station guides",failures.joined(separator:", "))
            exit(1)
        }
    }
}
