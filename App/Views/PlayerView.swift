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
                // Follows the finger, to find a chapter by dragging.
                if let chapter = player.chapters.last(where: { $0.start <= target ?? player.time }) {
                    Menu {
                        ForEach(player.chapters, id: \.self) { item in
                            Button {
                                player.seek(to: item.start)
                            } label: {
                                Text(item.title)
                                Text(TimeText.clock(item.start))
                                if item == chapter { Image(systemName: "checkmark") }
                            }
                        }
                    } label: {
                        Label(chapter.title, systemImage: "list.bullet").font(.subheadline).lineLimit(2)
                            .frame(minHeight: 44)
                    }
                    .menuOrder(.fixed)
                    .tint(.primary)
                    .accessibilityLabel("Chapter: \(chapter.title)")
                }
            }
            VStack {
                let position = Binding { target ?? min(player.time, player.duration) } set: { target = $0 }
                if player.chapters.count > 1, player.duration > 0 {
                    ChapterBar(time: position, duration: player.duration, chapters: player.chapters, onEditingChanged: seek)
                } else {
                    Slider(value: position, in: 0...max(player.duration, 1)) {
                        Text("Position")
                    } onEditingChanged: {
                        seek($0)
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

    private func seek(isEditing: Bool) {
        guard !isEditing, let target else { return }
        player.seek(to: target)
        self.target = nil
    }
}
