import YapstractCore
import SwiftUI

struct EpisodeView: View {
    let episode: Episode
    @State private var search = ""
    @State private var transcript: Transcript?

    var body: some View {
        List {
            if search.isEmpty {
                header
                summary
                if !episode.notes.isEmpty {
                    Section("Show notes") { Text(episode.notes).textSelection(.enabled) }
                }
            }
            if let transcript { transcriptSection(transcript) }
        }
        .navigationTitle(episode.podcast?.title ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .modifier(TranscriptSearch(isActive: transcript != nil, text: $search))
        .task(id: episode.transcriptData?.count) { transcript = episode.transcript }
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

    private func transcriptSection(_ transcript: Transcript) -> some View {
        let matches = transcript.matches(search)
        return Section("Transcript") {
            ForEach(matches, id: \.self) { index in
                let segment = transcript.segments[index]
                Button {
                    Player.shared.play(episode, at: segment.start)
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(TimeText.clock(segment.start)).font(.caption.monospacedDigit()).frame(minWidth: 48, alignment: .leading)
                        Text(segment.text).foregroundStyle(Color.primary)
                    }
                }
            }
            if matches.isEmpty { Text("No matches").foregroundStyle(.secondary) }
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
