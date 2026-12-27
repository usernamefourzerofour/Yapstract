import Foundation
import FoundationModels
import YapstractCore

@Generable
struct SectionNotes {
    @Guide(description: "The most important facts, claims or stories in this part, one short sentence each", .count(1...3))
    var notes: [String]
}

@Generable
struct SummaryDraft {
    @Guide(description: "What the episode is about and what it concludes, in 2 to 3 sentences")
    var overview: String
    @Guide(description: "The main points of the whole episode, in the order they come", .count(3...5))
    var keyPoints: [Point]

    @Generable
    struct Point {
        @Guide(description: "One sentence")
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
    let maxCharacters = 6_000
    private let model = SystemLanguageModel(useCase: .general, guardrails: .permissiveContentTransformations)

    /// The language of a summary: the podcast's own when the model can write it, else English.
    func language(for podcast: String) -> String {
        let locale = Locale(identifier: podcast)
        guard let code = locale.language.languageCode?.identifier, model.supportsLocale(locale) else { return "en" }
        return code
    }

    /// The instruction names the language in English, like the rest of the prompt.
    private func rule(for language: String) -> String {
        let name = Locale(identifier: "en").localizedString(forLanguageCode: language) ?? "English"
        return "You MUST write in \(name), whatever language the text is in."
    }

    /// Goes on from `done`, and passes the notes to `save` after each part.
    func summarize(_ transcript: YapstractCore.Transcript, title: String, podcast: String, language: String, after done: PartialNotes?,
                   save: @Sendable (PartialNotes) async -> Void, progress: @escaping @Sendable (Double) -> Void) async throws -> EpisodeSummary {
        try checkAvailability()
        var read = done.flatMap { $0.chunkSize == maxCharacters && $0.language == language ? $0 : nil }
            ?? PartialNotes(chunkSize: maxCharacters, language: language)
        let chunks = transcript.chunks(maxCharacters: maxCharacters)
        for (index, chunk) in chunks.enumerated().dropFirst(read.chunksRead) {
            // One extra step for writing the summary from the notes.
            let notes = try await self.notes(on: chunk.text, in: language, isOpening: index == 0) { progress((Double(index) + $0) / Double(chunks.count + 1)) }
            read.add(notes.text, start: chunk.start, isPartial: notes.isPartial)
            await save(read)
        }
        progress(Double(chunks.count) / Double(chunks.count + 1))
        var sections = read.sections
        var isPartial = read.isPartial
        guard !sections.isEmpty else { throw SummaryError.refused }

        // Very long episodes: take notes on the notes until they fit in one prompt.
        while sections.count > 1, sections.map(\.text.count).reduce(0, +) > maxCharacters {
            var shorter: [TranscriptSegment] = []
            for start in stride(from: 0, to: sections.count, by: 3) {
                let group = sections[start..<min(start + 3, sections.count)]
                let notes = try await self.notes(on: group.map(\.text).joined(separator: "\n"), in: language)
                isPartial = isPartial || notes.isPartial
                if !notes.text.isEmpty { shorter.append(TranscriptSegment(start: group.first!.start, text: notes.text)) }
            }
            guard !shorter.isEmpty else { throw SummaryError.refused }
            sections = shorter
        }

        let instructions = """
            You write summaries of podcast episodes from notes. \(rule(for: language)) \
            Use only what the notes say. Leave out advertisements and sponsors.
            """
        let numbered = sections.enumerated().map { "Section \($0.offset + 1):\n\($0.element.text)" }.joined(separator: "\n\n")
        let prompt = "Podcast: \(podcast)\nEpisode: \(title)\n\n\(numbered)"
        let start = { (number: Int) in sections.indices.contains(number - 1) ? sections[number - 1].start : nil }
        do {
            let draft = try await answer(to: prompt, instructions: instructions, as: SummaryDraft.self, usualLength: 1_000) {
                progress((Double(chunks.count) + $0) / Double(chunks.count + 1))
            }
            return EpisodeSummary(overview: draft.overview, keyPoints: draft.keyPoints.map { KeyPoint(text: $0.text, start: start($0.section)) },
                                  isPartial: isPartial, language: language)
                .timed(by: transcript, partStarts: sections.map(\.start))
        } catch where ModelError(error) == .refused {
            let format = """


                First write what the episode is about and what it concludes, in 2 to 3 sentences. Then write the 3 to 5 \
                main points, each on its own line that starts with the number of its section and a colon.
                """
            guard let text = try await plainText(prompt, instructions: instructions + format) else { throw SummaryError.refused }
            let draft = PlainSummary.parse(text)
            guard !draft.overview.isEmpty else { throw SummaryError.refused }
            return EpisodeSummary(overview: draft.overview, keyPoints: draft.points.prefix(5).map { KeyPoint(text: $0.text, start: start($0.section)) },
                                  isPartial: isPartial, language: language)
                .timed(by: transcript, partStarts: sections.map(\.start))
        }
    }

    /// Follows the answer while it is written, and reports how much of the usual length is there, from 0 to 1.
    private func answer<Answer: Generable>(to prompt: String, instructions: String, as type: Answer.Type, usualLength: Int,
                                           progress: (Double) -> Void) async throws -> Answer {
        progress(0)
        let stream = LanguageModelSession(model: model, instructions: instructions).streamResponse(to: prompt, generating: type)
        for try await snapshot in stream {
            progress(min(Double(snapshot.rawContent.jsonString.count) / Double(usualLength), 0.95))
        }
        return try await stream.collect().content
    }

    /// The work of one part, for the benchmark.
    func readPart(_ text: String, in language: String) async throws { _ = try await notes(on: text, in: language) }

    /// Notes on one part. A part the model refuses is left out and reported as partial.
    private func notes(on text: String, in language: String, isOpening: Bool = false,
                       progress: (Double) -> Void = { _ in }) async throws -> (text: String, isPartial: Bool) {
        try Task.checkCancellation()
        // Without punctuation, the topics a host lists at the start are easily mixed into one false claim.
        let opening = isOpening ? " The episode often opens with a quick list of the topics to come. Do not take notes on that list, "
            + "only on what is talked about at length after it. Never join two topics into one claim." : ""
        let instructions = """
            You take notes on a part of a podcast transcript. \(rule(for: language)) \
            Use only what the transcript says. Skip advertisements and sponsors.\(opening)
            """
        do {
            let notes = try await answer(to: text, instructions: instructions, as: SectionNotes.self, usualLength: 350, progress: progress).notes
            return (notes.joined(separator: "\n"), false)
        } catch {
            switch ModelError(error) {
            case .tooLong where text.count > 500:
                // Some languages use more tokens per character: read the part in halves.
                let halves = YapstractCore.Transcript(segments: [TranscriptSegment(start: 0, text: text)]).chunks(maxCharacters: text.count / 2 + 1)
                var combined = (text: "", isPartial: false)
                for (index, half) in halves.enumerated() {
                    let notes = try await self.notes(on: half.text, in: language, isOpening: isOpening && index == 0)
                    combined.text += (combined.text.isEmpty || notes.text.isEmpty ? "" : "\n") + notes.text
                    combined.isPartial = combined.isPartial || notes.isPartial
                }
                return combined
            case .refused:
                let format = " Write the 1 to 3 most important facts, claims or stories, one short sentence on each line."
                let notes = try await plainText(text, instructions: instructions + format)
                return (notes ?? "", notes == nil)
            default: throw error
            }
        }
    }

    /// The permissive guardrails only cover plain text, so the model refuses less here than when it fills in a
    /// structure. Nil when it still refuses.
    private func plainText(_ prompt: String, instructions: String) async throws -> String? {
        do {
            let options = GenerationOptions(maximumResponseTokens: 600)
            let text = try await LanguageModelSession(model: model, instructions: instructions).respond(to: prompt, options: options).content
            return PlainSummary.isRefusal(text) ? nil : text
        } catch where [.refused, .tooLong].contains(ModelError(error)) {
            return nil
        }
    }

    func checkAvailability() throws {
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
