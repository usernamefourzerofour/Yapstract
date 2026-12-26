import YapstractCore
import SwiftUI

@main
struct YapstractWatchApp: App {
    @State private var phone = PhoneLink()

    var body: some Scene {
        WindowGroup {
            NavigationStack { EpisodesView() }.environment(phone)
        }
    }
}

struct EpisodesView: View {
    @Environment(PhoneLink.self) private var phone

    var body: some View {
        List {
            if let playing = phone.state.nowPlaying {
                Section("Now playing") {
                    NavigationLink(value: playing) { Text(playing.title).lineLimit(2) }
                    PlaybackControls()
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

    var body: some View {
        HStack {
            Button("Back 15 seconds", systemImage: "gobackward.15") { phone.send(.skip(-15)) }
            Spacer()
            Button(phone.state.isPlaying ? "Pause" : "Play", systemImage: phone.state.isPlaying ? "pause.fill" : "play.fill") {
                phone.send(.togglePlayback)
            }
            Spacer()
            Button("Forward 30 seconds", systemImage: "goforward.30") { phone.send(.skip(30)) }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .font(.title3)
    }
}

struct EpisodeDetail: View {
    @Environment(PhoneLink.self) private var phone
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
            if phone.state.nowPlaying?.id == id {
                PlaybackControls()
            } else {
                Button("Play on iPhone", systemImage: "play.fill") { phone.send(.play(id: id, at: nil)) }
            }
            if let overview = item.overview {
                Text(overview)
                ForEach(item.keyPoints, id: \.self) { point in
                    Button { phone.send(.play(id: id, at: point.start)) } label: {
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
        .phoneAlert()
    }
}

extension View {
    func phoneAlert() -> some View { modifier(PhoneAlert()) }
}

private struct PhoneAlert: ViewModifier {
    @Environment(PhoneLink.self) private var phone

    func body(content: Content) -> some View {
        @Bindable var phone = phone
        content.alert("iPhone not reachable", isPresented: $phone.isUnreachable) {
            Button("OK") {}
        } message: {
            Text("Bring your iPhone closer and try again.")
        }
    }
}
