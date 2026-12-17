import Foundation
import Combine

struct DecodedRow<Value:Decodable>: Decodable {
    let item: Value?
    init(from decoder:Decoder) { item = try? Value(from:decoder) }

    static func unique(_ rows:[Self], name:KeyPath<Value,String>) -> [Value] where Value:Identifiable,Value.ID == String {
        var ids = Set<String>()
        return rows.compactMap(\.item).filter {
            !$0.id.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty &&
            !$0[keyPath:name].trimmingCharacters(in:.whitespacesAndNewlines).isEmpty &&
            ids.insert($0.id).inserted
        }
    }
}

struct Listing: Codable, Identifiable {
    struct Titles: Codable { let primary: String; let secondary: String? }
    struct Label: Codable { let label: String? }
    struct Network: Codable { let short_title: String? }
    struct Summary: Codable { let short: String? }
    let id: String
    let titles: Titles
    struct Container: Codable { let id: String? }
    var container: Container? = nil
    let image_url: String?
    let network: Network?
    let duration, release, availability: Label?
    let synopses: Summary?
    var title: String { titles.secondary ?? titles.primary }
    func matches(_ filter:String) -> Bool {
        filter.split(whereSeparator:\.isWhitespace).allSatisfy { term in
            titles.primary.localizedStandardContains(term) || title.localizedStandardContains(term)
        }
    }
    var image: URL? {
        guard let image_url, let url = URL(string:image_url.replacingOccurrences(of:"{recipe}",with:"320x180")),
              url.scheme == "https", url.host != nil else { return nil }
        return url
    }
    var detail: String {
        [network?.short_title,release?.label,duration?.label,availability?.label].compactMap{$0}.joined(separator:"  ·  ")
    }
}

extension Listing.Titles {
    init(from decoder:Decoder) throws {
        let fields = try decoder.container(keyedBy:CodingKeys.self)
        primary = try fields.decode(String.self,forKey:.primary)
        let subtitle = try? fields.decode(String.self,forKey:.secondary).trimmingCharacters(in:.whitespacesAndNewlines)
        secondary = subtitle?.isEmpty == true ? nil : subtitle
    }
}

extension Listing {
    init(from decoder:Decoder) throws {
        let fields = try decoder.container(keyedBy:CodingKeys.self)
        id = try fields.decode(String.self,forKey:.id)
        titles = try fields.decode(Titles.self,forKey:.titles)
        container = try? fields.decode(Container.self,forKey:.container)
        image_url = try? fields.decode(String.self,forKey:.image_url)
        network = try? fields.decode(Network.self,forKey:.network)
        duration = try? fields.decode(Label.self,forKey:.duration)
        release = try? fields.decode(Label.self,forKey:.release)
        availability = try? fields.decode(Label.self,forKey:.availability)
        synopses = try? fields.decode(Summary.self,forKey:.synopses)
    }
}

enum BBC {
    static func data(for request:URLRequest, send:(URLRequest) async throws -> (Data,URLResponse) = {
        try await URLSession.shared.data(for:$0)
    }) async throws -> (Data,URLResponse) {
        try Task.checkCancellation()
        do {
            let result = try await send(request)
            guard let http = result.1 as? HTTPURLResponse, [408,500,502,503,504].contains(http.statusCode),
                  http.value(forHTTPHeaderField:"Retry-After") == nil else { return result }
        } catch let error as URLError where [.networkConnectionLost,.timedOut,.cannotConnectToHost].contains(error.code) {
            // Retry this read once, unless the listener has moved on.
        }
        try await Task.sleep(for:.milliseconds(350))
        return try await send(request)
    }

    struct Channel:Codable,Identifiable { let id, short_title:String }
    struct Directory:Decodable {
        let data:[Channel]
        init(from decoder:Decoder) throws {
            struct Response:Decodable { let data:[DecodedRow<Channel>] }
            data = DecodedRow.unique(try Response(from:decoder).data,name:\.short_title)
        }
    }
    static func networks() async throws -> Directory {
        try await fetch(URL(string:"https://rms.api.bbc.co.uk/v2/networks?limit=100")!)
    }
    private struct Rows: Decodable {
        let count: Int
        let items: [Listing]
        init(from decoder:Decoder) throws {
            let rows = try [DecodedRow<Listing>](from:decoder)
            count = rows.count
            items = DecodedRow.unique(rows,name:\.titles.primary)
        }
    }
    struct Page: Decodable {
        let total, rowCount: Int
        let data: [Listing]

        init(total:Int, data:[Listing]) {
            self.total = total
            self.data = data
            rowCount = data.count
        }
        init(from decoder:Decoder) throws {
            struct Response: Decodable { let total:Int; let data:Rows }
            let response = try Response(from:decoder)
            total = response.total
            data = response.data.items
            // The server counts malformed and repeated rows towards its offset.
            rowCount = response.data.count
            if rowCount > 0 && data.isEmpty { throw URLError(.cannotDecodeContentData) }
        }
    }
    struct Results: Decodable {
        let series, episodes: [Listing]
        init(from decoder:Decoder) throws {
            struct Module: Decodable { let id:String; let data:Rows? }
            struct Response: Decodable { let data:[DecodedRow<Module>] }
            let rows = try Response(from:decoder).data
            let modules = rows.compactMap(\.item)
            let shows = modules.first { $0.id == "container_search" }?.data
            let playables = modules.first { $0.id == "playable_search" }?.data
            series = shows?.items ?? []
            episodes = playables?.items ?? []
            let empty = rows.isEmpty || modules.contains { $0.id == "search_empty" }
                || shows?.count == 0 || playables?.count == 0
            if !empty && series.isEmpty && episodes.isEmpty {
                throw URLError(.cannotDecodeContentData)
            }
        }
    }
    static func fetch<T:Decodable>(_ url:URL, reload:Bool = false) async throws -> T {
        let request = URLRequest(url:url,cachePolicy:reload ? .reloadIgnoringLocalCacheData : .useProtocolCachePolicy)
        let (body,response) = try await data(for:request)
        try validate(status:(response as? HTTPURLResponse)?.statusCode,body:body)
        return try JSONDecoder().decode(T.self,from:body)
    }
    static func validate(status:Int?, body:Data) throws {
        struct Reason: Decodable { let result: String }
        if status == 403, let reason = try? JSONDecoder().decode(Reason.self,from:body), reason.result == "geolocation" {
            throw NSError(domain:"Relay",code:3,userInfo:[NSLocalizedDescriptionKey:"The BBC restricts this episode in your region."])
        }
        guard status == 200 else { throw URLError(.badServerResponse) }
    }
    static func search(_ query:String) async throws -> Results {
        var url = URLComponents(string:"https://rms.api.bbc.co.uk/v2/experience/inline/search")!
        url.queryItems = [URLQueryItem(name:"q",value:query)]
        return try await fetch(url.url!)
    }
    static func episodes(_ id:String, offset:Int) async throws -> Page {
        var url = URLComponents(string:"https://rms.api.bbc.co.uk/v2/programmes/playable?sort=sequential&type=episode&limit=30")!
        if id.hasPrefix("network:") {
            url.queryItems = [URLQueryItem(name:"network",value:String(id.dropFirst(8))),
                              URLQueryItem(name:"limit",value:"30"),URLQueryItem(name:"offset",value:String(offset))]
        } else { url.queryItems?.append(contentsOf:[URLQueryItem(name:"container",value:id),URLQueryItem(name:"offset",value:String(offset))]) }
        return try await fetch(url.url!,reload:true)
    }
    struct Selection:Decodable {
        struct Media:Decodable {
            struct Connection:Decodable { let transferFormat, href:String? }
            let kind:String?
            let connection:[DecodedRow<Connection>]?
        }
        let media:[DecodedRow<Media>]?
    }
    static func stream(_ episode:Listing) async throws -> URL {
        guard episode.id.allSatisfy({ $0.isLetter || $0.isNumber }),
              let url = URL(string:"https://open.live.bbc.co.uk/mediaselector/6/select/version/2.0/mediaset/pc/vpid/\(episode.id)/format/json") else { throw URLError(.badURL) }
        let response:Selection = try await fetch(url)
        return try audioURL(response)
    }
    static func audioURL(_ response:Selection) throws -> URL {
        for media in response.media?.compactMap(\.item) ?? [] where media.kind == "audio" {
            for link in media.connection?.compactMap(\.item) ?? [] where link.transferFormat == "hls" {
                if let href = link.href, let address = URL(string:href), address.scheme == "https",
                   address.host?.isEmpty == false { return address }
            }
        }
        throw NSError(domain:"Relay",code:2,userInfo:[NSLocalizedDescriptionKey:"BBC audio is unavailable here or has expired."])
    }
}

@MainActor final class Catalogue: ObservableObject {
    enum Section { case following, stations, saved, results }
    struct Followed: Codable, Identifiable {
        let id, title: String
    }
    @Published var section = Section.stations
    @Published private(set) var savedEpisodes: [Listing]
    @Published var episodeDetails: Listing?
    func inspect(_ item:Listing, series:String?) {
        var copy = item
        if let series { copy.container = .init(id:series) }
        episodeDetails = copy
    }
    @Published var savedFilter = ""
    var matchingSaved: [Listing] {
        savedFilter.isEmpty ? savedEpisodes : savedEpisodes.filter { $0.matches(savedFilter) }
    }

    enum Move { case top, up, down, bottom }
    func moveSaved(_ id:String, _ direction:Move) {
        guard let index = savedEpisodes.firstIndex(where:{ $0.id == id }) else { return }
        let destination = switch direction {
        case .top: 0
        case .up: max(index - 1,0)
        case .down: min(index + 1,savedEpisodes.count - 1)
        case .bottom: savedEpisodes.count - 1
        }
        guard destination != index else { return }
        let item = savedEpisodes.remove(at:index)
        savedEpisodes.insert(item,at:destination)
        saveBookmarks()
    }

    func toggleSaved(_ item:Listing, series:String? = nil) {
        if let index = savedEpisodes.firstIndex(where:{ $0.id == item.id }) {
            savedEpisodes.remove(at:index)
            if savedEpisodes.isEmpty { savedFilter = "" }
        } else {
            var copy = item
            if let series { copy.container = .init(id:series) }
            savedEpisodes.insert(copy,at:0)
        }
        saveBookmarks()
    }
    private func saveBookmarks() {
        defaults.set(try? JSONEncoder().encode(savedEpisodes),forKey:"savedEpisodes")
    }
    @Published private(set) var followed: [Followed]
    @Published private(set) var latest = [String:Listing]()
    @Published private(set) var followingErrors = Set<String>()
    @Published private(set) var refreshing = false

    var home: Section { followed.isEmpty ? .stations : .following }

    func toggleShow(_ id:String, title:String) {
        if followed.contains(where:{ $0.id == id }) {
            followed.removeAll { $0.id == id }
            latest[id] = nil
            saveLatest()
            followingErrors.remove(id)
        } else {
            followed.append(Followed(id:id,title:title))
        }
        defaults.set(try? JSONEncoder().encode(followed),forKey:"followedShows")
    }

    private var pendingShows: ArraySlice<String> = []
    func loadAddedShows(since previous:[String],
                        loader:@escaping @Sendable (String) async throws -> BBC.Page = {
        try await BBC.episodes($0,offset:0)
    }) async {
        let old = Set(previous)
        for show in followed where !old.contains(show.id) {
            if refreshing { pendingShows.append(show.id) }
            else { await refreshShows(only:show.id,loader:loader) }
        }
    }
    private func saveLatest() {
        defaults.set(try? JSONEncoder().encode(latest),forKey:"latestFollowedEpisodes")
    }
    func refreshShows(only showID:String? = nil, loader:@escaping @Sendable (String) async throws -> BBC.Page = {
        try await BBC.episodes($0,offset:0)
    }) async {
        let ids = followed.map(\.id).filter { showID == nil || $0 == showID }
        if showID != nil && (refreshing || ids.isEmpty) { return }
        let key = UUID()
        refreshID = key
        refreshing = true
        defer {
            if refreshID == key {
                refreshing = false
                saveLatest()
            }
        }
        pendingShows = ids[...]
        await withTaskGroup(of:(String,BBC.Page?).self) { group in
            @MainActor func enqueue() {
                if let id = pendingShows.popFirst() {
                    group.addTask { (id,try? await loader(id)) }
                }
            }
            for _ in 0..<4 { enqueue() }
            for await (id,page) in group {
                guard !Task.isCancelled, key == refreshID else {
                    group.cancelAll()
                    break
                }
                enqueue()
                guard followed.contains(where:{ $0.id == id }) else { continue }
                if let page {
                    latest[id] = page.data.first
                    followingErrors.remove(id)
                } else {
                    followingErrors.insert(id)
                }
            }
        }
    }
    private var refreshID = UUID()
    @Published var networks = [BBC.Channel]()
    @Published var query = ""
    @Published var selection: (String,String)? {
        didSet { if oldValue?.0 != selection?.0 { episodeFilter = "" } }
    }
    @Published var episodeFilter = ""
    var matchingEpisodes: [Listing] {
        guard selection != nil, !episodeFilter.isEmpty else { return episodes }
        return episodes.filter { $0.matches(episodeFilter) }
    }
    @Published var series = [Listing]()
    @Published var episodes = [Listing]()
    @Published var total = 0
    private(set) var nextOffset = 0
    @Published private(set) var canLoadMore = false
    private var firstPage: BBC.Page?
    var selectedStation: BBC.Channel? {
        guard let key = selection?.0, key.hasPrefix("network:") else { return nil }
        let id = String(key.dropFirst(8))
        return networks.first { $0.id == id } ?? favourites.first { $0.id == id }
    }
    func toggleSelectedStation() {
        guard let station = selectedStation, !fetching else { return }
        toggle(station)
        guard let firstPage, favourites.contains(where:{ $0.id == station.id }) else { return }
        let token = UUID()
        feedRequests[station.id] = token
        updateFeed(station.id,page:firstPage,request:token)
    }
    private var seenPages = Set<Set<String>>()
    @Published private(set) var repeatedPage = false

    func apply(_ page:BBC.Page, more:Bool) {
        if !more {
            episodes = []
            nextOffset = 0
            firstPage = page
            seenPages.removeAll()
        }
        var ids = Set(episodes.map(\.id))
        let additions = page.data.filter { ids.insert($0.id).inserted }
        nextOffset += page.rowCount
        episodes += additions
        total = max(page.total,nextOffset)
        let pageIDs = Set(page.data.map(\.id))
        repeatedPage = !pageIDs.isEmpty && !seenPages.insert(pageIDs).inserted && nextOffset < total
        canLoadMore = !pageIDs.isEmpty && nextOffset < total && !repeatedPage
    }
    @Published var busy = false
    @Published var error: String?
    private(set) var request: Task<Void,Never>?
    private(set) var retryMore = false
    private(set) var searchTerm = ""
    private var previousResults: (term:String, series:[Listing], episodes:[Listing])?
    var canReturn: Bool { previousResults != nil }

    @Published var picking = false
    @Published var filter = ""
    var stationMatches: [BBC.Channel] {
        let terms = filter.split(whereSeparator:\.isWhitespace)
        guard !terms.isEmpty else { return networks }
        return networks.filter { station in
            let name = "BBC " + station.short_title
            return terms.allSatisfy { name.localizedStandardContains($0) }
        }
    }
    @Published var directoryError = false
    @Published private(set) var favourites: [BBC.Channel]
    @Published private(set) var feeds = [String:BBC.Page]()
    @Published private(set) var updated = [String:Date]()
    @Published private(set) var failed = Set<String>()
    @Published private(set) var fetchingIDs = Set<String>()
    var fetching: Bool { !fetchingIDs.isEmpty }
    @Published private(set) var completed = 0
    private let defaults: UserDefaults
    private let findShows: (String) async throws -> BBC.Results
    private let loadStation: @Sendable (String) async throws -> BBC.Page

    init(defaults:UserDefaults = .standard,
         findShows:@escaping (String) async throws -> BBC.Results = BBC.search,
         loadStation:@escaping @Sendable (String) async throws -> BBC.Page = {
             try await BBC.episodes("network:" + $0,offset:0)
         }) {
        self.defaults = defaults
        self.findShows = findShows
        savedEpisodes = Self.restore(defaults.data(forKey:"savedEpisodes"),name:\.titles.primary)
        followed = Self.restore(defaults.data(forKey:"followedShows"),name:\.title)
        self.loadStation = loadStation
        favourites = Self.restore(defaults.data(forKey:"demandStations"),name:\.short_title)
        if let data = defaults.data(forKey:"latestFollowedEpisodes"),
           let cached = try? JSONDecoder().decode([String:DecodedRow<Listing>].self,from:data) {
            for show in followed {
                if let item = cached[show.id]?.item, !item.id.isEmpty, !item.title.isEmpty { latest[show.id] = item }
            }
        }
    }

    private static func restore<T:Decodable & Identifiable>(_ data:Data?, name:KeyPath<T,String>) -> [T] where T.ID == String {
        guard let data, let rows = try? JSONDecoder().decode([DecodedRow<T>].self,from:data) else { return [] }
        return DecodedRow.unique(rows,name:name)
    }

    private var directoryRequest = UUID()
    func directory(loader:() async throws -> BBC.Directory = BBC.networks) async {
        guard networks.isEmpty else { return }
        let key = UUID()
        directoryRequest = key
        directoryError = false
        let result = try? await loader()
        guard !Task.isCancelled, directoryRequest == key else { return }
        networks = result?.data ?? []
        directoryError = networks.isEmpty
    }

    func toggle(_ station:BBC.Channel) {
        guard !fetching else { return }
        if favourites.contains(where:{ $0.id == station.id }) {
            favourites.removeAll { $0.id == station.id }
            feedRequests[station.id] = nil
            feeds[station.id] = nil
            updated[station.id] = nil
            failed.remove(station.id)
        } else {
            favourites.append(station)
        }
        defaults.set(try? JSONEncoder().encode(favourites),forKey:"demandStations")
    }

    private var feedRequests = [String:UUID]()
    private func updateFeed(_ id:String, page:BBC.Page?, request:UUID) {
        guard feedRequests[id] == request, favourites.contains(where:{ $0.id == id }) else { return }
        guard let page else { failed.insert(id); return }
        feeds[id] = page
        updated[id] = Date()
        failed.remove(id)
    }

    func fetchFavourites(only station:String? = nil) async {
        let ids = favourites.map(\.id).filter { station == nil || $0 == station }
        guard !fetching, !ids.isEmpty else { return }
        let batch = UUID()
        for id in ids { feedRequests[id] = batch }
        fetchingIDs = Set(ids)
        completed = 0
        defer { fetchingIDs = [] }
        let loader = loadStation
        var remaining = ids.makeIterator()
        await withTaskGroup(of:(String,BBC.Page?).self) { group in
            func enqueue(_ id:String) {
                group.addTask { (id,try? await loader(id)) }
            }
            for _ in 0..<4 {
                if let id = remaining.next() { enqueue(id) }
            }
            for await (id,page) in group {
                guard !Task.isCancelled else { break }
                updateFeed(id,page:page,request:batch)
                completed += 1
                if let next = remaining.next() { enqueue(next) }
            }
        }
    }

    func search() {
        let term = query.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !term.isEmpty else { cancelLoad(); section = home; return }
        open(nil,term:term)
    }
    func cancelLoad() {
        request?.cancel()
        request = nil
        busy = false
        if episodes.isEmpty && series.isEmpty {
            if canReturn { backToResults() } else { section = home }
        }
    }
    func backToResults() {
        guard let previousResults else { return }
        request?.cancel()
        self.previousResults = nil
        selection = nil
        searchTerm = previousResults.term
        series = previousResults.series
        episodes = previousResults.episodes
        total = episodes.count
        nextOffset = 0
        canLoadMore = false
        repeatedPage = false
        error = nil
        busy = false
    }
    func open(_ show:(String,String)?, term:String? = nil) {
        if section == .results, selection == nil,
           show == nil || series.contains(where:{ $0.id == show?.0 }) {
            if !series.isEmpty || !episodes.isEmpty {
                previousResults = (searchTerm,series,episodes)
            }
        } else {
            previousResults = nil
        }
        if let term { searchTerm = term }
        section = .results
        selection = show
        firstPage = nil
        seenPages.removeAll()
        series = []
        episodes = []
        total = 0
        nextOffset = 0
        canLoadMore = false
        repeatedPage = false
        if let key = show?.0, key.hasPrefix("network:"), let page = feeds[String(key.dropFirst(8))] {
            request?.cancel()
            error = nil
            busy = false
            series = []
            apply(page,more:false)
            return
        }
        load()
    }
    func load(more:Bool = false,
              loader:@escaping (String,Int) async throws -> BBC.Page = BBC.episodes) {
        request?.cancel()
        busy = true
        error = nil
        retryMore = more
        let offset = more ? nextOffset : 0
        let network = selection?.0
        let station = !more && network?.hasPrefix("network:") == true ? network.map { String($0.dropFirst(8)) } : nil
        let token = UUID()
        if let station { feedRequests[station] = token }
        request = Task {
            defer { if !Task.isCancelled { busy = false } }
            do {
                try Task.checkCancellation()
                if let show = selection {
                    let page = try await loader(show.0,offset)
                    try Task.checkCancellation()
                    apply(page,more:more)
                    if let station { updateFeed(station,page:page,request:token) }
                } else {
                    let hits = try await findShows(searchTerm)
                    try Task.checkCancellation()
                    previousResults = nil
                    series = hits.series
                    episodes = hits.episodes
                    total = episodes.count
                }
            } catch {
                if !Task.isCancelled {
                    if let station { updateFeed(station,page:nil,request:token) }
                    self.error = "Couldn’t load the BBC catalogue. Try again."
                }
            }
        }
    }
}
