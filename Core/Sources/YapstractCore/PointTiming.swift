import Foundation

/// Finds where in a transcript a point of the summary is talked about. The model only tells which part of several
/// minutes a point comes from, so the exact place is found by the words the two have in common.
public struct PointTiming: Sendable {
    private let starts: [TimeInterval]
    private let words: [Set<String>]
    private let weights: [String: Double]
    private let opening: TimeInterval

    public init(_ transcript: Transcript) {
        starts = transcript.segments.map(\.start)
        words = transcript.segments.map { Self.words(in: $0.text) }
        var counts: [String: Int] = [:]
        for word in words.joined() { counts[word, default: 0] += 1 }
        // A word that is said all the time says little about the place.
        let total = Double(words.count)
        weights = counts.mapValues { log((total + 1) / Double($0)) }
        opening = (starts.first ?? 0) + 90
    }

    /// `part` is the stretch of the episode the point comes from. Nil when too few words are the same.
    public func time(of point: String, in part: Range<TimeInterval>) -> TimeInterval? {
        let wanted = Self.words(in: point)
        let places = starts.indices.filter { part.contains(starts[$0]) }
        let scores = places.map { index in
            let matches = wanted.intersection(words[index])
            return (count: matches.count, score: matches.reduce(0.0) { $0 + weights[$1, default: 0] })
        }
        var best: (time: TimeInterval, score: Double)?
        for (offset, index) in places.enumerated() where scores[offset].count >= 2 {
            var score = scores[offset].score + (offset + 1 < scores.count ? scores[offset + 1].score / 2 : 0)
            // Many podcasts open by naming everything that comes later.
            if starts[index] < opening { score /= 2 }
            if score > best?.score ?? 0 { best = (starts[index], score) }
        }
        return best?.time
    }

    /// Only the beginning of each word, so that other endings still match. Short words are left out, numbers are not.
    private static func words(in text: String) -> Set<String> {
        Set(text.lowercased().split { !$0.isLetter && !$0.isNumber }
            .filter { $0.count >= 4 || $0.allSatisfy(\.isNumber) }.map { String($0.prefix(5)) })
    }
}

extension EpisodeSummary {
    /// Moves points that are timed at the start of a part to the place in the part where they are talked about.
    /// Points without a clear place keep their time.
    public func timed(by transcript: Transcript, partStarts: [TimeInterval]) -> EpisodeSummary {
        guard keyPoints.contains(where: { $0.start.map(partStarts.contains) == true }) else { return self }
        let timing = PointTiming(transcript)
        var result = self
        for (index, point) in keyPoints.enumerated() {
            guard let start = point.start, partStarts.contains(start) else { continue }
            let end = partStarts.filter { $0 > start }.min() ?? .infinity
            result.keyPoints[index].start = timing.time(of: point.text, in: start..<end) ?? start
        }
        return result
    }
}
