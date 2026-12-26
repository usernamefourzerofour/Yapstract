import SwiftUI
import WatchKit
import YapstractCore

struct MiniPlayer: View {
    @Environment(WatchPlayer.self) private var player
    let open: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Button(action: open) {
                Text(player.item?.title ?? "").font(.yap(.footnote, .bold)).lineLimit(1)
                    .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                    .contentShape(.rect)
            }
            .accessibilityHint("Opens the player")
            PlayButton(size: 28)
        }
        .buttonStyle(.plain)
        .padding(.leading, 14).padding(.trailing, 5)
        .background(Theme.track, in: .capsule)
        // Clear of the screen's round corners.
        .padding(.horizontal, 14).padding(.bottom, 8)
    }
}

extension View {
    /// Lets the last row of a list scroll clear of the mini player.
    func roomForMiniPlayer() -> some View { modifier(MiniPlayerRoom()) }
}

private struct MiniPlayerRoom: ViewModifier {
    @Environment(WatchPlayer.self) private var player

    func body(content: Content) -> some View {
        content.contentMargins(.bottom, player.item == nil ? nil : 52, for: .scrollContent)
    }
}

private struct PlayButton: View {
    @Environment(WatchPlayer.self) private var player
    let size: CGFloat

    var body: some View {
        Button(player.isPlaying ? "Pause" : "Play", systemImage: player.isPlaying ? "pause.fill" : "play.fill") { player.toggle() }
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .font(.system(size: size * 0.42))
            .foregroundStyle(Theme.ink)
            .frame(width: size, height: size)
            .background(Theme.sun, in: .circle)
    }
}

struct PlayerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(PhoneLink.self) private var phone
    @Environment(WatchPlayer.self) private var player

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        Artwork(url: player.item?.artworkURL, size: 40)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(player.item?.podcast ?? "").font(.yap(.caption, .bold)).foregroundStyle(.secondary).lineLimit(1)
                            Text(player.item?.title ?? "").font(.yap(.body, .black)).lineLimit(2)
                        }
                        Spacer(minLength: 0)
                    }
                    VStack(spacing: 2) {
                        Bar(part: length > 0 ? player.time / length : 0)
                        HStack {
                            Text(TimeText.clock(player.time))
                            Spacer()
                            Text(TimeText.clock(length)).foregroundStyle(.secondary)
                        }
                        .font(.yap(.caption, .bold)).monospacedDigit()
                    }
                    HStack {
                        Button("Back 15 seconds", systemImage: "gobackward.15") { player.skip(-15) }.frame(width: 44, height: 44)
                        Spacer()
                        PlayButton(size: 54)
                        Spacer()
                        Button("Forward 30 seconds", systemImage: "goforward.30") { player.skip(30) }.frame(width: 44, height: 44)
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .font(.title3)
                    // The system's page: volume with the Digital Crown, and the choice of speaker or headphones.
                    NavigationLink { NowPlayingView() } label: { pill("Volume and output", "speaker.wave.2.fill") }
                    if let next = phone.state.queue?.first {
                        NavigationLink { EpisodesPage(page: .queue) } label: {
                            pill("Up next: \(next.title)", "text.line.first.and.arrowtriangle.forward")
                        }
                    }
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 4)
            }
            .navigationDestination(for: WatchState.Item.self) { EpisodeView(id: $0.id, fallback: $0) }
        }
        // The system fills the close button with the tint.
        .tint(Theme.track)
        .onChange(of: player.item == nil) { _, ended in if ended { dismiss() } }
    }

    private var length: TimeInterval { player.duration > 0 ? player.duration : player.item?.duration ?? 0 }

    private func pill(_ title: String, _ image: String) -> some View {
        Label(title, systemImage: image).font(.yap(.footnote, .bold)).lineLimit(1)
            .padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
            .background(Theme.bubble, in: .rect(cornerRadius: 14))
    }
}
