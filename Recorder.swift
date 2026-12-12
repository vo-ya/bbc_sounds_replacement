import Foundation
import AVFoundation

enum Recorder {
    static func failure(_ text:String) -> NSError {
        NSError(domain:"Relay",code:1,userInfo:[NSLocalizedDescriptionKey:text])
    }
    static func playlist(_ url: URL) async throws -> [String] {
        for attempt in 0..<3 {
            do {
                let (data,response) = try await URLSession.shared.data(for:URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData))
                let lines = String(decoding:data,as:UTF8.self).components(separatedBy:.newlines)
                if (response as? HTTPURLResponse)?.statusCode == 200,
                   lines.contains(where:{ $0.hasPrefix("#EXT-X-PROGRAM-DATE-TIME:") }) { return lines }
            } catch {
                if attempt == 2 { throw error }
            }
            try await Task.sleep(for:.seconds(2))
        }
        throw failure("BBC rewind playlist unavailable. Please try again.")
    }
    @discardableResult static func save(_ show:Show) async throws -> Bool {
        if FileManager.default.fileExists(atPath:show.file.path) { return false }
        guard let ffmpeg = ["/opt/homebrew/bin/ffmpeg","/usr/local/bin/ffmpeg"].first(where:FileManager.default.isExecutableFile) else {
            throw failure("Install FFmpeg with Homebrew to record.")
        }
        let lines = try await playlist(show.station.url)
        let prefix = "#EXT-X-PROGRAM-DATE-TIME:"
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime,.withFractionalSeconds]
        guard let stamp = lines.first(where:{ $0.hasPrefix(prefix) }),
              let first = iso.date(from:String(stamp.dropFirst(prefix.count))) ?? ISO8601DateFormatter().date(from:String(stamp.dropFirst(prefix.count))) else { throw failure("Invalid broadcast timestamp.") }
        guard show.start >= first else { throw failure("The start is outside the available rewind window.") }
        let segments = lines.filter { $0.hasPrefix("#EXTINF:") }
        guard let line = segments.first, let duration = Double(line.dropFirst(8).prefix(while: { $0 != "," })), duration > 0 else {
            throw failure("No playable segments.")
        }
        let offset = show.start.timeIntervalSince(first)
        let index = min(segments.count-1,Int(offset/duration))
        let seconds = show.end.timeIntervalSince(show.start)
        let tmp = show.file.deletingLastPathComponent().appendingPathComponent(".\(UUID()).m4a")
        defer { try? FileManager.default.removeItem(at:tmp) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath:ffmpeg)
        process.arguments = ["-nostdin","-loglevel","error","-rw_timeout","30000000",
            "-live_start_index",String(index-segments.count),"-i",show.station.url.absoluteString,
            "-ss",String(offset-Double(index)*duration),"-t",String(seconds),"-map","0:a:0",
            "-c:a","copy","-bsf:a","aac_adtstoasc","-metadata","title=\(show.title)",tmp.path]
        let code:Int32 = try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { continuation.resume(returning:$0.terminationStatus) }
            do { try process.run() } catch { continuation.resume(throwing:error) }
        }
        guard code == 0, try await AVURLAsset(url:tmp).load(.duration).seconds >= seconds-1 else {
            throw failure("Incomplete recording. Retry while the programme is still available.")
        }
        try FileManager.default.moveItem(at:tmp,to:show.file)
        return true
    }
}
