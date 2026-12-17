import Foundation

actor RefreshProbe {
    var active = 0, peak = 0, calls = 0
    func load() async throws -> BBC.Page {
        active += 1
        calls += 1
        peak = max(peak,active)
        defer { active -= 1 }
        try await Task.sleep(for:.milliseconds(50))
        return BBC.Page(total:0,data:[])
    }
}

actor SampleLoader {
    var calls = [String]()
    func load(_ id:String) throws -> BBC.Page {
        calls.append(id)
        let version = calls.filter { $0 == id }.count
        if id == "scotland" && version == 2 { throw URLError(.timedOut) }
        return BBC.Page(total:version,data:[])
    }
}

@main struct FavouriteTests {
    @MainActor static func main() async throws {
        let suite = "RelayTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite) }
        let directory = try JSONDecoder().decode(BBC.Directory.self,from:Data(#"""
        {"data":[null,{},{"id":"a","short_title":"One"},{"id":"a","short_title":"Duplicate"},
                 {"id":"b","short_title":" "},{"id":"c","short_title":"Three"}]}
        """#.utf8))
        precondition(directory.data.map(\.id) == ["a","c"])
        let unusable = try JSONDecoder().decode(BBC.Directory.self,from:Data(#"{"data":[null,{}]}"#.utf8))
        precondition(unusable.data.isEmpty)
        let picker = Catalogue(defaults:defaults)
        await picker.directory { unusable }
        precondition(picker.directoryError)
        picker.section = .saved
        await picker.directory { throw URLError(.timedOut) }
        precondition(picker.directoryError && picker.section == .saved)
        await picker.directory { directory }
        precondition(picker.section == .saved)
        precondition(!picker.directoryError && picker.networks.count == 2)
        let media = try JSONDecoder().decode(BBC.Selection.self,from:Data(#"""
        {"media":[null,{"kind":"video","connection":[{"transferFormat":"hls","href":"https://example.org/video"}]},
          {"kind":"audio","connection":[null,{"href":2},{"transferFormat":"hls","href":"https:bad"},
          {"transferFormat":"hls","href":"https://example.org/audio"}]}]}
        """#.utf8))
        let audio = try BBC.audioURL(media)
        precondition(audio.path == "/audio")
        let empty = try JSONDecoder().decode(BBC.Selection.self,from:Data(#"{"media":[]}"#.utf8))
        do { _ = try BBC.audioURL(empty); preconditionFailure() }
        catch { precondition((error as NSError).code == 2) }
        let imperfect = try JSONDecoder().decode(BBC.Page.self,from:Data(#"""
        {"total":4,"data":[{"id":"one","titles":{"primary":"News","secondary":5},"duration":2,"network":[]},
        {"id":"two","titles":{"primary":"Drama","secondary":"  "},"image_url":"file:///tmp/invalid"},
        {"id":" ","titles":{"primary":"Blank"}},{"id":"four","titles":{"primary":"Music"},
        "image_url":"https://ichef.bbci.co.uk/{recipe}/cover.jpg","availability":42}]}
        """#.utf8))
        precondition(imperfect.rowCount == 4 && imperfect.data.map(\.id) == ["one","two","four"])
        precondition(imperfect.data.map(\.title) == ["News","Drama","Music"])
        precondition(imperfect.data[1].image == nil && imperfect.data[2].image?.path == "/320x180/cover.jpg")
        let ordered = Catalogue(defaults:defaults)
        for episode in imperfect.data { ordered.toggleSaved(episode) }
        ordered.savedFilter = "M"
        precondition(ordered.matchingSaved.map(\.id) == ["four","two"])
        ordered.savedFilter = "none"
        precondition(ordered.matchingSaved.isEmpty)
        ordered.savedFilter = ""
        precondition(ordered.matchingSaved.count == 3)
        ordered.moveSaved("four",.up)
        ordered.moveSaved("one",.down)
        ordered.moveSaved("one",.up)
        ordered.moveSaved("four",.down)
        precondition(ordered.savedEpisodes.map(\.id) == ["one","four","two"])
        ordered.moveSaved("two",.top)
        ordered.moveSaved("one",.bottom)
        precondition(Catalogue(defaults:defaults).savedEpisodes.map(\.id) == ["two","four","one"])
        for episode in imperfect.data { ordered.toggleSaved(episode) }
        let blocked = Data(#"{"result":"geolocation","status":403,"detail":{"type":"region"}}"#.utf8)
        for (status,data,restricted) in [(403,blocked,true),(500,blocked,false),(403,Data(),false)] {
            do {
                try BBC.validate(status:status,body:data)
                preconditionFailure()
            } catch {
                precondition(error.localizedDescription.contains("region") == restricted)
            }
        }
        let match = Catalogue(defaults:defaults)
        match.networks = [.init(id:"four",short_title:"Radio 4"),.init(id:"six",short_title:"6 Music")]
        match.filter = " BBC   4 "
        precondition(match.stationMatches.map(\.id) == ["four"])
        match.filter = "music 6"
        precondition(match.stationMatches.map(\.id) == ["six"])
        match.filter = "   "
        precondition(match.stationMatches.count == 2)
        let source = SampleLoader()
        let request = URLRequest(url:URL(string:"https://example.org/fixture")!)
        for (code,expected) in [(0,2),(503,2),(403,1),(429,1),(504,1)] {
            var attempts = 0
            let (_,response) = try await BBC.data(for:request) { input in
                attempts += 1
                precondition(input.url == request.url)
                if code == 0 && attempts == 1 { throw URLError(.networkConnectionLost) }
                return (Data(),HTTPURLResponse(url:input.url!,statusCode:attempts == 1 ? code : 200,
                    httpVersion:nil,headerFields:code == 504 ? ["Retry-After":"5"] : nil)!)
            }
            precondition(attempts == expected && (response as? HTTPURLResponse)?.statusCode == (expected == 2 ? 200 : code))
        }
        let cancelled = Task {
            try await BBC.data(for:request) { _ in
                withUnsafeCurrentTask { $0?.cancel() }
                throw URLError(.networkConnectionLost)
            }
        }
        do { _ = try await cancelled.value; preconditionFailure() } catch is CancellationError { }
        let stations = ["scotland","one","two","three","four","five","six"].map { BBC.Channel(id:$0,short_title:$0) }
        let original = Catalogue(defaults:defaults,loadStation:{ try await source.load($0) })
        await original.fetchFavourites()
        for station in stations.dropLast() { original.toggle(station) }
        let restored = Catalogue(defaults:defaults,loadStation:{ try await source.load($0) })
        let initial = await source.calls
        precondition(initial.isEmpty && restored.favourites.map(\.id) == stations.dropLast().map(\.id))
        await restored.fetchFavourites()
        let calls = await source.calls
        precondition(calls.sorted() == restored.favourites.map(\.id).sorted())
        restored.open(("network:scotland","Scotland"))
        precondition(restored.section == .results && restored.total == 1 && !restored.busy)
        let timestamp = restored.updated["scotland"]
        restored.toggle(stations[1])
        await restored.fetchFavourites()
        let refresh = await source.calls
        precondition(refresh.count == 11 && refresh.filter { $0 == "one" }.count == 1)
        precondition(restored.feeds["one"] == nil && restored.feeds["two"]?.total == 2)
        precondition(restored.failed == ["scotland"] && restored.updated["scotland"] == timestamp)
        precondition(restored.feeds["scotland"]?.total == 1)
        await restored.fetchFavourites(only:"scotland")
        let retried = await source.calls
        precondition(retried == refresh + ["scotland"] && restored.completed == 1)
        precondition(restored.failed.isEmpty && restored.feeds["scotland"]?.total == 3)
        print("Favourites, manual fetch, refresh and recovery passed")
        original.toggleShow("show",title:"Test series")
        let library = Catalogue(defaults:defaults)
        precondition(library.home == .following && library.followed.map(\.id) == ["show"])
        let damagedSuite = "RelayTests." + UUID().uuidString
        let damaged = UserDefaults(suiteName:damagedSuite)!
        defer { damaged.removePersistentDomain(forName:damagedSuite) }
        damaged.set(Data(#"""
        [{"id":"a","title":"First"},null,{},{"id":"a","title":"Duplicate"},
         {"id":" ","title":"Missing ID"},{"id":"b","title":"Second"}]
        """#.utf8),forKey:"followedShows")
        damaged.set(Data(#"""
        [42,{"id":"two","short_title":"Two"},{"id":"two","short_title":"Duplicate"},
         {"id":"bad","short_title":""},{"id":"one","short_title":"One"}]
        """#.utf8),forKey:"demandStations")
        let repaired = Catalogue(defaults:damaged)
        precondition(repaired.followed.map(\.title) == ["First","Second"])
        precondition(repaired.favourites.map(\.short_title) == ["Two","One"])
        repaired.toggleShow("a",title:"First")
        repaired.toggle(stations[2])
        let reopened = Catalogue(defaults:damaged)
        precondition(reopened.followed.map(\.id) == ["b"] && reopened.favourites.map(\.id) == ["one"])
        let item = try JSONDecoder().decode(Listing.self,from:Data(#"{"id":"episode","titles":{"primary":"Test series"}}"#.utf8))
        precondition(item.container == nil)
        library.inspect(item,series:"parent")
        precondition(library.episodeDetails?.container?.id == "parent" && library.savedEpisodes.isEmpty)
        library.toggleSaved(library.episodeDetails!)
        let bookmarks = Catalogue(defaults:defaults)
        precondition(bookmarks.savedEpisodes.first?.container?.id == "parent" && bookmarks.savedEpisodes.first?.id == item.id)
        bookmarks.toggleSaved(item)
        precondition(Catalogue(defaults:defaults).savedEpisodes.isEmpty && bookmarks.followed.count == 1)
        let feedItem = try JSONDecoder().decode(Listing.self,from:Data(#"{"id":"episode","titles":{"primary":"Test series"},"container":{"type":"brand","id":"show"}}"#.utf8))
        precondition(feedItem.container?.id == library.followed.first?.id)
        let gate = AsyncStream<Void>.makeStream()
        let racing = Catalogue(defaults:damaged,loadStation:{ _ in
            for await _ in gate.stream { break }
            throw URLError(.timedOut)
        })
        let batch = Task { await racing.fetchFavourites(only:"one") }
        for _ in 0..<100 where !racing.fetching { try await Task.sleep(for:.milliseconds(10)) }
        precondition(racing.fetching)
        racing.selection = ("network:one","One")
        racing.load { _,_ in BBC.Page(total:1,data:[item]) }
        await racing.request?.value
        gate.continuation.finish()
        await batch.value
        precondition(racing.feeds["one"]?.data.first?.id == item.id && racing.failed.isEmpty)
        let more = try JSONDecoder().decode(Listing.self,from:Data(#"{"id":"second","titles":{"primary":"Next"}}"#.utf8))
        let stationList = Catalogue(defaults:damaged)
        stationList.networks = stations
        stationList.selection = ("network:two","Two")
        stationList.apply(.init(total:3,data:[item]),more:false)
        stationList.apply(.init(total:3,data:[more]),more:true)
        stationList.toggleSelectedStation()
        precondition(stationList.feeds["two"]?.data.map(\.id) == [item.id])
        precondition(Catalogue(defaults:damaged).favourites.contains { $0.id == "two" })
        stationList.toggleSelectedStation()
        precondition(stationList.feeds["two"] == nil && stationList.episodes.count == 2)
        let mixed = #"[null,{},{"id":"","titles":{"primary":"Empty"}},{"id":"one","titles":{"primary":"First"}},{"id":"one","titles":{"primary":"Repeat"}}]"#
        let partial = try JSONDecoder().decode(BBC.Page.self,from:Data(#"{"total":6,"data":\#(mixed)}"#.utf8))
        library.apply(partial,more:false)
        precondition(partial.data.map(\.id) == ["one"] && library.nextOffset == 5 && library.canLoadMore)
        library.selection = ("show","Test series")
        library.load { _,_ in try JSONDecoder().decode(BBC.Page.self,from:Data(#"{"total":1,"data":[{}]}"#.utf8)) }
        await library.request?.value
        precondition(library.error != nil && library.episodes.map(\.id) == ["one"])
        let hits = try JSONDecoder().decode(BBC.Results.self,from:Data(#"""
        {"data":[{"id":"other","data":[{}]},{"id":"container_search","data":\#(mixed)},
                 {"id":"playable_search","data":\#(mixed)}]}
        """#.utf8))
        precondition(hits.series.map(\.id) == ["one"] && hits.episodes.map(\.id) == ["one"])
        let mixedSearch = try JSONDecoder().decode(BBC.Results.self,from:Data(#"""
        {"data":[null,{"id":"other","data":{"text":"News"}},{"id":"container_search","data":\#(mixed)},
         {"id":"playable_search","data":[]}]}
        """#.utf8))
        precondition(mixedSearch.series.count == 1 && mixedSearch.episodes.isEmpty)
        let brokenSearch = Data(#"{"data":[{"id":"playable_search","data":[{}]}]}"#.utf8)
        precondition((try? JSONDecoder().decode(BBC.Results.self,from:brokenSearch)) == nil)
        let noMatches = try JSONDecoder().decode(BBC.Results.self,from:Data(#"{"data":[{"id":"search_empty"},{"id":"music_categories","data":[{}]}]}"#.utf8))
        precondition(noMatches.series.isEmpty && noMatches.episodes.isEmpty)
        var queries = [String]()
        let browsing = Catalogue(defaults:defaults,findShows:{ term in
            queries.append(term)
            if queries.count > 1 { throw URLError(.notConnectedToInternet) }
            return hits
        })
        browsing.query = " First "
        browsing.search()
        await browsing.request?.value
        browsing.open(("one","First"))
        precondition(browsing.canReturn)
        browsing.query = "Draft"
        browsing.backToResults()
        precondition(browsing.searchTerm == "First" && browsing.query == "Draft")
        await browsing.request?.value
        precondition(queries == ["First"] && browsing.error == nil && !browsing.busy)
        precondition(browsing.series.map(\.id) == ["one"] && browsing.episodes.map(\.id) == ["one"])
        browsing.load()
        await browsing.request?.value
        precondition(queries.count == 2 && browsing.error != nil && browsing.series.count == 1)
        browsing.query = "Broken"
        browsing.search()
        await browsing.request?.value
        precondition(browsing.error != nil && browsing.canReturn)
        browsing.backToResults()
        precondition(browsing.query == "Broken" && browsing.searchTerm == "First" && browsing.series.first?.id == "one")
        browsing.query = "Cancelled"
        browsing.search()
        browsing.cancelLoad()
        precondition(browsing.section == .results && browsing.searchTerm == "First" && !browsing.busy)
        precondition(browsing.episodes.map(\.id) == ["one"] && queries == ["First","First","Broken"])
        browsing.section = .following
        browsing.open(("one","First"))
        browsing.request?.cancel()
        precondition(!browsing.canReturn)
        browsing.open(("network:one","One"))
        browsing.request?.cancel()
        precondition(!browsing.canReturn)
        restored.open(("network:scotland","Scotland"))
        restored.load { _,_ in BBC.Page(total:2,data:[item]) }
        await restored.request?.value
        precondition(restored.feeds["scotland"]?.data.first?.id == item.id)
        restored.load(more:true) { _,_ in BBC.Page(total:2,data:[more]) }
        await restored.request?.value
        precondition(restored.feeds["scotland"]?.data.count == 1 && restored.episodes.count == 2)
        restored.load { _,_ in throw URLError(.timedOut) }
        await restored.request?.value
        precondition(restored.feeds["scotland"]?.data.first?.id == item.id && restored.failed.contains("scotland"))
        library.apply(.init(total:4,data:[item]),more:false)
        library.episodeFilter = " missing "
        precondition(library.matchingEpisodes.isEmpty && library.canLoadMore)
        library.episodeFilter = "SERIES test"
        precondition(library.matchingEpisodes.first?.id == item.id)
        library.selection = ("other","Other")
        precondition(library.episodeFilter.isEmpty)
        let stuck = Catalogue(defaults:defaults)
        stuck.selection = ("show","Test")
        let repeated = BBC.Page(total:1000,data:[item,more])
        stuck.apply(repeated,more:false)
        stuck.apply(repeated,more:true)
        precondition(!stuck.canLoadMore && stuck.nextOffset == 4 && stuck.episodes.count == 2)
        stuck.apply(repeated,more:false)
        stuck.apply(.init(total:1000,data:[more,item]),more:true)
        precondition(stuck.repeatedPage && !stuck.canLoadMore && stuck.episodes.count == 2)
        stuck.apply(repeated,more:false)
        stuck.apply(.init(total:1000,data:[more,imperfect.data[0]]),more:true)
        precondition(stuck.canLoadMore && stuck.episodes.count == 3)
        stuck.apply(repeated,more:true)
        precondition(stuck.repeatedPage && !stuck.canLoadMore && stuck.nextOffset == 6)
        stuck.apply(.init(total:1,data:[item,more]),more:false)
        precondition(stuck.total == 2 && !stuck.canLoadMore)
        library.apply(.init(total:4,data:[item,more]),more:true)
        precondition(library.nextOffset == 3 && library.episodes.map(\.id) == ["episode","second"])
        precondition(library.canLoadMore)
        library.apply(.init(total:4,data:[more]),more:true)
        precondition(!library.canLoadMore && library.episodes.count == 2 && library.total == 4)
        library.selection = ("show","Test series")
        library.apply(.init(total:2,data:[item]),more:false)
        for more in [false,true] {
            library.load(more:more) { _,offset in
                precondition(offset == (more ? 1 : 0))
                throw URLError(.timedOut)
            }
            await library.request?.value
            precondition(library.error != nil && library.retryMore == more)
            precondition(library.episodes.first?.id == item.id && !library.busy)
        }
        library.load(more:library.retryMore) { _,offset in
            precondition(offset == 1)
            return BBC.Page(total:2,data:[more])
        }
        await library.request?.value
        precondition(library.episodes.count == 2 && library.error == nil)
        library.apply(.init(total:2,data:[item]),more:false)
        var response: CheckedContinuation<BBC.Page,Never>?
        library.load(more:true) { _,_ in await withCheckedContinuation { response = $0 } }
        let pending = library.request
        for _ in 0..<100 where response == nil { try await Task.sleep(for:.milliseconds(10)) }
        precondition(response != nil)
        library.cancelLoad()
        response?.resume(returning:.init(total:2,data:[more]))
        await pending?.value
        precondition(!library.busy && library.canLoadMore && library.nextOffset == 1 && library.episodes.count == 1)
        browsing.query = "Slow"
        browsing.search()
        browsing.cancelLoad()
        precondition(!browsing.busy && browsing.section == browsing.home)
        await library.refreshShows { _ in BBC.Page(total:1,data:[item]) }
        precondition(library.latest["show"]?.id == item.id)
        let offline = Catalogue(defaults:defaults)
        await offline.refreshShows { _ in throw URLError(.notConnectedToInternet) }
        precondition(offline.latest["show"]?.id == item.id && offline.followingErrors.contains("show"))
        offline.toggleShow("show",title:"Test series")
        offline.toggleShow("show",title:"Test series")
        precondition(Catalogue(defaults:defaults).latest.isEmpty)
        await library.refreshShows { _ in throw URLError(.timedOut) }
        precondition(library.followingErrors.contains("show") && library.latest["show"]?.id == item.id)
        await library.refreshShows { _ in BBC.Page(total:0,data:[]) }
        precondition(library.latest.isEmpty && library.followingErrors.isEmpty)
        precondition(Catalogue(defaults:defaults).latest.isEmpty)
        library.toggleShow("show",title:"Test series")
        precondition(Catalogue(defaults:defaults).followed.isEmpty && library.home == .stations)
        for i in 0..<8 { library.toggleShow(String(i),title:String(i)) }
        await library.refreshShows { _ in BBC.Page(total:1,data:[more]) }
        await library.refreshShows { _ in throw URLError(.timedOut) }
        let single = RefreshProbe()
        let retryID = library.followed[0].id
        await library.refreshShows(only:retryID) { id in
            precondition(id == retryID)
            _ = try await single.load()
            return BBC.Page(total:1,data:[item])
        }
        let retryCount = await single.calls
        precondition(retryCount == 1 && library.followingErrors.count == 7 && !library.followingErrors.contains(retryID))
        precondition(library.latest[retryID]?.id == item.id && library.latest["1"]?.id == more.id)
        let ids = library.followed.map(\.id)
        let additions = RefreshProbe()
        let inProgress = Task {
            await library.refreshShows { id in
                _ = try await additions.load()
                return BBC.Page(total:1,data:[item])
            }
        }
        for _ in 0..<100 where !library.refreshing { try await Task.sleep(for:.milliseconds(5)) }
        library.toggleShow("added",title:"New")
        await library.loadAddedShows(since:ids)
        await inProgress.value
        let additionsCount = await additions.calls
        precondition(additionsCount == 9 && library.latest["added"]?.id == item.id)
        library.toggleShow("added",title:"New")
        library.toggleShow("idle",title:"New")
        await library.loadAddedShows(since:ids) { _ in BBC.Page(total:1,data:[item]) }
        precondition(library.latest["idle"]?.id == item.id)
        library.toggleShow("idle",title:"New")
        let probe = RefreshProbe()
        await library.refreshShows { _ in try await probe.load() }
        let peak = await probe.peak
        let count = await probe.calls
        precondition((2...4).contains(peak) && count == 8)
        print("Following refresh peak",peak,"requests",count)
        for i in 0..<8 { library.toggleShow(String(i),title:String(i)) }
        print("Follow, restore, update, offline fallback and unfollow passed")
        if CommandLine.arguments.contains("--live") {
            let live = Catalogue(defaults:defaults)
            for station in live.favourites { live.toggle(station) }
            await live.directory()
            for station in live.networks where ["bbc_radio_scotland","bbc_radio_one"].contains(station.id) {
                live.toggle(station)
            }
            for _ in 1...2 {
                await live.fetchFavourites()
                precondition(live.feeds.count == 2 && live.feeds.values.allSatisfy { !$0.data.isEmpty })
                print(live.feeds.mapValues { $0.data.count })
            }
        }
    }
}
