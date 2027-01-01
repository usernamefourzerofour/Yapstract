import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

public struct ParsedEpisode: Equatable, Sendable {
    public var guid = ""
    public var title = ""
    public var published: Date?
    public var duration: TimeInterval?
    public var notes = ""
    public var noteLinks: [NoteText.Link] = []
    public var audioURL: URL?
    /// Chapters written in the feed itself (Podlove Simple Chapters).
    public var chapters: [Chapter] = []
    /// A JSON file with chapters (Podcasting 2.0).
    public var chaptersURL: URL?

    /// The same on the iPhone and the watch, so the two agree on which episode it is.
    public func id(in feed: URL) -> String { feed.absoluteString + "|" + guid }
}

public struct ParsedFeed: Equatable, Sendable {
    public var title = ""
    public var author = ""
    public var artworkURL: URL?
    public var language: String?
    public var episodes: [ParsedEpisode] = []
}

public enum FeedError: LocalizedError, Equatable {
    case notAFeed

    public var errorDescription: String? { "This address is not a podcast feed." }
}

/// Reads RSS 2.0 with the iTunes podcast tags. Items without audio are left out.
public final class FeedParser: NSObject, XMLParserDelegate {
    private var feed = ParsedFeed()
    private var item: ParsedEpisode?
    private var text = ""
    private var path: [String] = []
    private var sawChannel = false
    private var limit = Int.max

    /// Feeds have their newest episodes first. `limit` stops there, as a whole feed takes the watch a long time.
    public static func parse(_ data: Data, limit: Int = .max) throws -> ParsedFeed {
        let reader = FeedParser()
        reader.limit = limit
        let parser = XMLParser(data: data)
        parser.delegate = reader
        let complete = parser.parse()
        // Real feeds are sometimes broken near the end: keep what was read before the error.
        guard reader.sawChannel, complete || !reader.feed.episodes.isEmpty else { throw FeedError.notAFeed }
        return reader.feed
    }

    public func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                       qualifiedName: String?, attributes: [String: String]) {
        path.append(name)
        text = ""
        switch name {
        case "channel":
            sawChannel = true
        case "item":
            item = ParsedEpisode()
        case "enclosure":
            let type = attributes["type"] ?? ""
            if item?.audioURL == nil, type.isEmpty || type.hasPrefix("audio"), let url = attributes["url"] {
                item?.audioURL = Self.url(url)
            }
        case "podcast:chapters":
            item?.chaptersURL = attributes["url"].flatMap(Self.url)
        case "psc:chapter":
            // "00:01:02.500"; the fraction is optional.
            if let title = attributes["title"], let start = attributes["start"].flatMap(Self.seconds) {
                item?.chapters.append(Chapter(start: start, title: title))
            }
        case "itunes:image" where item == nil:
            if let href = attributes["href"] { feed.artworkURL = Self.url(href) }
        default:
            break
        }
    }

    public func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    public func parser(_ parser: XMLParser, foundCDATA block: Data) {
        text += String(decoding: block, as: UTF8.self)
    }

    public func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        text = ""
        path.removeLast()
        let parent = path.last

        if name == "item" {
            if var done = item, let audio = done.audioURL {
                done.chapters = Chapter.cleaned(done.chapters)
                if done.guid.isEmpty { done.guid = audio.absoluteString }
                feed.episodes.append(done)
            }
            item = nil
            // Some feeds have the oldest first, and are read to the end.
            if feed.episodes.count >= limit, let first = feed.episodes.first?.published, let last = feed.episodes.last?.published, first >= last {
                parser.abortParsing()
            }
        } else if item != nil, parent == "item" {
            switch name {
            case "guid": item?.guid = value
            case "title": item?.title = PlainText.from(html: value)
            case "pubDate": item?.published = date(value)
            case "itunes:duration": item?.duration = Self.duration(value)
            case "description", "content:encoded", "itunes:summary":
                // The longest text wins; of two equal ones, the one with links.
                let new = NoteText(html: value)
                let (old, oldLinks) = (item?.notes.count ?? 0, item?.noteLinks.count ?? 0)
                if new.text.count > old || (new.text.count == old && new.links.count > oldLinks) {
                    item?.notes = new.text
                    item?.noteLinks = new.links
                }
            default: break
            }
        } else if parent == "channel" {
            switch name {
            case "title": feed.title = PlainText.from(html: value)
            case "itunes:author": feed.author = PlainText.from(html: value)
            case "language": feed.language = value.isEmpty ? nil : value
            default: break
            }
        } else if name == "url", parent == "image", item == nil, feed.artworkURL == nil {
            feed.artworkURL = Self.url(value)
        }
    }

    private static func url(_ string: String) -> URL? {
        URL(string: string.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    // Each concurrent parser owns its formatters. ICU only has to set them up once per feed.
    private lazy var dates: [DateFormatter] = ["EEE, d MMM yyyy HH:mm:ss Z", "EEE, d MMM yyyy HH:mm:ss zzz", "d MMM yyyy HH:mm:ss Z",
                       "EEE, d MMM yyyy HH:mm Z", "yyyy-MM-dd'T'HH:mm:ssZZZZZ"].map { format in
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = format
        return formatter
    }

    private func date(_ string: String) -> Date? {
        for formatter in dates {
            if let date = formatter.date(from: string) { return date }
        }
        return nil
    }

    /// "3723", "62:03" and "1:02:03" all occur in the wild.
    static func duration(_ string: String) -> TimeInterval? { seconds(string).flatMap { $0 > 0 ? $0 : nil } }

    private static func seconds(_ string: String) -> TimeInterval? {
        let parts = string.split(separator: ":", omittingEmptySubsequences: false).map { Double($0) }
        guard (1...3).contains(parts.count), !parts.contains(nil) else { return nil }
        return parts.compactMap { $0 }.reduce(0) { $0 * 60 + $1 }
    }
}

public enum PlainText {
    public static func from(html: String) -> String {
        // Most titles and many descriptions are already plain single-line text.
        if !html.utf8.contains(where: { $0 == 60 || $0 == 38 || $0 == 10 }) {
            return html.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var result = html.replacingOccurrences(of: "(?i)<br\\s*/?>|</p>|</li>|</div>", with: "\n", options: .regularExpression)
        result = result.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        result = decodeCharacters(in: result)
        // The space between two paragraphs in the HTML would else start the next line.
        result = result.replacingOccurrences(of: "\n[ \t]+", with: "\n", options: .regularExpression)
        result = result.replacingOccurrences(of: "\n\\s*\n+", with: "\n\n", options: .regularExpression)
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let codes = try? NSRegularExpression(pattern: "&(?:#[xX]([0-9a-fA-F]{1,6})|#(\\d{1,7})|([A-Za-z][A-Za-z0-9]{1,7}));")

    /// Characters written as names or numbers: "&oslash;", "&#8217;" and "&#x2019;". Each is read once, so "&amp;lt;" is "&lt;".
    private static func decodeCharacters(in text: String) -> String {
        guard text.utf8.contains(38), let codes else { return text }
        var result = ""
        var rest = text.startIndex
        for match in codes.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            func part(_ index: Int) -> Substring? { Range(match.range(at: index), in: text).map { text[$0] } }
            let scalar = part(1).flatMap { UInt32($0, radix: 16) }.flatMap(Unicode.Scalar.init)
                ?? part(2).flatMap { UInt32($0) }.flatMap(Unicode.Scalar.init)
                ?? part(3).flatMap { HTMLEntities.characters[$0] }
            guard let scalar, let whole = Range(match.range, in: text) else { continue }
            result += text[rest..<whole.lowerBound]
            result.unicodeScalars.append(scalar == "\u{A0}" ? " " : scalar)
            rest = whole.upperBound
        }
        return result + text[rest...]
    }
}
