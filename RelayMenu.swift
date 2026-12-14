import SwiftUI
import AVFoundation

struct RelayMenu: View {
    @ObservedObject var r: Radio
    @Environment(\.openWindow) private var openWindow

    private var loaded: Bool { r.player.currentItem != nil }
    private var station: Station? { loaded ? r.playing : r.station }
    private var date: Date { r.pending ?? (r.length > 0 ? r.clock : r.now) }
    private var show: Show? { loaded ? r.programme(at:date) : r.current }
    private var title: String {
        if !loaded { return show?.title ?? "BBC " + r.station.name }
        return r.episode?.title ?? r.local?.deletingPathExtension().lastPathComponent
            ?? show?.title ?? station.map { "BBC " + $0.name } ?? "Relay"
    }
    private var source: String {
        if let station { return show == nil ? "Live radio" : "BBC " + station.name }
        if let episode = r.episode {
            return episode.titles.primary == episode.title ? episode.network?.short_title ?? "On demand" : episode.titles.primary
        }
        return "Recording"
    }
    private var status: String {
        if !loaded { return r.resolving == nil ? "Ready to listen" : "Loading episode…" }
        if !r.wantsPlay { return "Paused" }
        if r.player.timeControlStatus != .playing { return "Buffering…" }
        if r.live { return r.length - r.position < 30 ? "Live" : "Listen again" }
        return "Playing"
    }

    var body: some View {
        VStack(spacing:14) {
            artwork
            if loaded {
                timeline
                HStack(spacing:26) {
                    skip(-30)
                    playButton
                    skip(30)
                }
            } else {
                Button { r.play(r.station) } label: {
                    Label("Listen live",systemImage:"play.fill").font(.headline)
                        .frame(maxWidth:.infinity).padding(.vertical,9)
                        .background(orange,in:Capsule()).foregroundStyle(.black)
                }.disabled(r.resolving != nil)
            }
            HStack {
                Image(systemName:"speaker.fill")
                Slider(value:Binding(get:{ Double(r.player.volume) },set:{ r.player.volume = Float($0) }))
                    .accessibilityLabel("Volume")
                Image(systemName:"speaker.wave.3.fill")
            }.foregroundStyle(.secondary).controlSize(.small)
            Divider()
            HStack {
                Button {
                    openWindow(id:"radio")
                    NSApp.activate(ignoringOtherApps:true)
                } label: { Label("Show Relay",systemImage:"macwindow") }
                Spacer()
                Button("Quit Relay") { NSApp.terminate(nil) }.foregroundStyle(.secondary)
            }.font(.callout)
        }
        .padding(16).frame(width:344).background(ink).buttonStyle(.plain).tint(orange)
        .environment(\.colorScheme,.dark)
        .onDisappear { r.drag = nil }
        .task(id:show == nil && loaded ? r.playing : nil) {
            guard loaded, let playing = r.playing, show == nil else { return }
            await r.loadPlaybackDay(playing,date:date)
        }
    }

    private var artwork: some View {
        ZStack(alignment:.bottomLeading) {
            let accent = station?.color ?? orange
            LinearGradient(colors:[accent.opacity(0.65),accent.opacity(0.12)],startPoint:.topLeading,endPoint:.bottomTrailing)
            Image(systemName:"waveform").font(.system(size:100,weight:.bold))
                .foregroundStyle(accent.opacity(0.6)).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topTrailing).padding(12)
            AsyncImage(url:loaded ? r.episode?.image ?? show?.image : show?.image) { image in
                image.resizable().scaledToFill()
            } placeholder: { Color.clear }
            .frame(width:312,height:176).clipped()
            LinearGradient(colors:[.clear,.black.opacity(0.92)],startPoint:.top,endPoint:.bottom)
            VStack(alignment:.leading,spacing:4) {
                HStack(spacing:5) {
                    Circle().fill(r.wantsPlay ? orange : .white.opacity(0.65)).frame(width:7,height:7)
                    Text(status.uppercased()).font(.caption2.bold()).tracking(1)
                }.padding(.horizontal,9).padding(.vertical,5).background(.black.opacity(0.75),in:Capsule())
                Spacer()
                Text(source).font(.callout.weight(.medium)).foregroundStyle(.white.opacity(0.85)).lineLimit(1)
                Text(title).font(.system(size:21,weight:.bold)).lineLimit(2).help(title)
            }.foregroundStyle(.white).padding(14)
        }.frame(width:312,height:176).clipShape(RoundedRectangle(cornerRadius:12))
    }

    private var timeline: some View {
        let value = r.drag ?? r.position
        return VStack(spacing:3) {
            Slider(value:Binding(get:{ r.drag ?? r.position },set:{ r.drag = $0 }),in:0...max(1,r.length)) { editing in
                if !editing, let target = r.drag { r.seek(target); r.drag = nil }
            }.disabled(r.length == 0).accessibilityLabel("Playback position")
            HStack {
                Text(r.live ? time(date.addingTimeInterval(value-r.position)) : elapsed(value))
                Spacer()
                if r.live {
                    Button("Go Live") { r.returnToLive() }.foregroundStyle(orange).disabled(r.length == 0)
                } else {
                    Text(r.length > 0 ? elapsed(r.length) : "–:––")
                }
            }.font(.caption.weight(.medium)).monospacedDigit().foregroundStyle(.secondary)
        }
    }

    private var playButton: some View {
        let label = r.wantsPlay ? "Pause" : "Play"
        return Button { r.toggle() } label: {
            Image(systemName:r.wantsPlay ? "pause.fill" : "play.fill").font(.title2)
                .foregroundStyle(.black).frame(width:48,height:48).background(orange,in:Circle())
        }.accessibilityLabel(label).help(label)
    }

    private func skip(_ seconds: Int) -> some View {
        let label = seconds < 0 ? "Back 30 seconds" : "Forward 30 seconds"
        return Button { r.seek(r.position + Double(seconds)) } label: {
            Image(systemName:seconds < 0 ? "gobackward.30" : "goforward.30")
                .font(.title2).frame(width:36,height:36).contentShape(Rectangle())
        }.disabled(r.length == 0).accessibilityLabel(label).help(label)
    }
}
