import Foundation

/// How long the text on an episode's own page is. It follows the length of the episode: one paragraph for each
/// quarter of an hour.
public enum SummaryLength {
    public static let wordsPerParagraph = 60

    /// 30 minutes gives 2, an hour 4. At most 16, for an episode of 4 hours or more.
    public static func paragraphs(for duration: TimeInterval) -> Int {
        guard duration.isFinite else { return 1 }
        return Int(min(max((duration / 900).rounded(), 1), 16))
    }

    /// Shares the notes out on the paragraphs, in order and as evenly as possible. Never more groups than sections.
    public static func groups(of sections: [TranscriptSegment], paragraphs: Int) -> [[TranscriptSegment]] {
        let count = min(max(paragraphs, 1), sections.count)
        return (0..<count).map { Array(sections[($0 * sections.count / count)..<(($0 + 1) * sections.count / count)]) }
    }
}
