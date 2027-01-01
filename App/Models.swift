import Foundation
import YapstractCore
import SwiftData

private enum JSON {
    static func read<Value: Decodable>(_ data: Data?) -> Value? { data.flatMap { try? JSONDecoder().decode(Value.self, from: $0) } }
    static func data(_ value: (some Encodable)?) -> Data? { value.flatMap { try? JSONEncoder().encode($0) } }
}

/// The summaries by their stored data, so a new one never gets the old one's place.
private final class SummaryCache: @unchecked Sendable {
    private final class Entry {
        let summary: EpisodeSummary
        init(_ summary: EpisodeSummary) { self.summary = summary }
    }

    private static let shared = SummaryCache()
    private let entries = NSCache<NSData, Entry>()
    private init() { entries.countLimit = 400 }

    static func read(_ data: Data?) -> EpisodeSummary? {
        guard let data else { return nil }
        if let entry = shared.entries.object(forKey: data as NSData) { return entry.summary }
        guard let summary: EpisodeSummary = JSON.read(data) else { return nil }
        shared.entries.setObject(Entry(summary), forKey: data as NSData)
        return summary
    }
}

@Model
final class Podcast {
    @Attribute(.unique) var feedURL: URL
    var title: String
    var author: String
    var artworkURL: URL?
    /// Spoken language, as an identifier like "en" or "da-DK". From the feed; the user can correct it.
    var language: String
    var isFavorite = false
    /// When the feed was last asked for new episodes.
    var checked: Date?
    var markData: Data?
    @Relationship(deleteRule: .cascade, inverse: \Episode.podcast) var episodes: [Episode] = []

    init(feedURL: URL, title: String, author: String, artworkURL: URL?, language: String) {
        self.feedURL = feedURL
        self.title = title
        self.author = author
        self.artworkURL = artworkURL
        self.language = language
    }

    var mark: FeedMark? {
        get { JSON.read(markData) }
        set { markData = JSON.data(newValue) }
    }
}

@Model
final class Episode {
    /// What the lists and the queue look for, among thousands of episodes with long notes.
    #Index<Episode>([\.isPlayed, \.isHidden, \.published], [\.isSaved], [\.stageName], [\.queuePosition], [\.fileName])

    enum Stage: String {
        case new, downloading, waiting, transcribing, summarizing, done, failed
    }

    @Attribute(.unique) var id: String
    var guid: String
    var title: String
    var published: Date
    var duration: TimeInterval?
    var notes: String
    var audioURL: URL
    var podcast: Podcast?

    var position: TimeInterval = 0
    var isPlayed = false
    /// Taken out of the feed by the user, without counting as played.
    var isHidden = false
    /// Saved for later by the user, until it is played.
    var isSaved = false
    /// The place in the queue, lowest first. Nil when the episode is not in it.
    var queuePosition: Int?
    /// File name inside `AudioFiles.folder`; nil when the audio is not on the phone.
    var fileName: String?
    var stageName = Stage.new.rawValue
    /// Started by the app, not by a tap. Such work may have to wait for Wi-Fi or the charger.
    var isAutomaticDownload = true
    var failure: String?
    /// How often automatic work on the episode has failed, and when to try it again. Nil when that would not help.
    var failures = 0
    var retryDate: Date?
    @Attribute(.externalStorage) var transcriptData: Data?
    var summaryData: Data?
    /// Unfinished work, saved bit by bit so it goes on after an interruption.
    @Attribute(.externalStorage) var partialTranscriptData: Data?
    var partialNotesData: Data?
    var chaptersData: Data?
    var noteLinksData: Data?
    var chaptersURL: URL?
    /// True when the stored chapters come from the audio file, not from the feed.
    var hasAudioChapters = false

    init(id: String, guid: String, title: String, published: Date, duration: TimeInterval?, notes: String, audioURL: URL) {
        self.id = id
        self.guid = guid
        self.title = title
        self.published = published
        self.duration = duration
        self.notes = notes
        self.audioURL = audioURL
    }

    var stage: Stage {
        get { Stage(rawValue: stageName) ?? .new }
        set {
            stageName = newValue.rawValue
            if newValue != .failed { failure = nil }
        }
    }

    var transcript: Transcript? {
        get { JSON.read(transcriptData) }
        set { transcriptData = JSON.data(newValue) }
    }

    /// Kept in memory, as the lists ask for it each time they draw a row.
    var summary: EpisodeSummary? {
        get { SummaryCache.read(summaryData) }
        set { summaryData = JSON.data(newValue) }
    }

    var partialTranscript: PartialTranscript? {
        get { JSON.read(partialTranscriptData) }
        set { partialTranscriptData = JSON.data(newValue) }
    }

    var partialNotes: PartialNotes? {
        get { JSON.read(partialNotesData) }
        set { partialNotesData = JSON.data(newValue) }
    }

    var noteLinks: [NoteText.Link] {
        get { JSON.read(noteLinksData) ?? [] }
        set { noteLinksData = newValue.isEmpty ? nil : JSON.data(newValue) }
    }

    var storedChapters: [Chapter] {
        get { JSON.read(chaptersData) ?? [] }
        set { chaptersData = newValue.isEmpty ? nil : JSON.data(newValue) }
    }

    /// The podcast's own chapters: from the audio file or the feed, else the times in the show notes.
    var chapters: [Chapter] {
        let stored = storedChapters
        return stored.isEmpty ? Chapter.fromNotes(notes) : stored
    }

    /// `chapters`, or Yapstract's key points: the user picks in Settings for the episodes that have both.
    @MainActor func chapterList(with chapters: [Chapter]) -> ChapterList {
        ChapterList(chapters: chapters, points: summary?.keyPoints ?? [], prefersPodcast: Library.shared.timestamps == .podcast)
    }

    var localFile: URL? { fileName.map { AudioFiles.folder.appending(path: $0) } }

    func fail(_ error: Error) {
        stage = .failed
        failure = error.localizedDescription
        failures += 1
        // The language stays unsupported, and the model refuses again. A lost connection can be back.
        let isFinal = if case SummaryError.refused = error { true } else { error is TranscriptionError }
        retryDate = isFinal ? nil : BackgroundPlan.retry(after: failures, from: .now)
    }

    /// Known only while the episode is being transcribed or summarised.
    @MainActor var progress: Double? {
        stage == .transcribing || stage == .summarizing ? Processor.shared.progress(of: id) : nil
    }

    /// The user can ask for the summary, or for one that waits its turn to be made now.
    var canSummarize: Bool {
        guard summaryData == nil else { return false }
        return switch stage {
        case .new, .failed, .done: true
        case .downloading, .waiting: isAutomaticDownload
        case .transcribing, .summarizing: false
        }
    }

    /// Waits for the charger, or for Low Power Mode to end.
    @MainActor var isWaitingForPower: Bool {
        guard isAutomaticDownload else { return false }
        return switch stage {
        case .downloading: !Power.shared.allowsAutomaticDownloads
        case .waiting: !Power.shared.allowsAutomaticWork
        default: false
        }
    }

    @MainActor var statusText: String {
        if isWaitingForPower { return Power.shared.isPausedByLowPowerMode ? "Saving its breath in Low Power Mode" : "Yapstracts when plugged in" }
        return switch stage {
        case .new: ""
        case .downloading:
            isAutomaticDownload && Connection.shared.isExpensive && !Connection.shared.usesCellularData ? "Waiting for Wi-Fi" : "Downloading"
        case .waiting: "Waiting for summary"
        case .transcribing: "Listening for you"
        case .summarizing: "Summarising"
        case .done: "Summary ready"
        case .failed: "Needs attention"
        }
    }
}

enum AudioFiles {
    static let folder: URL = {
        var url = URL.applicationSupportDirectory.appending(path: "Audio", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        // Audio can be downloaded again, so keep it out of the iCloud backup.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        return url
    }()

    /// When the app deletes audio by itself.
    enum Cleanup: String, CaseIterable {
        case never, played, week, summarized

        var title: String {
            switch self {
            case .never: "Never"
            case .played: "When played"
            case .week: "When played, or after a week"
            case .summarized: "When summarised"
            }
        }
    }

    static var size: Int64 {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
    }
}
