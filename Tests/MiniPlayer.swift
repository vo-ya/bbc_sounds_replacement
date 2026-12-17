import SwiftUI
import AVFoundation

@main struct MiniPlayerTests {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        precondition(Radio.timeLeft(length:3660,position:60,speed:2) == "30:00 left")
        precondition(Radio.timeLeft(length:3660,position:60,speed:0.75) == "1:20:00 left")
        precondition(Radio.timeLeft(length:30,position:40,speed:1) == "0:00 left")
        precondition(Radio.timeLeft(length:0,position:0,speed:1) == nil)
        let suite = "MiniTests." + UUID().uuidString
        let prefs = UserDefaults(suiteName:suite)!
        defer { prefs.removePersistentDomain(forName:suite) }
        prefs.set(["episode:test":90.0,"file:test.m4a":45.0],forKey:"playbackProgress")
        let radio = Radio(preferences:prefs)
        radio.player.isMuted = true
        let returning = Radio(automaticUpdates:true,preferences:prefs)
        returning.recordingQuery = "Finder"
        let show = Show(pid:"returned",service_id:returning.station.id,start:Date(),end:Date().addingTimeInterval(60),
                        programme:.init(id:nil,ancestors:nil,titles:.init(primary:"Finder",secondary:nil),images:nil,synopses:nil))
        let imported = show.file
        try Data([42]).write(to:imported)
        NotificationCenter.default.post(name:NSApplication.didBecomeActiveNotification,object:NSApp)
        precondition(returning.matchingFiles.first?.lastPathComponent == imported.lastPathComponent)
        precondition(returning.recording(for:show) != nil)
        let firstDetail = returning.recording(for:show).flatMap { returning.fileDetails[$0] }
        try Data(count:4096).write(to:imported)
        NotificationCenter.default.post(name:NSApplication.didBecomeActiveNotification,object:NSApp)
        precondition(returning.recording(for:show).flatMap { returning.fileDetails[$0] } != firstDetail)
        try FileManager.default.removeItem(at:imported)
        NotificationCenter.default.post(name:NSApplication.didBecomeActiveNotification,object:NSApp)
        precondition(returning.matchingFiles.isEmpty && returning.recordingQuery == "Finder")
        precondition(returning.recording(for:show) == nil)
        let delegate = RelayDelegate()
        delegate.radio = radio
        delegate.confirmQuit = { _ in preconditionFailure("Idle quit should not prompt") }
        precondition(delegate.applicationShouldTerminate(NSApp) == .terminateNow)
        radio.active = ["recording"]
        delegate.confirmQuit = { alert in
            precondition(alert.buttons.map(\.title) == ["Keep Recording","Quit Relay"])
            return .alertFirstButtonReturn
        }
        precondition(delegate.applicationShouldTerminate(NSApp) == .terminateCancel)
        delegate.confirmQuit = { _ in .alertSecondButtonReturn }
        precondition(delegate.applicationShouldTerminate(NSApp) == .terminateNow)
        radio.active = []
        let screen = NSRect(x:0,y:60,width:1024,height:700)
        let mini = MiniPlayerPanel { _ in screen }
        let menu = RelayMenu(r:radio,catalogue:Catalogue(defaults:prefs),mini:mini)
        let view = NSHostingView(rootView:menu)
        let window = NSPanel(contentRect:NSRect(origin:screen.origin,size:view.fittingSize),
                             styleMask:[.titled,.closable,.nonactivatingPanel],backing:.buffered,defer:false)
        window.contentView = view
        window.delegate = mini
        let idle = view.frame.height
        radio.active = ["one","two"]
        let selected = radio.station
        radio.openRecordings()
        precondition(radio.library && radio.station == selected && radio.player.currentItem == nil)
        radio.active = []
        radio.player.replaceCurrentItem(with:AVPlayerItem(asset:AVMutableComposition()))
        for _ in 0..<50 where view.frame.height <= idle {
            window.layoutIfNeeded()
            try await Task.sleep(for:.milliseconds(20))
        }
        precondition(view.frame.height > idle && view.fittingSize == view.frame.size)
        precondition(screen.contains(window.frame))
        mini.toggle(r:radio,catalogue:menu.catalogue) {}
        let floating = mini.panel!
        floating.setFrameOrigin(NSPoint(x:1400,y:100))
        NotificationCenter.default.post(name:NSApplication.didChangeScreenParametersNotification,object:NSApp)
        precondition(screen.contains(floating.frame), "Panel must return from the disconnected display")
        floating.setFrameOrigin(NSPoint(x:180,y:240))
        let onScreen = floating.frame
        NotificationCenter.default.post(name:NSApplication.didChangeScreenParametersNotification,object:NSApp)
        precondition(floating.frame == onScreen)
        floating.close()
        let source = radio.player.currentItem
        radio.forgetPosition(.episode("test"))
        let reopened = Radio(preferences:prefs)
        precondition(reopened.resumePosition(.episode("test")) == nil)
        let testFile = Radio.folder.appendingPathComponent("test.m4a")
        precondition(reopened.resumePosition(.file(testFile)) == 45 && source === radio.player.currentItem)
        radio.forgetPosition(.file(testFile))
        precondition(Radio(preferences:prefs).resumePosition(.file(testFile)) == nil)
        let home = Home(r:radio,catalogue:menu.catalogue,mini:mini)
        radio.playing = Station.all[2]
        radio.library = true
        radio.upcoming = true
        radio.query = "Old filter"
        radio.showPlayingStation()
        precondition(!radio.library && !radio.onDemand && radio.station == radio.playing)
        precondition(!radio.upcoming && radio.query.isEmpty && radio.player.currentItem === source)
        radio.playing = nil
        let failing = Radio(preferences:prefs)
        failing.player.isMuted = true
        let previous = AVPlayerItem(asset:AVMutableComposition())
        failing.player.replaceCurrentItem(with:previous)
        failing.playing = Station.all[0]
        let current = AVPlayerItem(asset:AVMutableComposition())
        failing.player.replaceCurrentItem(with:current)
        failing.wantsPlay = true
        NotificationCenter.default.post(name:AVPlayerItem.failedToPlayToEndTimeNotification,object:previous)
        try await Task.sleep(for:.milliseconds(50))
        precondition(failing.player.currentItem === current && failing.retry == nil)
        NotificationCenter.default.post(name:AVPlayerItem.failedToPlayToEndTimeNotification,object:current)
        for _ in 0..<50 where failing.retry == nil { try await Task.sleep(for:.milliseconds(10)) }
        precondition(failing.retry?.title == Station.all[0].name && !failing.wantsPlay)
        let same = try JSONDecoder().decode(Listing.self,from:Data(#"{"id":"test","titles":{"primary":"Same","secondary":"Same"},"network":{"short_title":"Radio 4"}}"#.utf8))
        failing.episode = same
        precondition(failing.episodeSource == "Radio 4")
        let browse = home.catalogue
        browse.section = .results
        browse.selection = ("show","Example")
        let rows = try JSONDecoder().decode([Listing].self,from:Data(#"[{"id":"one","titles":{"primary":"First"}},{"id":"two","titles":{"primary":"Second"}}]"#.utf8))
        browse.apply(.init(total:3,data:[rows[0]]),more:false)
        browse.apply(.init(total:3,data:[rows[1]]),more:true)
        browse.episodeFilter = "Second"
        radio.openRecordings()
        radio.openOnDemand()
        precondition(radio.onDemand && !radio.library)
        radio.openGuide()
        precondition(!radio.onDemand && !radio.library && radio.player.currentItem === source)
        radio.openRecordings()
        precondition(radio.library && radio.player.currentItem === source)
        radio.openOnDemand()
        precondition(radio.onDemand && !radio.library && radio.player.currentItem === source)
        precondition(browse.section == .results && browse.selection?.0 == "show")
        precondition(browse.nextOffset == 2 && browse.matchingEpisodes.first?.id == "two" && !browse.busy)
        home.mini.toggle(r:radio,catalogue:home.catalogue) {}
        precondition(menu.mini.panel != nil && menu.mini.panel === home.mini.panel)
        menu.mini.toggle(r:radio,catalogue:menu.catalogue) {}
        precondition(home.mini.panel == nil && radio.player.currentItem === source)
        print("Mini player fits at screen edge",idle,view.frame.height)
    }
}
