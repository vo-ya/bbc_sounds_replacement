import SwiftUI
import AVFoundation

@MainActor final class RelayDelegate: NSObject, NSApplicationDelegate {
    weak var radio: Radio?
    var confirmQuit: (NSAlert) -> NSApplication.ModalResponse = { $0.runModal() }

    func applicationShouldTerminate(_ sender:NSApplication) -> NSApplication.TerminateReply {
        guard let radio, !radio.active.isEmpty else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Quit while recording?"
        alert.informativeText = "Relay is saving audio. Quitting now may leave a recording incomplete."
        alert.addButton(withTitle:"Keep Recording")
        alert.addButton(withTitle:"Quit Relay")
        return confirmQuit(alert) == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }
}

#if !RELAY_TESTS
@main struct Relay: App {
    @NSApplicationDelegateAdaptor(RelayDelegate.self) var delegate
    @StateObject var radio = Radio(automaticUpdates:true)
    @StateObject var catalogue = Catalogue()
    @StateObject var mini = MiniPlayerPanel()
    var body: some Scene {
        Window("Relay",id:"radio") {
            Home(r:radio,catalogue:catalogue,mini:mini).preferredColorScheme(.dark)
                .frame(minWidth:880,minHeight:620)
                .onAppear {
                    delegate.radio = radio
                    if let url = Bundle.main.url(forResource:"Relay",withExtension:"icns"),
                       let icon = NSImage(contentsOf:url) {
                        NSApp.applicationIconImage = icon
                    }
                    NSApp.activate(ignoringOtherApps:true)
                }
        }.defaultSize(width:1080,height:760).windowStyle(.hiddenTitleBar)
        .commands { PlaybackCommands(r:radio) }
        MenuBarExtra("Relay",systemImage:"waveform") {
            RelayMenu(r:radio,catalogue:catalogue,mini:mini)
        }.menuBarExtraStyle(.window)
    }
}

#endif

struct PlaybackCommands: Commands {
    @ObservedObject var r: Radio
    @Environment(\.openWindow) private var openWindow

    private func navigate(_ action:() -> Void) {
        openWindow(id:"radio")
        action()
        NSApp.activate(ignoringOtherApps:true)
    }
    var body: some Commands {
        CommandMenu("Go") {
            Button("Live Guide") { navigate { r.openGuide() } }.keyboardShortcut("1")
            Button("On Demand") { navigate { r.openOnDemand() } }.keyboardShortcut("2")
            Button("Recordings") { navigate { r.openRecordings() } }.keyboardShortcut("3")
        }
        CommandMenu("Playback") {
            Button(r.transportLabel) { r.playOrPause() }
                .keyboardShortcut("p",modifiers:[.command,.option])
            Button("Stop") { r.stopPlayback() }.keyboardShortcut(".",modifiers:[.command,.option])
            // Keyboard equivalents can fire before AppKit refreshes the menu.
            // Radio checks the available range when the command runs.
            Button("Back 30 Seconds") { r.seek(r.position - 30) }
                .keyboardShortcut(.leftArrow,modifiers:[.command,.option])
            Button("Forward 30 Seconds") { r.seek(r.position + 30) }
                .keyboardShortcut(.rightArrow,modifiers:[.command,.option])
            Button("Go Live") {
                if r.playing == nil { r.play(r.station) } else { r.returnToLive() }
            }
                .keyboardShortcut("l",modifiers:[.command,.option])
            Divider()
            Button("Volume Up") { r.adjustVolume(up:true) }
                .keyboardShortcut(.upArrow,modifiers:[.command,.option])
            Button("Volume Down") { r.adjustVolume(up:false) }
                .keyboardShortcut(.downArrow,modifiers:[.command,.option])
            Button(r.muted ? "Unmute Relay" : "Mute Relay") { r.toggleMute() }
                .keyboardShortcut("u",modifiers:[.command,.option])
        }
    }
}

let orange = Color(red:1,green:0.38,blue:0.12)
let ink = Color(white:0.065)
func time(_ date: Date) -> String { date.formatted(date:.omitted,time:.shortened) }

struct ResumeMenu: View {
    let position: Double
    let resume, restart, forget: () -> Void
    var body: some View {
        let label = "Resume at " + elapsed(position)
        Menu {
            Button(label,action:resume)
            Button("Play from Beginning",action:restart)
            Divider()
            Button("Forget Position",action:forget)
        } label: {
            Text(label).monospacedDigit().foregroundStyle(orange)
        }.menuStyle(.borderlessButton).fixedSize().help("Resume or play from the beginning")
    }
}

struct Home: View {
    @ObservedObject var r: Radio
    @ObservedObject var catalogue: Catalogue
    @ObservedObject var mini: MiniPlayerPanel
    @Environment(\.openWindow) private var openWindow
    @AppStorage("recordingNotice") var accepted = false
    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:0) {
                sidebar
                if r.library { recordings } else if r.onDemand { demand } else { guide }
            }
            Divider()
            player
        }.background(ink).tint(orange).buttonStyle(.plain)
        .onAppear { r.openMainWindow(catalogue) }
        .sheet(item:$r.details) { show in programmeDetails(show) }
        .sheet(item:$catalogue.episodeDetails) { item in episodeDetails(item) }
        .task(id:r.missingPlaybackDay) {
            if let day = r.missingPlaybackDay { await r.loadPlaybackDay(day.station,date:day.day) }
        }
        .task(id:r.station) {
            var firstVisit = true
            while !Task.isCancelled {
                await r.load(preferCache:firstVisit)
                firstVisit = false
                try? await Task.sleep(for:.seconds(600))
            }
        }
        .alert("Relay",isPresented:Binding(get:{r.message != nil},set:{if !$0 { r.message = nil }})) {
            Button("OK") {}
        } message:{ Text(r.message ?? "") }
        .alert("Save this programme?",isPresented:Binding(get:{r.confirm != nil},set:{if !$0 { r.confirm = nil }}),presenting:r.confirm) { show in
            Button("Save") { accepted = true; r.schedule(show) }
            Button("Cancel",role:.cancel) {}
        } message:{ _ in Text("Only record where permitted. Keep Relay open and your Mac awake through the end of the programme. Files use about 145 MB per hour in Music/Relay.") }
    }
    var sidebar: some View {
        VStack(alignment:.leading,spacing:14) {
            Label("Relay",systemImage:"waveform").font(.system(size:26,weight:.black)).foregroundStyle(orange)
            Button {
                r.openOnDemand()
            } label:{
                Label("On demand",systemImage:"play.rectangle.fill")
                    .font(.headline).foregroundStyle(r.onDemand && !r.library ? orange : .white)
            }
            Button { r.openRecordings() } label:{
                Label("Recordings  \(r.queue.isEmpty ? "" : String(r.queue.count))",systemImage:"tray.full.fill")
                    .font(.headline).foregroundStyle(r.library ? orange : .white)
            }
            Divider()
            Text("BBC RADIO").font(.caption.bold()).tracking(2).foregroundStyle(.secondary)
            ScrollView {
                VStack(spacing:3) {
                    ForEach(r.stationChoices) { s in
                        let pinned = r.pinnedStations.contains(s)
                        let action = pinned ? "Unpin station" : "Pin station to top"
                        Button {
                            if s == r.station {
                                r.upcoming = false
                                r.query = ""
                            } else { r.station = s }
                            r.openGuide()
                        } label:{
                            HStack {
                                Text(s.badge).font(.system(size:14,weight:.black)).foregroundStyle(.black)
                                    .frame(width:29,height:29).background(s.color,in:Circle())
                                Text(s.name).font(.system(size:13,weight:.semibold))
                                Spacer()
                                if s == r.playing { Image(systemName:"waveform").foregroundStyle(orange) }
                                else if pinned { Image(systemName:"pin.fill").font(.caption).foregroundStyle(orange) }
                            }.padding(6).background(.white.opacity(s == r.station && !r.library && !r.onDemand ? 0.12 : 0),in:RoundedRectangle(cornerRadius:8)).contentShape(Rectangle())
                        }
                        .contextMenu { Button(action) { r.togglePin(s) } }
                        .help("Control-click to " + action.lowercased())
                        .accessibilityAction(named:Text(action)) { r.togglePin(s) }
                    }
                }
            }
            Button {
                mini.toggle(r:r,catalogue:catalogue) { openWindow(id:"radio") }
            } label: {
                Label(mini.panel == nil ? "Mini player" : "Close mini player",systemImage:"pip")
                    .foregroundStyle(mini.panel == nil ? .white : orange)
            }
            SleepMenu(r:r)
            Link("BBC station directory ↗",destination:URL(string:"https://help.bbc.com/hc/en-us/articles/42652680528659-Update-on-access-to-BBC-Sounds-outside-the-UK")!).font(.caption)
        }.padding(16).padding(.top,16).frame(width:215).background(Color(white:0.105))
    }
    var guide: some View {
        VStack(alignment:.leading,spacing:18) {
            HStack {
                Text("BBC " + r.station.name).font(.title.bold())
                Spacer()
                Text("Local time  ·  " + time(r.now)).foregroundStyle(.secondary)
                if r.loading {
                    ProgressView().controlSize(.small).frame(width:24,height:24)
                        .accessibilityLabel("Refreshing schedule")
                } else if r.scheduleNotice == nil {
                    Button { Task { await r.load() } } label: {
                        Image(systemName:"arrow.clockwise").frame(width:24,height:24).contentShape(Rectangle())
                    }.help("Refresh schedule").accessibilityLabel("Refresh schedule")
                        .keyboardShortcut("r",modifiers:.command)
                }
            }
            ZStack(alignment:.leading) {
                r.station.color.opacity(0.35)
                if let show = r.current {
                    AsyncImage(url:show.image) { image in
                        image.resizable().scaledToFill()
                    } placeholder:{ Color.clear }
                    .frame(maxWidth:.infinity,maxHeight:226).clipped()
                }
                LinearGradient(colors:[.black.opacity(0.95),.black.opacity(0.65),.clear],startPoint:.leading,endPoint:.trailing)
                VStack(alignment:.leading,spacing:10) {
                    Text("●  ON AIR   " + (r.current.map { time($0.start) + " – " + time($0.end) } ?? "")).font(.caption.bold()).foregroundStyle(orange)
                    Text(r.current?.title ?? r.station.name).font(.system(size:31,weight:.bold)).lineLimit(2).minimumScaleFactor(0.7)
                    Text(r.current?.programme.synopses?.short ?? "BBC international stream").lineLimit(2).frame(maxWidth:410,alignment:.leading)
                    HStack(spacing:18) {
                        Button { r.play(r.station) } label:{
                            Label("Listen live",systemImage:"play.fill").padding(.horizontal,18).padding(.vertical,10).background(orange,in:Capsule()).foregroundStyle(.black)
                        }
                        if let show = r.current, r.recent.contains(where:{$0.id == show.id}) {
                            Button { r.play(r.station,from:show.start) } label:{ Label("From start",systemImage:"arrow.counterclockwise") }
                        }
                        if let show = r.current, let id = show.containerID {
                            followButton(id,show.title)
                        }
                    }.font(.headline)
                }.padding(24)
            }.frame(height:226).clipShape(RoundedRectangle(cornerRadius:14))
            HStack(spacing:22) {
                ForEach([false,true],id:\.self) { value in
                    Button(value ? "Coming up" : "Listen again") { r.upcoming = value }
                        .font(.title3.bold()).foregroundStyle(r.upcoming == value ? orange : .secondary)
                }
                Spacer()
                TextField("Find a show",text:$r.query).textFieldStyle(.roundedBorder).frame(width:165)
            }
            if let notice = r.scheduleNotice {
                HStack {
                    Label(notice,systemImage:"exclamationmark.triangle").foregroundStyle(.secondary)
                    Spacer()
                    Button { Task { await r.load() } } label: {
                        Label("Retry",systemImage:"arrow.clockwise").font(.headline).foregroundStyle(orange)
                    }.accessibilityLabel("Retry schedule").keyboardShortcut("r",modifiers:.command)
                }
            }
            ScrollView {
                LazyVStack(spacing:0) {
                    let rows = (r.upcoming ? r.future : r.recent).filter { $0.matches(r.query) }
                    if rows.isEmpty && r.scheduleNotice == nil {
                        Text(r.loading ? "Loading schedule…" : "No matching shows in this window. Live listening is still available.").padding()
                    }
                    ForEach(rows) { show in
                        HStack(spacing:14) {
                            VStack(alignment:.leading) {
                                Text(time(show.start)).monospacedDigit()
                                if !Calendar.current.isDateInToday(show.start) { Text(show.start,format:.dateTime.weekday()).foregroundStyle(.secondary) }
                            }.frame(width:76,alignment:.leading)
                            if !r.upcoming {
                                Button { r.play(r.station,from:show.start) } label:{
                                    Image(systemName:"play.circle.fill").font(.title).foregroundStyle(.white)
                                }.help("Listen from the start")
                            }
                            Button { r.details = show } label: {
                                VStack(alignment:.leading,spacing:4) {
                                    Text(show.title).font(.headline).lineLimit(2).fixedSize(horizontal:false,vertical:true)
                                    Text([show.programme.titles.secondary,"\(Int(show.end.timeIntervalSince(show.start)/60)) min"].compactMap{$0}.joined(separator:"  ·  ")).foregroundStyle(.secondary)
                                }.lineLimit(1).multilineTextAlignment(.leading).contentShape(Rectangle())
                            }.help(show.title + " · Programme details").accessibilityHint("Show programme details")
                            Spacer()
                            let queued = r.isQueued(show)
                            seriesMenu(show)
                            if let saved = r.recording(for:show) {
                                let pause = r.local == saved && r.wantsPlay
                                Button { r.selectRecording(saved) } label: {
                                    Label("Saved",systemImage:pause ? "pause.fill" : "play.fill")
                                        .foregroundStyle(orange).padding(.horizontal,12).padding(.vertical,7)
                                        .background(.white.opacity(0.1),in:Capsule())
                                }.help(pause ? "Pause recording" : "Play recording")
                                    .accessibilityLabel((pause ? "Pause recording of " : "Play recording of ") + show.title)
                            } else if queued {
                                let active = r.active.contains(show.id)
                                Menu {
                                    Button("Show in Recordings") { r.openRecordings() }
                                    if !active {
                                        Button("Cancel this airing") { r.cancel(show) }
                                    }
                                } label: {
                                    Text(active ? "● Recording" : "In queue").foregroundStyle(active ? orange : .white)
                                }.menuStyle(.borderlessButton).fixedSize()
                            } else {
                                Button(r.upcoming ? "Schedule" : "Save") {
                                    if accepted { r.schedule(show) } else { r.confirm = show }
                                }.padding(.horizontal,12).padding(.vertical,7).background(.white.opacity(0.1),in:Capsule())
                            }
                        }.padding(.vertical,11)
                        Divider()
                    }
                }
            }.id("\(r.station.id)-\(r.upcoming)")
        }.padding(26).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
    }
    func programmeDetails(_ show:Show) -> some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text("BBC " + show.station.name).font(.headline).foregroundStyle(orange)
                Spacer()
                Button("Done") { r.details = nil }.keyboardShortcut(.defaultAction)
            }
            ScrollView {
                VStack(alignment:.leading,spacing:10) {
                    Text(show.title).font(.title.bold())
                    if let episode = show.programme.titles.secondary { Text(episode).font(.title3) }
                    Text((show.start..<show.end).formatted(date:.abbreviated,time:.shortened)).foregroundStyle(.secondary)
                    if let summary = show.programme.synopses?.short { Text(summary).textSelection(.enabled) }
                }.frame(maxWidth:.infinity,alignment:.leading)
            }
            if let id = show.containerID {
                HStack {
                    followButton(id,show.title)
                    Spacer()
                    Button("Browse episodes ›") { r.browseEpisodes(show,in:catalogue) }.foregroundStyle(orange)
                }
            }
        }.padding(24).frame(width:480,height:340).preferredColorScheme(.dark)
            .onExitCommand { r.details = nil }
    }

    var recordings: some View {
        VStack(alignment:.leading,spacing:20) {
            HStack {
                Text("Recordings").font(.largeTitle.bold())
                Spacer()
                Button { r.refresh() } label: { Image(systemName:"arrow.clockwise") }
                    .accessibilityLabel("Refresh recordings").help("Refresh recordings")
                Button("Open in Finder ↗") { NSWorkspace.shared.open(Radio.folder) }.foregroundStyle(orange)
                    .disabled(r.libraryError != nil)
            }
            if r.recorderAvailable {
                Text("Keep Relay open and your Mac awake for scheduled shows.").foregroundStyle(.secondary)
            } else {
                VStack(alignment:.leading,spacing:5) {
                    Label("Install FFmpeg before recording. Playback is available.",systemImage:"exclamationmark.triangle")
                        .foregroundStyle(orange)
                    Text("Run brew install ffmpeg with Homebrew, then refresh Recordings.").textSelection(.enabled)
                }
            }
            let failed = r.recordingScheduleFailures.intersection(r.recordingServices)
            if !failed.isEmpty {
                let names = Station.all.filter { failed.contains($0.id) }.map(\.name).formatted()
                Label("Couldn’t check all broadcasts for \(names). Relay will retry automatically.",systemImage:"exclamationmark.triangle")
                    .foregroundStyle(orange).fixedSize(horizontal:false,vertical:true)
            }
            ScrollView {
                ForEach(r.failedRecordings) { failed in
                    HStack {
                        VStack(alignment:.leading,spacing:4) {
                            Label(failed.job.title,systemImage:"exclamationmark.triangle").font(.headline).foregroundStyle(orange)
                            Text(failed.job.start.formatted() + " · " + failed.reason).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if r.canRetry(failed.job) {
                            Button("Retry") { r.retryRecording(failed.job) }.foregroundStyle(orange)
                        }
                        Button("Dismiss") { r.failedRecordings.removeAll { $0.id == failed.id } }
                    }.padding(.bottom,12)
                }
                seriesList
                ForEach(r.queue) { job in
                    HStack {
                        VStack(alignment:.leading) {
                            Text(job.title).font(.headline)
                            Text(job.station.name + " · " + job.start.formatted()).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if r.active.contains(job.id) { Text("● Recording").foregroundStyle(orange) }
                        else { Button("Cancel") { r.cancel(job) } }
                    }.padding(.vertical,10)
                    Divider()
                }
                HStack {
                    Text("Saved programmes").font(.title3.bold())
                    Spacer()
                    if !r.files.isEmpty || !r.recordingQuery.isEmpty {
                        Picker("Sort recordings",selection:$r.recordingOrder) {
                            ForEach(Radio.RecordingOrder.allCases,id:\.self) { order in Text(order.rawValue).tag(order) }
                        }.labelsHidden().pickerStyle(.menu).buttonStyle(.bordered).fixedSize().help("Sort recordings")
                        TextField("Find a recording",text:$r.recordingQuery).textFieldStyle(.roundedBorder).frame(width:190)
                        if !r.recordingQuery.isEmpty {
                            Button { r.recordingQuery = "" } label: { Image(systemName:"xmark.circle.fill") }
                                .accessibilityLabel("Clear recording search").help("Clear recording search")
                        }
                    }
                }.padding(.vertical,10)
                if let error = r.libraryError {
                    HStack {
                        Label(error,systemImage:"exclamationmark.triangle").fixedSize(horizontal:false,vertical:true)
                        Spacer()
                        Button("Retry") { r.refresh() }.fontWeight(.bold)
                    }.foregroundStyle(orange)
                } else if r.matchingFiles.isEmpty {
                    Text(r.files.isEmpty ? "Saved programmes will appear here." : "No matching recordings.")
                        .foregroundStyle(.secondary).padding(20)
                }
                LazyVStack(spacing:0) {
                    ForEach(r.matchingFiles,id:\.self) { file in
                        let name = file.deletingPathExtension().lastPathComponent
                        HStack {
                            let current = r.local == file && r.player.currentItem != nil
                            let pause = current && r.wantsPlay
                            Button { r.selectRecording(file) } label:{
                                Label {
                                    VStack(alignment:.leading,spacing:4) {
                                        Text(name).font(.headline)
                                        if let detail = r.fileDetails[file] { Text(detail).foregroundStyle(.secondary) }
                                    }
                                } icon: {
                                    Image(systemName:pause ? "pause.circle.fill" : "play.circle.fill")
                                        .font(.title2).foregroundStyle(current ? orange : .white)
                                }
                            }.accessibilityLabel((pause ? "Pause " : "Play ") + name)
                            Spacer()
                            if let position = r.resumePosition(.file(file)) {
                                ResumeMenu(position:position,resume:{ r.play(file:file) },
                                           restart:{ r.play(file:file,fromBeginning:true) },
                                           forget:{ r.forgetPosition(.file(file)) })
                            }
                            Button { NSWorkspace.shared.activateFileViewerSelecting([file]) } label:{ Image(systemName:"folder") }
                                .accessibilityLabel("Show " + name + " in Finder")
                        }.padding(.vertical,12)
                        Divider()
                    }
                }
            }
        }.padding(28).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
    }
    var player: some View {
        let show = r.programme(at:r.listeningDate)
        let title = r.episode?.title ?? r.recordingTitle
            ?? show?.title ?? r.playing?.name ?? r.requestedEpisode?.title ?? r.retry?.title ?? "Ready to listen"
        return HStack(spacing:18) {
            VStack(alignment:.leading,spacing:4) {
                if show != nil, let station = r.playing {
                    Text("BBC " + station.name).font(.caption).foregroundStyle(orange)
                } else if let source = r.episodeSource ?? r.recordingSource {
                    Text(source).font(.caption).foregroundStyle(orange).lineLimit(1).help(source)
                }
                if let playing = r.playing {
                    Button { r.showPlayingStation() } label: {
                        HStack(spacing:4) {
                            Text(title).font(.headline).lineLimit(1)
                            Image(systemName:"chevron.right").font(.caption2)
                        }
                    }.help("Show " + playing.name + " guide · " + title)
                        .accessibilityLabel("Show guide for " + playing.name + ", " + title)
                } else if let episode = r.episode {
                    Button { catalogue.inspect(episode,series:r.episodeContainer) } label: {
                        Text(title).font(.headline).lineLimit(1)
                    }.help("Episode details · " + title)
                } else {
                    Text(title).font(.headline).lineLimit(1).help(title)
                }
                Text(r.waitingForEpisode ? "Loading episode…" : r.retry != nil ? "Retry playback" : r.player.currentItem == nil ? "Select a station" : !r.wantsPlay ? "Paused" : r.player.timeControlStatus != .playing ? "Buffering…" : r.live ? time(r.clock) : elapsed(r.position)).foregroundStyle(.secondary)
            }.frame(width:160,alignment:.leading)
            Button { r.seek(r.position-30) } label:{ Image(systemName:"gobackward.30").font(.title2) }
                .accessibilityLabel("Back 30 seconds").disabled(r.length == 0)
            Button { r.playOrPause() } label:{
                Image(systemName:r.waitingForEpisode ? "xmark.circle.fill" : r.wantsPlay ? "pause.circle.fill" : "play.circle.fill")
                    .font(.system(size:42)).foregroundStyle(orange)
            }
            .accessibilityLabel(r.transportLabel).help(r.transportLabel)
            Button { r.seek(r.position+30) } label:{ Image(systemName:"goforward.30").font(.title2) }
                .accessibilityLabel("Forward 30 seconds").disabled(r.length == 0)
            VStack(spacing:3) {
                Slider(value:Binding(get:{ r.drag ?? r.position },set:{r.drag = $0}),in:0...max(1,r.length)) { editing in
                    if !editing,let value = r.drag { r.seek(value); r.drag = nil }
                }.disabled(r.length == 0).accessibilityLabel("Playback position")
                    .accessibilityValue(r.spokenPosition)
                if r.length > 0 {
                    HStack {
                        Text(r.live ? time(r.clock.addingTimeInterval(-r.position)) : "0:00")
                        Spacer()
                        if let drag = r.drag {
                            let target = r.live ? time(r.clock.addingTimeInterval(drag-r.position)) : elapsed(drag)
                            Text(target + (r.timeLeft.map { " · " + $0 } ?? "")).foregroundStyle(orange)
                        } else if let delay = r.liveDelay {
                            Text(delay).foregroundStyle(orange)
                        } else if let left = r.timeLeft { Text(left) }
                        Spacer()
                        Text(r.live ? time(r.clock.addingTimeInterval(r.length-r.position)) : elapsed(r.length))
                    }.font(.caption).foregroundStyle(.secondary)
                }
            }
            if let station = r.playing {
                Button(r.liveDelay == nil ? "● LIVE" : "Go Live") { r.returnToLive() }
                    .foregroundStyle(orange).help("Return to live " + station.name)
                    .accessibilityLabel("Return to live " + station.name)
            } else if !r.live {
                PlaybackSpeedMenu(r:r)
            }
            MuteButton(r:r)
            Slider(value:$r.volume).frame(width:84).accessibilityLabel("Volume")
        }.padding(.horizontal,24).frame(height:83).background(Color(white:0.12))
    }
}

extension Home {
    func seriesMenu(_ show:Show) -> some View {
        let subscribed = r.subscriptions.contains { $0.id == show.seriesID }
        return Menu {
            if subscribed {
                Button("Manage in Recordings") { r.openRecordings() }
            } else {
                if !r.recorderAvailable { Text("Install FFmpeg before recording. See Recordings for setup.") }
                Text("Record future episodes on " + show.station.name)
                Text("Keep Relay open and Mac awake. Only record where permitted.")
                Text("Older automatic recordings move to Trash.")
                ForEach([0] + Subscription.retentionLimits,id:\.self) { limit in
                    Button(limit == 0 ? "Keep all episodes" : "Keep latest \(limit)") {
                        r.subscribe(show,limit:limit)
                    }
                }
            }
        } label: {
            Text(subscribed ? "Subscribed" : "Record series").foregroundStyle(orange)
        }.menuStyle(.borderlessButton).fixedSize()
    }

    func recordingEstimate(available:Int64?) -> some View {
        let estimate = r.estimatedBytes
        let size = ByteCountFormatter.string(fromByteCount:estimate,countStyle:.file)
        let free = available.map { ByteCountFormatter.string(fromByteCount:$0,countStyle:.file) }
        return VStack(alignment:.leading,spacing:5) {
            Text("Recording queue").font(.title3.bold())
            Text("About " + size + " of audio" + (free.map { " · " + $0 + " available at last refresh" } ?? ""))
                .foregroundStyle(.secondary)
            if let available, available < estimate {
                Label("The queue may need more space than is available.",systemImage:"exclamationmark.triangle")
                    .foregroundStyle(orange)
            }
        }
    }

    var seriesList: some View {
        VStack(alignment:.leading,spacing:12) {
            Text("Series subscriptions").font(.title3.bold())
            if r.subscriptions.isEmpty {
                Text("Choose Record series beside a programme to save future episodes.").foregroundStyle(.secondary)
            } else {
                Text("Limits move older automatic recordings to Trash after the next save.").foregroundStyle(.secondary)
                ForEach($r.subscriptions) { $item in
                    HStack {
                        VStack(alignment:.leading) {
                            Text(item.title).font(.headline)
                            Text((Station.all.first { $0.id == item.service }?.name ?? "") + " · " +
                                 (item.pending.first.map { $0.start.formatted() } ?? "Waiting for next episode"))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Picker("Keep",selection:$item.limit) {
                            Text("All").tag(0)
                            ForEach(Subscription.retentionLimits,id:\.self) { Text("Latest \($0)").tag($0) }
                        }.frame(width:145)
                        Button("Unsubscribe") {
                            r.unsubscribe(item.id)
                        }.foregroundStyle(orange)
                    }
                }
            }
            Divider()
            if !r.queue.isEmpty { recordingEstimate(available:r.availableBytes) }
        }.frame(maxWidth:.infinity,alignment:.leading).padding(.bottom,12)
    }
}
