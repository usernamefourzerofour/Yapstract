import AVFoundation
import YapstractCore

/// Finds the chapters the podcast has published: in the audio file, else in the feed.
/// Times in the show notes are the last resort; see `Episode.chapters`.
@MainActor
enum ChapterLoader {
    static func load(for episode: Episode) async {
        // Chapters in the file match its audio, also when adverts were inserted, so they win.
        if !episode.hasAudioChapters, let file = episode.localFile, let chapters = try? await read(file), !chapters.isEmpty {
            guard !episode.isDeleted, episode.modelContext != nil else { return }
            episode.storedChapters = chapters
            episode.hasAudioChapters = true
            Library.shared.save()
        } else if episode.chaptersData == nil, let url = episode.chaptersURL, let chapters = try? await fetch(url), !chapters.isEmpty {
            guard !episode.isDeleted, episode.modelContext != nil else { return }
            episode.storedChapters = chapters
            Library.shared.save()
        }
    }

    private nonisolated static func read(_ file: URL) async throws -> [Chapter] {
        let asset = AVURLAsset(url: file)
        var groups = try await asset.loadChapterMetadataGroups(bestMatchingPreferredLanguages: Locale.preferredLanguages)
        // Chapters in MP3 files have no language, and match none.
        if groups.isEmpty, let locale = try await asset.load(.availableChapterLocales).first {
            groups = try await asset.loadChapterMetadataGroups(withTitleLocale: locale)
        }
        var chapters: [Chapter] = []
        for group in groups {
            let titles = AVMetadataItem.metadataItems(from: group.items, filteredByIdentifier: .commonIdentifierTitle)
            guard let title = try await titles.first?.load(.stringValue) else { continue }
            chapters.append(Chapter(start: group.timeRange.start.seconds, title: title))
        }
        return Chapter.cleaned(chapters)
    }

    private nonisolated static func fetch(_ url: URL) async throws -> [Chapter] {
        let (data, response) = try await URLSession.shared.data(from: url)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { throw URLError(.badServerResponse) }
        return try Chapter.fromJSON(data)
    }
}
