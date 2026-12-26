import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// What the user pasted, shared or opened: an OPML file, or any text with links in it.
public struct SubscriptionImport: Equatable, Sendable {
    public var feedURLs: [URL] = []
    /// Shows known only by their Apple Podcasts ID. Apple's lookup service gives the feed address.
    public var appleIDs: [String] = []

    public var isEmpty: Bool { feedURLs.isEmpty && appleIDs.isEmpty }

    public init(text: String) {
        if text.range(of: "<opml", options: .caseInsensitive) != nil {
            let reader = OPMLReader()
            // Shortcuts that build OPML as plain text leave "&" in links unescaped, which would stop the parser.
            let escaped = text.replacingOccurrences(of: "&(?!#?[A-Za-z0-9]+;)", with: "&amp;", options: .regularExpression)
            let parser = XMLParser(data: Data(escaped.utf8))
            parser.delegate = reader
            _ = parser.parse()
            reader.links.forEach { add($0) }
            return
        }
        let separators = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "<>\"',;"))
        for word in text.components(separatedBy: separators) where !word.isEmpty { add(word) }
    }

    private mutating func add(_ link: String) {
        var address = link.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["feed://", "pcast://", "podcast://", "itpc://"] where address.lowercased().hasPrefix(prefix) {
            address = "https://" + address.dropFirst(prefix.count)
        }
        guard let url = URL(string: address), let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme), let host = url.host?.lowercased() else { return }

        if host == "podcasts.apple.com" || host == "itunes.apple.com" {
            guard let last = url.pathComponents.last(where: { $0.hasPrefix("id") }) else { return }
            let id = String(last.dropFirst(2))
            guard !id.isEmpty, id.allSatisfy(\.isNumber), !appleIDs.contains(id) else { return }
            appleIDs.append(id)
        } else if !feedURLs.contains(url) {
            feedURLs.append(url)
        }
    }
}

/// Writes subscriptions as OPML, which podcast apps can import.
public enum OPMLExport {
    public static func text(_ shows: [(title: String, feedURL: URL)]) -> String {
        let outlines = shows.map { show in
            "    <outline type=\"rss\" text=\"\(escape(show.title))\" title=\"\(escape(show.title))\" xmlUrl=\"\(escape(show.feedURL.absoluteString))\"/>"
        }
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <opml version="2.0">
          <head><title>Yapstract podcasts</title></head>
          <body>
        \(outlines.joined(separator: "\n"))
          </body>
        </opml>

        """
    }

    private static func escape(_ text: String) -> String {
        [("&", "&amp;"), ("<", "&lt;"), (">", "&gt;"), ("\"", "&quot;"), ("\n", " ")].reduce(text) {
            $0.replacingOccurrences(of: $1.0, with: $1.1)
        }
    }
}

private final class OPMLReader: NSObject, XMLParserDelegate {
    var links: [String] = []

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String]) {
        guard name.lowercased() == "outline",
              let link = attributes.first(where: { $0.key.lowercased() == "xmlurl" })?.value else { return }
        links.append(link)
    }
}

/// Apple's public lookup service (https://itunes.apple.com/lookup).
public enum AppleLookup {
    /// `country` is a two-letter code. Without one, Apple looks in the American store, which lacks some shows.
    public static func requestURL(ids: [String], country: String? = nil) -> URL {
        var parts = URLComponents(string: "https://itunes.apple.com/lookup")!
        parts.queryItems = [URLQueryItem(name: "entity", value: "podcast"), URLQueryItem(name: "id", value: ids.joined(separator: ","))]
        if let country { parts.queryItems?.append(URLQueryItem(name: "country", value: country)) }
        return parts.url!
    }

    public struct Show: Equatable, Sendable {
        public var id: String
        public var name: String?
        /// Nil for shows only Apple Podcasts can play.
        public var feedURL: URL?
    }

    public static func shows(from data: Data) throws -> [Show] {
        struct Response: Decodable {
            struct Entry: Decodable {
                var collectionId: Int?
                var collectionName: String?
                var feedUrl: String?
            }
            var results: [Entry]
        }
        return try JSONDecoder().decode(Response.self, from: data).results.compactMap { entry in
            entry.collectionId.map { Show(id: String($0), name: entry.collectionName, feedURL: entry.feedUrl.flatMap(URL.init(string:))) }
        }
    }
}
