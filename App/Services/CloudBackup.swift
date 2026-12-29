import CryptoKit
import Foundation
import Observation
import SwiftData
import YapstractCore

/// A copy in the user's own iCloud of the subscriptions, of what was played, saved and queued, and of the settings.
/// On until the user turns it off. Each podcast has its own keys, so a new phone with an empty library cannot
/// overwrite the copy.
@MainActor @Observable
final class CloudBackup {
    static let shared = CloudBackup()

    struct Show: Codable, Equatable {
        var title: String
        var feedURL: URL
        var isFavorite: Bool
        /// Missing in copies from older versions.
        var language: String?
    }

    var isOn = UserDefaults.standard.object(forKey: "backsUpToCloud") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(isOn, forKey: "backsUpToCloud")
            update()
        }
    }

    private(set) var shows: [Show] = []

    @ObservationIgnored private let store = NSUbiquitousKeyValueStore.default
    @ObservationIgnored private var pending: Task<Void, Never>?
    private static let showPrefix = "podcast."
    private static let marksPrefix = "episodes."
    private static let settingsKey = "settings"
    private static let settings = ["usesCellularData", "onlyWhenCharging", "downloadsOnlyWhenCharging", "pausesInLowPowerMode", "cleanup", "rate", "timestamps", "savesFavourites"]

    private init() {
        NotificationCenter.default.addObserver(forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: store, queue: .main) { note in
            let isFirst = note.userInfo?[NSUbiquitousKeyValueStoreChangeReasonKey] as? Int == NSUbiquitousKeyValueStoreInitialSyncChange
            MainActor.assumeIsolated {
                CloudBackup.shared.read()
                // Podcasts added before the copy had arrived on this phone.
                if isFirst {
                    Library.shared.allPodcasts().forEach { CloudBackup.shared.restoreMarks(of: $0) }
                    Library.shared.save()
                }
            }
        }
    }

    private static func hash(_ text: String, bytes: Int) -> String {
        SHA256.hash(data: Data(text.utf8)).prefix(bytes).map { String(format: "%02x", $0) }.joined()
    }

    private static func showKey(_ url: URL) -> String { showPrefix + hash(url.absoluteString, bytes: 16) }
    private static func marksKey(_ url: URL) -> String { marksPrefix + hash(url.absoluteString, bytes: 16) }

    /// Asks iCloud for the latest and reads what is there.
    func read() {
        store.synchronize()
        shows = store.dictionaryRepresentation.filter { $0.key.hasPrefix(Self.showPrefix) }
            .compactMap { ($0.value as? Data).flatMap { try? JSONDecoder().decode(Show.self, from: $0) } }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    // MARK: Writing

    /// Called on every change; collects changes that come close together.
    func update() {
        guard isOn, pending == nil else { return }
        pending = Task {
            guard (try? await Task.sleep(for: .seconds(5))) != nil else { return }
            write()
        }
    }

    /// Adds and updates the podcasts in the library. Others in the copy stay until the user removes them.
    func write() {
        pending?.cancel()
        pending = nil
        guard isOn else { return }
        let descriptor = FetchDescriptor<Episode>(predicate: #Predicate {
            $0.isPlayed || $0.isHidden || $0.isSaved || $0.position > 0 || $0.queuePosition != nil
        }, sortBy: [SortDescriptor(\.published, order: .reverse)])
        let episodes = Dictionary(grouping: (try? Library.shared.context.fetch(descriptor)) ?? []) { $0.podcast?.feedURL }
        for podcast in Library.shared.allPodcasts() {
            set(Show(title: podcast.title, feedURL: podcast.feedURL, isFavorite: podcast.isFavorite, language: podcast.language),
                forKey: Self.showKey(podcast.feedURL))
            // Without any marks, the ones in the copy stay: this may be a new phone that has not read them yet.
            guard let marked = episodes[podcast.feedURL] else { continue }
            // Select the 100 retained marks before computing their stable cloud IDs.
            let marks = marked.map {
                EpisodeMark(id: $0.guid, isPlayed: $0.isPlayed, isHidden: $0.isHidden, isSaved: $0.isSaved,
                            position: Int($0.position), queuePosition: $0.queuePosition)
            }
            let retained = EpisodeMark.mostImportant(marks).map { mark in
                var copy = mark
                copy.id = Self.hash(mark.id, bytes: 6)
                return copy
            }
            set(retained, forKey: Self.marksKey(podcast.feedURL))
        }
        // Only what the user has chosen, so the defaults of a new phone do not replace it.
        var settings = store.dictionary(forKey: Self.settingsKey) ?? [:]
        for key in Self.settings {
            if let value = UserDefaults.standard.object(forKey: key) { settings[key] = value }
        }
        if !NSDictionary(dictionary: settings).isEqual(to: store.dictionary(forKey: Self.settingsKey) ?? [:]) {
            store.set(settings, forKey: Self.settingsKey)
        }
    }

    private func set(_ value: some Encodable, forKey key: String) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let data = try? encoder.encode(value), store.data(forKey: key) != data else { return }
        store.set(data, forKey: key)
    }

    func remove(_ url: URL) {
        guard isOn else { return }
        store.removeObject(forKey: Self.showKey(url))
        store.removeObject(forKey: Self.marksKey(url))
    }

    func deleteAll() {
        isOn = false
        for key in store.dictionaryRepresentation.keys { store.removeObject(forKey: key) }
        read()
    }

    // MARK: Restoring

    /// Brings back what the copy knows about a podcast that has just been added.
    func restoreDetails(of podcast: Podcast) {
        if let show = store.data(forKey: Self.showKey(podcast.feedURL)).flatMap({ try? JSONDecoder().decode(Show.self, from: $0) }) {
            podcast.isFavorite = show.isFavorite
            podcast.language = show.language ?? podcast.language
        }
        restoreMarks(of: podcast)
    }

    /// Leaves alone the episodes the user has already done something with on this phone.
    private func restoreMarks(of podcast: Podcast) {
        guard let data = store.data(forKey: Self.marksKey(podcast.feedURL)),
              let marks = try? JSONDecoder().decode([EpisodeMark].self, from: data) else { return }
        let known = Dictionary(marks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for episode in podcast.episodes where !episode.isPlayed && !episode.isHidden && !episode.isSaved && episode.position == 0 && episode.queuePosition == nil {
            guard let mark = known[Self.hash(episode.guid, bytes: 6)] else { continue }
            episode.isPlayed = mark.isPlayed
            episode.isHidden = mark.isHidden
            episode.isSaved = mark.isSaved
            episode.position = TimeInterval(mark.position)
            episode.queuePosition = mark.queuePosition
        }
    }

    /// Settings the user has already chosen on this phone stay.
    func restoreSettings() {
        let settings = (store.dictionary(forKey: Self.settingsKey) ?? [:]).filter { UserDefaults.standard.object(forKey: $0.key) == nil }
        if let value = settings["usesCellularData"] as? Bool { Connection.shared.usesCellularData = value }
        if let value = settings["onlyWhenCharging"] as? Bool { Power.shared.onlyWhenCharging = value }
        if let value = settings["downloadsOnlyWhenCharging"] as? Bool { Power.shared.downloadsOnlyWhenCharging = value }
        if let value = settings["pausesInLowPowerMode"] as? Bool { Power.shared.pausesInLowPowerMode = value }
        if let value = settings["savesFavourites"] as? Bool { Library.shared.savesFavourites = value }
        if let value = (settings["cleanup"] as? String).flatMap(AudioFiles.Cleanup.init(rawValue:)) { Library.shared.cleanup = value }
        if let value = (settings["timestamps"] as? String).flatMap(Library.Timestamps.init(rawValue:)) { Library.shared.timestamps = value }
        if let value = (settings["rate"] as? NSNumber)?.floatValue, Player.rates.contains(value) { Player.shared.rate = value }
    }
}
