import SwiftUI
import AVFoundation

struct MuteButton: View {
    @ObservedObject var r: Radio
    var body: some View {
        let label = r.muted ? "Unmute Relay" : "Mute Relay"
        Button { r.toggleMute() } label: {
            Image(systemName:r.muted ? "speaker.slash.fill" : "speaker.wave.1.fill")
                .frame(width:20,height:20)
        }.help(label).accessibilityLabel(label)
    }
}

struct PlaybackSpeedMenu: View {
    @ObservedObject var r: Radio
    private func label(_ speed:Float) -> String { speed.formatted() + "×" }
    var body: some View {
        Menu {
            ForEach(Radio.playbackSpeeds,id:\.self) { value in
                Button { r.setPlaybackSpeed(value) } label: {
                    if value == r.playbackSpeed { Label(label(value),systemImage:"checkmark") }
                    else { Text(label(value)) }
                }
            }
        } label: {
            Text(label(r.playbackSpeed)).fontWeight(.semibold).monospacedDigit().foregroundStyle(orange)
        }.menuStyle(.borderlessButton).fixedSize().help("Playback speed")
            .accessibilityLabel("Playback speed").accessibilityValue(label(r.playbackSpeed))
    }
}

struct SleepMenu: View {
    @ObservedObject var r: Radio
    var compact = false
    var body: some View {
        let deadline = r.sleepDeadline.map(time)
        let end = r.sleepAtEpisodeEnd || r.sleepProgrammeEnd != nil
        let endLabel = r.sleepAtEpisodeEnd ? "End of episode" : "End of programme"
        Menu {
            ForEach([15,30,60],id:\.self) { minutes in
                Button("\(minutes) minutes") { r.setSleepTimer(minutes:minutes) }
            }
            if r.programme(at:r.listeningDate) != nil {
                Button("End of programme") { r.sleepAfterProgramme() }
            } else if r.episode != nil && !r.upNext.isEmpty {
                Button("End of episode") { r.sleepAfterEpisode() }
            }
            if deadline != nil {
                Button("Add 15 minutes") { r.extendSleepTimer() }
            }
            if deadline != nil || end {
                Button("Cancel timer") { r.setSleepTimer(minutes:nil) }
            }
        } label: {
            Label(end ? (compact ? "At end" : endLabel) : deadline.map { compact ? $0 : "Sleep at " + $0 } ?? (compact ? "Sleep" : "Sleep timer"),systemImage:"moon.fill")
        }.menuStyle(.borderlessButton).fixedSize().help("Sleep timer")
            .accessibilityLabel("Sleep timer").accessibilityValue(end ? endLabel : deadline ?? "Off")
    }
}

struct RelayMenu: View {
    @ObservedObject var r: Radio
    @ObservedObject var catalogue: Catalogue
    @ObservedObject var mini: MiniPlayerPanel
    var showMainWindow: (() -> Void)? = nil
    @StateObject private var artworkLoader = MiniArtwork()
    @Environment(\.openWindow) private var openWindow

    private var loaded: Bool { r.player.currentItem != nil }
    private var station: Station? { loaded ? r.playing : r.waitingForEpisode || r.retry != nil ? nil : r.station }
    private var episode: Listing? { loaded ? r.episode : r.requestedEpisode }
    private var date: Date { r.listeningDate }
    private var show: Show? { loaded ? r.programme(at:date) : r.waitingForEpisode || r.retry != nil ? nil : r.current }
    private var imageURL: URL? { episode?.image ?? show?.image }
    private var cover: (url:URL,image:NSImage,color:Color)? {
        artworkLoader.cover.flatMap { $0.url == imageURL ? $0 : nil }
    }
    private var accent: Color { cover?.color ?? station?.color ?? orange }
    private var animating: Bool { loaded && r.wantsPlay && r.player.timeControlStatus == .playing }
    private var title: String {
        return episode?.title ?? r.recordingTitle
            ?? show?.title ?? r.retry?.title ?? "Live radio"
    }
    private var source: String {
        if let station { return "BBC " + station.name }
        if let source = r.episodeSource ?? r.recordingSource { return source }
        return r.retry?.source ?? "Recording"
    }
    private var status: String {
        if r.retry != nil { return "Playback failed" }
        if !loaded { return r.resolving == nil ? "Ready to listen" : "Loading episode…" }
        if !r.wantsPlay { return "Paused" }
        if r.player.timeControlStatus != .playing { return "Buffering…" }
        if r.live { return r.length - r.position < 30 ? "Live" : "Listen again" }
        return "Playing"
    }

    private func showWindow() {
        if let showMainWindow { showMainWindow() } else { openWindow(id:"radio") }
        NSApp.activate(ignoringOtherApps:true)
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
                Button { r.playOrPause() } label: {
                    Label(r.waitingForEpisode || r.retry != nil ? r.transportLabel : "Listen live",systemImage:r.waitingForEpisode ? "xmark" : "play.fill").font(.headline)
                        .frame(maxWidth:.infinity).padding(.vertical,9)
                        .background(orange,in:Capsule()).foregroundStyle(.black)
                }
            }
            HStack {
                MuteButton(r:r)
                Slider(value:$r.volume)
                    .accessibilityLabel("Volume")
                Image(systemName:"speaker.wave.3.fill")
            }.foregroundStyle(.secondary).controlSize(.small)
            Divider()
            HStack {
                if r.active.isEmpty {
                    Button(action:showWindow) { Label("Show Relay",systemImage:"macwindow") }
                } else {
                    Button {
                        r.openRecordings()
                        showWindow()
                    } label: {
                        Label("Recording (\(r.active.count))",systemImage:"record.circle.fill")
                            .foregroundStyle(orange)
                    }.help("Show active recordings")
                }
                Spacer()
                SleepMenu(r:r,compact:true)
                Spacer()
                Button("Quit Relay") { NSApp.terminate(nil) }.foregroundStyle(.secondary)
            }.font(.callout)
        }
        .padding(16).frame(width:344)
        .background(LinearGradient(colors:[accent.opacity(0.42),accent.opacity(0.15),ink],
                                   startPoint:.top,endPoint:.bottom).background(ink))
        .buttonStyle(.plain).tint(orange)
        .environment(\.colorScheme,.dark)
        .task(id:imageURL) { await artworkLoader.load(imageURL) }
        .onDisappear { r.drag = nil }
        .task(id:r.missingPlaybackDay) {
            if let day = r.missingPlaybackDay { await r.loadPlaybackDay(day.station,date:day.day) }
        }
    }

    private var artwork: some View {
        ZStack(alignment:.bottomLeading) {
            LinearGradient(colors:[accent.opacity(0.65),accent.opacity(0.12)],startPoint:.topLeading,endPoint:.bottomTrailing)
            Image(systemName:"waveform").font(.system(size:100,weight:.bold))
                .foregroundStyle(accent.opacity(0.6)).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topTrailing).padding(12)
            if let cover {
                Image(nsImage:cover.image).resizable().scaledToFill()
                    .frame(width:312,height:176).clipped()
            }
            LinearGradient(colors:[.clear,.black.opacity(0.92)],startPoint:.top,endPoint:.bottom)
            VStack(alignment:.leading,spacing:4) {
                HStack(spacing:8) {
                    HStack(spacing:6) {
                        if animating {
                            Image(systemName:"waveform").symbolEffect(.variableColor.iterative.reversing,options:.repeating)
                                .foregroundStyle(orange).accessibilityHidden(true)
                        } else {
                            Circle().fill(.white.opacity(0.65)).frame(width:7,height:7)
                        }
                        Text(status.uppercased()).font(.caption2.bold()).tracking(1)
                    }.padding(.horizontal,9).frame(height:26).background(.black.opacity(0.75),in:Capsule())
                    Spacer()
                    if let item = r.episode {
                        let saved = catalogue.savedEpisodes.contains { $0.id == item.id }
                        let label = (saved ? "Remove from Saved, " : "Save episode, ") + item.title
                        Button { catalogue.toggleSaved(item,series:r.episodeContainer) } label: {
                            Image(systemName:saved ? "bookmark.fill" : "bookmark")
                                .foregroundStyle(saved ? orange : .white)
                                .frame(width:28,height:28).background(.black.opacity(0.75),in:Circle())
                        }.help(label).accessibilityLabel(label)
                    }
                    favourite
                    let pinned = mini.panel != nil
                    Button { mini.toggle(r:r,catalogue:catalogue) { openWindow(id:"radio") } } label: {
                        Image(systemName:pinned ? "pin.fill" : "pin")
                            .foregroundStyle(pinned ? orange : .white)
                            .frame(width:28,height:28).background(.black.opacity(0.75),in:Circle())
                    }.help(pinned ? "Unpin mini player" : "Pin above other windows")
                    .accessibilityLabel(pinned ? "Unpin mini player" : "Pin mini player")
                }
                Spacer()
                if let message = r.message {
                    HStack(alignment:.top) {
                        Text(message).font(.callout).lineLimit(5).help(message)
                        Spacer(minLength:4)
                        Button { r.message = nil } label: {
                            Image(systemName:"xmark.circle.fill").font(.title3)
                        }.accessibilityLabel("Dismiss message")
                    }.padding(10).background(.black.opacity(0.88),in:RoundedRectangle(cornerRadius:8))
                } else {
                    stationMenu
                    Text(title).font(.system(size:21,weight:.bold)).lineLimit(2).help(title)
                }
            }.foregroundStyle(.white).padding(14)
        }.frame(width:312,height:176).clipShape(RoundedRectangle(cornerRadius:12))
    }

    @ViewBuilder private var favourite: some View {
        if let id = loaded ? r.episodeContainer ?? show?.containerID : show?.containerID {
            let name = loaded ? r.episode?.titles.primary ?? title : title
            let saved = catalogue.followed.contains { $0.id == id }
            let label = (saved ? "Unfollow " : "Follow ") + name
            Button { catalogue.toggleShow(id,title:name) } label: {
                Image(systemName:saved ? "heart.fill" : "heart")
                    .foregroundStyle(saved ? orange : .white)
                    .frame(width:28,height:28).background(.black.opacity(0.75),in:Circle())
            }.help(label).accessibilityLabel(label)
        }
    }

    private var stationMenu: some View {
        Menu {
            ForEach(r.stationChoices) { choice in
                Button {
                    r.station = choice
                    r.play(choice)
                } label: {
                    if loaded && choice == r.playing {
                        Label("BBC " + choice.name,systemImage:"checkmark")
                    } else { Text("BBC " + choice.name) }
                }
            }
        } label: {
            HStack(spacing:5) {
                Text(source).lineLimit(1)
                Image(systemName:"chevron.down").font(.caption2.bold())
            }.font(.callout.weight(.semibold))
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize(horizontal:false,vertical:true)
        .help("Switch to a live station").accessibilityLabel(source + ", switch station")
    }

    private var timeline: some View {
        let value = r.drag ?? r.position
        return VStack(spacing:3) {
            Slider(value:Binding(get:{ r.drag ?? r.position },set:{ r.drag = $0 }),in:0...max(1,r.length)) { editing in
                if !editing, let target = r.drag { r.seek(target); r.drag = nil }
            }.disabled(r.length == 0).accessibilityLabel("Playback position").accessibilityValue(r.spokenPosition)
            HStack {
                Text(r.live ? time(date.addingTimeInterval(value-r.position)) : elapsed(value))
                Spacer()
                if r.live {
                    let delay = max(0,r.length - value)
                    if delay >= 30 {
                        Text(delay < 60 ? "−\(Int(delay)) sec behind live" : "−\(Int(delay / 60)) min behind live")
                        Spacer()
                    }
                    Button("Go Live") { r.returnToLive() }.foregroundStyle(orange).disabled(r.length == 0)
                } else {
                    PlaybackSpeedMenu(r:r)
                    Spacer()
                    if let left = r.timeLeft { Text(left); Spacer() }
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
