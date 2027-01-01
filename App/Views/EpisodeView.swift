import YapstractCore
import SwiftUI

struct EpisodeView: View {
    let episode: Episode
    let open: (Podcast) -> Void
    @State private var search = ""
    @FocusState private var isSearching: Bool
    @State private var transcript: Transcript?
    @State private var chapters: [Chapter] = []
    @State private var notes: AttributedString?

    var body: some View {
        ScrollViewReader { page in
            list.onChange(of: isSearching) { _, isSearching in
                // To the top, so there is room for the results above the keyboard.
                guard isSearching else { return }
                Task { withAnimation { page.scrollTo(Self.searchID, anchor: .top) } }
            }
        }
    }

    private static let searchID = "search"

    private var list: some View {
        List {
            header
            summary
            chapterSection
            if !episode.notes.isEmpty {
                Section {
                    Text(notes ?? AttributedString(episode.notes)).font(.yap(.body)).textSelection(.enabled)
                } header: {
                    SectionTitle("Show notes")
                }
                .listRowBackground(Theme.bubble)
            }
            if let transcript { transcriptSection(transcript) }
            if isSearching || !search.isEmpty {
                // Keeps the search field in its place when there are few results. The height is fixed, because one that
                // follows the list's own size made the list lay itself out for ever, and the app crashed.
                Color.clear.frame(height: 700).listRowBackground(Color.clear).accessibilityHidden(true)
            }
        }
        .scrollDismissesKeyboard(.immediately)
        .navigationTitle(episode.podcast?.title ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .page()
        .task(id: [episode.notes.hashValue, episode.noteLinksData.hashValue]) { notes = linkedNotes }
        .task(id: episode.transcriptData) {
            let decoded = await Self.decodeTranscript(episode.transcriptData)
            if !Task.isCancelled { transcript = decoded }
        }
        .task(id: episode.fileName) {
            chapters = episode.chapters
            await ChapterLoader.load(for: episode)
            chapters = episode.chapters
        }
    }

    @concurrent nonisolated private static func decodeTranscript(_ data: Data?) async -> Transcript? {
        data.flatMap { try? JSONDecoder().decode(Transcript.self, from: $0) }
    }

    /// One card in two parts: the title, and below it the date, the play button and the podcast.
    private var header: some View {
        Section {
            VStack(alignment: .leading, spacing: 20) {
                Text(episode.title).font(.yap(.title, .black))
                // The date and the picture start on the same line.
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 14) {
                        details.font(.yap(.subheadline)).lineLimit(1).minimumScaleFactor(0.8)
                        HStack(spacing: 8) {
                            playButton
                            queueButton
                            saveButton
                        }
                    }
                    if let podcast = episode.podcast { podcastButton(podcast) }
                }
            }
            .padding(.vertical, 8)
            .foregroundStyle(Theme.ink)
        }
        .listRowBackground(Theme.sun)
    }

    private var details: Text {
        let date = Text(episode.published, format: .dateTime.day().month(.wide).year())
        guard let duration = episode.duration else { return date }
        return Text("\(date) · \(TimeText.length(duration))")
    }

    private var playButton: some View {
        let isPlaying = Player.shared.isPlaying(episode)
        return Button {
            Player.shared.toggle(episode)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                if isPlaying {
                    Text("Pause")
                } else if episode.position > 0, let duration = episode.duration {
                    let left = TimeText.length(duration - episode.position)
                    ViewThatFits(in: .horizontal) {
                        Text("\(left) left")
                        Text(left)
                    }
                } else {
                    Text(episode.position > 0 ? TimeText.clock(episode.position) : "Play")
                }
            }
            .lineLimit(1).minimumScaleFactor(0.8)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(Theme.ink, in: .capsule)
        }
        .buttonStyle(.plain)
        .font(.yap(.body, .heavy))
        .foregroundStyle(Theme.sun)
        .accessibilityLabel(isPlaying ? "Pause" : episode.position > 0 ? "Continue at \(TimeText.clock(episode.position))" : "Play")
    }

    private var queueButton: some View {
        let isQueued = episode.queuePosition != nil
        return roundButton(isQueued ? "Remove from queue" : "Queue",
                           symbol: isQueued ? "text.badge.checkmark" : "text.line.first.and.arrowtriangle.forward") {
            Library.shared.toggleQueued(episode)
        }
    }

    private var saveButton: some View {
        roundButton(episode.isSaved ? "Remove from saved" : "Save", symbol: episode.isSaved ? "bookmark.fill" : "bookmark") {
            Library.shared.toggleSaved(episode)
        }
    }

    private func roundButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 18, weight: .bold))
                .frame(width: 46, height: 46)
                .background(Theme.ink.opacity(0.11), in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    /// The podcast's picture and name, which open its page.
    private func podcastButton(_ podcast: Podcast) -> some View {
        Button { open(podcast) } label: {
            VStack(spacing: 6) {
                Artwork(url: podcast.artworkURL, size: 84)
                Text(podcast.title).font(.yap(.footnote, .bold)).lineLimit(2).multilineTextAlignment(.center)
                    // The row would else cut it to one line.
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(width: 92)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    /// The podcast's language, when the summary is in another one. Older summaries are always in English.
    private var otherLanguage: String? {
        guard let summary = episode.summary, let podcast = episode.podcast else { return nil }
        let language = Processor.shared.summarizer.language(for: podcast.language)
        guard language != summary.language ?? "en" else { return nil }
        return Locale(identifier: "en").localizedString(forLanguageCode: language)
    }

    @ViewBuilder private var summary: some View {
        Section {
            if let summary = episode.summary {
                Text(summary.details ?? summary.overview).font(.yap(.body)).textSelection(.enabled)
                if summary.isPartial {
                    Text("Some parts of the episode could not be summarised.").font(.yap(.footnote)).foregroundStyle(.secondary)
                }
                if episode.transcriptData != nil {
                    Button(otherLanguage.map { "Write it in \($0)" } ?? "Summarise again",
                           systemImage: otherLanguage == nil ? "arrow.clockwise" : "character.bubble") {
                        // The transcript is still there, so only the summary is made again.
                        episode.summary = nil
                        Library.shared.download(episode)
                    }
                }
            } else {
                switch episode.stage {
                case .new, .done:
                    Button("Download and summarise", systemImage: "arrow.down.circle") { Library.shared.download(episode) }
                case .failed:
                    Text(episode.failure ?? "Something went wrong.")
                    Button("Try again", systemImage: "arrow.clockwise") { Library.shared.download(episode) }
                default:
                    HStack(spacing: 12) {
                        if episode.progress == nil, !episode.isWaitingForPower { ProgressView() }
                        EpisodeProgress(episode: episode)
                    }
                    .padding(.vertical, 4)
                    if episode.isWaitingForPower {
                        Button("Start now", systemImage: "bolt.fill") { Library.shared.download(episode) }
                    }
                }
            }
        } header: {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                SectionTitle("The Yapstract")
                Text("(the short version)").font(.yap(.subheadline)).foregroundStyle(.secondary).textCase(nil)
            }
            .accessibilityElement(children: .combine)
        }
        .font(.yap(.body))
        .listRowBackground(Theme.bubble)
    }

    /// The show notes with the podcast's own links, and with addresses written as text made into links.
    private var linkedNotes: AttributedString {
        let plain = episode.notes
        var result = AttributedString(plain)
        let end = result.unicodeScalars.count
        for link in episode.noteLinks where link.start >= 0 && link.start + link.length <= end {
            let start = result.unicodeScalars.index(result.startIndex, offsetBy: link.start)
            result[start..<result.unicodeScalars.index(start, offsetBy: link.length)].link = link.url
        }
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        for match in detector?.matches(in: plain, range: NSRange(plain.startIndex..., in: plain)) ?? [] {
            guard let url = match.url, let range = Range(match.range, in: plain).flatMap({ Range($0, in: result) }),
                  result[range].runs.allSatisfy({ $0.link == nil }) else { continue }
            result[range].link = url
        }
        // The links have the colour of the text.
        for run in result.runs where run.link != nil { result[run.range].underlineStyle = .single }
        return result
    }

    @ViewBuilder private var chapterSection: some View {
        let entries = episode.chapterList(with: chapters).entries
        if !entries.isEmpty {
            Section {
                ForEach(entries, id: \.self) { entry in
                    Button {
                        Player.shared.play(episode, at: entry.start)
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Group {
                                if let start = entry.start {
                                    // Yellow is Yapstract's.
                                    if entry.isFromPodcast {
                                        Text(TimeText.clock(start)).font(.yap(.footnote, .bold)).monospacedDigit()
                                    } else {
                                        TimePill(time: start)
                                    }
                                }
                            }
                            .frame(minWidth: 62, alignment: .leading)
                            Text(entry.text).font(.yap(.body)).foregroundStyle(Color.primary)
                        }
                    }
                    .disabled(entry.start == nil)
                }
            } header: {
                SectionTitle("Chapters")
            }
            .listRowBackground(Theme.bubble)
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("Search the transcript", text: $search)
                .focused($isSearching)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .frame(minHeight: 44)
            if !search.isEmpty {
                Button("Clear", systemImage: "xmark.circle.fill") { search = "" }
                    .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
                    .frame(minWidth: 32, minHeight: 44)
            }
        }
        .font(.yap(.body))
        .padding(.leading, 14).padding(.trailing, 8)
        .background(Theme.track.opacity(0.5), in: .capsule)
    }

    private func transcriptSection(_ transcript: Transcript) -> some View {
        func row(_ segment: TranscriptSegment) -> some View {
            TimedRow(start: segment.start, text: segment.text) { Player.shared.play(episode, at: segment.start) }
        }
        return Section {
            searchField.id(Self.searchID)
            if search.trimmingCharacters(in: .whitespaces).isEmpty {
                ForEach(transcript.segments.indices, id: \.self) { index in row(transcript.segments[index]) }
            } else {
                let matches = transcript.matches(search)
                ForEach(matches, id: \.self) { index in row(transcript.segments[index]) }
                if matches.isEmpty { Text("No matches").font(.yap(.body)).foregroundStyle(.secondary) }
            }
        } header: {
            SectionTitle("Transcript")
        }
        .listRowBackground(Theme.bubble)
    }
}

private struct TimedRow: View {
    let start: TimeInterval
    let text: String
    let play: () -> Void

    var body: some View {
        Button(action: play) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(TimeText.clock(start)).font(.yap(.footnote, .bold)).monospacedDigit().frame(minWidth: 50, alignment: .leading)
                Text(text).font(.yap(.body)).foregroundStyle(Color.primary)
            }
        }
    }
}
