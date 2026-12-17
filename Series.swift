import Foundation

extension Show {
    var containerID: String? {
        let ancestors = programme.ancestors ?? []
        let parent = ancestors.first { $0.type == "brand" } ?? ancestors.first { $0.type == "series" }
        return parent?.id
    }
    var seriesID: String {
        service_id + ":" + (containerID ?? "title:" + title.lowercased())
    }
    var episodeID: String { programme.id ?? pid }
}

struct Subscription: Identifiable, Codable {
    static let retentionLimits = [7,14,30]
    let id, title, service: String
    let since: Date
    var limit: Int
    var pending = [Show]()
    var seen = Set<String>()
    var skipped = Set<String>()
    var copies = [Copy]()
    struct Copy: Codable {
        let url: URL
        let start: Date
        let created: Date
        init?(_ url: URL, start: Date) {
            guard let date = try? url.resourceValues(forKeys:[.creationDateKey]).creationDate else { return nil }
            self.url = url
            self.start = start
            created = date
        }
        func recordingID(in folder:URL) -> NSObject? {
            let candidate = folder.appendingPathComponent(url.lastPathComponent)
            guard url.isFileURL, url.pathExtension == "m4a", url.path == candidate.path,
                  let file = try? candidate.resourceValues(forKeys:[.creationDateKey,.isRegularFileKey,.isSymbolicLinkKey,.fileResourceIdentifierKey]),
                  file.isRegularFile == true, file.isSymbolicLink == false, file.creationDate == created else { return nil }
            return file.fileResourceIdentifier as? NSObject
        }
    }

    mutating func update(_ listings:[Show], manual:[Show], active:Set<String>, now:Date) {
        var reserved = seen.union(manual.filter { $0.seriesID == id }.map(\.episodeID))
        var selected = pending.filter { active.contains($0.id) }
        reserved.formUnion(selected.map(\.episodeID))
        // A changed broadcast ID can leave a stale slot ahead of the rescheduled
        // episode. Only discard it if the refreshed guide accounts for that slot.
        let old = pending.filter { job in
            !listings.contains { row in
                row.id == job.id || (row.service_id == job.service_id && row.start <= job.start && job.start < row.end)
            }
        }
        for show in (old + listings).sorted(by: { $0.start < $1.start })
        where show.seriesID == id && show.start >= since && show.start > now.addingTimeInterval(-21480)
            && !active.contains(show.id) && !skipped.contains(show.id) && !reserved.contains(show.episodeID) {
            selected.append(show)
            reserved.insert(show.episodeID)
        }
        pending = selected
    }

    mutating func prune(in folder:URL, trash:(URL) throws -> Void) throws {
        guard Self.retentionLimits.contains(limit) else { return }
        var retained = Set<NSObject>()
        copies = copies.sorted { $0.start > $1.start }.filter {
            guard let id = $0.recordingID(in:folder) else { return false }
            return retained.insert(id).inserted
        }
        while copies.count > limit, let last = copies.last {
            try trash(last.url)
            copies.removeLast()
        }
    }
}

extension Subscription {
    init(from decoder:Decoder) throws {
        let fields = try decoder.container(keyedBy:CodingKeys.self)
        id = try fields.decode(String.self,forKey:.id)
        title = try fields.decode(String.self,forKey:.title)
        service = try fields.decode(String.self,forKey:.service)
        since = try fields.decode(Date.self,forKey:.since)
        limit = (try? fields.decode(Int.self,forKey:.limit)) ?? 0
        func valid<T:Decodable>(_ type:T.Type,_ key:CodingKeys) -> [T] {
            (try? fields.decode([DecodedRow<T>].self,forKey:key))?.compactMap(\.item) ?? []
        }
        pending = valid(Show.self,.pending)
        seen = Set(valid(String.self,.seen))
        skipped = Set(valid(String.self,.skipped))
        copies = valid(Copy.self,.copies)
    }
}

extension Radio {
    var estimatedBytes: Int64 {
        // 320 kbit/s audio copied directly into the M4A container.
        let seconds = queue.reduce(0.0) { $0 + max(0,$1.end.timeIntervalSince($1.start)) }
        return Int64(exactly:(seconds * 40_000).rounded(.up)) ?? Int64.max
    }
    func schedule(_ show:Show) {
        guard !active.contains(show.id), !isQueued(show) else { return }
        if recording(for:show) != nil || FileManager.default.fileExists(atPath:show.file.path) { refresh() }
        failedRecordings.removeAll { $0.id == show.id }
        guard recording(for:show) == nil else { return }
        jobs.append(show)
    }
    func subscribe(_ show:Show, limit:Int) {
        guard !subscriptions.contains(where: { $0.id == show.seriesID }) else { return }
        var item = Subscription(id:show.seriesID,title:show.title,service:show.service_id,since:Date(),limit:limit)
        item.update(shows,manual:jobs,active:active,now:Date())
        subscriptions.append(item)
    }
    func unsubscribe(_ id:String) {
        guard let index = subscriptions.firstIndex(where:{ $0.id == id }) else { return }
        // A save already in progress finishes as a one-off without retention.
        let running = subscriptions[index].pending.filter { active.contains($0.id) }
        if !running.isEmpty { jobs.append(contentsOf:running) }
        subscriptions.remove(at:index)
    }
    func cancel(_ show:Show) {
        guard !active.contains(show.id) else { return }
        jobs.removeAll { $0.id == show.id }
        if let index = subscriptions.firstIndex(where: { $0.id == show.seriesID }) {
            var item = subscriptions[index]
            item.skipped.insert(show.id)
            item.pending.removeAll { $0.id == show.id }
            subscriptions[index] = item
        }
    }
    var recordingServices: Set<String> {
        Set(subscriptions.map(\.service)).union(jobs.map(\.service_id))
    }

    func scan(fetch:@escaping @Sendable (Station,Date) async throws -> [Show] = {
        try await Show.schedule($0,day:$1)
    }) async {
        let services = recordingServices
        let days = Show.scheduleDays(around:Date())
        let stations = Station.all.filter { services.contains($0.id) }
        var pending = stations.flatMap { station in days.map { (station,$0) } }.makeIterator()
        var results = [String:[Date:[Show]]]()
        var failures = Set<String>()
        await withTaskGroup(of:(String,Date,[Show]?).self) { group in
            func enqueue() {
                if !Task.isCancelled, let (station,day) = pending.next() {
                    group.addTask { (station.id,day,try? await fetch(station,day)) }
                }
            }
            for _ in 0..<4 { enqueue() }
            for await (service,day,rows) in group {
                guard !Task.isCancelled else { group.cancelAll(); break }
                enqueue()
                if rows == nil { failures.insert(service) }
                results[service,default:[:]][day] = rows ?? []
                // Resolve repeats in the same order regardless of network timing.
                guard let schedule = results[service], schedule.count == days.count else { continue }
                let listings = days.flatMap { schedule[$0] ?? [] }
                guard !listings.isEmpty else { continue }
                var revised = jobs
                var changed = false
                for index in jobs.indices where jobs[index].service_id == service {
                    let job = jobs[index]
                    guard !active.contains(job.id),
                          let update = listings.first(where:{ $0.id == job.id && $0.episodeID == job.episodeID }),
                          update.start != job.start || update.end != job.end else { continue }
                    revised[index] = update
                    changed = true
                }
                if changed { jobs = revised }
                let indices = subscriptions.indices.filter { subscriptions[$0].service == service }
                if !indices.isEmpty {
                    let instant = Date()
                    var updated = subscriptions
                    for index in indices {
                        updated[index].update(listings,manual:jobs,active:active,now:instant)
                    }
                    subscriptions = updated
                }
            }
        }
        if !Task.isCancelled { recordingScheduleFailures = failures }
    }
    func canRetry(_ job:Show) -> Bool {
        job.start > now.addingTimeInterval(-21480) && !active.contains(job.id) && !isQueued(job)
    }
    func retryRecording(_ job:Show) {
        guard canRetry(job), failedRecordings.contains(where:{ $0.id == job.id }) else { return }
        schedule(job)
    }
    func finish(_ job:Show, created:Bool, failure:String? = nil) {
        failedRecordings.removeAll { $0.id == job.id }
        if let failure { failedRecordings.insert(.init(job:job,reason:failure),at:0) }
        if let index = subscriptions.firstIndex(where: { $0.id == job.seriesID }) {
            var item = subscriptions[index]
            let automatic = item.pending.contains { $0.id == job.id }
            item.pending.removeAll { $0.id == job.id }
            if failure == nil { item.seen.insert(job.episodeID) }
            else { item.skipped.insert(job.id) }
            if automatic && created, let copy = Subscription.Copy(job.file,start:job.start) {
                item.copies.append(copy)
                do {
                    try item.prune(in:Self.folder) { url in
                        try FileManager.default.trashItem(at:url,resultingItemURL:nil)
                    }
                } catch { message = "Couldn’t move older recordings to Trash. " + error.localizedDescription }
            }
            subscriptions[index] = item
        }
        jobs.removeAll { $0.id == job.id }
        active.remove(job.id)
        refresh()
    }
}
