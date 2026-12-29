import Foundation

/// Show notes as plain text, with the links that the HTML had.
public struct NoteText: Equatable, Sendable {
    public struct Link: Codable, Equatable, Sendable {
        /// Position in the text, counted in Unicode scalars.
        public var start: Int
        public var length: Int
        public var url: URL
    }

    public var text = ""
    public var links: [Link] = []

    public init() {}

    private static let pattern = "<a\\s(?:[^>]*?\\s)?href\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)')[^>]*>(.*?)</a\\s*>"
    private static let anchors = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators])

    public init(html: String) {
        // The links are marked with private-use characters while the HTML is turned into text.
        let (open, close): (Unicode.Scalar, Unicode.Scalar) = ("\u{E000}", "\u{E001}")
        var html = html
        html.unicodeScalars.removeAll { $0 == open || $0 == close }

        var urls: [URL] = []
        var marked = ""
        var rest = html.startIndex
        for match in Self.anchors?.matches(in: html, range: NSRange(html.startIndex..., in: html)) ?? [] {
            guard let whole = Range(match.range, in: html), let label = Range(match.range(at: 3), in: html),
                  let address = Range(match.range(at: 1), in: html) ?? Range(match.range(at: 2), in: html),
                  let url = URL(string: PlainText.from(html: String(html[address]))),
                  ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") else { continue }
            urls.append(url)
            marked += html[rest..<whole.lowerBound] + "\(open)" + html[label] + "\(close)"
            rest = whole.upperBound
        }
        marked += html[rest...]

        var result = String.UnicodeScalarView()
        var (count, start, index) = (0, 0, 0)
        for scalar in PlainText.from(html: marked).unicodeScalars {
            if scalar == open {
                start = count
            } else if scalar == close {
                if count > start, index < urls.count { links.append(Link(start: start, length: count - start, url: urls[index])) }
                index += 1
            } else {
                result.append(scalar)
                count += 1
            }
        }
        text = String(result)
    }
}
