import SwiftUI
import WatchConnectivity
import WatchKit
import YapstractCore

@main
struct YapstractWatchApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var phone = PhoneLink.shared
    @State private var player = WatchPlayer.shared
    @State private var downloads = WatchDownloads.shared

    var body: some Scene {
        WindowGroup {
            RootView().environment(phone).environment(player).environment(downloads)
                .tint(Theme.accent)
                .followsPhone()
                .task { await downloads.resume() }
                .onChange(of: scenePhase, initial: true) { _, phase in
                    guard phase == .active else { return }
                    Task {
                        // Time for the connection to come up. The iPhone looks for new episodes itself.
                        try? await Task.sleep(for: .seconds(3))
                        if !WCSession.default.isReachable { await WatchFeeds.shared.refreshIfOld() }
                    }
                }
        }
        // The system wakes the app when downloads are done; the session then calls its delegate.
        .backgroundTask(.urlSession(WatchDownloads.sessionID)) { await WatchDownloads.shared.resume() }
    }
}

/// The pages next to the feed, as the tabs and the queue in the iPhone app.
enum Page: Hashable {
    case queue, saved, downloads
}

struct RootView: View {
    @Environment(WatchPlayer.self) private var player
    @State private var path = NavigationPath()
    @State private var showsPlayer = false

    var body: some View {
        NavigationStack(path: $path) {
            FeedView { path.append($0) }
                .navigationDestination(for: Page.self) { EpisodesPage(page: $0) }
                .episodeDestinations($path)
        }
        .overlay(alignment: .topTrailing) { ClockCorner().ignoresSafeArea() }
        .environment(\.showsPlayer, $showsPlayer)
        .overlay(alignment: .bottom) {
            if let item = player.item, !player.openPages.contains(item.id) { MiniPlayer { showsPlayer = true }.ignoresSafeArea(edges: .bottom) }
        }
        .sheet(isPresented: $showsPlayer) { PlayerView() }
        .modifier(FailureAlerts())
    }
}

struct FeedView: View {
    @Environment(PhoneLink.self) private var phone
    @Environment(WatchDownloads.self) private var downloads
    let open: (Page) -> Void
    @State private var isRefreshing = false
    @State private var hasFailed = false

    var body: some View {
        List {
            // Next to the clock.
            HStack(spacing: 4) {
                pageButton("Up next", "text.line.first.and.arrowtriangle.forward", phone.state.queue?.count ?? 0, .queue)
                pageButton("Saved", "bookmark.fill", phone.state.savedCount ?? phone.state.saved?.count ?? 0, .saved)
                pageButton("On this watch", "arrow.down.circle.fill", downloads.downloads.count, .downloads)
            }
            // The corner of the screen is round.
            .padding(.leading, 14)
            .padding(.trailing, ClockCorner.size.width + 4)
            .frame(height: ClockCorner.size.height, alignment: .bottom)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            if isRefreshing || hasFailed {
                HStack(spacing: 6) {
                    if isRefreshing { ProgressView().frame(width: 22, height: 22) }
                    Text(isRefreshing ? "Listening for new yap" : WatchFeeds.shared.hasFeeds ? "No connection" : "Cannot reach your iPhone").font(.yap(.footnote, .bold))
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            }
            BubbleRows(items: phone.state.items)
            if phone.state.items.isEmpty {
                Text("Open Yapstract on your iPhone to add podcasts.").font(.yap(.body)).foregroundStyle(.secondary)
                    .listRowBackground(Color.clear)
            }
        }
        .roomForMiniPlayer()
        // `refreshable` has no gesture on the watch, and a list there does not report its scroll phases.
        // The distance is more than the list bounces when it is scrolled to the top.
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top < -40 } action: { _, isPulled in
            if isPulled { refresh() }
        }
        .accessibilityAction(named: "Refresh") { refresh() }
        .ignoresSafeArea(edges: .top)
        // It would blur the buttons at the top.
        .scrollEdgeEffectHidden(for: .top)
        .page(Theme.feed)
    }

    private func refresh() {
        guard !isRefreshing else { return }
        WKInterfaceDevice.current().play(.click)
        withAnimation { (isRefreshing, hasFailed) = (true, false) }
        Task {
            let isDone = await phone.refresh()
            withAnimation { (isRefreshing, hasFailed) = (false, !isDone) }
            guard !isDone else { return }
            try? await Task.sleep(for: .seconds(4))
            withAnimation { hasFailed = false }
        }
    }

    private func pageButton(_ title: String, _ image: String, _ count: Int, _ page: Page) -> some View {
        Button { open(page) } label: {
            HStack(spacing: 2) {
                Image(systemName: image).imageScale(ClockCorner.isSmall ? .small : .medium)
                if count > 0 { Text(count, format: .number).monospacedDigit() }
            }
            .font(ClockCorner.isSmall ? .custom("Gabarito", size: 10).weight(.heavy) : .yap(.caption, .heavy))
            .lineLimit(1).minimumScaleFactor(0.6)
            .foregroundStyle(Theme.accent)
            .frame(maxWidth: .infinity, minHeight: ClockCorner.size.height - 10)
            .background(Theme.bubble, in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(Text(count, format: .number))
    }
}

struct EpisodesPage: View {
    @Environment(PhoneLink.self) private var phone
    @Environment(WatchDownloads.self) private var downloads
    let page: Page

    var body: some View {
        List { BubbleRows(items: items) }
            .roomForMiniPlayer()
            .page(Theme.feed)
            .pageTitle(title)
            .overlay {
                if items.isEmpty { ContentUnavailableView(empty.0, systemImage: empty.1, description: Text(empty.2)) }
            }
    }

    private var items: [WatchState.Item] {
        switch page {
        case .queue: phone.state.queue ?? []
        case .saved: phone.state.saved ?? []
        case .downloads: downloads.downloads.map(\.item)
        }
    }

    private var title: String {
        switch page {
        case .queue: "Up next"
        case .saved: "Saved"
        case .downloads: "On this watch"
        }
    }

    private var empty: (String, String, String) {
        switch page {
        case .queue: ("Nothing up next", "text.badge.plus", "Swipe right on an episode and tap Queue.")
        case .saved: ("Nothing saved", "bookmark", "Swipe right on an episode and tap Save.")
        case .downloads: ("No downloads", "arrow.down.circle", "Swipe left on an episode and tap Download.")
        }
    }
}

/// Opens the page of the podcast that the episode is from.
struct PodcastLink: Hashable {
    let episode: WatchState.Item
}

extension View {
    func episodeDestinations(_ path: Binding<NavigationPath>) -> some View {
        navigationDestination(for: WatchState.Item.self) { item in
            EpisodeView(id: item.id, fallback: item) { path.wrappedValue.append(PodcastLink(episode: item)) }.followsPhone()
        }
        .navigationDestination(for: PodcastLink.self) { PodcastPage(episode: $0.episode).followsPhone() }
    }
}

/// A podcast with its latest episodes.
struct PodcastPage: View {
    @Environment(PhoneLink.self) private var phone
    @Environment(WatchDownloads.self) private var downloads
    let episode: WatchState.Item
    /// From the iPhone. Until it answers, the page has the episodes that the watch knows.
    @State private var latest: [WatchState.Item]?
    @State private var hasFailed = false
    /// Tapped here, as the iPhone's answer can take a while.
    @State private var chosen: Bool?

    var body: some View {
        List {
            HStack(spacing: 10) {
                Artwork(url: episode.artworkURL, size: 56)
                VStack(alignment: .leading, spacing: 6) {
                    Text(episode.podcast).font(.yap(.headline, .black)).lineLimit(3)
                    favouriteButton
                }
            }
            .listRowBackground(Color.clear)
            BubbleRows(items: items)
            if latest == nil {
                HStack(spacing: 8) {
                    if !hasFailed { ProgressView().frame(width: 22, height: 22) }
                    Text(hasFailed ? "Cannot reach your iPhone" : "Digging up older yap").font(.yap(.footnote, .bold))
                }
                .foregroundStyle(Theme.accent)
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            }
        }
        .roomForMiniPlayer()
        .page(Theme.feed)
        // Again after every change, so the page follows what is played and saved.
        .task(id: phone.state) {
            hasFailed = false
            let answer = await phone.episodes(ofPodcastWith: episode.id)
            // A newer question is on its way when this one was cancelled.
            if answer != nil || !Task.isCancelled { withAnimation { (latest, hasFailed) = (answer ?? latest, answer == nil) } }
        }
    }

    private var isFavourite: Bool {
        chosen ?? latest?.first?.isFavorite ?? phone.state.episodes(of: episode.podcast).first?.isFavorite ?? episode.isFavorite ?? false
    }

    private var favouriteButton: some View {
        Button {
            let isOn = !isFavourite
            WKInterfaceDevice.current().play(.click)
            withAnimation { chosen = isOn }
            phone.setFavourite(isOn, episode)
        } label: {
            Label("Favourite", systemImage: isFavourite ? "star.fill" : "star")
                .labelStyle(.titleAndIcon)
                .font(.yap(.caption, .heavy)).lineLimit(1).minimumScaleFactor(0.7)
                .foregroundStyle(isFavourite ? Theme.onAccent : Theme.accent)
                .padding(.horizontal, 10).frame(minHeight: 32)
                .background(isFavourite ? Theme.accent : Theme.bubble, in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isFavourite ? .isSelected : [])
    }

    private var items: [WatchState.Item] {
        (latest ?? WatchState(items: phone.state.episodes(of: episode.podcast) + downloads.downloads.map(\.item) + [episode])
            .episodes(of: episode.podcast))
            .filter { !phone.finished.contains($0.id) }
            .map { item in
                var item = item
                item.isFavorite = isFavourite
                return item
            }
    }
}

/// Episodes as speech bubbles that point to the left and the right in turn, like a conversation.
struct BubbleRows: View {
    @Environment(PhoneLink.self) private var phone
    let items: [WatchState.Item]

    var body: some View {
        ForEach(items.enumerated(), id: \.element.id) { index, item in
            // The other lists come without summaries that the feed has.
            let item = item.overview == nil ? phone.state.item(item.id) ?? item : item
            NavigationLink(value: item) { BubbleRow(item: item, pointsLeft: index.isMultiple(of: 2)) }
                .buttonStyle(.plain)
                .listRowInsets(EdgeInsets(top: 2, leading: 0, bottom: 2, trailing: 0))
                .listRowBackground(Color.clear)
                .modifier(EpisodeActions(item: item))
        }
    }
}

struct BubbleRow: View {
    @Environment(PhoneLink.self) private var phone
    @Environment(WatchDownloads.self) private var downloads
    let item: WatchState.Item
    let pointsLeft: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title).font(.yap(.body, .heavy)).lineLimit(3)
                if let overview = item.overview {
                    Text(overview).font(.yap(.footnote)).foregroundStyle(.primary.opacity(0.75)).lineLimit(3)
                } else if !item.status.isEmpty {
                    Text(item.status).font(.yap(.footnote)).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 7) {
                Artwork(url: item.artworkURL, size: 32)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 3) {
                        if item.isFavorite == true { mark("star.fill", "Favourite") }
                        Text(item.podcast).lineLimit(1)
                        if phone.isQueued(item.id) { mark("text.line.first.and.arrowtriangle.forward", "In the queue") }
                        if phone.isSaved(item.id) { mark("bookmark.fill", "Saved") }
                        if downloads.file(of: item.id) != nil { mark("arrow.down.circle.fill", "Downloaded") }
                    }
                    .font(.yap(.footnote, .bold))
                    details.font(.yap(.caption)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                }
                Spacer(minLength: 0)
                PlayButton(item: item, size: 34)
            }
        }
        // Else a list can squeeze a line out of the title, and leave its height as a gap below the bubble.
        .fixedSize(horizontal: false, vertical: true)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.bubble, in: Bubble(pointsLeft: pointsLeft, scale: 0.8))
        .padding(.bottom, Bubble.tail * 0.8)
    }

    private func mark(_ image: String, _ label: String) -> some View {
        Image(systemName: image).imageScale(.small).accessibilityLabel(label)
    }

    private var details: Text {
        if let part = downloads.progress[item.id] {
            return Text("Downloading, \(Text(part, format: .percent.precision(.fractionLength(0))))")
        }
        if downloads.download(of: item.id) != nil, downloads.file(of: item.id) == nil { return Text("Waiting to download") }
        return item.details
    }
}

private struct EpisodeActions: ViewModifier {
    @Environment(PhoneLink.self) private var phone
    @Environment(WatchPlayer.self) private var player
    @Environment(WatchDownloads.self) private var downloads
    let item: WatchState.Item

    func body(content: Content) -> some View {
        let isQueued = phone.isQueued(item.id)
        let isSaved = phone.isSaved(item.id)
        content
            .swipeActions(edge: .leading) {
                Button(isQueued ? "Remove from queue" : "Queue", systemImage: isQueued ? "text.badge.minus" : "text.badge.plus") {
                    phone.setQueued(!isQueued, item)
                }
                .tint(Theme.tongue)
                Button(isSaved ? "Remove from saved" : "Save", systemImage: isSaved ? "bookmark.slash" : "bookmark") {
                    phone.setSaved(!isSaved, item)
                }
                .tint(Theme.brown)
            }
            .swipeActions(edge: .trailing) {
                if downloads.download(of: item.id) != nil {
                    Button("Remove download", systemImage: "trash") { downloads.remove(item.id) }.tint(.red)
                } else if item.audioURL != nil {
                    Button("Download", systemImage: "arrow.down.circle") { downloads.start(item) }.tint(Theme.tongue)
                }
                if player.item?.id != item.id {
                    Button("Played", systemImage: "checkmark") {
                        phone.report(.finished(id: item.id), for: item.id)
                        downloads.remove(item.id)
                    }
                    .tint(Theme.brown)
                }
            }
    }
}

extension WatchState.Item {
    /// For example "26 Dec, 1h 5m of yap".
    var details: Text {
        let date = published.map { Text($0, format: .dateTime.day().month()) } ?? Text(verbatim: "")
        guard let duration else { return date }
        return Text("\(date), \(Text(Duration.seconds(duration), format: .units(allowed: [.hours, .minutes], width: .narrow))) of yap")
    }
}

private struct FailureAlerts: ViewModifier {
    @Environment(WatchPlayer.self) private var player
    @Environment(WatchDownloads.self) private var downloads

    func body(content: Content) -> some View {
        content.alert("Cannot play", isPresented: Binding { player.failure != nil } set: { if !$0 { player.failure = nil } }) {
            Button("OK") {}
        } message: {
            Text(player.failure ?? "")
        }
        .alert("Cannot download", isPresented: Binding { downloads.failure != nil } set: { if !$0 { downloads.failure = nil } }) {
            Button("OK") {}
        } message: {
            Text(downloads.failure ?? "")
        }
    }
}
