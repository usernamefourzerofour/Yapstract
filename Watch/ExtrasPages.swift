import SwiftUI
import YapstractCore

struct ChapterRow: View {
    let entry: ChapterList.Entry
    var isCurrent = false
    let play: (TimeInterval) -> Void

    var body: some View {
        if let start = entry.start {
            Button { play(start) } label: {
                VStack(alignment: .leading, spacing: 4) {
                    // Yellow is Yapstract's, as on the iPhone.
                    if entry.isFromPodcast {
                        Text(TimeText.clock(start)).font(.yap(.caption, .heavy)).monospacedDigit().foregroundStyle(isCurrent ? Theme.ink : .secondary)
                    } else {
                        TimePill(time: start)
                    }
                    Text(entry.text).font(.yap(.body))
                }
                .padding(.vertical, 4)
            }
            .foregroundStyle(isCurrent ? Theme.ink : .primary)
        } else {
            Text("• " + entry.text).font(.yap(.body)).padding(.vertical, 4)
        }
    }
}

/// The chapters of the episode in the player.
struct ChaptersPage: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(WatchPlayer.self) private var player
    @Environment(PhoneLink.self) private var phone
    let entries: [ChapterList.Entry]

    var body: some View {
        let current = entries.lastIndex { ($0.start ?? .infinity) <= player.time }
        ScrollViewReader { list in
            List {
                if entries.isEmpty { none }
                ForEach(entries.enumerated(), id: \.offset) { index, entry in
                    ChapterRow(entry: entry, isCurrent: index == current) {
                        player.seek(to: $0)
                        dismiss()
                    }
                    .listRowBackground(RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(index == current ? Theme.sun : Theme.bubble))
                }
            }
            .onAppear { if let current { list.scrollTo(current, anchor: .center) } }
        }
        .page(Theme.paper)
        .pageTitle("Chapters")
    }

    /// Without chapters from the podcast, they come with the summary.
    @ViewBuilder private var none: some View {
        let item = player.item.map { phone.state.item($0.id) ?? $0 }
        Group {
            if let item, item.overview == nil {
                Text("No chapters yet. They come with the Yapstract.").font(.yap(.body))
                SummaryRequest(item: item)
            } else {
                Text("This episode has no chapters.").font(.yap(.body))
            }
        }
        .listRowBackground(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.bubble))
    }
}

struct NotesPage: View {
    let text: String

    var body: some View {
        ScrollView {
            // In paragraphs, so that only those on the screen are laid out.
            LazyVStack(alignment: .leading, spacing: 8) {
                ForEach(text.split(separator: "\n").enumerated(), id: \.offset) { _, line in Text(line) }
            }
            .font(.yap(.body))
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .roomForMiniPlayer()
        .page(Theme.paper)
        .pageTitle("Show notes")
    }
}
