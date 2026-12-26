import Foundation
import FoundationModels
import YapstractCore

@Generable
struct SectionNotes {
    @Guide(description: "The most important facts, claims or stories in this part, one short English sentence each", .count(1...3))
    var notes: [String]
}

@Generable
struct SummaryDraft {
    @Guide(description: "What the episode is about and what it concludes, in 2 to 3 English sentences")
    var overview: String
    @Guide(description: "The main points of the whole episode, in the order they come", .count(3...5))
    var keyPoints: [Point]

    @Generable
    struct Point {
        @Guide(description: "One English sentence")
        var text: String
        @Guide(description: "The number of the section the point comes from")
        var section: Int
    }
}

enum SummaryError: LocalizedError {
    case unavailable(String)
    case refused

    var errorDescription: String? {
        switch self {
        case .unavailable(let reason): reason
        case .refused: "Apple's language model declined to summarise this episode."
        }
    }
}

/// Summarises with Apple's on-device model. Its context is small (4,096 tokens), so an episode is read in
/// parts: notes are taken on each part, and the summary is written from the notes.
struct Summarizer {
    private struct Section {
        var start: TimeInterval
        var text: String
    }

    private let maxCharacters = 6_000
    private let model = SystemLanguageModel(useCase: .general, guardrails: .permissiveContentTransformations)

    func summarize(_ transcript: YapstractCore.Transcript, title: String, podcast: String,
                   progress: @Sendable (Double) -> Void) async throws -> EpisodeSummary {
        try checkAvailability()
        var isPartial = false
        var sections: [Section] = []
        let chunks = transcript.chunks(maxCharacters: maxCharacters)
        for (index, chunk) in chunks.enumerated() {
            // One extra step for writing the summary from the notes.
            progress(Double(index) / Double(chunks.count + 1))
            let notes = try await self.notes(on: chunk.text)
            isPartial = isPartial || notes.isPartial
            if !notes.text.isEmpty { sections.append(Section(start: chunk.start, text: notes.text)) }
        }
        progress(Double(chunks.count) / Double(chunks.count + 1))
        guard !sections.isEmpty else { throw SummaryError.refused }

        // Very long episodes: take notes on the notes until they fit in one prompt.
        while sections.count > 1, sections.map(\.text.count).reduce(0, +) > maxCharacters {
            var shorter: [Section] = []
            for start in stride(from: 0, to: sections.count, by: 3) {
                let group = sections[start..<min(start + 3, sections.count)]
                let notes = try await self.notes(on: group.map(\.text).joined(separator: "\n"))
                isPartial = isPartial || notes.isPartial
                if !notes.text.isEmpty { shorter.append(Section(start: group.first!.start, text: notes.text)) }
            }
            guard !shorter.isEmpty else { throw SummaryError.refused }
            sections = shorter
        }

        let session = LanguageModelSession(model: model, instructions: """
            You write summaries of podcast episodes from notes. Always write in English, whatever language the notes \
            are in. Use only what the notes say. Leave out advertisements and sponsors.
            """)
        let numbered = sections.enumerated().map { "Section \($0.offset + 1):\n\($0.element.text)" }.joined(separator: "\n\n")
        do {
            let draft = try await session.respond(to: "Podcast: \(podcast)\nEpisode: \(title)\n\n\(numbered)",
                                                  generating: SummaryDraft.self).content
            let points = draft.keyPoints.map { point in
                KeyPoint(text: point.text,
                         start: sections.indices.contains(point.section - 1) ? sections[point.section - 1].start : nil)
            }
            return EpisodeSummary(overview: draft.overview, keyPoints: points, isPartial: isPartial)
        } catch let error as LanguageModelSession.GenerationError where Self.isRefusal(error) {
            throw SummaryError.refused
        }
    }

    /// Notes on one part. A part the model refuses is left out and reported as partial.
    private func notes(on text: String) async throws -> (text: String, isPartial: Bool) {
        try Task.checkCancellation()
        let session = LanguageModelSession(model: model, instructions: """
            You take notes on a part of a podcast transcript. Always write in English, whatever language the \
            transcript is in. Use only what the transcript says. Skip advertisements and sponsors.
            """)
        do {
            let notes = try await session.respond(to: text, generating: SectionNotes.self).content.notes
            return (notes.joined(separator: "\n"), false)
        } catch let error as LanguageModelSession.GenerationError {
            if case .exceededContextWindowSize = error, text.count > 500 {
                // Some languages use more tokens per character: read the part in halves.
                let halves = YapstractCore.Transcript(segments: [TranscriptSegment(start: 0, text: text)]).chunks(maxCharacters: text.count / 2 + 1)
                var combined = (text: "", isPartial: false)
                for half in halves {
                    let notes = try await self.notes(on: half.text)
                    combined.text += (combined.text.isEmpty || notes.text.isEmpty ? "" : "\n") + notes.text
                    combined.isPartial = combined.isPartial || notes.isPartial
                }
                return combined
            }
            if Self.isRefusal(error) { return ("", true) }
            throw error
        }
    }

    private static func isRefusal(_ error: LanguageModelSession.GenerationError) -> Bool {
        switch error {
        case .guardrailViolation, .refusal, .unsupportedLanguageOrLocale: true
        default: false
        }
    }

    private func checkAvailability() throws {
        switch model.availability {
        case .available:
            return
        case .unavailable(.appleIntelligenceNotEnabled):
            throw SummaryError.unavailable("Turn on Apple Intelligence in Settings to get summaries, then try again.")
        case .unavailable(.deviceNotEligible):
            throw SummaryError.unavailable("Summaries need an iPhone with Apple Intelligence (iPhone 15 Pro or newer).")
        case .unavailable(.modelNotReady):
            throw SummaryError.unavailable("Apple Intelligence is still being downloaded. Try again later.")
        case .unavailable:
            throw SummaryError.unavailable("Apple Intelligence is not available right now.")
        }
    }
}
