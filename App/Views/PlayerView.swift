import SwiftData
import SwiftUI
import YapstractCore

struct MiniPlayer: View {
    let open: () -> Void
    @State private var player = Player.shared

    var body: some View {
        HStack(spacing: 12) {
            Button(action: open) {
                HStack(spacing: 10) {
                    Artwork(url: player.episode?.podcast?.artworkURL, size: 32)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(player.episode?.title ?? "").font(.yap(.subheadline, .bold)).lineLimit(1)
                        MiniProgress()
                    }
                    MiniTimeLeft()
                }
                .contentShape(.rect)
            }
            .accessibilityHint("Opens the player")
            PlayButton().font(.title3)
        }
        .buttonStyle(.plain)
        .padding(.leading, 10).padding(.trailing)
    }
}

// Views of their own, so that only they are drawn again as the time passes.

private struct MiniProgress: View {
    @State private var player = Player.shared

    var body: some View {
        let part = player.duration > 0 ? min(max(player.time / player.duration, 0), 1) : 0
        Capsule().fill(.primary.opacity(0.2))
            .overlay {
                GeometryReader { area in
                    Rectangle().fill(Theme.tongue).frame(width: area.size.width * part)
                }
            }
            .clipShape(.capsule)
            .frame(height: 4)
            .accessibilityHidden(true)
    }
}

private struct MiniTimeLeft: View {
    @State private var player = Player.shared

    var body: some View {
        if player.duration > 0 {
            let left = TimeText.length(player.duration - player.time)
            Text(left).font(.yap(.footnote, .bold)).foregroundStyle(.secondary).monospacedDigit().fixedSize()
                .accessibilityLabel("\(left) left")
        }
    }
}

private struct PlayButton: View {
    @State private var player = Player.shared

    var body: some View {
        Button(player.isPlaying ? "Pause" : "Play", systemImage: player.isPlaying ? "pause.fill" : "play.fill") { player.toggle() }
            .labelStyle(.iconOnly)
    }
}

private struct PlayerPill: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(.yap(.subheadline, .bold))
            .padding(.horizontal, 14).frame(minHeight: 44)
            .background(Theme.bubble, in: .rect(cornerRadius: 14))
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
                HStack(spacing: 10) {
                    queueButton
                    sleepMenu
                }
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

    private var queueButton: some View {
        Button { showsQueue = true } label: {
            HStack {
                Image(systemName: "text.line.first.and.arrowtriangle.forward")
                Text(queue.first.map { "Up next: \($0.title)" } ?? "Up next").lineLimit(1)
                Spacer(minLength: 0)
                if !queue.isEmpty { Text(queue.count, format: .number).monospacedDigit() }
            }
            .modifier(PlayerPill())
        }
        .buttonStyle(.plain)
    }

    private var sleepMenu: some View {
        Menu {
            Picker("Sleep timer", selection: $player.sleepTimer) {
                Text("Off").tag(Player.SleepTimer?.none)
                Text("End of episode").tag(Player.SleepTimer?.some(.endOfEpisode))
            }
            ForEach([5, 15, 30, 45, 60], id: \.self) { minutes in
                Button("\(minutes) minutes") { player.sleepTimer = .at(.now + TimeInterval(minutes * 60)) }
            }
        } label: {
            HStack {
                Image(systemName: player.sleepTimer == nil ? "moon.zzz" : "moon.zzz.fill")
                switch player.sleepTimer {
                case .at(let end): Text(timerInterval: Date.now...max(end, .now)).monospacedDigit()
                case .endOfEpisode: Text("At the end")
                case nil: EmptyView()
                }
            }
            .modifier(PlayerPill())
        }
        .menuOrder(.fixed)
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel("Sleep timer")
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
                        Group {
                            // Yellow is Yapstract's, like on the episode's page.
                            if chapter.isFromPodcast { Text(TimeText.clock(chapter.start)).monospacedDigit() } else { TimePill(time: chapter.start) }
                        }
                        .frame(minWidth: 62, alignment: .leading)
                        Text(chapter.title)
                        Spacer(minLength: 0)
                    }
                    // One weight for all: a bolder one wraps differently, so the text would jump.
                    .font(.yap(.body, .medium))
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
        let start = player.chapters[index].start
        // Two can start at the same time.
        let before = player.chapters.last { $0.start < start }?.start ?? 0
        player.seek(to: player.time - start < 3 ? before : start)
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
