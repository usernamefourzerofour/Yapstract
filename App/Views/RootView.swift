import SwiftData
import SwiftUI
import YapstractCore

struct RootView: View {
    @Query(filter: #Predicate<Episode> { $0.isSaved }) private var saved: [Episode]
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView {
            Tab("Feed", systemImage: "list.bullet") {
                EpisodeStack { open in FeedView(open: open) }
            }
            Tab("Saved", systemImage: "bookmark") {
                EpisodeStack { _ in SavedView() }
            }
            .badge(saved.count)
            Tab("Podcasts", systemImage: "square.stack") {
                EpisodeStack { _ in PodcastsView() }
            }
        }
        .modifier(MiniPlayerAccessory())
        // In the background the system tries both looks, for its pictures of the app.
        .onChange(of: [colorScheme == .light, scenePhase == .active], initial: true) { _, new in
            if new[1] { WatchBridge.shared.isLight = new[0] }
        }
    }
}

private struct MiniPlayerAccessory: ViewModifier {
    @State private var player = Player.shared
    @State private var showsPlayer = false

    func body(content: Content) -> some View {
        // Switched with `isEnabled`, not `if`: that would rebuild the tabs and lose the open page.
        content
            .tabViewBottomAccessory(isEnabled: player.episode != nil) { MiniPlayer { showsPlayer = true } }
            .sheet(isPresented: $showsPlayer) { PlayerView() }
    }
}

/// A tab's pages. They all go on one path, so that they open on top of each other.
private struct EpisodeStack<Content: View>: View {
    @State private var path = NavigationPath()
    @ViewBuilder let content: (_ open: @escaping (TranscriptPlaces) -> Void) -> Content

    var body: some View {
        NavigationStack(path: $path) {
            content { path.append($0) }
                .navigationDestination(for: Episode.self) { EpisodeView(episode: $0) { path.append($0) } }
                .navigationDestination(for: TranscriptPlaces.self) { places in
                    EpisodeView(episode: places.episode, search: places.text) { path.append($0) }
                }
                .navigationDestination(for: Podcast.self) { PodcastView(podcast: $0) }
        }
    }
}

struct FeedView: View {
    let open: (TranscriptPlaces) -> Void
    @Query private var episodes: [Episode]
    @Query private var podcasts: [Podcast]
    @State private var showsAdd = false
    @State private var backup = CloudBackup.shared
    @State private var isRestoring = false
    @State private var showsSettings = false
    @State private var showsQueue = false
    @State private var search = ""
    /// Nil when nothing is searched for.
    @State private var results: [Episode]?
    /// Where the searched text is said, by the episode's id.
    @State private var mentions: [String: Transcript.Mention] = [:]
    @State private var isSearching = false
    /// The text the results are for, when all of them are found.
    @State private var searched: String?

    init(open: @escaping (TranscriptPlaces) -> Void) {
        self.open = open
        var descriptor = FetchDescriptor<Episode>(predicate: #Predicate { !$0.isPlayed && !$0.isHidden },
                                                  sortBy: [SortDescriptor(\.published, order: .reverse)])
        descriptor.fetchLimit = 300
        descriptor.relationshipKeyPathsForPrefetching = [\Episode.podcast]
        _episodes = Query(descriptor)
    }

    var body: some View {
        List {
            BubbleRows(episodes: results ?? Library.ranked(episodes), isInFeed: true, mentions: mentions) {
                open(TranscriptPlaces(episode: $0, text: search.trimmingCharacters(in: .whitespaces)))
            }
            if isSearching, results?.isEmpty == false {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Searching the transcripts").font(.yap(.subheadline))
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .page(Theme.feed)
        .onScrollPhaseChange { _, phase in Library.shared.isScrollingFeed = phase.isScrolling }
        .onDisappear { Library.shared.isScrollingFeed = false }
        .navigationTitle("Feed")
        .toolbarTitleDisplayMode(.inlineLarge)
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search episodes and transcripts")
        .task(id: search) {
            let text = search.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else {
                (results, mentions, isSearching, searched) = (nil, [:], false, nil)
                return
            }
            // The task also runs when the user comes back from a page.
            guard text != searched else { return isSearching = false }
            (isSearching, searched) = (true, nil)
            // Waits until the typing pauses.
            guard (try? await Task.sleep(for: .milliseconds(250))) != nil else { return }
            let found = await Library.shared.search(text)
            guard !Task.isCancelled else { return }
            (results, mentions) = (found, [:])
            // The transcripts take longer, so their episodes come after the others. A single letter is in all of them.
            if text.count > 1 {
                let said = await Library.shared.mentions(of: text)
                guard !Task.isCancelled else { return }
                (results, mentions) = (Library.shared.adding(said.keys, to: found), said)
            }
            (isSearching, searched) = (false, text)
        }
        .toolbar {
            Button("Up next", systemImage: "text.line.first.and.arrowtriangle.forward") { showsQueue = true }
            Button("Settings", systemImage: "gearshape") { showsSettings = true }
        }
        .sheet(isPresented: $showsQueue) { QueueView() }
        .sheet(isPresented: $showsSettings) { SettingsView() }
        .refreshable { await Library.shared.refresh() }
        .overlay {
            if podcasts.isEmpty {
                ContentUnavailableView {
                    Label("No podcasts yet", systemImage: "headphones")
                } description: {
                    Text("Add a podcast, or import your subscriptions from Apple Podcasts.")
                } actions: {
                    Button("Add podcasts") { showsAdd = true }.buttonStyle(MainButtonStyle())
                    if !backup.shows.isEmpty {
                        Button("Restore ^[\(backup.shows.count) podcast](inflect: true) from iCloud") {
                            isRestoring = true
                            Task {
                                await Library.shared.restore(backup.shows)
                                isRestoring = false
                            }
                        }
                        .font(.yap(.body, .bold)).foregroundStyle(Color.primary)
                        .disabled(isRestoring)
                    }
                }
                .onAppear { backup.read() }
            } else if let results {
                if results.isEmpty {
                    if isSearching { ProgressView() } else { ContentUnavailableView.search(text: search) }
                }
            } else if episodes.isEmpty {
                ContentUnavailableView("All caught up", systemImage: "checkmark.circle",
                                       description: Text("Pull down to look for new episodes."))
            }
        }
        .sheet(isPresented: $showsAdd) { AddPodcastsView() }
    }
}

/// The episodes the user has saved for later, also those hidden from the feed.
struct SavedView: View {
    @Query(filter: #Predicate<Episode> { $0.isSaved }, sort: \.published, order: .reverse) private var episodes: [Episode]

    var body: some View {
        List { BubbleRows(episodes: episodes, isInFeed: false) }
        .listStyle(.plain)
        .page(Theme.feed)
        .navigationTitle("Saved")
        .toolbarTitleDisplayMode(.inlineLarge)
        .overlay {
            if episodes.isEmpty {
                ContentUnavailableView("Nothing saved", systemImage: "bookmark",
                                       description: Text("Swipe right on an episode and tap Save."))
            }
        }
    }
}

/// Episodes as speech bubbles that point to the left and the right in turn, like a conversation.
private struct BubbleRows: View {
    let episodes: [Episode]
    let isInFeed: Bool
    var mentions: [String: Transcript.Mention] = [:]
    var openMention: (Episode) -> Void = { _ in }

    var body: some View {
        ForEach(episodes.enumerated(), id: \.element.id) { index, episode in
            NavigationLink(value: episode) {
                FeedRow(episode: episode, pointsLeft: index.isMultiple(of: 2), mention: mentions[episode.id]) { openMention(episode) }
            }
                .navigationLinkIndicatorVisibility(.hidden)
                // With the tail's height this makes 33 points between the bubbles.
                .listRowInsets(EdgeInsets(top: 8.5, leading: 16, bottom: 8.5, trailing: 16))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .episodeActions(episode, isInFeed: isInFeed)
        }
    }
}

/// Only retain what a list needs. Different JSON bytes automatically invalidate
/// the entry when a new summary replaces the previous one.
@MainActor private final class RowSummary {
    let overview: String
    let readingMinutes: Int

    private init(_ summary: EpisodeSummary) {
        overview = summary.overview
        readingMinutes = summary.readingMinutes
    }

    private static let cache: NSCache<NSData, RowSummary> = {
        let cache = NSCache<NSData, RowSummary>()
        cache.countLimit = 400
        cache.totalCostLimit = 4 * 1024 * 1024
        return cache
    }()

    static func read(_ data: Data?) -> RowSummary? {
        guard let data else { return nil }
        let key = data as NSData
        if let cached = cache.object(forKey: key) { return cached }
        guard let decoded = try? JSONDecoder().decode(EpisodeSummary.self, from: data) else { return nil }
        let result = RowSummary(decoded)
        cache.setObject(result, forKey: key, cost: data.count + result.overview.utf8.count)
        return result
    }
}

struct FeedRow: View {
    let episode: Episode
    let pointsLeft: Bool
    /// Where the text that is searched for is said.
    var mention: Transcript.Mention?
    var openMention: () -> Void = {}

    var body: some View {
        let podcast = episode.podcast
        let summary = RowSummary.read(episode.summaryData)
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text(episode.title).font(.yap(.title3, .heavy)).lineLimit(3)
                if let overview = summary?.overview {
                    Text(overview).font(.yap(.subheadline)).foregroundStyle(Color.primary.opacity(0.75)).lineLimit(4)
                } else {
                    FeedStatus(episode: episode)
                }
            }
            if let mention { MentionButton(mention: mention, action: openMention) }
            HStack(spacing: 10) {
                Artwork(url: podcast?.artworkURL, size: 44)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        if podcast?.isFavorite == true {
                            Image(systemName: "star.fill").imageScale(.small).accessibilityLabel("Favourite")
                        }
                        Text(podcast?.title ?? "").lineLimit(1)
                        if episode.queuePosition != nil {
                            Image(systemName: "text.line.first.and.arrowtriangle.forward").imageScale(.small)
                                .accessibilityLabel("In the queue")
                        }
                        if episode.isSaved {
                            Image(systemName: "bookmark.fill").imageScale(.small).accessibilityLabel("Saved")
                        }
                    }
                    .font(.yap(.subheadline, .bold))
                    FeedDetails(published: episode.published, duration: episode.duration, readingMinutes: summary?.readingMinutes)
                        .font(.yap(.footnote)).lineLimit(1).minimumScaleFactor(0.8)
                }
                Spacer(minLength: 0)
                FeedPlayButton(episode: episode)
            }
        }
        // Else a list can squeeze a line out of the title, and leave its height as a gap below the bubble.
        .fixedSize(horizontal: false, vertical: true)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.bubble, in: Bubble(pointsLeft: pointsLeft))
        .padding(.bottom, Bubble.tail)
        .opacity(episode.isPlayed ? 0.6 : 1)
    }
}

/// What is said at the first place in the transcript. Opens all the places.
private struct MentionButton: View {
    let mention: Transcript.Mention
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    TimePill(time: mention.start)
                    if mention.count > 1 { Text("and \(mention.count - 1) more") }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").imageScale(.small).accessibilityHidden(true)
                }
                .font(.yap(.footnote, .bold))
                Text("“\(mention.excerpt)”").font(.yap(.subheadline)).lineLimit(4).multilineTextAlignment(.leading)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.track.opacity(0.5), in: .rect(cornerRadius: 14))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Shows the places in the transcript")
    }
}

private struct FeedPlayButton: View {
    let episode: Episode

    var body: some View {
        let isPlaying = Player.shared.isPlaying(episode)
        Button(isPlaying ? "Pause" : "Play", systemImage: isPlaying ? "pause.fill" : "play.fill") { Player.shared.toggle(episode) }
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .foregroundStyle(Theme.buttonLabel)
            .frame(width: 44, height: 44)
            .background(Theme.button, in: .circle)
    }
}

private struct FeedStatus: View {
    let episode: Episode

    var body: some View {
        let status = episode.statusText
        if !status.isEmpty {
            if episode.stage == .transcribing || episode.stage == .summarizing {
                EpisodeProgress(episode: episode)
            } else {
                Text(status).font(.yap(.subheadline)).foregroundStyle(.secondary)
            }
        }
    }
}

private struct FeedDetails: View {
    let published: Date
    let duration: TimeInterval?
    let readingMinutes: Int?
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar
    @Environment(\.timeZone) private var timeZone

    // List recycles rows. Reuse formatted strings on the way back, even after
    // the original view is gone. Keep the cache independent of SwiftData models.
    private struct Key: Hashable {
        let published: Date
        let duration: TimeInterval?
        let locale: Locale
        let calendar: Calendar
        let timeZone: TimeZone
    }
    private static var labels: [Key: String] = [:]

    private var label: String {
        let key = Key(published: published, duration: duration, locale: locale, calendar: calendar, timeZone: timeZone)
        if let cached = Self.labels[key] { return cached }
        let style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: timeZone).day().month()
        var result = published.formatted(style)
        if let duration {
            let length = Duration.seconds(duration).formatted(.units(allowed: [.hours, .minutes], width: .narrow).locale(locale))
            result += ", \(length) of yap"
        }
        if Self.labels.count >= 512 { Self.labels.removeAll(keepingCapacity: true) }
        Self.labels[key] = result
        return result
    }

    var body: some View {
        if duration != nil, let readingMinutes {
            Text("\(label), \(Text("\(readingMinutes) min read").fontWeight(.heavy))")
        } else {
            Text(verbatim: label)
        }
    }
}

/// An episode on its podcast's page.
struct EpisodeRow: View {
    let episode: Episode

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(episode.title).font(.yap(.headline, .bold)).lineLimit(3)
            if let overview = RowSummary.read(episode.summaryData)?.overview {
                Text(overview).font(.yap(.subheadline)).foregroundStyle(.secondary).lineLimit(3)
            }
            HStack(spacing: 6) {
                Text(episode.published, format: .dateTime.day().month())
                if let duration = episode.duration {
                    Text(Duration.seconds(duration), format: .units(allowed: [.hours, .minutes], width: .narrow))
                }
                if !episode.statusText.isEmpty, episode.stage != .done { Text(episode.statusText) }
                if episode.isHidden { Text("Hidden from feed") }
                if let progress = episode.progress { Text(progress, format: .percent.precision(.fractionLength(0))).monospacedDigit() }
            }
            .font(.yap(.footnote)).foregroundStyle(.secondary)
        }
        .opacity(episode.isPlayed ? 0.6 : 1)
    }
}

extension View {
    func episodeActions(_ episode: Episode, isInFeed: Bool = false) -> some View {
        swipeActions(edge: .leading) {
            if episode.queuePosition == nil {
                Button("Queue", systemImage: "text.badge.plus") { Library.shared.toggleQueued(episode) }.tint(Theme.tongue)
            } else {
                Button("Remove from queue", systemImage: "text.badge.minus") { Library.shared.toggleQueued(episode) }.tint(Theme.tongue)
            }
            Button(episode.isSaved ? "Remove from saved" : "Save", systemImage: episode.isSaved ? "bookmark.slash" : "bookmark") {
                withAnimation { Library.shared.toggleSaved(episode) }
            }
            .tint(Theme.ink)
            // The rows in the feed have their own play button.
            if !isInFeed { Button("Play", systemImage: "play.fill") { Player.shared.play(episode) }.tint(.gray) }
        }
        .swipeActions(edge: .trailing) {
            // Hidden episodes are still found by a search and on the podcast's page, where they can be brought back.
            if isInFeed || episode.isHidden {
                Button(episode.isHidden ? "Show in feed" : "Hide", systemImage: episode.isHidden ? "eye" : "eye.slash") {
                    withAnimation { episode.isHidden.toggle() }
                    Library.shared.save()
                }
                .tint(Theme.ink)
            }
            Button(episode.isPlayed ? "Unplayed" : "Played", systemImage: episode.isPlayed ? "circle" : "checkmark") {
                if episode.isPlayed {
                    episode.isPlayed = false
                    Library.shared.save()
                } else {
                    Player.shared.markPlayed(episode)
                }
            }
            if episode.fileName != nil {
                Button("Remove download", systemImage: "trash") { Library.shared.removeAudio(of: episode) }.tint(.red)
            }
        }
    }
}

struct Artwork: View {
    let url: URL?
    let size: CGFloat
    @Environment(\.displayScale) private var displayScale
    @State private var loaded: (request: ArtworkRequest, image: CGImage)?

    private static let cache = ArtworkCache<CGImage> { await ArtworkLoader.shared.load($0) }

    var body: some View {
        // Feed, queue and podcast rows share one thumbnail. The player gets a larger one.
        let pixels = Int((max(size, 56) * displayScale).rounded(.up))
        let request = url.map { ArtworkRequest(url: $0, pixels: pixels) }
        let image = request.flatMap { loaded?.request == $0 ? loaded?.image : Self.cache.cachedImage(for: $0) }
        ZStack {
            if let image {
                Image(decorative: image, scale: displayScale).resizable().scaledToFill()
            } else if let request {
                placeholder.task(id: request) {
                    guard let result = await Self.cache.image(for: request), !Task.isCancelled else { return }
                    loaded = (request, result)
                }
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: size / 7))
        .accessibilityHidden(true)
        .onDisappear { if loaded != nil { loaded = nil } }
    }

    private var placeholder: some View {
        Rectangle().fill(.quaternary).overlay { Image(systemName: "headphones").foregroundStyle(.secondary) }
    }
}
