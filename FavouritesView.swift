import SwiftUI

extension Home {
    var stationPicker: some View {
        VStack(alignment:.leading,spacing:16) {
            HStack {
                Text("Favourite stations").font(.title.bold())
                Spacer()
                Text("\(catalogue.favourites.count) selected").foregroundStyle(.secondary)
                Button("Done") { catalogue.picking = false }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
            HStack {
                TextField("Find a station",text:$catalogue.filter).textFieldStyle(.roundedBorder)
                if !catalogue.filter.isEmpty {
                    Button { catalogue.filter = "" } label: { Image(systemName:"xmark.circle.fill") }
                        .accessibilityLabel("Clear station search").buttonStyle(.plain)
                }
            }
            if catalogue.directoryError {
                Button("Station list unavailable · Retry") { Task { await catalogue.directory() } }
                    .foregroundStyle(orange)
            } else if catalogue.networks.isEmpty {
                ProgressView().controlSize(.small)
            }
            ScrollView {
                let matches = catalogue.stationMatches
                if matches.isEmpty && !catalogue.networks.isEmpty { Text("No matching stations").padding() }
                LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible())],spacing:6) {
                    ForEach(matches) { station in
                        let selected = catalogue.favourites.contains { $0.id == station.id }
                        Button { catalogue.toggle(station) } label: {
                            HStack {
                                Image(systemName:selected ? "star.fill" : "star")
                                    .foregroundStyle(selected ? orange : .secondary)
                                Text(station.short_title).lineLimit(1)
                                Spacer()
                            }.padding(10).background(.white.opacity(selected ? 0.1 : 0.04),in:RoundedRectangle(cornerRadius:8))
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityValue(selected ? "Favourite" : "Not selected")
                    }
                }
            }
            Text("Selections save automatically. Choose Fetch to load the latest episodes.").foregroundStyle(.secondary)
        }.padding(24).frame(width:560,height:500).preferredColorScheme(.dark).tint(orange)
    }

    var favouritesView: some View {
        VStack(alignment:.leading,spacing:16) {
            HStack(spacing:14) {
                Text("My stations").font(.title2.bold())
                Spacer()
                Button {
                    catalogue.filter = ""
                    catalogue.picking = true
                } label: {
                    Label(catalogue.favourites.isEmpty ? "Choose stations" : "Edit favourites (\(catalogue.favourites.count))",systemImage:"star.fill")
                        .foregroundStyle(orange)
                }.disabled(catalogue.fetching)
                Button { Task { await catalogue.fetchFavourites() } } label: {
                    Label(fetchLabel,systemImage:catalogue.feeds.isEmpty ? "arrow.down" : "arrow.clockwise")
                        .font(.headline).padding(.horizontal,16).padding(.vertical,9)
                        .background(orange,in:Capsule()).foregroundStyle(.black)
                }.disabled(catalogue.fetching || catalogue.favourites.isEmpty)
            }
            if catalogue.favourites.isEmpty {
                ContentUnavailableView("Choose your favourite stations",systemImage:"star",
                    description:Text("Select stations above, then click Fetch to see their latest episodes."))
            } else {
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:12) {
                        ForEach(catalogue.favourites) { station in
                            stationSection(station)
                        }
                    }
                }
            }
        }.sheet(isPresented:$catalogue.picking) { stationPicker }
    }

    var fetchLabel:String {
        if catalogue.fetching { return "Fetching \(catalogue.completed)/\(catalogue.fetchingIDs.count)" }
        return catalogue.favourites.contains { catalogue.feeds[$0.id] == nil } ? "Fetch" : "Refresh"
    }

    func stationSection(_ station:BBC.Channel) -> some View {
        let page = catalogue.feeds[station.id]
        return VStack(alignment:.leading,spacing:10) {
            HStack {
                Text(station.short_title).font(.title3.bold())
                if let date = catalogue.updated[station.id] {
                    Text("Updated " + time(date)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if let page, page.total > 3 {
                    Button("All episodes  ›") { catalogue.open(("network:" + station.id,station.short_title)) }
                        .foregroundStyle(orange)
                }
            }
            if catalogue.failed.contains(station.id) {
                HStack {
                    Text(page == nil ? "Couldn’t fetch episodes." : "Refresh failed. Showing the previous results.")
                    Button(catalogue.fetchingIDs.contains(station.id) ? "Retrying…" : "Retry") {
                        Task { await catalogue.fetchFavourites(only:station.id) }
                    }.fontWeight(.bold).disabled(catalogue.fetching)
                        .accessibilityLabel("Retry " + station.short_title)
                }.foregroundStyle(orange)
            } else if let page {
                if page.data.isEmpty { Text("No episodes listed.").foregroundStyle(.secondary) }
            } else {
                Text(catalogue.fetchingIDs.contains(station.id) ? "Fetching…" : "Ready to fetch").foregroundStyle(.secondary)
            }
            if let page {
                ForEach(page.data.prefix(3)) { item in episodeRow(item) }
            }
            Divider().padding(.vertical,6)
        }
    }
}
