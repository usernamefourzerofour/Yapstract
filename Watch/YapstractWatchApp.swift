import YapstractCore
import SwiftUI
import WatchKit

@main
struct YapstractWatchApp: App {
    @State private var phone = PhoneLink.shared
    @State private var player = WatchPlayer.shared

    var body: some Scene {
        WindowGroup {
            NavigationStack { EpisodesView() }.environment(phone).environment(player)
        }
    }
}

struct EpisodesView: View {
    @Environment(PhoneLink.self) private var phone
    @Environment(WatchPlayer.self) private var player

    var body: some View {
        List {
            if let playing = player.item {
                Section("On this watch") {
                    NavigationLink(value: playing) { Text(playing.title).lineLimit(2) }
                    PlaybackControls(isLocal: true)
                }
            }
            if let playing = phone.state.nowPlaying {
                Section("On iPhone") {
                    NavigationLink(value: playing) { Text(playing.title).lineLimit(2) }
                    PlaybackControls(isLocal: false)
                }
            }
            Section("Feed") {
                ForEach(phone.state.items) { item in
                    NavigationLink(value: item) {
                        VStack(alignment: .leading) {
                            Text(item.title).lineLimit(2)
                            Text(item.podcast).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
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
    }
}
