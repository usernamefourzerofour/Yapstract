import Speech
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct PodcastsView: View {
    @Query(sort: \Podcast.title) private var podcasts: [Podcast]
    @State private var showsAdd = false
    @State private var toRemove: Podcast?
    @State private var search = ""
    @State private var library = Library.shared

    private var sorted: [Podcast] {
        let search = search.trimmingCharacters(in: .whitespaces)
        // The query already puts each group in title order.
        var favourites: [Podcast] = []
        var others: [Podcast] = []
        for podcast in podcasts {
            guard search.isEmpty || podcast.title.localizedStandardContains(search)
                || podcast.author.localizedStandardContains(search) else { continue }
            if podcast.isFavorite { favourites.append(podcast) } else { others.append(podcast) }
        }
        return favourites + others
    }

    var body: some View {
        let visible = sorted
        List {
            if !library.pending.isEmpty, search.isEmpty {
                Section {
                    ForEach(library.pending, id: \.self) { url in
                        Text(url.absoluteString).font(.yap(.footnote)).lineLimit(2)
                            .swipeActions { Button("Remove", systemImage: "trash") { library.forgetPending(url) }.tint(.red) }
                    }
                    Button("Try again") { Task { await library.refresh() } }.disabled(library.isRefreshing)
                } header: {
                    SectionTitle("Not added yet")
                }
                .listRowBackground(Theme.bubble)
            }
            ForEach(visible) { podcast in
                NavigationLink(value: podcast) { PodcastRow(podcast: podcast) }
                    .listRowBackground(Color.clear)
                    .swipeActions {
                        Button("Unsubscribe", systemImage: "trash") { toRemove = podcast }.tint(.red)
                    }
            }
        }
        .listStyle(.plain)
        .page()
        .navigationTitle("Podcasts")
        .toolbarTitleDisplayMode(.inlineLarge)
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search podcasts")
        .toolbar { Button("Add podcasts", systemImage: "plus") { showsAdd = true } }
        .overlay {
            if podcasts.isEmpty, library.pending.isEmpty {
                ContentUnavailableView("No podcasts yet", systemImage: "square.stack", description: Text("Tap + to add some."))
            } else if visible.isEmpty, !search.isEmpty {
                ContentUnavailableView.search(text: search)
            }
        }
        .sheet(isPresented: $showsAdd) { AddPodcastsView() }
        .alert("Unsubscribe from \(toRemove?.title ?? "")?", isPresented: Binding { toRemove != nil } set: { if !$0 { toRemove = nil } },
               presenting: toRemove) { podcast in
            Button("Unsubscribe", role: .destructive) { Library.shared.unsubscribe(podcast) }
        } message: { _ in
            Text("Its downloads, transcripts and summaries are deleted.")
        }
    }
}

private struct PodcastRow: View {
    let podcast: Podcast

    var body: some View {
        HStack(spacing: 12) {
            Artwork(url: podcast.artworkURL, size: 56)
            VStack(alignment: .leading) {
                Text(podcast.title).font(.yap(.headline, .bold)).lineLimit(2)
                Text(podcast.author).font(.yap(.subheadline)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            FavoriteButton(podcast: podcast).buttonStyle(.borderless)
        }
    }
}

struct FavoriteButton: View {
    let podcast: Podcast

    var body: some View {
        Button(podcast.isFavorite ? "Remove from favourites" : "Add to favourites",
               systemImage: podcast.isFavorite ? "star.fill" : "star") {
            Library.shared.setFavourite(!podcast.isFavorite, podcast)
        }
        .labelStyle(.iconOnly)
    }
}

struct PodcastView: View {
    @Bindable var podcast: Podcast
    @State private var languages: [String] = []

    /// One choice for all podcasts. The feed never shows played episodes.
    @AppStorage("hidesPlayed") private var hidesPlayed = false

    private var episodes: [Episode] {
        podcast.episodes.filter { !hidesPlayed || !$0.isPlayed }.sorted { $0.published > $1.published }
    }

    var body: some View {
        List {
            Section {
                HStack(spacing: 16) {
                    Artwork(url: podcast.artworkURL, size: 96)
                    VStack(alignment: .leading) {
                        Text(podcast.title).font(.yap(.title2, .heavy))
                        Text(podcast.author).font(.yap(.subheadline)).foregroundStyle(.secondary)
                    }
                }
                if !languages.isEmpty {
                    Picker("Spoken language", selection: $podcast.language) {
                        ForEach(options, id: \.self) { Text(name(of: $0)).tag($0) }
                    }
                    .onChange(of: podcast.language) { Library.shared.save() }
                }
            }
            .listRowBackground(Theme.bubble)
            Section {
                let visibleEpisodes = episodes
                ForEach(visibleEpisodes) { episode in
                    NavigationLink(value: episode) { EpisodeRow(episode: episode) }
                        .episodeActions(episode)
                }
                if hidesPlayed, visibleEpisodes.isEmpty {
                    Text("You have played every episode.").font(.yap(.body)).foregroundStyle(.secondary)
                }
            } header: {
                HStack {
                    SectionTitle("Episodes")
                    Spacer()
                    Button(hidesPlayed ? "Show played" : "Hide played") { withAnimation { hidesPlayed.toggle() } }
                        .font(.yap(.subheadline, .bold)).textCase(nil)
                }
            }
            .listRowBackground(Theme.bubble)
        }
        .page()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { FavoriteButton(podcast: podcast) }
        .task { languages = await AppleTranscriber.supportedLocales.map { $0.identifier(.bcp47) } }
    }

    /// The feed's own value stays in the list, also when it is not one of the supported ones.
    private var options: [String] {
        let codes = languages + (languages.contains(podcast.language) ? [] : [podcast.language])
        return codes.map { (code: $0, name: name(of: $0)) }.sorted { $0.name < $1.name }.map(\.code)
    }

    private func name(of code: String) -> String { Locale.current.localizedString(forIdentifier: code) ?? code }
}

struct AddPodcastsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var isWorking = false
    @State private var showsFiles = false
    @State private var message: String?

    /// Reads the shows from the Apple Podcasts library and passes their links to `ImportPodcastsIntent`.
    private static let shortcutURL = URL(string: "https://www.icloud.com/shortcuts/81b00ec5f2b84e5eb53850a823ab3165")!
    /// Finds the shortcut by the name it has in the link above.
    private static let runShortcutURL = URL(string: "shortcuts://run-shortcut?name=Apple%20Podcasts%20to%20Yapstract")!

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://…", text: $text, axis: .vertical)
                        .lineLimit(3...8)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("links")
                    Button("Add") { importText(text) }
                        .disabled(isWorking || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } header: {
                    Text("Links")
                } footer: {
                    Text("Paste one or more RSS feeds or Apple Podcasts links. In Apple Podcasts, open a show and choose Share › Copy Link.")
                }
                .listRowBackground(Theme.bubble)
                Section {
                    Button("Choose an OPML file") { showsFiles = true }.disabled(isWorking)
                } footer: {
                    Text("Most podcast apps can export your subscriptions as an OPML file.")
                }
                .listRowBackground(Theme.bubble)
                Section {
                    Link("1. Get the shortcut", destination: Self.shortcutURL)
                    Link("2. Import my shows", destination: Self.runShortcutURL)
                } header: {
                    Text("All your Apple Podcasts shows")
                } footer: {
                    Text("Apple Podcasts does not let other apps read your library, but a shortcut can. Add it once and keep its name. Then import your shows.\n\nTo keep the two in step, open Shortcuts, tap Automation, choose a time of day, Run Immediately, and pick the shortcut. New shows you follow are then added every day. Shows you unsubscribe from here stay away.")
                }
                .listRowBackground(Theme.bubble)
            }
            .page()
            .navigationTitle("Add podcasts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                if isWorking { ToolbarItem(placement: .confirmationAction) { ProgressView() } }
            }
            .fileImporter(isPresented: $showsFiles, allowedContentTypes: [.xml, .text, UTType(filenameExtension: "opml") ?? .data]) { result in
                do {
                    let url = try result.get()
                    let hasAccess = url.startAccessingSecurityScopedResource()
                    defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }
                    importText(String(decoding: try Data(contentsOf: url), as: UTF8.self))
                } catch {
                    message = error.localizedDescription
                }
            }
            .alert("Import", isPresented: Binding { message != nil } set: { if !$0 { message = nil } }) {
                Button("OK") {}
            } message: {
                Text(message ?? "")
            }
        }
    }

    private func importText(_ source: String) {
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                let result = try await Library.shared.importSubscriptions(from: source)
                if result.failed.isEmpty, result.added > 0 { dismiss() } else { message = result.message }
            } catch {
                message = error.localizedDescription
            }
        }
    }
}
