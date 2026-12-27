import Foundation

/// The chapters to show for an episode: the podcast's own, or the key points of the summary.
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

    /// The entries one can jump to.
    public var stops: [Stop] { entries.compactMap { entry in entry.start.map { Stop(start: $0, title: entry.text, isFromPodcast: entry.isFromPodcast) } } }

    public struct Stop: Equatable, Hashable, Sendable {
        public var start: TimeInterval
        public var title: String
        public var isFromPodcast: Bool
    }

    /// When only one of the two exists, that is the one. Points without a time come last.
    public init(chapters: [Chapter], points: [KeyPoint], prefersPodcast: Bool) {
        if !chapters.isEmpty, prefersPodcast || points.isEmpty {
            entries = chapters.map { Entry(start: $0.start, text: $0.title, isFromPodcast: true) }
        } else {
            entries = points.enumerated()
                .sorted { ($0.element.start ?? .infinity, $0.offset) < ($1.element.start ?? .infinity, $1.offset) }
                .map { Entry(start: $0.element.start, text: $0.element.text, isFromPodcast: false) }
        }
    }
}
