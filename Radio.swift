import Combine
import SwiftUI
import AVFoundation

func elapsed(_ value:Double) -> String {
    guard value.isFinite, value >= 0, value < Double(Int.max) else { return "–:––" }
    let seconds = Int(value)
    if seconds >= 3600 { return String(format:"%d:%02d:%02d",seconds/3600,seconds/60%60,seconds%60) }
    return String(format:"%d:%02d",seconds/60,seconds%60)
}

struct Station: Identifiable, Hashable {
    let id, pool, badge, hex, name: String
    var url: URL {
        URL(string:"https://as-hls-ww-live.akamaized.net/pool_\(pool)/live/ww/\(id)/\(id).isml/\(id)-audio=320000.m3u8")!
    }
    var color: Color {
        let n = Int(hex, radix:16)!
        return Color(red:Double(n >> 16)/255, green:Double(n >> 8 & 255)/255, blue:Double(n & 255)/255)
    }
    static let all = try! String(contentsOf: Bundle.main.url(forResource:"Stations",withExtension:"txt")!, encoding:.utf8)
        .split(whereSeparator:\.isNewline).filter { !$0.allSatisfy(\.isWhitespace) }.map { line in
            let f = line.split(maxSplits:4,whereSeparator:\.isWhitespace).map(String.init)
            return Station(id:f[0],pool:f[1],badge:f[2],hex:f[3],name:f[4])
        }
}

struct Show: Codable, Identifiable {
    let pid, service_id: String
    let start, end: Date
    let programme: Programme
    struct Programme: Codable {
        struct Parent: Codable { let type, id: String }
        let id: String?
        let ancestors: [Parent]?
        struct Titles: Codable { let primary: String; let secondary: String? }
        struct Artwork: Codable { let url: String }
        struct Summary: Codable { let short: String? }
        let titles: Titles
        let images: [Artwork]?
        let synopses: Summary?
    }
    var id: String { service_id + pid }
    var title: String { programme.titles.primary }
    func matches(_ query:String) -> Bool {
        query.split(whereSeparator:\.isWhitespace).allSatisfy { term in
            title.localizedStandardContains(term) || programme.titles.secondary?.localizedStandardContains(term) == true
        }
    }
    var image: URL? {
        for art in programme.images ?? [] {
            if let url = URL(string:art.url.replacingOccurrences(of:"{recipe}",with:"640x360")),
               url.scheme == "https", url.host != nil { return url }
        }
        return nil
    }
    var station: Station { Station.all.first { $0.id == service_id }! }
    static func recordingName(title:String, pid:String) -> String {
        let unsafe = CharacterSet.controlCharacters.union(CharacterSet(charactersIn:"/:"))
        func clean(_ value:String) -> String {
            value.components(separatedBy:unsafe).joined(separator:"-")
        }
        let identifier = String(clean(pid).unicodeScalars.prefix(40))
        let suffix = " - " + identifier + ".m4a"
        var name = title.hasPrefix(".") ? "Relay " : ""
        for character in clean(title).prefix(70) {
            guard name.utf8.count + character.utf8.count + suffix.utf8.count <= 255 else { break }
            name.append(character)
        }
        if name.isEmpty { name = "Relay" }
        return name + suffix
    }
    var file: URL {
        Radio.folder.appendingPathComponent(Self.recordingName(title:title,pid:pid))
    }
    static func scheduleDays(around date:Date) -> [Date] {
        var calendar = Calendar(identifier:.gregorian)
        calendar.timeZone = TimeZone(identifier:"Europe/London")!
        let today = calendar.startOfDay(for:date)
        return [0,-1,1].compactMap { calendar.date(byAdding:.day,value:$0,to:today) }
    }
    static func schedule(_ station:Station, day:Date) async throws -> [Show] {
        let format = DateFormatter()
        format.locale = Locale(identifier:"en_US_POSIX")
        format.timeZone = TimeZone(identifier:"Europe/London")
        format.dateFormat = "yyyy-MM-dd"
        let url = URL(string:"https://rms.api.bbc.co.uk/v2/broadcasts?service=\(station.id)&date=\(format.string(from:day))&limit=100")!
        let (data,response) = try await BBC.data(for:URLRequest(url:url))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try decodeSchedule(data,station:station)
    }
    static func decodeSchedule(_ data:Data, station:Station) throws -> [Show] {
        struct Result: Decodable { let data: [DecodedRow<Show>] }
        let decoder = JSONDecoder()
        // Foundation's ISO decoder can roll February 30 into March or ignore
        // trailing text. Neither should produce a playable or recordable slot.
        func timestamp(_ format:String) -> DateFormatter {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier:"en_US_POSIX")
            formatter.dateFormat = format
            formatter.isLenient = false
            return formatter
        }
        let whole = timestamp("yyyy-MM-dd'T'HH:mm:ssXXXXX")
        let fractional = timestamp("yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX")
        decoder.dateDecodingStrategy = .custom { decoder in
            let value = try decoder.singleValueContainer().decode(String.self)
            let formatter = value.contains(".") ? fractional : whole
            guard let date = formatter.date(from:value) else { throw URLError(.cannotParseResponse) }
            return date
        }
        let rows = try decoder.decode(Result.self,from:data).data
        let listings = rows.compactMap(\.item).filter {
            $0.service_id == station.id && $0.end > $0.start && !$0.pid.isEmpty &&
                !$0.title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
        }
        guard !listings.isEmpty else { throw URLError(.cannotDecodeContentData) }
        return listings
    }
}

extension Show.Programme.Titles {
    init(from decoder:Decoder) throws {
        let fields = try decoder.container(keyedBy:CodingKeys.self)
        primary = try fields.decode(String.self,forKey:.primary)
        secondary = try? fields.decode(String.self,forKey:.secondary)
    }
}

extension Show.Programme {
    init(from decoder:Decoder) throws {
        let fields = try decoder.container(keyedBy:CodingKeys.self)
        titles = try fields.decode(Titles.self,forKey:.titles)
        let episode = try? fields.decode(String.self,forKey:.id)
        id = episode?.isEmpty == true ? nil : episode
        let parents = try? fields.decode([DecodedRow<Parent>].self,forKey:.ancestors)
        ancestors = parents?.compactMap(\.item).filter { !$0.id.isEmpty }
        let artwork = try? fields.decode([DecodedRow<Artwork>].self,forKey:.images)
        images = artwork?.compactMap(\.item)
        synopses = try? fields.decode(Summary.self,forKey:.synopses)
    }
}

@MainActor final class Radio: ObservableObject {
#if RELAY_TESTS
    // Tests/test.sh builds each test executable inside its temporary directory.
    nonisolated static let folder = Bundle.main.bundleURL.resolvingSymlinksInPath().appendingPathComponent("Recordings",isDirectory:true)
#else
    nonisolated static let folder = FileManager.default.urls(for:.musicDirectory,in:.userDomainMask)[0].appendingPathComponent("Relay")
#endif
    @Published private(set) var pinnedStations = [Station]()
    var stationChoices: [Station] {
        pinnedStations + Station.all.filter { !pinnedStations.contains($0) }
    }
    func togglePin(_ station:Station) {
        if pinnedStations.contains(station) { pinnedStations.removeAll { $0 == station } }
        else { pinnedStations.insert(station,at:0) }
        preferences.set(pinnedStations.map(\.id),forKey:"pinnedStations")
    }
    @Published var upcoming = false
    @Published var query = ""
    @Published var drag: Double?
    @Published var confirm: Show?
    @Published var details: Show?
    func browseEpisodes(_ show:Show, in catalogue:Catalogue) {
        guard let id = show.containerID else { return }
        details = nil
        openOnDemand()
        catalogue.open((id,show.title))
    }
    @Published var station = Station.all[0] {
        didSet {
            guard oldValue != station else { return }
            retry = nil
            if playing == oldValue && !shows.isEmpty { playbackShows = shows }
            shows = []
            query = ""
            upcoming = false
            scheduleNotice = nil
            preferences.set(station.id,forKey:"selectedStation")
        }
    }
    @Published var library = false
    func showPlayingStation() {
        guard let playing else { return }
        station = playing
        upcoming = false
        query = ""
        openGuide()
    }
    func openGuide() {
        library = false
        onDemand = false
    }
    func openOnDemand() {
        library = false
        onDemand = true
    }
    func openRecordings() {
        refresh()
        library = true
    }
    @Published var onDemand = false
    private var openedMainWindow = false
    func openMainWindow(_ catalogue:Catalogue) {
        guard !openedMainWindow else { return }
        openedMainWindow = true
        if !catalogue.followed.isEmpty {
            catalogue.section = .following
            onDemand = true
        }
    }
    @Published var episode: Listing?
    var episodeSource: String? {
        guard let item = episode ?? (waitingForEpisode ? requestedEpisode : nil) else { return nil }
        if item.titles.primary != item.title { return item.titles.primary }
        return item.network?.short_title ?? "On demand"
    }
    @Published private(set) var requestedEpisode: Listing?
    var resolving: String? { requestedEpisode?.id }
    var waitingForEpisode: Bool { requestedEpisode != nil && player.currentItem == nil }
    struct PlaybackRetry {
        let title, source: String
        let start: @MainActor (Radio) -> Void
    }
    @Published private(set) var retry: PlaybackRetry?
    var transportLabel: String {
        if waitingForEpisode { return "Cancel loading" }
        if retry != nil { return "Retry playback" }
        return wantsPlay ? "Pause" : "Play"
    }
    private(set) var streamRequest: Task<Void,Never>?
    var live: Bool { local == nil && episode == nil }
    private(set) var episodeContainer: String?
    private func cancelStreamRequest() {
        streamRequest?.cancel()
        streamRequest = nil
        requestedEpisode = nil
    }
    @Published private(set) var upNext: ArraySlice<Listing> = []
    typealias Resolver = @MainActor (Listing) async throws -> URL
    private var playlistResolver: Resolver = BBC.stream
    func canQueueNext(_ item:Listing) -> Bool {
        guard let episode, player.currentItem != nil, resolving == nil else { return false }
        return episode.id != item.id
    }
    func queueNext(_ item:Listing, series:String? = nil) {
        guard canQueueNext(item) else { return }
        var copy = item
        if let series { copy.container = .init(id:series) }
        upNext = [copy] + upNext.filter { $0.id != item.id }
    }
    func removeQueuedEpisode(_ id:String) {
        guard resolving == nil, let index = upNext.firstIndex(where:{ $0.id == id }) else { return }
        upNext.remove(at:index)
        if upNext.isEmpty { stopAfterCurrent() }
    }
    func playNext() {
        guard let next = upNext.first, resolving != next.id else { return }
        listen(next,then:upNext.dropFirst(),resolve:playlistResolver)
    }
    func stopAfterCurrent() {
        sleepAtEpisodeEnd = false
        upNext = []
        playlistResolver = BBC.stream
    }
    func playAll(_ items:[Listing],resolve:@escaping Resolver = BBC.stream) {
        guard let first = items.first else { return }
        listen(first,then:items.dropFirst(),resolve:resolve)
    }
    func listen(_ item:Listing, container:String? = nil, fromBeginning:Bool = false,
                then remaining:ArraySlice<Listing> = [],
                resolve:@escaping Resolver = BBC.stream) {
        // Keep the playing queue until play() successfully switches sources.
        if player.currentItem == nil { stopAfterCurrent() }
        let cancelOnly = resolving == item.id
        cancelStreamRequest()
        if cancelOnly { return }
        retry = nil
        requestedEpisode = item
        streamRequest = Task {
            do {
                try Task.checkCancellation()
                let url = try await resolve(item)
                try Task.checkCancellation()
                play(remote:(item,url),fromBeginning:fromBeginning)
                episodeContainer = container ?? item.container?.id
                if !remaining.isEmpty {
                    upNext = remaining
                    playlistResolver = resolve
                }
            } catch {
                if !Task.isCancelled {
                    requestedEpisode = nil
                    if player.currentItem == nil {
                        retry = PlaybackRetry(title:item.title,source:"On demand") { radio in
                            radio.listen(item,container:container,fromBeginning:fromBeginning,then:remaining,resolve:resolve)
                        }
                    }
                    let reason = switch (error as? URLError)?.code {
                    case .notConnectedToInternet, .networkConnectionLost: "Check your internet connection and try again."
                    case .timedOut: "The BBC took too long to respond. Try again."
                    default: error.localizedDescription
                    }
                    message = reason + "\n" + item.title
                }
            }
        }
    }
    @Published var shows = [Show]()
    @Published var loading = false
    @Published private(set) var scheduleNotice: String?
    @Published var now = Date()
    @Published var message: String?
    @Published var playing: Station?
    @Published var local: URL?
    @Published private var recordingTags: (title:String,source:String?)?
    var recordingTitle: String? { recordingTags?.title ?? local?.deletingPathExtension().lastPathComponent }
    var recordingSource: String? { recordingTags?.source }

    private func readRecordingTags(_ item:AVPlayerItem) async {
        guard let metadata = try? await item.asset.load(.commonMetadata) else { return }
        var tags = [AVMetadataKey:String]()
        for tag in metadata {
            guard let key = tag.commonKey, [.commonKeyTitle,.commonKeyAlbumName,.commonKeyArtist].contains(key),
                  let value = try? await tag.load(.stringValue)?.trimmingCharacters(in:.whitespacesAndNewlines),
                  !value.isEmpty else { continue }
            tags[key] = value
        }
        guard item === player.currentItem, let title = tags[.commonKeyTitle] else { return }
        let source = [tags[.commonKeyAlbumName],tags[.commonKeyArtist]].compactMap { $0 }.first { $0 != title }
        recordingTags = (title,source)
    }
    private var recordingsByName = [String:URL]()
    private var recordingsByPID = [String:URL]()
    @Published var files = [URL]() {
        didSet {
            recordingsByName = Dictionary(files.map { ($0.deletingPathExtension().lastPathComponent,$0) },
                                          uniquingKeysWith:{ newest,_ in newest })
            // A corrected title can leave the same broadcast under its original name.
            // Only use an unambiguous, unmodified identifier as a fallback.
            var seen = Set<String>()
            recordingsByPID.removeAll(keepingCapacity:true)
            for (name,url) in recordingsByName {
                guard let separator = name.range(of:" - ",options:.backwards) else { continue }
                let pid = String(name[separator.upperBound...])
                guard !pid.isEmpty, pid.allSatisfy({ $0.isLetter || $0.isNumber }) else { continue }
                recordingsByPID[pid] = seen.insert(pid).inserted ? url : nil
            }
            filterRecordings()
        }
    }
    func recording(for show:Show) -> URL? {
        recordingsByName[show.file.deletingPathExtension().lastPathComponent] ?? recordingsByPID[show.pid]
    }
    enum RecordingOrder:String, CaseIterable {
        case newest = "Newest first", largest = "Largest first", name = "Filename"
    }
    @Published var recordingOrder = RecordingOrder.newest {
        didSet {
            preferences.set(recordingOrder.rawValue,forKey:"recordingOrder")
            sortRecordings()
        }
    }
    @Published var recordingQuery = "" { didSet { filterRecordings() } }
    private(set) var matchingFiles = [URL]()
    private func filterRecordings() {
        let terms = recordingQuery.split(whereSeparator:\.isWhitespace)
        guard !terms.isEmpty else { matchingFiles = files; return }
        matchingFiles = files.filter { file in
            let name = file.deletingPathExtension().lastPathComponent
            return terms.allSatisfy { name.localizedStandardContains($0) }
        }
    }
    private(set) var queue = [Show]()
    private var queuedIDs = Set<String>()
    func isQueued(_ show:Show) -> Bool { queuedIDs.contains(show.id) }
    private func updateQueue() {
        queue = (jobs + subscriptions.flatMap(\.pending)).sorted { $0.start < $1.start }
        queuedIDs = Set(queue.map(\.id))
    }
    @Published var jobs = [Show]() {
        didSet {
            updateQueue()
            preferences.set(try? JSONEncoder().encode(jobs),forKey:"queue")
        }
    }
    @Published var subscriptions = [Subscription]() {
        didSet {
            updateQueue()
            preferences.set(try? JSONEncoder().encode(subscriptions),forKey:"subscriptions")
        }
    }
    struct RecordingFailure: Identifiable {
        let job: Show
        let reason: String
        var id: String { job.id }
    }
    @Published var failedRecordings = [RecordingFailure]()
    @Published var active = Set<String>()
    @Published var recordingScheduleFailures = Set<String>()
    let player = AVPlayer()
    private let preferences: UserDefaults
    static let playbackSpeeds: [Float] = [0.75,1,1.25,1.5,1.75,2]
    @Published private(set) var playbackSpeed: Float = 1
    func setPlaybackSpeed(_ value:Float) {
        guard Self.playbackSpeeds.contains(value) else { return }
        playbackSpeed = value
        preferences.set(value,forKey:"playbackSpeed")
        guard !live else { return }
        player.defaultRate = value
        if player.rate != 0 { player.rate = value }
    }
    @Published private(set) var muted = false {
        didSet {
            player.isMuted = muted
            if muted != oldValue { preferences.set(muted,forKey:"relayMuted") }
        }
    }
    @Published var volume: Double = 1 {
        didSet {
            player.volume = Float(volume)
            preferences.set(volume,forKey:"relayVolume")
            if volume == 0 && oldValue > 0 { preferences.set(oldValue,forKey:"audibleVolume") }
            muted = volume == 0
        }
    }
    func adjustVolume(up:Bool) {
        let target = volume + (up ? 0.05 : -0.05)
        volume = min(1,max(0,(target * 1000).rounded() / 1000))
    }
    func toggleMute() {
        if volume == 0 {
            let previous = preferences.double(forKey:"audibleVolume")
            volume = previous > 0 && previous <= 1 ? previous : 0.5
            return
        }
        muted.toggle()
    }
    var pending: Date?
    @Published var wantsPlay = false
    private var playbackErrorObserver: AnyCancellable?
    private var activationObserver: AnyCancellable?
    private var terminationObserver: AnyCancellable?
    private var playbackTimer: AnyCancellable?
    @Published private var playbackShows = [Show]()

    func programme(at date:Date) -> Show? {
        guard let playing else { return nil }
        func matches(_ show:Show) -> Bool {
            show.service_id == playing.id && show.start <= date && date < show.end
        }
        return shows.first(where:matches) ?? playbackShows.first(where:matches)
    }

    struct PlaybackDay: Equatable {
        let station: Station
        let day: Date
    }
    var missingPlaybackDay: PlaybackDay? {
        guard let playing, programme(at:listeningDate) == nil,
              playing != station || !loading else { return nil }
        return PlaybackDay(station:playing,day:Show.scheduleDays(around:listeningDate)[0])
    }
    func loadPlaybackDay(_ station:Station, date:Date,
                         fetch:(Station,Date) async throws -> [Show] = { try await Show.schedule($0,day:$1) }) async {
        guard let list = try? await fetch(station,date),
              !Task.isCancelled, playing == station else { return }
        let days = Show.scheduleDays(around:date)
        let oldest = now.addingTimeInterval(-86400)
        let cached = playbackShows.filter {
            $0.end > oldest && ($0.start < days[0] || $0.start >= days[2])
        }
        playbackShows = list + cached
    }

    func returnToLive() {
        guard playing != nil else { return }
        cancelStreamRequest()
        pending = nil
        if length > 0 { seek(length) }
        wantsPlay = true
        player.play()
    }
    var current: Show? { shows.first { $0.start <= now && $0.end > now } }
    var recent: [Show] { shows.filter { $0.start > now.addingTimeInterval(-21480) && $0.start <= now }.reversed() }
    var future: [Show] { shows.filter { $0.start > now } }
    var range: CMTimeRange? { player.currentItem?.seekableTimeRanges.last?.timeRangeValue }
    var length: Double { range?.duration.seconds ?? 0 }
    var position: Double {
        guard let range, player.currentTime().seconds.isFinite else { return 0 }
        return min(length,max(0,player.currentTime().seconds - range.start.seconds))
    }
    static func liveDelay(length:Double,position:Double) -> String? {
        let seconds = length - position
        guard seconds.isFinite, seconds >= 30 else { return nil }
        return elapsed(seconds) + " behind live"
    }
    var liveDelay: String? {
        live ? Self.liveDelay(length:length,position:drag ?? position) : nil
    }
    static func timeLeft(length:Double,position:Double,speed:Float) -> String? {
        guard length.isFinite, length > 0, position.isFinite, speed.isFinite, speed > 0 else { return nil }
        let remaining = max(0,length - max(0,position)) / Double(speed)
        return elapsed(ceil(remaining)) + " left"
    }
    var timeLeft: String? {
        live ? nil : Self.timeLeft(length:length,position:drag ?? position,speed:playbackSpeed)
    }
    var spokenPosition: String {
        guard length > 0 else { return "Unavailable" }
        let value = drag ?? position
        if live { return liveDelay ?? "Live" }
        return elapsed(value) + " of " + elapsed(length)
    }
    var clock: Date { player.currentItem?.currentDate() ?? now.addingTimeInterval(position-length-20) }
    var listeningDate: Date { pending ?? (length > 0 ? clock : now) }
    init(automaticUpdates:Bool = false, preferences:UserDefaults = .standard) {
        self.preferences = preferences
        if let id = preferences.string(forKey:"selectedStation"),
           let saved = Station.all.first(where:{ $0.id == id }) { station = saved }
        var restoredPins = Set<String>()
        pinnedStations = (preferences.stringArray(forKey:"pinnedStations") ?? []).compactMap { id in
            guard restoredPins.insert(id).inserted else { return nil }
            return Station.all.first { $0.id == id }
        }
        recordingOrder = RecordingOrder(rawValue:preferences.string(forKey:"recordingOrder") ?? "") ?? .newest
        progress = Self.savedProgress(in:preferences)
        let speed = preferences.float(forKey:"playbackSpeed")
        if Self.playbackSpeeds.contains(speed) { playbackSpeed = speed }
        if let saved = preferences.object(forKey:"relayVolume") as? Double {
            _volume = Published(initialValue:min(1,max(0,saved)))
            player.volume = Float(volume)
        }
        muted = volume == 0 || preferences.bool(forKey:"relayMuted")
        player.isMuted = muted
        playbackErrorObserver = NotificationCenter.default.publisher(for:AVPlayerItem.failedToPlayToEndTimeNotification)
            .receive(on:DispatchQueue.main)
            .sink { [weak self] note in
                guard let self, let item = note.object as? AVPlayerItem, self.player.currentItem === item else { return }
                self.playbackFailed(item.error?.localizedDescription ?? "Playback was interrupted. Try again.")
            }
        // Playback continues when the main window is closed.
        if automaticUpdates {
            activationObserver = NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)
                .sink { [weak self] _ in self?.refresh() }
            terminationObserver = NotificationCenter.default.publisher(for:NSApplication.willTerminateNotification)
                .sink { [weak self] _ in self?.checkpoint() }
            playbackTimer = Timer.publish(every:0.5,on:.main,in:.common).autoconnect()
                .sink { [weak self] _ in self?.tick() }
        }
        refresh()
        let valid = Set(Station.all.map(\.id))
        var queued = Set<String>()
        jobs = restored(Show.self,key:"queue").filter {
            valid.contains($0.service_id) && $0.end > $0.start && queued.insert($0.id).inserted
        }
        var seen = Set<String>()
        subscriptions = restored(Subscription.self,key:"subscriptions").compactMap { stored in
            guard valid.contains(stored.service), seen.insert(stored.id).inserted else { return nil }
            var item = stored
            if !Subscription.retentionLimits.contains(item.limit) { item.limit = 0 }
            item.pending = stored.pending.filter {
                $0.service_id == stored.service && $0.seriesID == stored.id && $0.end > $0.start
                    && queued.insert($0.id).inserted
            }
            return item
        }
        updateQueue()
        if automaticUpdates { watchRecordings() }
    }

    private var recordingObserver: AnyCancellable?
    private(set) var recordingScan: Task<Void,Never>?
    func watchRecordings(fetch:@escaping @Sendable (Station,Date) async throws -> [Show] = {
        try await Show.schedule($0,day:$1)
    }) {
        recordingObserver = $jobs.combineLatest($subscriptions)
            .map { jobs,series in Set(jobs.map(\.service_id)).union(series.map(\.service)) }
            .removeDuplicates()
            .sink { [weak self] services in
                self?.recordingScan?.cancel()
                self?.recordingScan = nil
                self?.recordingScheduleFailures.formIntersection(services)
                guard !services.isEmpty else { return }
                self?.recordingScan = Task { [weak self] in
                    while self != nil && !Task.isCancelled {
                        await self?.scan(fetch:fetch)
                        try? await Task.sleep(for:.seconds(600))
                    }
                }
            }
    }

    private func restored<T:Decodable>(_ type:T.Type,key:String) -> [T] {
        guard let data = preferences.data(forKey:key),
              let rows = try? JSONSerialization.jsonObject(with:data) as? [Any] else { return [] }
        return rows.compactMap { row in
            guard let object = row as? [String:Any],
                  let bytes = try? JSONSerialization.data(withJSONObject:object) else { return nil }
            return try? JSONDecoder().decode(type,from:bytes)
        }
    }
    @Published private(set) var availableBytes: Int64?
    @Published private(set) var recorderAvailable = false
    @Published private(set) var libraryError: String?
    private struct RecordingInfo: Equatable {
        let date: Date?
        let size: Int
    }
    private var fileInfo = [URL:RecordingInfo]()
    private(set) var fileDetails = [URL:String]()
    func refresh(in folder:URL = Radio.folder, recorder:String? = Recorder.executable) {
        recorderAvailable = recorder != nil
        let keys: Set<URLResourceKey> = [.isRegularFileKey,.fileSizeKey,.contentModificationDateKey]
        let entries: [URL]
        do {
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            entries = try FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:Array(keys),options:.skipsHiddenFiles)
            let volume = try? folder.resourceValues(forKeys:[.volumeAvailableCapacityKey,.volumeAvailableCapacityForImportantUsageKey])
            availableBytes = [volume?.volumeAvailableCapacity.map(Int64.init),volume?.volumeAvailableCapacityForImportantUsage]
                .compactMap { $0 }.max()
            libraryError = nil
        } catch {
            fileInfo.removeAll()
            fileDetails.removeAll()
            availableBytes = nil
            libraryError = "Can’t open Music/Relay. " + error.localizedDescription
            files = []
            return
        }
        var info = [URL:RecordingInfo]()
        for url in entries where url.pathExtension.lowercased() == "m4a" {
            guard let file = try? url.resourceValues(forKeys:keys), file.isRegularFile == true,
                  let size = file.fileSize, size > 0 else { continue }
            info[url] = RecordingInfo(date:file.contentModificationDate,size:size)
        }
        guard info != fileInfo || files.count != info.count else { return }
        fileInfo = info
        fileDetails = info.mapValues { file in
            let date = file.date.map { $0.formatted() + " · " } ?? ""
            return date + ByteCountFormatter.string(fromByteCount:Int64(file.size),countStyle:.file)
        }
        sortRecordings()
    }
    private func sortRecordings() {
        files = fileInfo.sorted {
            if recordingOrder == .largest && $0.value.size != $1.value.size { return $0.value.size > $1.value.size }
            let lhs = $0.value.date ?? .distantPast
            let rhs = $1.value.date ?? .distantPast
            if recordingOrder != .name && lhs != rhs { return lhs > rhs }
            return $0.key.lastPathComponent.localizedStandardCompare($1.key.lastPathComponent) == .orderedAscending
        }.map(\.key)
    }
    private var guideRequest = UUID()
    private var guideCache = [Station:(updated:Date,day:Date,shows:[Show])]()
    func load(preferCache:Bool = false,fetch:@escaping @Sendable (Station,Date) async throws -> [Show] = {
        try await Show.schedule($0,day:$1)
    }) async {
        let request = UUID()
        guideRequest = request
        let requested = station
        let instant = Date()
        let days = Show.scheduleDays(around:instant)
        scheduleNotice = nil
        if preferCache, let entry = guideCache[requested], entry.day == days[0],
           (0..<120).contains(instant.timeIntervalSince(entry.updated)) {
            shows = entry.shows
            loading = false
            return
        }
        loading = true
        defer { if guideRequest == request { loading = false } }
        var calendar = Calendar(identifier:.gregorian)
        calendar.timeZone = TimeZone(identifier:"Europe/London")!
        var cached = Dictionary(grouping:shows.filter { $0.service_id == requested.id }) {
            calendar.startOfDay(for:$0.start)
        }
        var failed = false
        await withTaskGroup(of:(Date,[Show]?).self) { group in
            for day in days {
                group.addTask { (day,try? await fetch(requested,day)) }
            }
            for await (day,list) in group {
                guard guideRequest == request, requested == station, !Task.isCancelled else {
                    group.cancelAll()
                    break
                }
                if let list { cached[day] = list } else { failed = true }
                let rows = days.flatMap { cached[$0] ?? [] }
                shows = Dictionary(rows.map { ($0.id,$0) },uniquingKeysWith:{ first,_ in first })
                    .values.sorted { $0.start < $1.start }
            }
        }
        guard guideRequest == request, requested == station, !Task.isCancelled else { return }
        if !failed && !shows.isEmpty {
            guideCache[requested] = (instant,days[0],shows)
        } else {
            guideCache[requested] = nil
        }
        if failed {
            scheduleNotice = shows.isEmpty ? "Schedule unavailable. You can still listen live."
                : "Some listings couldn’t be updated."
        }
    }
    private var reachedEnd = false
    private var resumeAt: Double?
    private var lastCheckpoint = Date.distantPast
    @Published private var progress = [String:Double]()
    private static func savedProgress(in preferences:UserDefaults) -> [String:Double] {
        (preferences.dictionary(forKey:"playbackProgress") ?? [:]).compactMapValues { raw in
            guard let seconds = raw as? Double, seconds.isFinite, seconds >= 3 else { return nil }
            return seconds
        }
    }
    enum Source {
        case episode(String), file(URL)
        var key: String {
            switch self {
            case .episode(let id): return "episode:" + id
            case .file(let url): return "file:" + url.lastPathComponent
            }
        }
    }
    private var resumeKey: String? {
        if let episode { return Source.episode(episode.id).key }
        return local.map { Source.file($0).key }
    }
    func resumePosition(_ source:Source) -> Double? {
        source.key == resumeKey ? nil : progress[source.key]
    }
    func forgetPosition(_ source:Source) {
        guard source.key != resumeKey else { return }
        var saved = Self.savedProgress(in:preferences)
        saved[source.key] = nil
        preferences.set(saved,forKey:"playbackProgress")
        progress = saved
    }
    func checkpoint() {
        guard let key = resumeKey, resumeAt == nil, length > 0, player.currentItem?.status == .readyToPlay else { return }
        var saved = Self.savedProgress(in:preferences)
        let point = position
        saved[key] = point >= 3 && point < length - 2 ? point : nil
        preferences.set(saved,forKey:"playbackProgress")
        progress = saved
        lastCheckpoint = Date()
    }

    func play(_ station:Station? = nil, from date:Date? = nil, file:URL? = nil,
              remote:(Listing,URL)? = nil, fromBeginning:Bool = false) {
        guard let url = remote?.1 ?? file ?? station?.url else { return }
        retry = nil
        checkpoint()
        cancelStreamRequest()
        stopAfterCurrent()
        sleepProgrammeEnd = nil
        episodeContainer = remote?.0.container?.id
        episode = remote?.0
        drag = nil
        recordingTags = nil
        local = file
        playbackShows = shows.filter { $0.service_id == station?.id }
        playing = station
        pending = date
        reachedEnd = false
        wantsPlay = true
        player.pause()
        player.defaultRate = live ? 1 : playbackSpeed
        let item = AVPlayerItem(url:url)
        player.replaceCurrentItem(with:item)
        if file?.isFileURL == true {
            Task { [weak self] in await self?.readRecordingTags(item) }
        }
        resumeAt = fromBeginning ? nil : resumeKey.flatMap { progress[$0] }
        lastCheckpoint = Date()
        if date == nil && resumeAt == nil { player.play() }
    }
    func seek(_ seconds:Double) {
        guard let range else { return }
        reachedEnd = false
        // A timeline gesture can arrive before the first resume or replay tick.
        pending = nil
        resumeAt = nil
        let target = CMTime(seconds:range.start.seconds + min(length,max(0,seconds)),preferredTimescale:600)
        // Use precise seeking for rewinds. The moving live edge needs tolerance.
        if live && seconds >= length { player.seek(to:target) }
        else { player.seek(to:target,toleranceBefore:.zero,toleranceAfter:.zero) }
        if wantsPlay && player.timeControlStatus == .paused { player.play() }
    }
    func selectRecording(_ file:URL) {
        if local == file && player.currentItem != nil { toggle() }
        else { play(file:file) }
    }
    func playOrPause() {
        if waitingForEpisode { cancelStreamRequest(); return }
        if let retry { message = nil; retry.start(self); return }
        if player.currentItem == nil { play(station) } else { toggle() }
    }
    func toggle() {
        cancelStreamRequest()
        if wantsPlay { player.pause(); checkpoint() }
        else {
            if !live && length > 0 && (reachedEnd || position >= length - 0.01) { seek(0) }
            if pending == nil { player.play() }
        }
        wantsPlay.toggle()
    }
    @Published private(set) var sleepDeadline: Date?
    @Published private(set) var sleepProgrammeEnd: Date?
    @Published private(set) var sleepAtEpisodeEnd = false
    func sleepAfterEpisode() {
        guard episode != nil, !upNext.isEmpty else { return }
        setSleepTimer(minutes:nil)
        sleepAtEpisodeEnd = true
    }
    func sleepAfterProgramme() {
        guard let show = programme(at:listeningDate) else { return }
        sleepDeadline = nil
        sleepProgrammeEnd = show.end
    }
    func setSleepTimer(minutes:Int?) {
        sleepAtEpisodeEnd = false
        sleepProgrammeEnd = nil
        sleepDeadline = minutes.map { Date().addingTimeInterval(Double($0) * 60) }
    }

    func extendSleepTimer(at instant:Date = Date()) {
        guard let deadline = sleepDeadline, deadline > instant else { return }
        sleepDeadline = deadline.addingTimeInterval(15 * 60)
    }

    private func playbackFailed(_ reason:String) {
        if requestedEpisode == nil {
            if let local {
                retry = PlaybackRetry(title:local.deletingPathExtension().lastPathComponent,source:"Recording") { $0.play(file:local) }
            } else if let episode {
                let series = episodeContainer
                let remaining = upNext
                let resolve = playlistResolver
                retry = PlaybackRetry(title:episode.title,source:"On demand") {
                    $0.listen(episode,container:series,then:remaining,resolve:resolve)
                }
            } else if let playing {
                retry = PlaybackRetry(title:playing.name,source:"Live radio") { $0.play(playing) }
            }
        }
        message = reason
        clearPlayback()
    }

    func stopPlayback() {
        player.pause()
        checkpoint()
        cancelStreamRequest()
        retry = nil
        setSleepTimer(minutes:nil)
        clearPlayback()
    }
    private func clearPlayback() {
        stopAfterCurrent()
        sleepProgrammeEnd = nil
        player.replaceCurrentItem(with:nil)
        playing = nil
        playbackShows = []
        local = nil
        recordingTags = nil
        episode = nil
        episodeContainer = nil
        drag = nil
        pending = nil
        resumeAt = nil
        wantsPlay = false
    }

    func tick(at instant:Date = Date()) {
        now = instant
        let finished = sleepProgrammeEnd.map { wantsPlay && pending == nil && length > 0 && clock >= $0 } ?? false
        if finished || sleepDeadline.map({ instant >= $0 }) == true {
            setSleepTimer(minutes:nil)
            cancelStreamRequest()
            player.pause()
            checkpoint()
            wantsPlay = false
        }
        if let item = player.currentItem {
            if item.status == .failed {
                playbackFailed(item.error?.localizedDescription ?? "Stream unavailable. Try the BBC directory.")
            } else if let saved = resumeAt, item.status == .readyToPlay {
                if length > 0 {
                    resumeAt = nil
                    if saved < length - 2 { seek(saved) }
                    else if wantsPlay { player.play() }
                } else {
                    // Some streams publish a seekable range only after playback begins.
                    if wantsPlay && player.timeControlStatus == .paused { player.play() }
                    if player.currentTime().seconds > 3 { resumeAt = nil }
                }
            } else if let date = pending, item.status == .readyToPlay && length > 0 {
                let target = position + date.timeIntervalSince(clock)
                if target < 0 {
                    playbackFailed("The programme start is outside the available rewind window.")
                } else {
                    seek(target)
                }
            } else if !live && player.rate == 0 && length > 0 && position >= length-0.3 {
                if wantsPlay {
                    reachedEnd = true
                    checkpoint()
                    wantsPlay = false
                    if sleepAtEpisodeEnd {
                        stopAfterCurrent()
                    } else if !upNext.isEmpty && requestedEpisode == nil {
                        player.replaceCurrentItem(with:nil)
                        episode = nil
                        episodeContainer = nil
                        drag = nil
                        playNext()
                    }
                }
            } else if wantsPlay && !live && instant.timeIntervalSince(lastCheckpoint) >= 15 {
                checkpoint()
            }
        }
        for job in queue where job.start <= now && !active.contains(job.id) {
            active.insert(job.id)
            Task {
                do {
                    let created = try await Recorder.save(job)
                    finish(job,created:created)
                } catch {
                    message = "\(job.title) — \(error.localizedDescription)"
                    finish(job,created:false,failure:error.localizedDescription)
                }
            }
        }
    }
}
