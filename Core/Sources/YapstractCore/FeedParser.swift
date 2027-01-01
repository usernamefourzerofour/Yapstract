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
        lazy var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        defer { text = "" }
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
            case "title": item?.title = NoteText(html: text).text
            case "pubDate": item?.published = date(value)
            case "itunes:duration": item?.duration = Self.duration(value)
            case "description", "content:encoded", "itunes:summary":
                // The longest text wins; of two equal ones, the one with links.
                let new = NoteText(html: text)
                let (old, oldLinks) = (item?.notes.utf8.count ?? 0, item?.noteLinks.count ?? 0)
                if (new.text.utf8.count, new.links.count) > (old, oldLinks) {
                    item?.notes = new.text
                    item?.noteLinks = new.links
                }
            default: break
            }
        } else if parent == "channel" {
            switch name {
            case "title": feed.title = NoteText(html: text).text
            case "itunes:author": feed.author = NoteText(html: text).text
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
        // Nearly all feeds have this form. The formatters are slow, and the quick way only knows GMT.
        if let space = string.lastIndex(of: " "), let offset = string.hasSuffix("GMT") ? 0 : Int(string[space...].dropFirst()),
           let date = try? Date(string[..<space] + " GMT", strategy: .http) {
            return date - TimeInterval((offset / 100 * 60 + offset % 100) * 60)
        }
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
