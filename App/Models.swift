import Foundation
import YapstractCore
import SwiftData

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
    @Relationship(deleteRule: .cascade, inverse: \Episode.podcast) var episodes: [Episode] = []

    init(feedURL: URL, title: String, author: String, artworkURL: URL?, language: String) {
        self.feedURL = feedURL
        self.title = title
        self.author = author
        self.artworkURL = artworkURL
        self.language = language
    }
}

@Model
final class Episode {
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
        get { transcriptData.flatMap { try? JSONDecoder().decode(Transcript.self, from: $0) } }
        set { transcriptData = newValue.flatMap { try? JSONEncoder().encode($0) } }
    }

    var summary: EpisodeSummary? {
        get { summaryData.flatMap { try? JSONDecoder().decode(EpisodeSummary.self, from: $0) } }
        set { summaryData = newValue.flatMap { try? JSONEncoder().encode($0) } }
    }

    var partialTranscript: PartialTranscript? {
        get { partialTranscriptData.flatMap { try? JSONDecoder().decode(PartialTranscript.self, from: $0) } }
        set { partialTranscriptData = newValue.flatMap { try? JSONEncoder().encode($0) } }
    }

    var partialNotes: PartialNotes? {
        get { partialNotesData.flatMap { try? JSONDecoder().decode(PartialNotes.self, from: $0) } }
        set { partialNotesData = newValue.flatMap { try? JSONEncoder().encode($0) } }
    }

    var noteLinks: [NoteText.Link] {
        get { noteLinksData.flatMap { try? JSONDecoder().decode([NoteText.Link].self, from: $0) } ?? [] }
        set { noteLinksData = newValue.isEmpty ? nil : try? JSONEncoder().encode(newValue) }
    }

    var storedChapters: [Chapter] {
        get { chaptersData.flatMap { try? JSONDecoder().decode([Chapter].self, from: $0) } ?? [] }
        set { chaptersData = newValue.isEmpty ? nil : try? JSONEncoder().encode(newValue) }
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
