import CryptoKit
import Foundation
import YapstractCore

/// How a feed was when it was last read. Nearly all are the same at the next refresh, and need not be fetched, read and
/// compared with the library again.
struct FeedMark: Codable, Equatable {
    var etag: String?
    var modified: String?
    var hash: Data
    /// Another version of the app may read more from the same feed.
    var build = Self.build
    private static let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String

    /// `feed` is nil when nothing has changed since `old`.
    @concurrent static func fetch(_ url: URL, unless old: FeedMark? = nil) async throws -> (feed: ParsedFeed?, mark: FeedMark) {
        // The system's own cache leaves out large answers, which feeds often are.
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        let old = old?.build == build ? old : nil
        request.setValue(old?.etag, forHTTPHeaderField: "If-None-Match")
        request.setValue(old?.modified, forHTTPHeaderField: "If-Modified-Since")
        let (data, response) = try await URLSession.shared.data(for: request)
        let http = response as? HTTPURLResponse
        if let old, http?.statusCode == 304 { return (nil, old) }
        if let http, !(200..<300).contains(http.statusCode) { throw URLError(.badServerResponse) }
        // What comes before the episodes can have the time of the answer.
        let episodes = data[(data.range(of: Data("<item".utf8))?.lowerBound ?? 0)...]
        let mark = FeedMark(etag: http?.value(forHTTPHeaderField: "ETag"), modified: http?.value(forHTTPHeaderField: "Last-Modified"),
                            hash: Data(SHA256.hash(data: episodes)))
        return (mark.hash == old?.hash ? nil : try FeedParser.parse(data), mark)
    }
}
