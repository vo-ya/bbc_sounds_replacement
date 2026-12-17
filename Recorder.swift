import Foundation
import AVFoundation

enum Recorder {
    static var executable: String? {
        ["/opt/homebrew/bin/ffmpeg","/usr/local/bin/ffmpeg"].first(where:FileManager.default.isExecutableFile)
    }
    static func failure(_ text:String) -> NSError {
        NSError(domain:"Relay",code:1,userInfo:[NSLocalizedDescriptionKey:text])
    }
    static func playlist(_ url:URL, send:(URLRequest) async throws -> (Data,URLResponse) = {
        try await URLSession.shared.data(for:$0)
    }) async throws -> [String] {
        let request = URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData)
        for attempt in 0..<3 {
            let (data,response) = try await BBC.data(for:request,send:send)
            try Task.checkCancellation()
            guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            if http.statusCode == 403 { throw failure("The BBC denied access to this recording stream.") }
            guard http.statusCode == 200 else { break }
            let lines = String(decoding:data,as:UTF8.self).components(separatedBy:.newlines)
            if lines.contains(where:{ $0.hasPrefix("#EXT-X-PROGRAM-DATE-TIME:") }) { return lines }
            if attempt < 2 { try await Task.sleep(for:.seconds(2)) }
        }
        throw failure("BBC rewind playlist unavailable. Please try again.")
    }
    // FFmpeg counts live segments backwards from the end of the playlist.
    static func startPoint(_ lines:[String], at target:Date) throws -> (index:Int, skip:Double) {
        let prefix = "#EXT-X-PROGRAM-DATE-TIME:"
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime,.withFractionalSeconds]
        let whole = ISO8601DateFormatter()
        var start: Date?
        var duration: Double?
        var missing = false
        let count = lines.filter { !$0.isEmpty && !$0.hasPrefix("#") }.count
        var index = -count
        let gap = failure("The programme starts in a gap in the BBC rewind stream.")
        for line in lines where !line.isEmpty {
            if line.hasPrefix(prefix) {
                let stamp = String(line.dropFirst(prefix.count))
                start = fractional.date(from:stamp) ?? whole.date(from:stamp)
                guard start != nil else { throw failure("Invalid broadcast timestamp.") }
            } else if line.hasPrefix("#EXTINF:") {
                duration = Double(line.dropFirst(8).prefix { $0 != "," })
            } else if line == "#EXT-X-GAP" {
                missing = true
            } else if !line.hasPrefix("#") {
                guard let time = start else { throw failure("Missing broadcast timestamp.") }
                guard let seconds = duration, seconds.isFinite, seconds > 0 else { throw failure("Invalid segment duration.") }
                let skip = target.timeIntervalSince(time)
                if skip < -0.001 {
                    throw index == -count ? failure("The start is outside the available rewind window.") : gap
                }
                // A new live broadcast can start just beyond the published playlist.
                if skip < seconds - 0.001 || index == -1 {
                    guard !missing else { throw gap }
                    return (index,max(0,skip))
                }
                start = time.addingTimeInterval(seconds)
                duration = nil
                missing = false
                index += 1
            }
        }
        throw failure("No playable segments.")
    }

    static func metadata(_ show:Show) -> [String] {
        let subtitle = show.programme.titles.secondary?.trimmingCharacters(in:.whitespacesAndNewlines)
        let title = subtitle.flatMap { $0.isEmpty ? nil : $0 } ?? show.title
        return ["-metadata","title=" + title, "-metadata","album=" + show.title,
                "-metadata","artist=BBC " + show.station.name, "-metadata","date=" + show.start.ISO8601Format()]
    }

    static func completeAudio(_ url:URL, seconds:Double) async -> Bool {
        let asset = AVURLAsset(url:url)
        guard let audio = try? await asset.loadTracks(withMediaType:.audio).first,
              let duration = try? await audio.load(.timeRange).duration.seconds else { return false }
        return duration.isFinite && duration > 0 && duration >= seconds - 1
    }

    @discardableResult static func save(_ show:Show) async throws -> Bool {
        let seconds = show.end.timeIntervalSince(show.start)
        if FileManager.default.fileExists(atPath:show.file.path) {
            guard (try? show.file.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile) == true,
                  await completeAudio(show.file,seconds:seconds) else {
                throw failure("The existing item in Music/Relay is not a complete recording. Move it aside before retrying.")
            }
            return false
        }
        guard let ffmpeg = executable else {
            throw failure("Install FFmpeg with Homebrew to record.")
        }
        let lines = try await playlist(show.station.url)
        let point = try startPoint(lines,at:show.start)
        let tmp = show.file.deletingLastPathComponent().appendingPathComponent(".\(UUID()).m4a")
        defer { try? FileManager.default.removeItem(at:tmp) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath:ffmpeg)
        process.arguments = ["-nostdin","-loglevel","error","-rw_timeout","30000000",
            "-live_start_index",String(point.index),"-i",show.station.url.absoluteString,
            "-ss",String(point.skip),"-t",String(seconds),"-map","0:a:0",
            "-c:a","copy","-bsf:a","aac_adtstoasc"] + metadata(show) + [tmp.path]
        let code:Int32 = try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { continuation.resume(returning:$0.terminationStatus) }
            do { try process.run() } catch { continuation.resume(throwing:error) }
        }
        guard code == 0, await completeAudio(tmp,seconds:seconds) else {
            throw failure("Incomplete recording. Retry while the programme is still available.")
        }
        try FileManager.default.moveItem(at:tmp,to:show.file)
        return true
    }
}
