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

        public init(id: String, title: String, podcast: String, status: String, overview: String?, keyPoints: [KeyPoint],
                    audioURL: URL? = nil, position: TimeInterval? = nil) {
            self.id = id
            self.title = title
            self.podcast = podcast
            self.status = status
            self.overview = overview
            self.keyPoints = keyPoints
            self.audioURL = audioURL
            self.position = position
        }
    }

    public var items: [Item]
    public var nowPlaying: Item?
    public var isPlaying: Bool
    /// The speed chosen on the iPhone.
    public var rate: Float?
    /// What plays next, in order. Optional for the same reason as `audioURL`.
    public var queue: [Item]?

    public init(items: [Item] = [], nowPlaying: Item? = nil, isPlaying: Bool = false, rate: Float? = nil,
                queue: [Item]? = nil) {
        self.items = items
        self.nowPlaying = nowPlaying
        self.isPlaying = isPlaying
        self.rate = rate
        self.queue = queue
    }

    /// Shows a change made on the watch at once, before the iPhone has answered.
    public mutating func apply(_ command: WatchCommand) {
        var queue = queue ?? []
        switch command {
        case .queue(let id):
            guard !queue.contains(where: { $0.id == id }),
                  let item = (items + [nowPlaying].compactMap { $0 }).first(where: { $0.id == id }) else { return }
            queue.append(item)
        case .unqueue(let id): queue.removeAll { $0.id == id }
        case .finished(let id):
            queue.removeAll { $0.id == id }
            items.removeAll { $0.id == id }
        default: return
        }
        self.queue = queue
    }

    /// WatchConnectivity refuses a context over about 64 KB, so the last items are dropped until it fits.
    public func encoded(maxBytes: Int = 50_000) throws -> Data {
        var state = self
        while true {
            let data = try JSONEncoder().encode(state)
            if data.count <= maxBytes || state.items.isEmpty { return data }
            state.items.removeLast()
        }
    }
}

public enum WatchCommand: Codable, Equatable, Sendable {
    case play(id: String, at: TimeInterval?)
    case togglePlayback
    case skip(TimeInterval)
    case pause
    /// What was heard on the watch itself.
    case progress(id: String, position: TimeInterval)
    case finished(id: String)
    case queue(id: String)
    case unqueue(id: String)
}
