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
    static func startPoint(_ lines:[String], offset:Double) throws -> (index:Int, skip:Double) {
        let segments = lines.filter { $0.hasPrefix("#EXTINF:") }
        var remaining = offset
        for (index, line) in segments.enumerated() {
            guard let duration = Double(line.dropFirst(8).prefix { $0 != "," }),
                  duration.isFinite, duration > 0 else { throw failure("Invalid segment duration.") }
            if remaining < duration || index == segments.count - 1 {
                return (index - segments.count, remaining)
            }
            remaining -= duration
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
        let prefix = "#EXT-X-PROGRAM-DATE-TIME:"
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime,.withFractionalSeconds]
        guard let stamp = lines.first(where:{ $0.hasPrefix(prefix) }),
              let first = iso.date(from:String(stamp.dropFirst(prefix.count))) ?? ISO8601DateFormatter().date(from:String(stamp.dropFirst(prefix.count))) else { throw failure("Invalid broadcast timestamp.") }
        guard show.start >= first else { throw failure("The start is outside the available rewind window.") }
        let point = try startPoint(lines, offset:show.start.timeIntervalSince(first))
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
