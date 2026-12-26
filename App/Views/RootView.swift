import SwiftData
import SwiftUI

struct RootView: View {
    var body: some View {
        TabView {
            Tab("Feed", systemImage: "list.bullet") {
                NavigationStack { FeedView().episodeDestinations() }
            }
            Tab("Podcasts", systemImage: "square.stack") {
                NavigationStack { PodcastsView().episodeDestinations() }
            }
        }
        .modifier(MiniPlayerAccessory())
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

extension View {
    func episodeDestinations() -> some View {
        navigationDestination(for: Episode.self) { EpisodeView(episode: $0) }
            .navigationDestination(for: Podcast.self) { PodcastView(podcast: $0) }
    }
}

struct FeedView: View {
    @Query private var episodes: [Episode]
    @Query private var podcasts: [Podcast]
    @State private var showsAdd = false
    @State private var showsSettings = false
    @State private var search = ""
    /// Nil when nothing is searched for.
    @State private var results: [Episode]?

    init() {
        var descriptor = FetchDescriptor<Episode>(predicate: #Predicate { !$0.isPlayed },
                                                  sortBy: [SortDescriptor(\.published, order: .reverse)])
        descriptor.fetchLimit = 300
        _episodes = Query(descriptor)
    }

    var body: some View {
        List(results ?? Library.ranked(episodes)) { episode in
            NavigationLink(value: episode) { EpisodeRow(episode: episode, showsPodcast: true) }
                .episodeActions(episode)
        }
        .listStyle(.plain)
        .navigationTitle("Feed")
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search episodes")
        .task(id: search) {
            let text = search.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { return results = nil }
            // Waits until the typing pauses.
            guard (try? await Task.sleep(for: .milliseconds(250))) != nil else { return }
            results = Library.shared.search(text)
        }
        .toolbar { Button("Settings", systemImage: "gearshape") { showsSettings = true } }
        .sheet(isPresented: $showsSettings) { SettingsView() }
        .refreshable { await Library.shared.refresh() }
        .overlay {
            if podcasts.isEmpty {
                ContentUnavailableView {
                    Label("No podcasts yet", systemImage: "headphones")
                } description: {
                    Text("Add a podcast, or import your subscriptions from Apple Podcasts.")
                } actions: {
                    Button("Add podcasts") { showsAdd = true }.buttonStyle(.borderedProminent)
                }
            } else if let results {
                if results.isEmpty { ContentUnavailableView.search(text: search) }
            } else if episodes.isEmpty {
                ContentUnavailableView("All caught up", systemImage: "checkmark.circle",
                                       description: Text("Pull down to look for new episodes."))
            }
        }
        .sheet(isPresented: $showsAdd) { AddPodcastsView() }
    }
}

struct EpisodeRow: View {
    let episode: Episode
    let showsPodcast: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if showsPodcast { Artwork(url: episode.podcast?.artworkURL, size: 56) }
            VStack(alignment: .leading, spacing: 3) {
                if showsPodcast, let podcast = episode.podcast {
                    HStack(spacing: 4) {
                        if podcast.isFavorite {
                            Image(systemName: "star.fill").foregroundStyle(.yellow).accessibilityLabel("Favourite")
                        }
                        Text(podcast.title).lineLimit(1)
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
                Text(episode.title).font(.headline).lineLimit(2)
                if let overview = episode.summary?.overview {
                    Text(overview).font(.subheadline).foregroundStyle(.secondary).lineLimit(3)
                }
                HStack(spacing: 6) {
                    Text(episode.published, format: .dateTime.day().month())
                    if let duration = episode.duration {
                        Text(Duration.seconds(duration), format: .units(allowed: [.hours, .minutes], width: .narrow))
                    }
                    if !episode.statusText.isEmpty, episode.stage != .done { Text(episode.statusText) }
                    if let progress = episode.progress { Text(progress, format: .percent.precision(.fractionLength(0))).monospacedDigit() }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
        }
        .opacity(episode.isPlayed ? 0.6 : 1)
    }
}

extension View {
    func episodeActions(_ episode: Episode) -> some View {
        swipeActions(edge: .leading) {
            Button("Play", systemImage: "play.fill") { Player.shared.play(episode) }.tint(.accentColor)
        }
        .swipeActions(edge: .trailing) {
            Button(episode.isPlayed ? "Unplayed" : "Played", systemImage: episode.isPlayed ? "circle" : "checkmark") {
                episode.isPlayed.toggle()
                Library.shared.save()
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

    var body: some View {
        AsyncImage(url: url) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            Rectangle().fill(.quaternary).overlay { Image(systemName: "headphones").foregroundStyle(.secondary) }
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: size / 7))
        .accessibilityHidden(true)
    }
}
