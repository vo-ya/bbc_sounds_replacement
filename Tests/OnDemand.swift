import AVFoundation
import Foundation

@main struct OnDemandTests {
    @MainActor static func main() async throws {
        let results = try await BBC.search("Sian Eleri")
        let channels = try await BBC.networks().data
        print("Networks",channels.count)
        for key in ["bbc_radio_one","bbc_radio_four","bbc_world_service","bbc_radio_leeds"] {
            let page = try await BBC.episodes("network:" + key,offset:0)
            print(key,page.data.count)
            precondition(!page.data.isEmpty)
        }
        let player = AVPlayer()
        player.isMuted = true
        for id in ["b03hjfww","p04m6srg","m001y043","b006qykl"] {
            if id != "b006qykl" { precondition(results.series.contains { $0.id == id }) }
            let page = try await BBC.episodes(id,offset:0)
            print(id,page.total)
            var tests = Array(page.data.suffix(1))
            if id == "b03hjfww" { tests = page.data }
            if page.total > 30 {
                let next = try await BBC.episodes(id,offset:30)
                precondition(next.data.first?.id != page.data.first?.id)
                tests = Array(next.data.prefix(1))
            }
            for episode in tests {
                let url = try await BBC.stream(episode)
                let item = AVPlayerItem(url:url)
                player.replaceCurrentItem(with:item)
                player.play()
                for _ in 0..<60 {
                    try await Task.sleep(for:.milliseconds(250))
                    if item.status == .failed || player.currentTime().seconds > 0.7 { break }
                }
                print(episode.title,item.status.rawValue,player.currentTime().seconds,item.duration.seconds,item.seekableTimeRanges.count)
                guard item.status == .readyToPlay, player.currentTime().seconds > 0.5 else { throw URLError(.cannotDecodeContentData) }
                await player.seek(to:CMTime(seconds:item.duration.seconds / 2,preferredTimescale:600))
                try await Task.sleep(for:.seconds(2))
                precondition(player.currentTime().seconds > item.duration.seconds/2 - 10)
                player.pause()
            }
        }
    }
}
