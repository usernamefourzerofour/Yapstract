import Foundation

/// Show notes as plain text, with the links that the HTML had.
public struct NoteText: Equatable, Sendable {
    public struct Link: Codable, Equatable, Sendable {
        /// Position in the text, counted in Unicode scalars.
        public var start: Int
        public var length: Int
        public var url: URL
    }

    public private(set) var text = ""
    public private(set) var links: [Link] = []

    /// Reads the HTML once from start to end, and in arrays, as a feed can have thousands of episodes.
    public init(html: String) {
        var result: [UInt8] = []
        /// Scalars so far, and how much of the result they are. `word` is after the last one that is not white space,
        /// `line` after a line break that only white space has followed.
        var end = (count: 0, bytes: 0)
        var word = end
        var line: (count: Int, bytes: Int)?
        var link: (start: Int, url: URL?)?

        func add(_ scalar: Unicode.Scalar) {
            let isSpace = scalar.isSpace
            if scalar == "\n", let line {
                // At most one empty line.
                result.removeSubrange(line.bytes...)
                end = line
                if let start = link?.start, start > end.count { link?.start = end.count }
            } else if isSpace, end.count == 0 || (line != nil && (scalar == " " || scalar == "\t")) {
                return
            }
            if scalar.isASCII { result.append(UInt8(scalar.value)) } else { result.append(contentsOf: scalar.utf8) }
            end = (end.count + 1, result.count)
            if !isSpace { (word, line) = (end, nil) } else if scalar == "\n", line == nil { line = end }
        }

        var rest = Array(html.unicodeScalars)[...]
        while let scalar = rest.popFirst() {
            // Not for "I <3 you".
            if scalar == "<", let next = rest.first, next.properties.isAlphabetic || next == "/" || next == "!", let close = rest.firstIndex(of: ">") {
                let tag = rest[..<close]
                rest = rest[(close + 1)...]
                switch String(tag.prefix { !$0.isSpace }).lowercased() {
                case "br", "br/", "/p", "/li", "/div": add("\n")
                case "a" where link == nil: link = (end.count, Self.address(in: tag))
                case "/a":
                    if let link, let url = link.url, word.count > link.start { links.append(Link(start: link.start, length: word.count - link.start, url: url)) }
                    link = nil
                default: break
                }
            } else if scalar == "&", let close = rest.prefix(9).firstIndex(of: ";"), let character = HTMLEntities.scalar(String(rest[..<close])) {
                rest = rest[(close + 1)...]
                add(character == "\u{A0}" ? " " : character)
            } else {
                add(scalar)
            }
        }
        text = String(decoding: result[..<word.bytes], as: UTF8.self)
    }

    private static func address(in tag: ArraySlice<Unicode.Scalar>) -> URL? {
        var rest = tag
        while let quote = rest.firstIndex(where: { $0 == "\"" || $0 == "'" }) {
            let name = String(rest[..<quote].filter { !$0.isSpace }).lowercased()
            let value = rest[(quote + 1)...].prefix { $0 != rest[quote] }
            if name.hasSuffix("href="), !name.hasSuffix("-href=") {
                let url = URL(string: NoteText(html: String(value)).text)
                return ["http", "https", "mailto"].contains(url?.scheme?.lowercased()) ? url : nil
            }
            rest = rest[value.endIndex...].dropFirst()
        }
        return nil
    }
}

private extension Unicode.Scalar {
    /// The same as `properties.isWhitespace`, which is slow, without asking it about the common ones.
    var isSpace: Bool { isASCII ? self == " " || (9...13).contains(value) : properties.isWhitespace }
}

private extension String {
    init(_ scalars: some Sequence<Unicode.Scalar>) {
        self.init()
        unicodeScalars.append(contentsOf: scalars)
    }
}
