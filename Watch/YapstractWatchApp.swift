import YapstractCore
import SwiftUI
import WatchKit

@main
struct YapstractWatchApp: App {
    @State private var phone = PhoneLink.shared
    @State private var player = WatchPlayer.shared
    @State private var downloads = WatchDownloads.shared

    var body: some Scene {
        WindowGroup {
            NavigationStack { EpisodesView() }.environment(phone).environment(player).environment(downloads)
                .task { await downloads.resume() }
        }
        // The system wakes the app when downloads are done; the session then calls its delegate.
        .backgroundTask(.urlSession(WatchDownloads.sessionID)) { await WatchDownloads.shared.resume() }
    }
}

struct EpisodesView: View {
    @Environment(PhoneLink.self) private var phone
    @Environment(WatchPlayer.self) private var player
    @Environment(WatchDownloads.self) private var downloads

    var body: some View {
        List {
            if let playing = player.item {
                Section("Playing here") {
                    NavigationLink(value: playing) { Text(playing.title).lineLimit(2) }
                    PlaybackControls(isLocal: true)
                }
            }
            if let playing = phone.state.nowPlaying {
                Section("Playing on iPhone") {
                    NavigationLink(value: playing) { Text(playing.title).lineLimit(2) }
                    PlaybackControls(isLocal: false)
                }
            }
            if let queue = phone.state.queue, !queue.isEmpty {
                Section("Up next") { ForEach(queue) { EpisodeLink(item: $0) } }
            }
            if !downloads.downloads.isEmpty {
                Section("On this watch") { ForEach(downloads.downloads, id: \.item.id) { EpisodeLink(item: $0.item) } }
            }
            Section("Feed") {
                ForEach(phone.state.items) { EpisodeLink(item: $0) }
                if phone.state.items.isEmpty {
                    Text("Open Yapstract on your iPhone to add podcasts.").foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Yapstract")
        .navigationDestination(for: WatchState.Item.self) { EpisodeDetail(id: $0.id, fallback: $0) }
        .phoneAlert()
    }
}

struct EpisodeLink: View {
    @Environment(PhoneLink.self) private var phone
    @Environment(WatchDownloads.self) private var downloads
    let item: WatchState.Item

    var body: some View {
        let isQueued = phone.isQueued(item.id)
        let download = downloads.download(of: item.id)
        NavigationLink(value: item) {
            VStack(alignment: .leading) {
                Text(item.title).lineLimit(2)
                HStack(spacing: 4) {
                    if let part = downloads.progress[item.id] {
                        Text(part, format: .percent.precision(.fractionLength(0))).monospacedDigit()
                    } else if let download {
                        Image(systemName: download.fileName == nil ? "arrow.down.circle.dotted" : "arrow.down.circle.fill")
                            .accessibilityLabel(download.fileName == nil ? "Waiting to download" : "Downloaded")
                    }
                    Text(item.podcast).lineLimit(1)
                }
                .font(.caption2).foregroundStyle(.secondary)
            }
        }
        .swipeActions(edge: .leading) {
            Button(isQueued ? "Remove from queue" : "Queue", systemImage: isQueued ? "text.badge.minus" : "text.badge.plus") {
                phone.setQueued(!isQueued, id: item.id)
            }
            .tint(.pink)
        }
        .swipeActions(edge: .trailing) {
            if download != nil {
                Button("Remove download", systemImage: "trash") { downloads.remove(item.id) }.tint(.red)
            } else if item.audioURL != nil {
                Button("Download", systemImage: "arrow.down.circle") { downloads.start(item) }.tint(.blue)
            }
        }
    }
}

struct PlaybackControls: View {
    @Environment(PhoneLink.self) private var phone
    @Environment(WatchPlayer.self) private var player
    let isLocal: Bool

    private var isPlaying: Bool { isLocal ? player.isPlaying : phone.state.isPlaying }

    private func skip(_ seconds: TimeInterval) {
        if isLocal { player.skip(seconds) } else { phone.send(.skip(seconds)) }
    }

    var body: some View {
        HStack {
            Button("Back 15 seconds", systemImage: "gobackward.15") { skip(-15) }
            Spacer()
            Button(isPlaying ? "Pause" : "Play", systemImage: isPlaying ? "pause.fill" : "play.fill") {
                if isLocal { player.toggle() } else { phone.send(.togglePlayback) }
            }
            Spacer()
            Button("Forward 30 seconds", systemImage: "goforward.30") { skip(30) }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .font(.title3)
    }
}

struct EpisodeDetail: View {
    @Environment(PhoneLink.self) private var phone
    @Environment(WatchPlayer.self) private var player
    @Environment(WatchDownloads.self) private var downloads
    @State private var showsNowPlaying = false
    let id: String
    let fallback: WatchState.Item

    /// The latest version, so a summary that arrives while the page is open shows up.
    private var item: WatchState.Item {
        if let playing = phone.state.nowPlaying, playing.id == id { return playing }
        return phone.state.items.first { $0.id == id } ?? fallback
    }

    var body: some View {
        List {
            Text(item.title).font(.headline).listRowBackground(Color.clear)
            if player.item?.id == id {
                PlaybackControls(isLocal: true)
                Button("Volume and output", systemImage: "speaker.wave.2.fill") { showsNowPlaying = true }
            } else if item.audioURL != nil {
                Button("Play on Watch", systemImage: "applewatch") { player.play(item) }
            }
            if phone.state.nowPlaying?.id == id {
                Section("On iPhone") { PlaybackControls(isLocal: false) }
            } else {
                Button("Play on iPhone", systemImage: "play.fill") { phone.send(.play(id: id, at: nil)) }
            }
            Button(phone.isQueued(id) ? "Remove from queue" : "Add to queue",
                   systemImage: phone.isQueued(id) ? "text.badge.minus" : "text.badge.plus") {
                phone.setQueued(!phone.isQueued(id), id: id)
            }
            if let download = downloads.download(of: id) {
                Button(role: .destructive) {
                    downloads.remove(id)
                } label: {
                    if download.fileName != nil {
                        Label("Remove download", systemImage: "trash")
                    } else if let part = downloads.progress[id] {
                        Label("Stop, \(part, format: .percent.precision(.fractionLength(0)))", systemImage: "stop.circle")
                    } else {
                        Label("Stop download", systemImage: "stop.circle")
                    }
                }
            } else if item.audioURL != nil {
                Button("Download to watch", systemImage: "arrow.down.circle") { downloads.start(item) }
            }
            if let overview = item.overview {
                Text(overview)
                ForEach(item.keyPoints, id: \.self) { point in
                    Button {
                        // Jumps on the watch when the episode is playing here, else on the iPhone.
                        if player.item?.id == id { player.play(item, at: point.start) } else { phone.send(.play(id: id, at: point.start)) }
                    } label: {
                        VStack(alignment: .leading) {
                            Text(point.text)
                            if let start = point.start { Text(TimeText.clock(start)).font(.caption2).foregroundStyle(.secondary) }
                        }
                    }
                    .disabled(point.start == nil)
                }
            } else {
                Text(item.status.isEmpty ? "No summary yet" : item.status).foregroundStyle(.secondary)
            }
        }
        // The system's page: volume with the Digital Crown, and the choice of speaker or headphones.
        .navigationDestination(isPresented: $showsNowPlaying) { NowPlayingView() }
        .phoneAlert()
    }
}

extension View {
    func phoneAlert() -> some View { modifier(PhoneAlert()) }
}

private struct PhoneAlert: ViewModifier {
    @Environment(PhoneLink.self) private var phone
    @Environment(WatchPlayer.self) private var player
    @Environment(WatchDownloads.self) private var downloads

    func body(content: Content) -> some View {
        @Bindable var phone = phone
        content.alert("iPhone not reachable", isPresented: $phone.isUnreachable) {
            Button("OK") {}
        } message: {
            Text("Bring your iPhone closer and try again.")
        }
        .alert("Cannot play", isPresented: Binding { player.failure != nil } set: { if !$0 { player.failure = nil } }) {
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
