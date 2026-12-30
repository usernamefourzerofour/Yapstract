import SwiftUI
import WatchKit
import YapstractCore

/// How far the iPhone is with the summary of an episode that has none, and a button to ask for it.
struct SummaryRequest: View {
    @Environment(PhoneLink.self) private var phone
    let item: WatchState.Item

    var body: some View {
        let isAsked = phone.asked.contains(item.id)
        Text(isAsked ? "Asked your iPhone" : item.status.isEmpty ? "No summary yet" : item.status)
            .font(.yap(.body)).foregroundStyle(.secondary)
        if item.canSummarize == true, !isAsked {
            Button("Yapstract it now", systemImage: "text.bubble.fill") {
                WKInterfaceDevice.current().play(.click)
                phone.summarize(item.id)
            }
            .font(.yap(.body, .bold))
        }
    }
}

struct EpisodeView: View {
    @Environment(PhoneLink.self) private var phone
    @Environment(WatchPlayer.self) private var player
    @Environment(WatchDownloads.self) private var downloads
    let id: String
    let fallback: WatchState.Item
    let openPodcast: () -> Void
    @State private var extras: EpisodeExtras?
    @State private var isLoading = true
    /// On the 40 and 41 mm watches a large picture would break the words of the title.
    private let isSmall = WKInterfaceDevice.current().screenBounds.height < 220

    /// The latest version, so a summary that arrives while the page is open shows up.
    private var item: WatchState.Item {
        guard let latest = phone.state.item(id), latest.overview != nil || fallback.overview == nil else { return fallback }
        return latest
    }

    var body: some View {
        List {
            header
            Section {
                summary
            } header: {
                VStack(alignment: .leading, spacing: 0) {
                    Text("The Yapstract").font(.yap(.headline, .heavy)).foregroundStyle(.primary)
                    Text("(the short version)").font(.yap(.caption)).foregroundStyle(.secondary)
                }
                .textCase(nil)
                .accessibilityElement(children: .combine)
            }
            .listRowBackground(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.bubble))
            if !chapters.isEmpty {
                Section {
                    ForEach(chapters, id: \.self) { entry in ChapterRow(entry: entry) { player.play(item, at: $0) } }
                } header: {
                    Text("Chapters").font(.yap(.headline, .heavy)).foregroundStyle(.primary).textCase(nil)
                }
                .listRowBackground(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.bubble))
            }
            Section { notes }
                .listRowBackground(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.bubble))
            Section { actions }
                .font(.yap(.body, .bold))
                .listRowBackground(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.bubble))
        }
        .roomForMiniPlayer()
        .page(Theme.paper)
        .pageTitle(item.podcast)
        .task {
            extras = phone.storedExtras(of: id)
            // Again when it is there already: the iPhone may have found chapters since.
            extras = await phone.loadExtras(of: id) ?? extras
            isLoading = false
        }
    }

    private var chapters: [ChapterList.Entry] { EpisodeExtras.entries(extras, points: item.keyPoints) }

    @ViewBuilder private var notes: some View {
        if let extras {
            if extras.notes.isEmpty {
                Text("No show notes").font(.yap(.body)).foregroundStyle(.secondary)
            } else {
                NavigationLink { NotesPage(text: extras.notes) } label: { Label("Show notes", systemImage: "doc.plaintext") }
                    .font(.yap(.body, .bold))
            }
        } else if isLoading {
            HStack { Text("Show notes").font(.yap(.body, .bold)); Spacer(); ProgressView().frame(width: 24, height: 24) }
        } else {
            Text("Show notes need your iPhone nearby.").font(.yap(.footnote)).foregroundStyle(.secondary)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                Text(item.title).font(.yap(.title3, .black))
                Spacer(minLength: 0)
                Button(action: openPodcast) { Artwork(url: item.artworkURL, size: isSmall ? 30 : 44) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.podcast)
            }
            item.details.font(.yap(.footnote))
            Button {
                player.toggle(item)
            } label: {
                HStack {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    Text(playTitle).lineLimit(1).minimumScaleFactor(0.8)
                }
                .font(.yap(.body, .heavy))
                .foregroundStyle(Theme.sun)
                .padding(.horizontal, 14).frame(minHeight: 40)
                .background(Theme.ink, in: .capsule)
            }
            .buttonStyle(.plain)
            .padding(.top, 2)
        }
        .foregroundStyle(Theme.ink)
        .padding(.vertical, 8)
        .listRowBackground(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.sun))
    }

    private var isPlaying: Bool { player.isPlaying(id) }

    private var playTitle: String {
        if isPlaying { return "Pause" }
        let position = player.item?.id == id ? player.time : phone.position(of: item)
        return position > 0 ? "Continue at \(TimeText.clock(position))" : "Play"
    }

    @ViewBuilder private var summary: some View {
        if let overview = item.overview {
            Text(item.longText ?? overview).font(.yap(.body))
        } else {
            SummaryRequest(item: item)
        }
    }

    @ViewBuilder private var actions: some View {
        let isQueued = phone.isQueued(id)
        let isSaved = phone.isSaved(id)
        Button(isQueued ? "Remove from queue" : "Add to queue", systemImage: isQueued ? "text.badge.minus" : "text.badge.plus") {
            phone.setQueued(!isQueued, item)
        }
        Button(isSaved ? "Remove from saved" : "Save", systemImage: isSaved ? "bookmark.slash" : "bookmark") {
            phone.setSaved(!isSaved, item)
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
    }
}
