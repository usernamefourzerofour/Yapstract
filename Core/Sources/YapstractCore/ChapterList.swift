import Foundation

/// The podcast's chapters and the key points of the summary as one list, in the order of the episode.
public struct ChapterList: Equatable, Sendable {
    public struct Entry: Equatable, Hashable, Sendable {
        public var start: TimeInterval?
        public var text: String
        /// False for the key points, which Yapstract has written.
        public var isFromPodcast: Bool

        public init(start: TimeInterval?, text: String, isFromPodcast: Bool) {
            self.start = start
            self.text = text
            self.isFromPodcast = isFromPodcast
        }
    }

    public var entries: [Entry]

    /// Points without a time come last. At the same time, the podcast's chapter comes first.
    public init(chapters: [Chapter], points: [KeyPoint]) {
        let all = chapters.map { Entry(start: $0.start, text: $0.title, isFromPodcast: true) }
            + points.map { Entry(start: $0.start, text: $0.text, isFromPodcast: false) }
        entries = all.enumerated()
            .sorted { ($0.element.start ?? .infinity, $0.offset) < ($1.element.start ?? .infinity, $1.offset) }
            .map(\.element)
    }
}
