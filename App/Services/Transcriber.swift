import AVFoundation
import YapstractCore
import Speech

/// Speech to text on the phone. Another engine, such as WhisperKit, can take Apple's place here.
protocol Transcriber: Sendable {
    /// Reports how much of the audio has been heard, from 0 to 1.
    func transcribe(_ file: URL, language: String, progress: @escaping @Sendable (Double) -> Void) async throws -> Transcript
}

enum TranscriptionError: LocalizedError {
    case unavailable
    case unsupportedLanguage(String)
    case nothingHeard

    var errorDescription: String? {
        switch self {
        case .unavailable:
            "This device cannot transcribe speech."
        case .unsupportedLanguage(let code):
            "Transcription does not support this language: \(Locale.current.localizedString(forIdentifier: code) ?? code). If the podcast is in another language, change it on the podcast's page."
        case .nothingHeard:
            "No speech was found in the episode."
        }
    }
}

struct AppleTranscriber: Transcriber {
    func transcribe(_ file: URL, language: String, progress: @escaping @Sendable (Double) -> Void) async throws -> Transcript {
        guard SpeechTranscriber.isAvailable else { throw TranscriptionError.unavailable }
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: language)) else {
            throw TranscriptionError.unsupportedLanguage(language)
        }
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [],
                                            attributeOptions: [.audioTimeRange])
        // The language model is downloaded by iOS once and shared between apps.
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()
        }

        let audio = try AVAudioFile(forReading: file)
        let length = Double(audio.length) / audio.processingFormat.sampleRate
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let collector = Task {
            var segments: [TranscriptSegment] = []
            for try await result in transcriber.results where result.isFinal {
                let text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { segments.append(TranscriptSegment(start: result.range.start.seconds, text: text)) }
                if length > 0 { progress(result.range.end.seconds / length) }
            }
            return segments
        }

        return try await withTaskCancellationHandler {
            do {
                if let end = try await analyzer.analyzeSequence(from: audio) {
                    try await analyzer.finalizeAndFinish(through: end)
                } else {
                    await analyzer.cancelAndFinishNow()
                }
                try Task.checkCancellation()
            } catch {
                collector.cancel()
                await analyzer.cancelAndFinishNow()
                throw error
            }
            let segments = try await collector.value
            guard !segments.isEmpty else { throw TranscriptionError.nothingHeard }
            return Transcript(segments: segments)
        } onCancel: {
            Task { await analyzer.cancelAndFinishNow() }
        }
    }
}
