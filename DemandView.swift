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
                Button { catalogue.showingFavourites = true } label: {
                    Label("Favourites",systemImage:"star.fill").font(.headline)
                        .foregroundStyle(catalogue.showingFavourites ? orange : .white)
                }
                Menu("Shows") {
                    Button("Chillest Show") { catalogue.open(Catalogue.featured) }
                    Button("Power Down Playlist") { catalogue.open(("p04m6srg","Radio 1’s Power Down Playlist with Sian Eleri")) }
                    Button("Future Artists") { catalogue.open(("m001y043","Radio 1’s Future Artists with Sian Eleri")) }
                }.fixedSize()
                if !catalogue.showingFavourites && catalogue.canReturn {
                    Button { catalogue.open(nil) } label: { Label("Results",systemImage:"chevron.left") }
                }
                Spacer()
                Menu("Stations") {
                    ForEach(catalogue.networks) { network in
                        Button(network.short_title) { catalogue.open(("network:" + network.id,network.short_title)) }
                    }
                }.fixedSize().disabled(catalogue.networks.isEmpty)
                .task { await catalogue.directory() }
                if !catalogue.showingFavourites {
                Button { catalogue.load() } label: { Image(systemName:"arrow.clockwise") }.help("Refresh catalogue")
                }
            }
            Divider()
            if catalogue.showingFavourites { favouritesView } else { catalogueResults }
        }.padding(26).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
    }

    var catalogueResults: some View {
            ScrollView {
                LazyVStack(alignment:.leading,spacing:14) {
                    if !catalogue.series.isEmpty {
                        Text("Shows").font(.title2.bold())
                        ForEach(catalogue.series) { show in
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
                        }
                        Divider()
                    }
                    Text(catalogue.selection?.1 ?? "Episodes").font(.title2.bold())
                    if !catalogue.episodes.isEmpty {
                        Text(catalogue.selection == nil ? "Matching episodes" : "\(catalogue.total) listed · Playback depends on availability in your region")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(catalogue.episodes) { item in
                        episodeRow(item)
                        Divider()
                    }
                    if catalogue.busy {
                        ProgressView().controlSize(.small).frame(maxWidth:.infinity)
                    } else if let error = catalogue.error {
                        Text(error)
                        Button("Retry") { catalogue.load(more:!catalogue.episodes.isEmpty) }.foregroundStyle(orange)
                    } else if catalogue.episodes.isEmpty {
                        Text("No episodes found. Try a different show or search term.").foregroundStyle(.secondary)
                    } else if catalogue.episodes.count < catalogue.total {
                        Button("Load more episodes") { catalogue.load(more:true) }.foregroundStyle(orange).padding(.vertical)
                    }
                }
            }.id(catalogue.selection?.0 ?? "search")
    }

    func artwork(_ item:Listing,width:CGFloat) -> some View {
        AsyncImage(url:item.image) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            Color.white.opacity(0.09).overlay(Image(systemName:"waveform").foregroundStyle(orange))
        }.frame(width:width,height:width*9/16).clipShape(RoundedRectangle(cornerRadius:7))
    }

    func episodeRow(_ item:Listing) -> some View {
        let current = r.episode?.id == item.id && r.player.currentItem != nil
        return Button {
            if current { r.toggle() } else { r.listen(item) }
        } label: {
            HStack(spacing:14) {
                artwork(item,width:128)
                VStack(alignment:.leading,spacing:5) {
                    Text(item.title).font(.headline).lineLimit(2)
                    if (catalogue.showingFavourites || (catalogue.selection?.0.hasPrefix("network:") ?? true)) && item.title != item.titles.primary { Text(item.titles.primary).lineLimit(1) }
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
