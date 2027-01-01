import Foundation
import Observation
import YapstractCore
import SwiftData

/// Subscriptions and episodes: subscribing, importing, refreshing and downloading.
@MainActor @Observable
final class Library {
    static let shared = Library()

    let container: ModelContainer
    var context: ModelContext { container.mainContext }
    private(set) var isRefreshing = false
    @ObservationIgnored var isScrollingFeed = false

    /// Episodes fetched automatically per podcast and refresh, so a long absence does not fill the phone.
    private let automaticDownloads = 3

    private init() {
        do {
            container = try ModelContainer(for: Podcast.self, Episode.self)
        } catch {
            fatalError("Could not open the library: \(error)")
        }
    }

    struct ImportResult {
        var added = 0
        var existing = 0
        var failed: [String] = []

        var message: String {
            var parts = ["\(added) added"]
            if existing > 0 { parts.append("\(existing) already in your library") }
            if !failed.isEmpty { parts.append("could not add:\n" + failed.joined(separator: "\n")) }
            return parts.joined(separator: ", ")
        }
    }

    enum ImportError: LocalizedError {
        case nothingFound
        var errorDescription: String? { "No podcast links found in the text." }
    }

    /// Podcasts that are not added yet: the app was stopped during an import, or their feeds did not answer.
    private(set) var pending = Library.addresses("pendingImports") {
        didSet { UserDefaults.standard.set(pending.map(\.absoluteString), forKey: "pendingImports") }
    }

    /// Podcasts the user has unsubscribed from. A synchronisation does not bring them back.
    private var unsubscribed = Library.addresses("unsubscribed") {
        didSet { UserDefaults.standard.set(unsubscribed.map(\.absoluteString), forKey: "unsubscribed") }
    }

    private static func addresses(_ key: String) -> [URL] {
        (UserDefaults.standard.stringArray(forKey: key) ?? []).compactMap(URL.init(string:))
    }

    /// Accepts an OPML file's text, feed addresses and Apple Podcasts links.
    /// A synchronisation is one the user did not ask for just now, such as from a shortcut that runs every day.
    func importSubscriptions(from text: String, isSync: Bool = false) async throws -> ImportResult {
        let source = SubscriptionImport(text: text)
        guard !source.isEmpty else { throw ImportError.nothingFound }
        var result = ImportResult()
        var urls = source.feedURLs
        for start in stride(from: 0, to: source.appleIDs.count, by: 100) {
            let ids = Array(source.appleIDs[start..<min(start + 100, source.appleIDs.count)])
            var shows = try await Self.lookUp(ids)
            let returned = Set(shows.map(\.id))
            let missing = ids.filter { !returned.contains($0) }
            if !missing.isEmpty, let country = Locale.current.region?.identifier {
                shows += (try? await Self.lookUp(missing, country: country)) ?? []
            }
            let byID = Dictionary(shows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for id in ids {
                let show = byID[id]
                if let url = show?.feedURL { urls.append(url) } else { result.failed.append("\(show?.name ?? "Show \(id)"): no public feed") }
            }
        }
        var unique = Set<URL>()
        urls.removeAll { !unique.insert($0).inserted }
        if isSync { urls.removeAll(where: unsubscribed.contains) } else { unsubscribed.removeAll(where: urls.contains) }
        let known = Set(allPodcasts().map(\.feedURL))
        result.existing = urls.filter(known.contains).count
        urls.removeAll(where: known.contains)
        // Kept until each one is added: iOS gives a shortcut half a minute, and the app may be closed.
        var waiting = Set(pending)
        pending += urls.filter { waiting.insert($0).inserted }
        let outcome = await addPending(urls)
        result.added = outcome.added
        result.failed += outcome.failed
        return result
    }

    private nonisolated static func lookUp(_ ids: [String], country: String? = nil) async throws -> [AppleLookup.Show] {
        let (data, _) = try await URLSession.shared.data(from: AppleLookup.requestURL(ids: ids, country: country))
        return try AppleLookup.shows(from: data)
    }

    /// Fetches several feeds at a time. The ones that fail stay in `pending` and are tried again at the next refresh.
    @discardableResult
    func addPending(_ urls: [URL]) async -> (added: Int, failed: [String]) {
        var added = 0
        var failed: [String] = []
        await withTaskGroup(of: (URL, Result<ParsedFeed, Error>).self) { group in
            var waiting = urls[...]
            func startNext() {
                guard let url = waiting.popFirst() else { return }
                group.addTask {
                    do { return (url, .success(try await Self.fetch(url))) } catch { return (url, .failure(error)) }
                }
            }
            for _ in 0..<8 { startNext() }
            while let (url, result) = await group.next() {
                switch result {
                case .success(let feed):
                    if subscribe(to: url, feed) { added += 1 }
                    pending.removeAll { $0 == url }
                case .failure(let error):
                    failed.append("\(url.absoluteString): \(error.localizedDescription)")
                }
                startNext()
            }
        }
        if added > 0 { WatchBridge.shared.updateFeeds() }
        return (added, failed)
    }

    /// An OPML file with every podcast, to share or keep. Nil when there are none.
    func exportFile() -> URL? {
        let podcasts = allPodcasts().sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        guard !podcasts.isEmpty else { return nil }
        let file = URL.temporaryDirectory.appending(path: "Yapstract podcasts.opml")
        do {
            try Data(OPMLExport.text(podcasts.map { ($0.title, $0.feedURL) }).utf8).write(to: file, options: .atomic)
            return file
        } catch {
            print("The export failed: \(error)")
            return nil
        }
    }

    /// Adds podcasts from the copy in iCloud.
    func restore(_ shows: [CloudBackup.Show]) async {
        let urls = shows.map(\.feedURL)
        unsubscribed.removeAll(where: urls.contains)
        var waiting = Set(pending)
        pending += urls.filter { waiting.insert($0).inserted }
        CloudBackup.shared.restoreSettings()
        await addPending(urls)
    }

    func forgetPending(_ url: URL) { pending.removeAll { $0 == url } }

    /// Returns false when the podcast is already in the library.
    private func subscribe(to url: URL, _ feed: ParsedFeed) -> Bool {
        guard !allPodcasts().contains(where: { $0.feedURL == url }) else { return false }
        let podcast = Podcast(feedURL: url, title: feed.title.isEmpty ? url.host() ?? url.absoluteString : feed.title,
                              author: feed.author, artworkURL: feed.artworkURL, language: feed.language ?? "en")
        context.insert(podcast)
        let new = merge(feed, into: podcast)
        CloudBackup.shared.restoreDetails(of: podcast)
        // Only the latest episode of a new subscription, not the back catalogue.
        if let latest = new.max(by: { $0.published < $1.published }), !latest.isPlayed, !latest.isHidden { download(latest, automatic: true) }
        save()
        return true
    }

    struct RefreshResult {
        var checked = 0
        var podcasts = 0
        var new = 0
    }

    /// Looks for new episodes in several feeds at a time, the ones checked longest ago first. A check that is stopped
    /// keeps what it has found, and the next one goes on with the rest.
    @discardableResult
    func refresh() async -> RefreshResult {
        var result = RefreshResult()
        guard !isRefreshing else {
            // Waits for the one that runs, so iOS does not put the app to sleep in the middle of it.
            while isRefreshing, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(500)) }
            return result
        }
        isRefreshing = true
        defer { isRefreshing = false }
        await addPending(pending)
        saveFirstOfFavourites()
        retryFailed()
        let podcasts = BackgroundPlan.checkOrder(allPodcasts(), checked: \.checked)
        result.podcasts = podcasts.count
        let byURL = Dictionary(podcasts.map { ($0.feedURL, $0) }, uniquingKeysWith: { first, _ in first })
        await withTaskGroup(of: (URL, ParsedFeed?).self) { group in
            var waiting = podcasts.map(\.feedURL)[...]
            func startNext() {
                guard !Task.isCancelled, let url = waiting.popFirst() else { return }
                group.addTask { (url, try? await Self.fetch(url)) }
            }
            for _ in 0..<8 { startNext() }
            while let (url, feed) = await group.next() {
                // Let network requests finish, but avoid competing with scrolling
                // for the main context. Bound the wait and never hold up cancellation.
                if isScrollingFeed {
                    for _ in 0..<20 {
                        guard isScrollingFeed, !Task.isCancelled else { break }
                        try? await Task.sleep(for: .milliseconds(50))
                    }
                }
                await Task.yield()
                if let podcast = byURL[url], !podcast.isDeleted, podcast.modelContext != nil {
                    if let feed {
                        result.new += update(podcast, with: feed)
                        result.checked += 1
                    }
                    // Also a feed that does not answer, or it would be in the way of the others every time.
                    if feed != nil || !Task.isCancelled { podcast.checked = .now }
                }
                startNext()
            }
        }
        save()
        WatchBridge.shared.performEarly()
        WatchBridge.shared.updateFeeds()
        cleanUp()
        Processor.shared.start()
        return result
    }

    /// Returns the number of new episodes.
    private func update(_ podcast: Podcast, with feed: ParsedFeed) -> Int {
        if let artwork = feed.artworkURL, artwork != podcast.artworkURL { podcast.artworkURL = artwork }
        let latest = podcast.isFavorite && savesFavourites ? (podcast.episodes.lazy.map(\.published).max() ?? .distantPast) : nil
        let new = merge(feed, into: podcast).sorted { $0.published > $1.published }
        // Older ones can turn up as well, when a podcast changes its feed.
        if let latest {
            for episode in new.prefix(while: { $0.published > latest }) { episode.isSaved = true }
        }
        new.prefix(automaticDownloads).forEach { download($0, automatic: true) }
        return new.count
    }

    /// Automatic work that failed, such as a download that lost its connection, gets a few more tries.
    private func retryFailed() {
        for episode in episodes(in: [.failed]) where episode.isAutomaticDownload && !episode.isPlayed && !episode.isHidden {
            // Those from before build 24 have no date, and get one more try.
            guard let date = episode.retryDate ?? (episode.failures == 0 ? .distantPast : nil), date <= .now else { continue }
            download(episode, automatic: true)
        }
    }

    private nonisolated static func fetch(_ url: URL) async throws -> ParsedFeed {
        let request = URLRequest(url: url, cachePolicy: .reloadRevalidatingCacheData, timeoutInterval: 20)
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        return try FeedParser.parse(data)
    }

    /// Adds the episodes that are not in the library yet and returns them.
    private func merge(_ feed: ParsedFeed, into podcast: Podcast) -> [Episode] {
        var known = Dictionary(podcast.episodes.map { ($0.guid, $0) }, uniquingKeysWith: { first, _ in first })
        var new: [Episode] = []
        for parsed in feed.episodes {
            guard let audio = parsed.audioURL else { continue }
            if let old = known[parsed.guid] {
                if !parsed.notes.isEmpty, old.notes != parsed.notes || old.noteLinks != parsed.noteLinks {
                    old.notes = parsed.notes
                    old.noteLinks = parsed.noteLinks
                }
                addChapters(of: parsed, to: old)
                continue
            }
            let episode = Episode(id: parsed.id(in: podcast.feedURL), guid: parsed.guid,
                                  title: parsed.title, published: parsed.published ?? .now,
                                  duration: parsed.duration, notes: parsed.notes, audioURL: audio)
            context.insert(episode)
            known[parsed.guid] = episode
            episode.noteLinks = parsed.noteLinks
            addChapters(of: parsed, to: episode)
            episode.podcast = podcast
            new.append(episode)
        }
        return new
    }

    /// Podcasts often add the chapters, and correct the notes, some time after the episode.
    private func addChapters(of parsed: ParsedEpisode, to episode: Episode) {
        if let url = parsed.chaptersURL, episode.chaptersURL != url { episode.chaptersURL = url }
        if !parsed.chapters.isEmpty, episode.chaptersData == nil { episode.storedChapters = parsed.chapters }
    }

    // MARK: Favourites

    /// Whether new episodes of favourites go on the list of saved episodes.
    var savesFavourites = UserDefaults.standard.object(forKey: "savesFavourites") as? Bool ?? true {
        didSet { UserDefaults.standard.set(savesFavourites, forKey: "savesFavourites") }
    }

    /// A new favourite starts with its latest episode. Those already saved stay when it is no longer one.
    func setFavourite(_ isFavourite: Bool, _ podcast: Podcast) {
        podcast.isFavorite = isFavourite
        if isFavourite, savesFavourites { saveLatest(of: podcast) }
        save()
        WatchBridge.shared.updateFeeds()
    }

    private func saveLatest(of podcast: Podcast) {
        guard let latest = podcast.episodes.max(by: { $0.published < $1.published }), !latest.isPlayed, !latest.isHidden else { return }
        latest.isSaved = true
    }

    /// Once: podcasts that were favourites before build 18.
    private func saveFirstOfFavourites() {
        let key = "hasSavedFavourites"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        if savesFavourites { allPodcasts().filter(\.isFavorite).forEach(saveLatest) }
        save()
    }

    // MARK: Episodes

    static let queued = FetchDescriptor<Episode>(predicate: #Predicate { $0.queuePosition != nil },
                                                 sortBy: [SortDescriptor(\.queuePosition)])

    var queue: [Episode] { (try? context.fetch(Self.queued)) ?? [] }

    func addToQueue(_ episode: Episode) {
        episode.queuePosition = (queue.last?.queuePosition ?? 0) + 1
        save()
    }

    func toggleQueued(_ episode: Episode) {
        guard episode.queuePosition != nil else { return addToQueue(episode) }
        episode.queuePosition = nil
        save()
    }

    func toggleSaved(_ episode: Episode) {
        episode.isSaved.toggle()
        save()
    }

    func setQueue(_ episodes: [Episode]) {
        for (index, episode) in episodes.enumerated() { episode.queuePosition = index }
        save()
    }

    func allPodcasts() -> [Podcast] { (try? context.fetch(FetchDescriptor<Podcast>())) ?? [] }

    func episode(id: String) -> Episode? {
        var descriptor = FetchDescriptor<Episode>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    func episodes(in stages: [Episode.Stage]) -> [Episode] {
        let names = stages.map(\.rawValue)
        return (try? context.fetch(FetchDescriptor<Episode>(predicate: #Predicate { names.contains($0.stageName) },
                                                            sortBy: [SortDescriptor(\.published, order: .reverse)]))) ?? []
    }

    /// The feed: every podcast's episodes with favourites ranked higher.
    static func ranked(_ episodes: [Episode]) -> [Episode] {
        FeedRanking.sorted(episodes, published: \.published, isFavorite: { $0.podcast?.isFavorite ?? false })
    }

    /// Episodes, played ones too, where the title, podcast, show notes or summary has the text. Newest first.
    func search(_ text: String) async -> [Episode] {
        let ids = await Self.matches(text, in: container)
        guard !Task.isCancelled, !ids.isEmpty else { return [] }
        // Fetch once in the UI context. Never pass models across actors.
        let descriptor = FetchDescriptor<Episode>(predicate: #Predicate { ids.contains($0.id) })
        let episodes = (try? context.fetch(descriptor)) ?? []
        let byID = Dictionary(episodes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return ids.compactMap { byID[$0] }
    }

    @concurrent nonisolated private static func matches(_ text: String, in container: ModelContainer) async -> [String] {
        let context = ModelContext(container)
        var descriptor = FetchDescriptor<Episode>(predicate: #Predicate {
            $0.title.localizedStandardContains(text) || $0.notes.localizedStandardContains(text)
        }, sortBy: [SortDescriptor(\.published, order: .reverse)])
        descriptor.fetchLimit = 200
        var found = (try? context.fetch(descriptor)) ?? []
        guard !Task.isCancelled else { return [] }
        let podcasts = (try? context.fetch(FetchDescriptor<Podcast>())) ?? []
        found += podcasts.filter { $0.title.localizedStandardContains(text) }.flatMap(\.episodes)
        let summarized = FetchDescriptor<Episode>(predicate: #Predicate { $0.summaryData != nil })
        var seen = Set(found.map(\.id))
        for episode in (try? context.fetch(summarized)) ?? [] {
            guard !Task.isCancelled else { return [] }
            guard !seen.contains(episode.id), let summary = episode.summary else { continue }
            if summary.overview.localizedStandardContains(text) || summary.details?.localizedStandardContains(text) == true
                || summary.keyPoints.contains(where: { $0.text.localizedStandardContains(text) }) {
                found.append(episode)
            }
        }
        seen.removeAll(keepingCapacity: true)
        return found.filter { seen.insert($0.id).inserted }.map { (id: $0.id, published: $0.published) }
            .sorted { $0.published > $1.published }.prefix(200).map(\.id)
    }

    /// Where the text is said, by the episode's id. Reads the newest episodes first, and stops at about 200 found.
    @concurrent nonisolated func mentions(of text: String) async -> [String: Transcript.Mention] {
        var found: [String: Transcript.Mention] = [:]
        await withTaskGroup(of: (found: [String: Transcript.Mention], isLast: Bool).self) { group in
            var page = 0
            func startNext() {
                let next = page
                page += 1
                group.addTask { [container] in Self.mentions(of: text, page: next, in: container) }
            }
            for _ in 0..<4 { startNext() }
            var isDone = false
            while let result = await group.next() {
                found.merge(result.found) { first, _ in first }
                isDone = isDone || result.isLast || found.count >= 200 || Task.isCancelled
                if !isDone { startNext() }
            }
        }
        return found
    }

    /// A few episodes at a time, each page in a context of its own, so the transcripts do not stay in memory.
    nonisolated private static func mentions(of text: String, page: Int, in container: ModelContainer)
        -> (found: [String: Transcript.Mention], isLast: Bool) {
        let size = 10
        var descriptor = FetchDescriptor<Episode>(predicate: #Predicate { $0.transcriptData != nil },
                                                  sortBy: [SortDescriptor(\.published, order: .reverse), SortDescriptor(\.id)])
        descriptor.fetchLimit = size
        descriptor.fetchOffset = page * size
        return autoreleasepool {
            let episodes = (try? ModelContext(container).fetch(descriptor)) ?? []
            var found: [String: Transcript.Mention] = [:]
            for episode in episodes where !Task.isCancelled {
                if let mention = episode.transcript?.mention(of: text) { found[episode.id] = mention }
            }
            return (found, episodes.count < size)
        }
    }

    /// Search results together with the episodes that are only found by their transcript. Newest first.
    func adding(_ ids: some Collection<String>, to episodes: [Episode]) -> [Episode] {
        let missing = Array(Set(ids).subtracting(episodes.map(\.id)))
        guard !missing.isEmpty else { return episodes }
        let found = (try? context.fetch(FetchDescriptor<Episode>(predicate: #Predicate { missing.contains($0.id) }))) ?? []
        return (episodes + found).sorted { $0.published > $1.published }
    }

    /// Downloads if needed, then transcribes and summarises.
    func download(_ episode: Episode, automatic: Bool = false) {
        episode.isAutomaticDownload = automatic
        if !automatic { episode.failures = 0 }
        if episode.localFile != nil || episode.transcriptData != nil {
            episode.stage = .waiting
            save()
            Processor.shared.start(isAwake: !automatic)
        } else {
            episode.stage = .downloading
            save()
            Downloader.shared.start(id: episode.id, url: episode.audioURL, automatic: automatic)
        }
        if !automatic { Processor.shared.continueInBackground(episode) }
    }

    func removeAudio(of episode: Episode) {
        Downloader.shared.cancel(id: episode.id)
        clearAudio(of: episode)
        save()
    }

    private func clearAudio(of episode: Episode) {
        if let file = episode.localFile { try? FileManager.default.removeItem(at: file) }
        episode.fileName = nil
        // The next download can have other advertisements, and then the times do not fit.
        episode.partialTranscriptData = nil
        if episode.transcriptData == nil { episode.stage = .new }
    }

    /// Which chapters to use for an episode where the podcast has its own. Others always have Yapstract's key points.
    enum Timestamps: String, CaseIterable {
        case podcast, yapstract

        var title: String {
            switch self {
            case .yapstract: "Yapstract's"
            case .podcast: "The podcast's"
            }
        }
    }

    var timestamps = Timestamps(rawValue: UserDefaults.standard.string(forKey: "timestamps") ?? "") ?? .podcast {
        didSet {
            UserDefaults.standard.set(timestamps.rawValue, forKey: "timestamps")
            Player.shared.updateChapters()
            WatchBridge.shared.update()
        }
    }

    var cleanup = AudioFiles.Cleanup(rawValue: UserDefaults.standard.string(forKey: "cleanup") ?? "") ?? .week {
        didSet {
            UserDefaults.standard.set(cleanup.rawValue, forKey: "cleanup")
            cleanUp()
        }
    }

    /// Episodes with audio on the phone that is not needed right now, for playback or for a transcription.
    private var removable: [Episode] {
        let descriptor = FetchDescriptor<Episode>(predicate: #Predicate { $0.fileName != nil })
        return ((try? context.fetch(descriptor)) ?? []).filter {
            ![.waiting, .transcribing].contains($0.stage) && $0.id != Player.shared.episode?.id
        }
    }

    private func removeBatch(_ episodes: [Episode]) {
        guard !episodes.isEmpty else { return }
        Downloader.shared.cancel(ids: Set(episodes.map(\.id)))
        episodes.forEach { clearAudio(of: $0) }
        save()
    }

    func removeAllAudio() { removeBatch(removable) }

    /// Deletes audio by the rule the user has chosen. Saved and queued episodes keep theirs until they are played.
    func cleanUp() {
        guard cleanup != .never else { return }
        let expired = removable.filter { episode in
            if episode.isPlayed { return true }
            guard !episode.isSaved, episode.queuePosition == nil else { return false }
            return switch cleanup {
            case .never, .played: false
            case .week: episode.localFile.map(Self.isOlderThanAWeek) ?? false
            case .summarized: episode.summaryData != nil
            }
        }
        removeBatch(expired)
    }

    private static func isOlderThanAWeek(_ file: URL) -> Bool {
        guard let date = (try? file.resourceValues(forKeys: [.creationDateKey]))?.creationDate else { return false }
        return Date.now.timeIntervalSince(date) > 7 * 24 * 3600
    }

    func unsubscribe(_ podcast: Podcast) {
        let episodes = podcast.episodes
        Downloader.shared.cancel(ids: Set(episodes.map(\.id)))
        for episode in episodes {
            if Player.shared.episode?.id == episode.id { Player.shared.stop() }
            if let file = episode.localFile { try? FileManager.default.removeItem(at: file) }
        }
        if !unsubscribed.contains(podcast.feedURL) { unsubscribed.append(podcast.feedURL) }
        CloudBackup.shared.remove(podcast.feedURL)
        context.delete(podcast)
        save()
        WatchBridge.shared.updateFeeds()
    }

    func saveLocally() {
        do { try context.save() } catch { print("Saving failed: \(error)") }
    }

    func save() {
        saveLocally()
        WatchBridge.shared.update()
        CloudBackup.shared.update()
    }
}
