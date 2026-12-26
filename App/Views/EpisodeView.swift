import YapstractCore
import SwiftUI

struct EpisodeView: View {
    let episode: Episode
    @State private var search = ""
    @State private var transcript: Transcript?
    @State private var chapters: [Chapter] = []
    @State private var notes: AttributedString?

    var body: some View {
        List {
            if search.isEmpty {
                header
                summary
                if !chapters.isEmpty { chapterSection }
                if !episode.notes.isEmpty {
                    Section("Show notes") { Text(notes ?? AttributedString(episode.notes)).textSelection(.enabled) }
                }
            }
            if let transcript { transcriptSection(transcript) }
        }
        .navigationTitle(episode.podcast?.title ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .modifier(TranscriptSearch(isActive: transcript != nil, text: $search))
        .task(id: [episode.notes.hashValue, episode.noteLinksData.hashValue]) { notes = linkedNotes }
        .task(id: episode.transcriptData?.count) { transcript = episode.transcript }
        .task(id: episode.fileName) {
            chapters = episode.chapters
            await ChapterLoader.load(for: episode)
            chapters = episode.chapters
        }
    }

    private var header: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Text(episode.title).font(.title2.bold())
                Text(episode.published, format: .dateTime.day().month(.wide).year()).foregroundStyle(.secondary)
                Button {
                    Player.shared.play(episode)
                } label: {
                    // Not a Label: a list tints its icon blue, which is invisible on the blue button.
                    HStack {
                        Image(systemName: "play.fill")
                        Text(episode.position > 0 ? "Continue at \(TimeText.clock(episode.position))" : "Play")
                    }
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .listRowSeparator(.hidden)
    }

    @ViewBuilder private var summary: some View {
        Section("Summary") {
            if let summary = episode.summary {
                Text(summary.overview).textSelection(.enabled)
                ForEach(summary.keyPoints, id: \.self) { point in
                    Button {
                        Player.shared.play(episode, at: point.start)
                    } label: {
                        HStack(alignment: .firstTextBaseline) {
                            Text(point.text).foregroundStyle(Color.primary)
                            Spacer()
                            if let start = point.start { Text(TimeText.clock(start)).font(.caption.monospacedDigit()) }
                        }
                    }
                    .disabled(point.start == nil)
                }
                if summary.isPartial {
                    Text("Some parts of the episode could not be summarised.").font(.caption).foregroundStyle(.secondary)
                }
            } else {
                switch episode.stage {
                case .new, .done:
                    Button("Download and summarise", systemImage: "arrow.down.circle") { Library.shared.download(episode) }
                case .failed:
                    Text(episode.failure ?? "Something went wrong.")
                    Button("Try again", systemImage: "arrow.clockwise") { Library.shared.download(episode) }
                default:
                    if let progress = episode.progress {
                        ProgressView(value: progress) {
                            HStack {
                                Text(episode.statusText)
                                Spacer()
                                Text(progress, format: .percent.precision(.fractionLength(0))).monospacedDigit()
                            }
                            .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    } else {
                        HStack(spacing: 12) {
                            ProgressView()
                            Text(episode.statusText).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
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
        return result
    }

    private var chapterSection: some View {
        Section("Chapters") {
            ForEach(chapters, id: \.self) { chapter in
                TimedRow(start: chapter.start, text: chapter.title) { Player.shared.play(episode, at: chapter.start) }
            }
        }
    }

    private func transcriptSection(_ transcript: Transcript) -> some View {
        let matches = transcript.matches(search)
        return Section("Transcript") {
            ForEach(matches, id: \.self) { index in
                let segment = transcript.segments[index]
                TimedRow(start: segment.start, text: segment.text) { Player.shared.play(episode, at: segment.start) }
            }
            if matches.isEmpty { Text("No matches").foregroundStyle(.secondary) }
        }
    }
}

private struct TimedRow: View {
    let start: TimeInterval
    let text: String
    let play: () -> Void

    var body: some View {
        Button(action: play) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(TimeText.clock(start)).font(.caption.monospacedDigit()).frame(minWidth: 48, alignment: .leading)
                Text(text).foregroundStyle(Color.primary)
            }
        }
    }
}

private struct TranscriptSearch: ViewModifier {
    let isActive: Bool
    @Binding var text: String

    func body(content: Content) -> some View {
        if isActive { content.searchable(text: $text, prompt: "Search the transcript") } else { content }
    }
}
