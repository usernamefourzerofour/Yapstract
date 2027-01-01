import Foundation

public struct TranscriptSegment: Codable, Equatable, Sendable {
    public var start: TimeInterval
    public var text: String

    public init(start: TimeInterval, text: String) {
        self.start = start
        self.text = text
    }
}

public struct Transcript: Codable, Equatable, Sendable {
    public var segments: [TranscriptSegment]

    public init(segments: [TranscriptSegment]) { self.segments = segments }

    /// Indexes of the segments where the search text starts, ignoring case and accents. It may go on in the next segment.
    public func matches(_ query: String) -> [Int] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return Array(segments.indices) }
        // One text, so that words on both sides of a pause are found, and because many small searches are slow.
        var text = ""
        var ends: [Int] = []
        for segment in segments {
            text += segment.text + " "
            ends.append(text.utf8.count)
        }
        var result: [Int] = []
        var from = text.startIndex
        var index = 0
        while from < text.endIndex, let match = text.range(of: query, options: Self.searchOptions, range: from..<text.endIndex) {
            let offset = text.utf8.distance(from: text.startIndex, to: match.lowerBound)
            while ends[index] <= offset { index += 1 }
            result.append(index)
            from = text.utf8.index(text.startIndex, offsetBy: ends[index])
        }
        return result
    }

    public static let searchOptions: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]

    /// Where a search text is said, for the list of results.
    public struct Mention: Equatable, Sendable {
        /// The first place.
        public var start: TimeInterval
        /// The words around it.
        public var excerpt: String
        /// The number of segments with the text.
        public var count: Int
    }

    public func mention(of query: String, maxCharacters: Int = 120) -> Mention? {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return nil }
        let found = matches(query)
        guard let first = found.first else { return nil }
        let text = segments[first...].prefix(2).map(\.text).joined(separator: " ")
        return Mention(start: segments[first].start, excerpt: Self.excerpt(of: text, around: query, maxCharacters: maxCharacters),
                       count: found.count)
    }

    /// Whole words around the search text, with a third of the room before it.
    static func excerpt(of text: String, around query: String, maxCharacters: Int) -> String {
        guard text.count > maxCharacters, let match = text.range(of: query, options: searchOptions) else { return text }
        let room = max(0, maxCharacters - text.distance(from: match.lowerBound, to: match.upperBound))
        var start = text.index(match.lowerBound, offsetBy: -room / 3, limitedBy: text.startIndex) ?? text.startIndex
        if start > text.startIndex {
            start = text[start..<match.lowerBound].firstIndex(of: " ").map { text.index(after: $0) } ?? match.lowerBound
        }
        var end = text.index(start, offsetBy: maxCharacters, limitedBy: text.endIndex) ?? text.endIndex
        if end < match.upperBound { end = match.upperBound }
        if end < text.endIndex { end = text[match.upperBound..<end].lastIndex(of: " ") ?? match.upperBound }
        return (start > text.startIndex ? "…" : "") + text[start..<end] + (end < text.endIndex ? "…" : "")
    }

    /// Splits the text into parts the on-device language model has room for, without cutting a segment
    /// unless the segment alone is too long.
    public func chunks(maxCharacters: Int) -> [TranscriptSegment] {
        var result: [TranscriptSegment] = []
        var used = 0
        for segment in segments {
            for piece in Self.split(segment.text, maxCharacters: maxCharacters) {
                let length = piece.count
                if !result.isEmpty, used + 1 + length <= maxCharacters {
                    used += 1 + length
                    result[result.count - 1].text += " " + piece
                } else {
                    used = length
                    result.append(TranscriptSegment(start: segment.start, text: piece))
                }
            }
        }
        return result
    }

    static func split(_ text: String, maxCharacters: Int) -> [String] {
        var pieces: [String] = []
        var rest = Substring(text.trimmingCharacters(in: .whitespacesAndNewlines))
        precondition(maxCharacters > 0)
        while let limit = rest.index(rest.startIndex, offsetBy: maxCharacters, limitedBy: rest.endIndex),
              limit != rest.endIndex {
            let cut = rest[..<limit].lastIndex(of: " ") ?? limit
            pieces.append(String(rest[..<cut]))
            rest = rest[cut...].drop { $0 == " " }
        }
        if !rest.isEmpty { pieces.append(String(rest)) }
        return pieces
    }
}

public struct KeyPoint: Codable, Equatable, Hashable, Sendable {
    public var text: String
    /// Where in the episode the point comes from, to jump there.
    public var start: TimeInterval?

    public init(text: String, start: TimeInterval?) {
        self.text = text
        self.start = start
    }
}

public struct EpisodeSummary: Codable, Equatable, Sendable {
    /// The very short text, for the lists of episodes.
    public var overview: String
    /// The long text, for the episode's own page. Nil in summaries from before build 16.
    public var details: String?
    public var keyPoints: [KeyPoint]
    /// True when the language model refused parts of the transcript.
    public var isPartial: Bool
    /// The code of the language it is written in. Nil in summaries from before this was stored, which are in English.
    public var language: String?

    /// At 220 words a minute, and never less than one.
    public var readingMinutes: Int {
        let words = ([details ?? overview] + keyPoints.map(\.text)).joined(separator: " ").split(whereSeparator: \.isWhitespace).count
        return max(1, Int((Double(words) / 220).rounded(.up)))
    }

    public init(overview: String, details: String? = nil, keyPoints: [KeyPoint], isPartial: Bool, language: String? = nil) {
        self.overview = overview
        self.details = details
        self.keyPoints = keyPoints
        self.isPartial = isPartial
        self.language = language
    }

    /// Without the marks the model wrote, in the summaries from before they were taken out as well.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(overview: PlainSummary.withoutMarks(try values.decode(String.self, forKey: .overview)),
                  details: try values.decodeIfPresent(String.self, forKey: .details).map(PlainSummary.withoutMarks),
                  keyPoints: try values.decode([KeyPoint].self, forKey: .keyPoints),
                  isPartial: try values.decode(Bool.self, forKey: .isPartial),
                  language: try values.decodeIfPresent(String.self, forKey: .language))
    }
}

/// A summary the language model wrote as plain text: the overview first, then lines such as "3: A point.".
public enum PlainSummary {
    public static func parse(_ text: String) -> (overview: String, points: [(section: Int, text: String)]) {
        var overview: [String] = []
        var points: [(section: Int, text: String)] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let line = line.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "*-•#[")))
            guard !line.isEmpty else { continue }
            let words = line.lowercased().hasPrefix("section ") ? line.dropFirst(8) : Substring(line)
            let digits = words.prefix(while: \.isNumber)
            let rest = words.dropFirst(digits.count)
            if let section = Int(digits), let mark = rest.first, "]:.)".contains(mark) {
                let point = rest.trimmingCharacters(in: CharacterSet(charactersIn: "]:.)* ")) + (rest.hasSuffix(".") ? "." : "")
                if point.count > 1 { points.append((section, point)) }
            } else if points.isEmpty {
                overview.append(line)
            }
        }
        return (overview.joined(separator: " "), points)
    }

    /// One paragraph without headings, emphasis or a line that only announces it. Nil when nothing is left.
    public static func paragraph(_ text: String) -> String? {
        var lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        lines.removeAll { $0.isEmpty || $0.hasPrefix("#") }
        if lines.count > 1, lines[0].hasSuffix(":") || lines[0].hasSuffix(":**") { lines.removeFirst() }
        let result = lines.joined(separator: " ").replacingOccurrences(of: "**", with: "")
        return result.isEmpty ? nil : result
    }

    /// Takes out a label at the start, such as "Episode Summary:", and the asterisks around words.
    public static func withoutMarks(_ text: String) -> String {
        var result = text
        // In any language when it is in bold. The first marks can be gone already.
        for label in ["^[*#\\s]*[^*:.!?\\n]{1,40}(\\*\\*\\s*:|:\\s*\\*\\*)\\s*", "^[*#\\s]*(?i:(episode )?(summary|overview))\\s*:\\s*"] {
            // Quick to rule out, because the lists read their texts while they scroll.
            guard result.prefix(50).contains(":") else { break }
            let rest = result.replacingOccurrences(of: label, with: "", options: .regularExpression)
            if !rest.isEmpty { result = rest }
        }
        guard result.contains("*") else { return result }
        return result.replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "(?<![\\w*])\\*(\\S|\\S[^*\\n]*\\S)\\*(?![\\w*])", with: "$1", options: .regularExpression)
    }

    /// In plain text the model says no in words instead of with an error.
    public static func isRefusal(_ text: String) -> Bool {
        let start = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().replacingOccurrences(of: "’", with: "'").prefix(120)
        guard !start.isEmpty else { return true }
        return ["i'm sorry", "i am sorry", "sorry, ", "i can't", "i cannot", "i'm unable", "i am unable", "as an ai", "as a language model",
                "beklager", "jeg beklager", "jeg kan ikke", "jeg kan desværre ikke", "jag kan inte", "es tut mir leid", "je suis désolé", "lo siento"]
            .contains(where: start.hasPrefix)
    }
}

public enum TimeText {
    /// Such as 1h 5m, and never less than a minute.
    public static func length(_ seconds: TimeInterval) -> String {
        Duration.seconds(max(60, seconds)).formatted(.units(allowed: [.hours, .minutes], width: .narrow))
    }

    public static func clock(_ seconds: TimeInterval) -> String {
        let total = Int(max(0, seconds.isFinite ? seconds : 0))
        let (h, m, s) = (total / 3600, total / 60 % 60, total % 60)
        let two = { (n: Int) in n < 10 ? "0\(n)" : "\(n)" }
        return h > 0 ? "\(h):\(two(m)):\(two(s))" : "\(m):\(two(s))"
    }
}
