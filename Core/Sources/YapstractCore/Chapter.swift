import Foundation

/// A chapter the podcast itself has published.
public struct Chapter: Codable, Equatable, Hashable, Sendable {
    public var start: TimeInterval
    public var title: String

    public init(start: TimeInterval, title: String) {
        self.start = start
        self.title = title
    }

    /// Reads the JSON file that a `<podcast:chapters>` tag links to.
    /// See https://github.com/Podcastindex-org/podcast-namespace/blob/main/chapters/jsonChapters.md
    public static func fromJSON(_ data: Data) throws -> [Chapter] {
        struct File: Decodable {
            struct Entry: Decodable {
                var startTime: TimeInterval
                var title: String?
                /// False for entries that only change the artwork.
                var toc: Bool?
            }
            var chapters: [Entry]
        }
        return cleaned(try JSONDecoder().decode(File.self, from: data).chapters.compactMap { entry in
            entry.toc == false ? nil : entry.title.map { Chapter(start: entry.startTime, title: $0) }
        })
    }

    /// Finds a list of times in the show notes, one per line, such as "1:02:03 Linux news".
    public static func fromNotes(_ notes: String) -> [Chapter] {
        let time = "(?:(\\d{1,2}):)?(\\d{1,3}):(\\d{2})"
        guard let line = try? NSRegularExpression(pattern: "^[\\s\\-–—•*>\\[(]*\(time)(?![:\\d])[\\])]?[\\s\\-–—:|.]*(\\S.*)$",
                                                  options: .anchorsMatchLines) else { return [] }
        let chapters = line.matches(in: notes, range: NSRange(notes.startIndex..., in: notes)).map { match in
            let part = { (index: Int) in Range(match.range(at: index), in: notes).map { String(notes[$0]) } }
            let seconds = [part(1), part(2), part(3)].reduce(0.0) { $0 * 60 + (Double($1 ?? "0") ?? 0) }
            return Chapter(start: seconds, title: part(4) ?? "")
        }
        // Times that do not rise are something else, such as opening hours or links to other episodes.
        guard chapters.count > 1, zip(chapters, chapters.dropFirst()).allSatisfy({ $0.start < $1.start }) else { return [] }
        return cleaned(chapters)
    }

    /// In order, and without empty titles.
    public static func cleaned(_ chapters: [Chapter]) -> [Chapter] {
        chapters.map { Chapter(start: max(0, $0.start), title: $0.title.trimmingCharacters(in: .whitespacesAndNewlines)) }
            .filter { !$0.title.isEmpty && $0.start.isFinite }
            .sorted { $0.start < $1.start }
    }
}
