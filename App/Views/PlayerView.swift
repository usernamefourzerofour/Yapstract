import YapstractCore
import SwiftUI

struct MiniPlayer: View {
    let open: () -> Void
    @State private var player = Player.shared

    var body: some View {
        HStack {
            Button(action: open) {
                Text(player.episode?.title ?? "").font(.subheadline).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
            }
            .accessibilityHint("Opens the player")
            PlayButton().font(.title3)
        }
        .buttonStyle(.plain)
        .padding(.horizontal)
    }
}

private struct PlayButton: View {
    @State private var player = Player.shared

    var body: some View {
        Button(player.isPlaying ? "Pause" : "Play", systemImage: player.isPlaying ? "pause.fill" : "play.fill") { player.toggle() }
            .labelStyle(.iconOnly)
    }
}

struct PlayerView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var player = Player.shared
    /// Set while the user drags the slider.
    @State private var target: TimeInterval?

    var body: some View {
        VStack(spacing: 28) {
            Artwork(url: player.episode?.podcast?.artworkURL, size: 260)
            VStack(spacing: 4) {
                Text(player.episode?.title ?? "").font(.title3.bold()).multilineTextAlignment(.center).lineLimit(3)
                Text(player.episode?.podcast?.title ?? "").foregroundStyle(.secondary)
                if let chapter = player.chapter {
                    Label(chapter.title, systemImage: "list.bullet").font(.subheadline).lineLimit(2).padding(.top, 4)
                        .accessibilityLabel("Chapter: \(chapter.title)")
                }
            }
            VStack {
                Slider(value: Binding { target ?? min(player.time, player.duration) } set: { target = $0 },
                       in: 0...max(player.duration, 1)) {
                    Text("Position")
                } onEditingChanged: { isEditing in
                    if !isEditing, let target {
                        player.seek(to: target)
                        self.target = nil
                    }
                }
                HStack {
                    Text(TimeText.clock(target ?? player.time))
                    Spacer()
                    Text(TimeText.clock(player.duration))
                }
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            HStack(spacing: 44) {
                Button("Back 15 seconds", systemImage: "gobackward.15") { player.skip(-15) }.font(.title)
                PlayButton().font(.system(size: 52))
                Button("Forward 30 seconds", systemImage: "goforward.30") { player.skip(30) }.font(.title)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            Picker("Speed", selection: $player.rate) {
                ForEach(Player.rates, id: \.self) { Text("\(Double($0).formatted())×").tag($0) }
            }
            .pickerStyle(.segmented)
        }
        .padding(24)
        .presentationDragIndicator(.visible)
        .onChange(of: player.episode == nil) { _, ended in if ended { dismiss() } }
    }
}
