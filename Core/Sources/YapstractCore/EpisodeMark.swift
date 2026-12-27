import Foundation

/// What the user has done with an episode, short enough for the copy in iCloud.
public struct EpisodeMark: Codable, Equatable, Sendable {
    /// Identifies the episode within its podcast.
    public var id: String
    public var isPlayed: Bool
    public var isHidden: Bool
    public var isSaved: Bool
    public var position: Int
    public var queuePosition: Int?

    public init(id: String, isPlayed: Bool = false, isHidden: Bool = false, isSaved: Bool = false, position: Int = 0, queuePosition: Int? = nil) {
        self.id = id
        self.isPlayed = isPlayed
        self.isHidden = isHidden
        self.isSaved = isSaved
        self.position = position
        self.queuePosition = queuePosition
    }

    private enum CodingKeys: String, CodingKey {
        case id = "i", flags = "f", position = "p", queuePosition = "q"
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let flags = try values.decodeIfPresent(Int.self, forKey: .flags) ?? 0
        self.init(id: try values.decode(String.self, forKey: .id), isPlayed: flags & 1 != 0, isHidden: flags & 2 != 0, isSaved: flags & 4 != 0,
                  position: try values.decodeIfPresent(Int.self, forKey: .position) ?? 0,
                  queuePosition: try values.decodeIfPresent(Int.self, forKey: .queuePosition))
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(id, forKey: .id)
        let flags = (isPlayed ? 1 : 0) + (isHidden ? 2 : 0) + (isSaved ? 4 : 0)
        if flags != 0 { try values.encode(flags, forKey: .flags) }
        if position > 0 { try values.encode(position, forKey: .position) }
        try values.encodeIfPresent(queuePosition, forKey: .queuePosition)
    }

    /// iCloud gives the app 1 MB for all podcasts together. Saved, queued and started episodes go before those
    /// that are only played or hidden. Give the marks with the newest episode first.
    public static func mostImportant(_ marks: [EpisodeMark], limit: Int = 100) -> [EpisodeMark] {
        let matters = { (mark: EpisodeMark) in mark.isSaved || mark.queuePosition != nil || mark.position > 0 }
        return Array((marks.filter(matters) + marks.filter { !matters($0) }).prefix(limit))
    }
}
