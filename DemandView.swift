import SwiftUI

extension Home {
    var demand: some View {
        VStack(alignment:.leading,spacing:16) {
            HStack {
                Text("On demand").font(.largeTitle.bold())
                Spacer()
                TextField("Search BBC shows and episodes",text:$catalogue.query)
                    .textFieldStyle(.roundedBorder).frame(width:245)
                    .onSubmit { catalogue.search() }
                Button { catalogue.search() } label:{
                    Image(systemName:"magnifyingglass").padding(8).background(orange,in:Circle()).foregroundStyle(.black)
                }.help("Search BBC Sounds")
            }
            HStack(spacing:10) {
                Button { catalogue.section = .following } label: {
                    Label("Following",systemImage:"heart.fill").font(.headline)
                        .foregroundStyle(catalogue.section == .following ? orange : .white)
                }
                Button { catalogue.section = .stations } label: {
                    Label("Favourites",systemImage:"star.fill").font(.headline)
                        .foregroundStyle(catalogue.section == .stations ? orange : .white)
                }
                Button { catalogue.section = .saved } label: {
                    Label("Saved",systemImage:"bookmark.fill").font(.headline)
                        .foregroundStyle(catalogue.section == .saved ? orange : .white)
                }
                if catalogue.section == .results && catalogue.canReturn {
                    Button { catalogue.backToResults() } label: { Label("Results",systemImage:"chevron.left") }
                }
                Spacer()
                Group {
                    if catalogue.directoryError {
                        Button { Task { await catalogue.directory() } } label: {
                            Label("Retry stations",systemImage:"arrow.clockwise")
                        }.foregroundStyle(orange).help("Station directory unavailable. Try again.")
                    } else {
                        Menu("Stations") {
                            ForEach(catalogue.networks) { network in
                                Button(network.short_title) { catalogue.open(("network:" + network.id,network.short_title)) }
                            }
                        }.fixedSize().disabled(catalogue.networks.isEmpty)
                    }
                }
                if catalogue.section == .results {
                    if catalogue.busy {
                        Button("Cancel") { catalogue.cancelLoad() }.foregroundStyle(orange)
                    } else {
                        Button { catalogue.load() } label: { Image(systemName:"arrow.clockwise") }
                            .help("Refresh catalogue").accessibilityLabel("Refresh catalogue")
                    }
                }
            }
            Divider()
            switch catalogue.section {
            case .stations: favouritesView
            case .following: followingView
            case .saved:
                let matches = catalogue.matchingSaved
                if catalogue.savedEpisodes.isEmpty && r.upNext.isEmpty {
                    ContentUnavailableView("No saved episodes",systemImage:"bookmark",
                        description:Text("Click the bookmark beside an episode to save it for later."))
                } else {
                    HStack {
                        Text("Saved episodes").font(.title2.bold())
                        Spacer()
                        TextField("Find saved episodes",text:$catalogue.savedFilter)
                            .textFieldStyle(.roundedBorder).frame(width:175)
                        if !catalogue.savedFilter.isEmpty {
                            Button { catalogue.savedFilter = "" } label: { Image(systemName:"xmark.circle.fill") }
                                .accessibilityLabel("Clear saved search")
                        }
                        if !r.upNext.isEmpty {
                            Button("Stop after this episode") { r.stopAfterCurrent() }.foregroundStyle(orange)
                        } else if matches.count > 1 {
                            Button { r.playAll(matches) } label: {
                                Label(catalogue.savedFilter.isEmpty ? "Play all" : "Play matches",systemImage:"play.fill").foregroundStyle(orange)
                            }.disabled(r.resolving != nil)
                        }
                    }
                    if let next = r.upNext.first {
                        HStack {
                            Text("Up next · " + next.title).lineLimit(1).help(next.title)
                            Spacer()
                            Menu("Queue (\(r.upNext.count))") { queuedEpisodes }
                                .menuStyle(.borderlessButton).fixedSize().disabled(r.resolving != nil)
                            Button { r.playNext() } label: {
                                Label("Skip to next",systemImage:"forward.end.fill")
                            }.fixedSize().foregroundStyle(orange)
                        }
                    }
                    ScrollView {
                        LazyVStack(spacing:14) {
                            if matches.isEmpty && !catalogue.savedFilter.isEmpty {
                                Text("No matching saved episodes.").foregroundStyle(.secondary)
                            }
                            ForEach(matches) { item in
                                HStack {
                                    episodeRow(item)
                                    if catalogue.savedEpisodes.count > 1 && catalogue.savedFilter.isEmpty {
                                        Menu {
                                            if catalogue.savedEpisodes.first?.id != item.id {
                                                Button("Move to Top") { catalogue.moveSaved(item.id,.top) }
                                                Button("Move Up") { catalogue.moveSaved(item.id,.up) }
                                            }
                                            if catalogue.savedEpisodes.last?.id != item.id {
                                                Button("Move Down") { catalogue.moveSaved(item.id,.down) }
                                                Button("Move to Bottom") { catalogue.moveSaved(item.id,.bottom) }
                                            }
                                        } label: { Image(systemName:"arrow.up.arrow.down") }
                                            .menuStyle(.borderlessButton).fixedSize()
                                            .help("Reorder saved episodes").accessibilityLabel("Move " + item.title)
                                    }
                                }
                                Divider()
                            }
                        }
                    }
                }
            case .results: catalogueResults
            }
        }.padding(26).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
            .task { await catalogue.directory() }
    }

    var queuedEpisodes: some View {
        ForEach(r.upNext) { item in
            Button { r.removeQueuedEpisode(item.id) } label: {
                Label("Remove “" + item.title + "”",systemImage:"minus.circle")
            }
        }
    }

    var catalogueResults: some View {
            let visible = catalogue.matchingEpisodes
            return ScrollView {
                LazyVStack(alignment:.leading,spacing:14) {
                    if catalogue.selection == nil {
                        Text("Results for “" + catalogue.searchTerm + "”").font(.headline)
                            .foregroundStyle(.secondary).lineLimit(2).help(catalogue.searchTerm)
                        if let error = catalogue.error {
                            HStack {
                                Text(error)
                                Button("Retry") { catalogue.load() }.foregroundStyle(orange)
                            }
                        }
                    }
                    if !catalogue.series.isEmpty {
                        Text("Shows").font(.title2.bold())
                        ForEach(catalogue.series) { show in
                            HStack {
                                Button {
                                    catalogue.open((show.id,show.titles.primary))
                                } label: {
                                    HStack(spacing:14) {
                                        artwork(show,width:85)
                                        VStack(alignment:.leading,spacing:4) {
                                            Text(show.titles.primary).font(.headline)
                                            Text(show.network?.short_title ?? "BBC").foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Image(systemName:"chevron.right").foregroundStyle(orange)
                                    }.contentShape(Rectangle())
                                }
                                followButton(show.id,show.titles.primary)
                            }
                        }
                        Divider()
                    }
                    if let show = catalogue.selection {
                        HStack {
                            Text(show.1).font(.title2.bold())
                            Spacer()
                            if let station = catalogue.selectedStation {
                                let starred = catalogue.favourites.contains { $0.id == station.id }
                                Button { catalogue.toggleSelectedStation() } label: {
                                    Label(starred ? "Favourite" : "Add favourite",systemImage:starred ? "star.fill" : "star")
                                        .foregroundStyle(starred ? orange : .white)
                                }.fixedSize().disabled(catalogue.fetching || catalogue.busy)
                                    .help(starred ? "Remove from favourites" : "Add to favourites")
                            } else if !show.0.hasPrefix("network:") { followButton(show.0,show.1) }
                        }
                    } else if !visible.isEmpty {
                        Text("Episodes").font(.title2.bold())
                    }
                    if !catalogue.episodes.isEmpty && catalogue.selection != nil {
                        HStack {
                            Text("\(catalogue.episodes.count) loaded · \(catalogue.total) listed · Availability varies by region").foregroundStyle(.secondary)
                            Spacer()
                            TextField("Filter loaded episodes",text:$catalogue.episodeFilter)
                                .textFieldStyle(.roundedBorder).frame(width:200)
                            if !catalogue.episodeFilter.isEmpty {
                                Button { catalogue.episodeFilter = "" } label: { Image(systemName:"xmark.circle.fill") }
                                    .accessibilityLabel("Clear episode filter")
                            }
                        }
                        if visible.isEmpty {
                            Text("No matches in the loaded episodes.").foregroundStyle(.secondary)
                        }
                    }
                    ForEach(visible) { item in
                        episodeRow(item,container:catalogue.selection?.0)
                        Divider()
                    }
                    if catalogue.busy {
                        ProgressView().controlSize(.small).frame(maxWidth:.infinity)
                    } else if let error = catalogue.error {
                        if catalogue.selection != nil {
                            Text(error)
                            Button("Retry") { catalogue.load(more:catalogue.retryMore) }.foregroundStyle(orange)
                        }
                    } else if catalogue.episodes.isEmpty {
                        Text("No episodes found. Try a different show or search term.").foregroundStyle(.secondary)
                    } else if catalogue.repeatedPage {
                        Text("The BBC returned the same page again. Refresh to check for updates.").foregroundStyle(.secondary)
                    } else if catalogue.canLoadMore {
                        Button("Load more episodes") { catalogue.load(more:true) }.foregroundStyle(orange).padding(.vertical)
                    }
                }
            }.id(catalogue.selection?.0 ?? "search-" + catalogue.searchTerm)
    }

    func artwork(_ item:Listing,width:CGFloat) -> some View {
        AsyncImage(url:item.image) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            Color.white.opacity(0.09).overlay(Image(systemName:"waveform").foregroundStyle(orange))
        }.frame(width:width,height:width*9/16).clipShape(RoundedRectangle(cornerRadius:7))
    }

    func episodeRow(_ item:Listing,container:String? = nil) -> some View {
        let current = r.episode?.id == item.id && r.player.currentItem != nil
        let series = container?.hasPrefix("network:") == true ? nil : container
        let saved = catalogue.savedEpisodes.contains { $0.id == item.id }
        let label = (saved ? "Remove from saved episodes, " : "Save episode, ") + item.title
        return HStack(spacing:12) {
            episodeButton(item,current:current,series:series)
                .contextMenu {
                    Button("Episode Details") { catalogue.inspect(item,series:series) }
                    playNextButton(item,series:series)
                }
                .accessibilityAction(named:Text("Episode details")) { catalogue.inspect(item,series:series) }
                .help("Control-click for episode details")
            if r.resolving != item.id, let position = r.resumePosition(.episode(item.id)) {
                ResumeMenu(position:position,resume:{ r.listen(item,container:series) },
                           restart:{ r.listen(item,container:series,fromBeginning:true) },
                           forget:{ r.forgetPosition(.episode(item.id)) })
            }
            Button { catalogue.toggleSaved(item,series:series) } label: {
                Image(systemName:saved ? "bookmark.fill" : "bookmark")
                    .font(.title3).foregroundStyle(saved ? orange : .secondary).frame(width:28,height:32)
            }.accessibilityLabel(label).help(label)
        }
    }

    @ViewBuilder func playNextButton(_ item:Listing,series:String?) -> some View {
        if r.canQueueNext(item) {
            let next = r.upNext.first?.id == item.id
            Button(next ? "Playing Next" : "Play Next") {
                r.queueNext(item,series:series)
            }.disabled(next)
        }
    }

    func episodeDetails(_ item:Listing) -> some View {
        let saved = catalogue.savedEpisodes.contains { $0.id == item.id }
        return VStack(alignment:.leading,spacing:16) {
            HStack {
                Text("Episode details").font(.headline).foregroundStyle(orange)
                Spacer()
                Button("Done") { catalogue.episodeDetails = nil }.keyboardShortcut(.defaultAction)
            }
            ScrollView {
                VStack(alignment:.leading,spacing:10) {
                    Text(item.title).font(.title.bold())
                    if item.title != item.titles.primary { Text(item.titles.primary).font(.title3) }
                    Text(item.detail).foregroundStyle(.secondary)
                    if let summary = item.synopses?.short { Text(summary) }
                }.textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
            }
            HStack {
                if let id = item.container?.id { followButton(id,item.titles.primary) }
                Spacer()
                playNextButton(item,series:item.container?.id)
                Button { catalogue.toggleSaved(item) } label: {
                    Label(saved ? "Remove from Saved" : "Save episode",systemImage:saved ? "bookmark.fill" : "bookmark")
                }.foregroundStyle(orange)
            }
        }.padding(24).frame(width:490,height:360).preferredColorScheme(.dark)
            .onExitCommand { catalogue.episodeDetails = nil }
    }

    private func episodeButton(_ item:Listing,current:Bool,series:String?) -> some View {
        return Button {
            if current { r.toggle() } else { r.listen(item,container:series) }
        } label: {
            HStack(spacing:14) {
                artwork(item,width:128)
                VStack(alignment:.leading,spacing:5) {
                    Text(item.title).font(.headline).lineLimit(2)
                    if (catalogue.section == .stations || catalogue.section == .saved || (catalogue.selection?.0.hasPrefix("network:") ?? true)) && item.title != item.titles.primary { Text(item.titles.primary).lineLimit(1) }
                    if let text = item.synopses?.short { Text(text).lineLimit(2).foregroundStyle(.secondary) }
                    Text(item.detail).font(.caption).foregroundStyle(orange)
                }
                Spacer()
                if r.resolving == item.id { ProgressView().controlSize(.small) }
                else {
                    Image(systemName:current && r.wantsPlay ? "pause.circle.fill" : "play.circle.fill")
                        .font(.largeTitle).foregroundStyle(current ? orange : .white)
                }
            }.contentShape(Rectangle())
        }
    }
}

extension Home {
    func followButton(_ id:String,_ title:String) -> some View {
        let followed = catalogue.followed.contains { $0.id == id }
        return Button { catalogue.toggleShow(id,title:title) } label: {
            Label(followed ? "Following" : "Follow",systemImage:followed ? "heart.fill" : "heart")
                .font(.headline).foregroundStyle(followed ? orange : .white)
                .padding(.horizontal,12).padding(.vertical,7).background(.white.opacity(0.09),in:Capsule())
        }.fixedSize().help((followed ? "Unfollow " : "Follow ") + title)
    }

    var followingView: some View {
        VStack(alignment:.leading,spacing:16) {
            if catalogue.followed.isEmpty {
                ContentUnavailableView("Follow your favourite shows",systemImage:"heart",
                    description:Text("Search above and choose Follow beside a show. Its latest episode will appear here."))
            } else {
                HStack {
                    Text("Latest from your shows").font(.title2.bold())
                    Spacer()
                    if catalogue.refreshing {
                        ProgressView().controlSize(.small)
                    } else {
                        Button { Task { await catalogue.refreshShows() } } label:{
                            Label("Refresh",systemImage:"arrow.clockwise").foregroundStyle(orange)
                        }
                    }
                }
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:12) {
                        ForEach(catalogue.followed) { show in
                            HStack {
                                Button { catalogue.open((show.id,show.title)) } label: {
                                    HStack {
                                        Text(show.title).font(.title3.bold()).lineLimit(2)
                                        Image(systemName:"chevron.right").foregroundStyle(orange)
                                    }
                                }.help("Browse all episodes")
                                Spacer()
                                followButton(show.id,show.title)
                            }
                            if catalogue.followingErrors.contains(show.id) {
                                HStack {
                                    Text(catalogue.latest[show.id] == nil ? "Couldn’t update this show." :
                                        "Couldn’t update. Showing the last known episode.")
                                    Button("Retry") { Task { await catalogue.refreshShows(only:show.id) } }
                                        .fontWeight(.bold).disabled(catalogue.refreshing)
                                        .accessibilityLabel("Retry " + show.title)
                                }.foregroundStyle(orange)
                            } else if catalogue.latest[show.id] == nil {
                                Text(catalogue.refreshing ? "Checking for episodes…" : "No episodes available.").foregroundStyle(.secondary)
                            }
                            if let item = catalogue.latest[show.id] { episodeRow(item,container:show.id) }
                            Divider().padding(.vertical,5)
                        }
                    }
                }
            }
        }.task { await catalogue.refreshShows() }
            .onChange(of:catalogue.followed.map(\.id)) { previous,current in
                if current.count > previous.count { Task { await catalogue.loadAddedShows(since:previous) } }
            }
    }
}
