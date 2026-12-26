import SwiftData
import SwiftUI
import YapstractCore

struct MiniPlayer: View {
    let open: () -> Void
    @State private var player = Player.shared

    var body: some View {
        HStack {
            Button(action: open) {
                Text(player.episode?.title ?? "").font(.yap(.subheadline, .bold)).lineLimit(1)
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
    @Query(Library.queued) private var queue: [Episode]
    @State private var showsQueue = false
    /// Set while the user drags the slider.
    @State private var target: TimeInterval?

    /// Follows the finger, to find a chapter by dragging.
    private var chapterIndex: Int? { player.chapters.lastIndex { $0.start <= target ?? player.time } }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                Artwork(url: player.episode?.podcast?.artworkURL, size: 236)
                VStack(spacing: 4) {
                    Text(player.episode?.podcast?.title ?? "").font(.yap(.subheadline, .bold)).foregroundStyle(.secondary)
                    Text(player.episode?.title ?? "").font(.yap(.title2, .black)).multilineTextAlignment(.center).lineLimit(3)
                }
                timeline
                controls
                Picker("Speed", selection: $player.rate) {
                    ForEach(Player.rates, id: \.self) { Text("\(Double($0).formatted())×").tag($0) }
                }
                .pickerStyle(.segmented)
                Button { showsQueue = true } label: {
                    HStack {
                        Image(systemName: "text.line.first.and.arrowtriangle.forward")
                        Text(queue.first.map { "Up next: \($0.title)" } ?? "Up next").lineLimit(1)
                        Spacer(minLength: 0)
                        if !queue.isEmpty { Text(queue.count, format: .number).monospacedDigit() }
                    }
                    .font(.yap(.subheadline, .bold))
                    .padding(.horizontal, 14).frame(minHeight: 44)
                    .background(Theme.bubble, in: .rect(cornerRadius: 14))
                }
                .buttonStyle(.plain)
                if !player.chapters.isEmpty { chapterList }
            }
            .padding(24)
        }
        .sheet(isPresented: $showsQueue) { QueueView() }
        .presentationDragIndicator(.visible)
        .presentationBackground(Theme.paper)
        .onChange(of: player.episode == nil) { _, ended in if ended { dismiss() } }
    }

    private var timeline: some View {
        VStack(spacing: 2) {
            if let chapterIndex {
                Text(player.chapters[chapterIndex].title).font(.yap(.subheadline, .bold)).lineLimit(1)
                    .accessibilityLabel("Chapter: \(player.chapters[chapterIndex].title)")
            }
            let position = Binding { target ?? min(player.time, player.duration) } set: { target = $0 }
            if player.chapters.count > 1, player.duration > 0 {
                ChapterBar(time: position, duration: player.duration, chapters: player.chapters, onEditingChanged: seek)
            } else {
                Slider(value: position, in: 0...max(player.duration, 1)) {
                    Text("Position")
                } onEditingChanged: {
                    seek(isEditing: $0)
                }
            }
            HStack {
                Text(TimeText.clock(target ?? player.time))
                Spacer()
                Text(TimeText.clock(player.duration)).foregroundStyle(.secondary)
            }
            .font(.yap(.footnote, .bold)).monospacedDigit()
        }
    }

    private var controls: some View {
        HStack {
            if player.chapters.count > 1 {
                Button("Previous chapter", systemImage: "backward.end.fill") { previousChapter() }.font(.title3)
                Spacer()
            }
            Button("Back 15 seconds", systemImage: "gobackward.15") { player.skip(-15) }.font(.title)
            Spacer()
            PlayButton().font(.system(size: 30))
                .foregroundStyle(Theme.buttonLabel)
                .frame(width: 72, height: 72)
                .background(Theme.button, in: .circle)
            Spacer()
            Button("Forward 30 seconds", systemImage: "goforward.30") { player.skip(30) }.font(.title)
            if player.chapters.count > 1 {
                Spacer()
                Button("Next chapter", systemImage: "forward.end.fill") { nextChapter() }.font(.title3)
                    .disabled(chapterIndex == player.chapters.count - 1)
            }
        }
        .frame(maxWidth: 320)
        .labelStyle(.iconOnly)
        .buttonStyle(.plain)
    }

    private var chapterList: some View {
        VStack(alignment: .leading, spacing: 2) {
            SectionTitle("Chapters").padding(.bottom, 4)
            ForEach(Array(player.chapters.enumerated()), id: \.offset) { index, chapter in
                let isCurrent = index == chapterIndex
                Button {
                    player.seek(to: chapter.start)
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(TimeText.clock(chapter.start)).monospacedDigit().frame(minWidth: 50, alignment: .leading)
                        Text(chapter.title)
                        Spacer(minLength: 0)
                    }
                    .font(.yap(.body, isCurrent ? .heavy : .medium))
                    .foregroundStyle(isCurrent ? Theme.ink : Color.primary)
                    .padding(.horizontal, 14).padding(.vertical, 8).frame(minHeight: 44)
                    .background(isCurrent ? Theme.sun : .clear, in: .rect(cornerRadius: 14))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isCurrent ? .isSelected : [])
            }
            .padding(.horizontal, -14)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Goes to the start of this chapter, or to the one before within its first seconds.
    private func previousChapter() {
        guard let index = chapterIndex else { return player.seek(to: 0) }
        let isAtStart = player.time - player.chapters[index].start < 3
        player.seek(to: isAtStart ? (index > 0 ? player.chapters[index - 1].start : 0) : player.chapters[index].start)
    }

    private func nextChapter() {
        let next = (chapterIndex ?? -1) + 1
        if player.chapters.indices.contains(next) { player.seek(to: player.chapters[next].start) }
    }

    private func seek(isEditing: Bool) {
        guard !isEditing, let target else { return }
        player.seek(to: target)
        self.target = nil
    }
}
