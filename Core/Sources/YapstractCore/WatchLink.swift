import Foundation

/// What the iPhone sends to the watch.
public struct WatchState: Codable, Equatable, Sendable {
    public struct Item: Codable, Equatable, Hashable, Identifiable, Sendable {
        public var id: String
        public var title: String
        public var podcast: String
        public var status: String
        public var overview: String?
        public var keyPoints: [KeyPoint]
        /// For playback on the watch. Optional, so a state saved by an older version can still be read.
        public var audioURL: URL?
        public var position: TimeInterval?
        public var artworkURL: URL?
        public var published: Date?
        public var duration: TimeInterval?
        public var isFavorite: Bool?
        /// The long text of the summary. Left out where there is no room for it.
        public var longText: String?
        /// Has no summary, and the iPhone would start on one if the watch asks for it.
        public var canSummarize: Bool?

        public init(id: String, title: String, podcast: String, status: String, overview: String?, keyPoints: [KeyPoint],
                    audioURL: URL? = nil, position: TimeInterval? = nil, artworkURL: URL? = nil, published: Date? = nil,
                    duration: TimeInterval? = nil, isFavorite: Bool? = nil, longText: String? = nil,
                    canSummarize: Bool? = nil) {
            self.id = id
            self.title = title
            self.podcast = podcast
            self.status = status
            self.overview = overview
            self.keyPoints = keyPoints
            self.audioURL = audioURL
            self.position = position
            self.artworkURL = artworkURL
            self.published = published
            self.duration = duration
            self.isFavorite = isFavorite
            self.longText = longText
            self.canSummarize = canSummarize
        }
    }

    public var items: [Item]
    public var nowPlaying: Item?
    public var isPlaying: Bool
    /// The speed chosen on the iPhone.
    public var rate: Float?
    /// What plays next, in order. Optional for the same reason as `audioURL`.
    public var queue: [Item]?
    /// The episodes saved for later.
    public var saved: [Item]?
    /// How many are saved on the iPhone, as `saved` only has the newest.
    public var savedCount: Int?
    /// Whether the iPhone app is in light mode, as the watch has no such setting.
    public var isLight: Bool?

    public init(items: [Item] = [], nowPlaying: Item? = nil, isPlaying: Bool = false, rate: Float? = nil,
                queue: [Item]? = nil, saved: [Item]? = nil, savedCount: Int? = nil, isLight: Bool? = nil) {
        self.items = items
        self.nowPlaying = nowPlaying
        self.isPlaying = isPlaying
        self.rate = rate
        self.queue = queue
        self.saved = saved
        self.savedCount = savedCount
        self.isLight = isLight
    }

    /// The episode as it was last sent, with its summary if any of the lists has it.
    public func item(_ id: String) -> Item? {
        var first: Item?
        var overview: Item?
        func consider(_ candidate: Item) -> Bool {
            guard candidate.id == id else { return false }
            if first == nil { first = candidate }
            if overview == nil, candidate.overview != nil { overview = candidate }
            return candidate.longText != nil
        }
        for item in items where consider(item) { return item }
        if let nowPlaying, consider(nowPlaying) { return nowPlaying }
        for item in saved ?? [] where consider(item) { return item }
        for item in queue ?? [] where consider(item) { return item }
        return overview ?? first
    }

    /// The episodes here that are from this podcast, newest first.
    public func episodes(of podcast: String) -> [Item] {
        var seen = Set<String>()
        return (items + [nowPlaying].compactMap { $0 } + (saved ?? []) + (queue ?? []))
            .filter { $0.podcast == podcast && seen.insert($0.id).inserted }
            .sorted { ($0.published ?? .distantPast) > ($1.published ?? .distantPast) }
    }

    /// Shows a change made on the watch at once, before the iPhone has answered. `new` is the episode, in case none of the lists has it.
    public mutating func apply(_ command: WatchCommand, to new: Item? = nil) {
        var queue = queue ?? []
        var saved = saved ?? []
        switch command {
        case .queue(let id):
            guard !queue.contains(where: { $0.id == id }), let item = item(id) ?? new else { return }
            queue.append(item)
        case .unqueue(let id): queue.removeAll { $0.id == id }
        case .save(let id):
            guard !saved.contains(where: { $0.id == id }), let item = item(id) ?? new else { return }
            saved.insert(item, at: 0)
        case .unsave(let id): saved.removeAll { $0.id == id }
        case .favourite(let id), .unfavourite(let id):
            guard let podcast = (item(id) ?? new)?.podcast else { return }
            setFavourite(command == .favourite(id: id), podcast)
            return
        case .finished(let id):
            saved.removeAll { $0.id == id }
            queue.removeAll { $0.id == id }
            items.removeAll { $0.id == id }
        default: return
        }
        self.queue = queue
        savedCount = savedCount.map { $0 + saved.count - (self.saved?.count ?? 0) }
        self.saved = saved
    }

    private mutating func setFavourite(_ isFavourite: Bool, _ podcast: String) {
        func changed(_ item: Item) -> Item {
            var item = item
            if item.podcast == podcast { item.isFavorite = isFavourite }
            return item
        }
        items = items.map(changed)
        nowPlaying = nowPlaying.map(changed)
        queue = queue?.map(changed)
        saved = saved?.map(changed)
    }

    /// WatchConnectivity refuses a context over about 64 KB, so first the long texts and then the last episodes are dropped until it fits.
    public func encoded(maxBytes: Int = 50_000) throws -> Data {
        let encoder = JSONEncoder()
        let full = try encoder.encode(self)
        guard full.count > maxBytes else { return full }

        // Every omission strictly reduces the byte count. Find the first fitting
        // prefix of omissions without encoding the whole context after every edit.
        let feedTexts = items.indices.reversed().filter { items[$0].longText != nil }
        let savedTexts = (saved ?? []).indices.reversed().filter { saved?[$0].longText != nil }
        let queueTexts = (queue ?? []).indices.reversed().filter { queue?[$0].longText != nil }
        let texts = feedTexts.count + savedTexts.count + queueTexts.count
        var low = 1
        var high = texts + items.count + (saved?.count ?? 0) + (queue?.count ?? 0)
        var best: Data?
        while low <= high {
            let mid = low + (high - low) / 2
            var state = self
            var left = mid
            for index in feedTexts.prefix(left) { state.items[index].longText = nil }
            left -= min(left, feedTexts.count)
            for index in savedTexts.prefix(left) { state.saved?[index].longText = nil }
            left -= min(left, savedTexts.count)
            for index in queueTexts.prefix(left) { state.queue?[index].longText = nil }
            left -= min(left, queueTexts.count)
            // Keep ten feed items until the saved list and queue have been exhausted.
            let extra = min(left, max(0, items.count - 10))
            state.items.removeLast(extra)
            left -= extra
            let savedDrop = min(left, saved?.count ?? 0)
            state.saved?.removeLast(savedDrop)
            left -= savedDrop
            let queuedDrop = min(left, queue?.count ?? 0)
            state.queue?.removeLast(queuedDrop)
            state.items.removeLast(left - queuedDrop)

            let data = try encoder.encode(state)
            if data.count <= maxBytes {
                best = data
                high = mid - 1
            } else {
                low = mid + 1
            }
        }
        // Even the playing episode alone can exceed the limit.
        if let best { return best }
        var minimal = self
        minimal.items.removeAll()
        minimal.saved?.removeAll()
        minimal.queue?.removeAll()
        return try encoder.encode(minimal)
    }
}

public enum WatchCommand: Codable, Equatable, Sendable {
    /// Stops the iPhone when the watch starts to play.
    case pause
    /// What was heard on the watch itself.
    case progress(id: String, position: TimeInterval)
    case finished(id: String)
    case queue(id: String)
    case unqueue(id: String)
    case save(id: String)
    case unsave(id: String)
    /// The podcast that the episode is from.
    case favourite(id: String)
    case unfavourite(id: String)
    /// Make the summary now, whatever the settings say about power and Wi-Fi.
    case summarize(id: String)

    /// The episode it is about, if any.
    public var episode: String? {
        switch self {
        case .pause: nil
        case .progress(let id, _), .finished(let id), .queue(let id), .unqueue(let id), .save(let id), .unsave(let id),
             .favourite(let id), .unfavourite(let id), .summarize(let id): id
        }
    }
}

/// What the watch asks for when an episode is opened, as there is no room for it in `WatchState`.
public struct EpisodeExtras: Codable, Equatable, Sendable {
    public var notes: String
    /// The episode's one list of chapters: the podcast's own, or else the key points. See `ChapterList`.
    public var chapters: [Chapter]
    public var isFromPodcast: Bool

    public init(notes: String, chapters: ChapterList) {
        self.notes = notes
        self.chapters = chapters.stops.map { Chapter(start: $0.start, title: $0.title) }
        isFromPodcast = chapters.stops.first?.isFromPodcast ?? false
    }

    /// WatchConnectivity refuses a message over about 64 KB, so very long notes are cut.
    public func encoded(maxBytes: Int = 50_000) throws -> Data {
        var extras = self
        var length = notes.count
        while true {
            let data = try JSONEncoder().encode(extras)
            if data.count <= maxBytes { return data }
            if length > 0 {
                length = length * 3 / 4
                extras.notes = length > 0 ? notes.prefix(length) + "…" : ""
            } else if !extras.chapters.isEmpty {
                extras.chapters.removeLast()
            } else {
                return data
            }
        }
    }

    /// What to list for an episode: these chapters, or the key points when the podcast has none or the iPhone has not answered.
    public static func entries(_ extras: EpisodeExtras?, points: [KeyPoint]) -> [ChapterList.Entry] {
        if let extras, extras.isFromPodcast || points.isEmpty {
            return extras.chapters.map { .init(start: $0.start, text: $0.title, isFromPodcast: extras.isFromPodcast) }
        }
        return ChapterList(chapters: [], points: points, prefersPodcast: false).entries
    }
}
