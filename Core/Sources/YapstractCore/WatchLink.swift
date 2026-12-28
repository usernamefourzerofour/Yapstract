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

        public init(id: String, title: String, podcast: String, status: String, overview: String?, keyPoints: [KeyPoint],
                    audioURL: URL? = nil, position: TimeInterval? = nil, artworkURL: URL? = nil, published: Date? = nil,
                    duration: TimeInterval? = nil, isFavorite: Bool? = nil, longText: String? = nil) {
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
        let found = (items + [nowPlaying].compactMap { $0 } + (saved ?? []) + (queue ?? [])).filter { $0.id == id }
        return found.first { $0.longText != nil } ?? found.first { $0.overview != nil } ?? found.first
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

    /// WatchConnectivity refuses a context over about 64 KB, so first the long texts and then the last episodes are dropped until it fits.
    public func encoded(maxBytes: Int = 50_000) throws -> Data {
        var state = self
        while true {
            let data = try JSONEncoder().encode(state)
            if data.count <= maxBytes { return data }
            if let last = state.items.lastIndex(where: { $0.longText != nil }) {
                state.items[last].longText = nil
                continue
            }
            if let last = state.saved?.lastIndex(where: { $0.longText != nil }) {
                state.saved?[last].longText = nil
                continue
            }
            if let last = state.queue?.lastIndex(where: { $0.longText != nil }) {
                state.queue?[last].longText = nil
                continue
            }
            // The feed can spare the most, but a long queue must not empty it.
            if state.items.count > 10 {
                state.items.removeLast()
            } else if state.saved?.isEmpty == false {
                state.saved?.removeLast()
            } else if state.queue?.isEmpty == false {
                state.queue?.removeLast()
            } else if !state.items.isEmpty {
                state.items.removeLast()
            } else {
                return data
            }
        }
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
}
