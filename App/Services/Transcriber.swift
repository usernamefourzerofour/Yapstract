import AVFoundation
import YapstractCore
import Speech

/// Speech to text on the phone. Another engine, such as WhisperKit, can take Apple's place here.
protocol Transcriber: Sendable {
    /// Goes on from the end of `done`, and passes what is done to `save` now and then.
    /// Reports how much of the audio has been heard, from 0 to 1.
    func transcribe(_ file: URL, after done: PartialTranscript, save: @escaping @Sendable (PartialTranscript) async -> Void,
                    progress: @escaping @Sendable (Double) -> Void) async throws -> Transcript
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
            "This iPhone cannot transcribe this language: \(Locale.current.localizedString(forIdentifier: code) ?? code). If the podcast is in another language, change it on the podcast's page."
        case .nothingHeard:
            "No speech was found in the episode."
        }
    }
}

/// Uses `SpeechTranscriber`, made for long recordings, and the engine behind dictation for the languages it lacks.
struct AppleTranscriber: Transcriber {
    /// Keeps the model in memory between runs, so a benchmark does not measure how long it takes to load.
    var keepsModel = false

    /// The languages at least one of the two can hear.
    static var supportedLocales: [Locale] {
        get async {
            let speech = SpeechTranscriber.isAvailable ? await SpeechTranscriber.supportedLocales : []
            let known = Set(speech.map { $0.identifier(.bcp47) })
            return speech + (await DictationTranscriber.supportedLocales).filter { !known.contains($0.identifier(.bcp47)) }
        }
    }

    func transcribe(_ file: URL, after done: PartialTranscript, save: @escaping @Sendable (PartialTranscript) async -> Void,
                    progress: @escaping @Sendable (Double) -> Void) async throws -> Transcript {
        let language = Locale(identifier: done.language)
        if SpeechTranscriber.isAvailable, let locale = await SpeechTranscriber.supportedLocale(equivalentTo: language) {
            let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [],
                                                attributeOptions: [.audioTimeRange])
            return try await run(transcriber, text: { String($0.text.characters) }, on: file, after: done, save: save, progress: progress)
        }
        if let locale = await DictationTranscriber.supportedLocale(equivalentTo: language) {
            let transcriber = DictationTranscriber(locale: locale, contentHints: [], transcriptionOptions: [.punctuation],
                                                   reportingOptions: [], attributeOptions: [.audioTimeRange])
            return try await run(transcriber, text: { String($0.text.characters) }, on: file, after: done, save: save, progress: progress)
        }
        throw TranscriptionError.unsupportedLanguage(done.language)
    }

    private func run<Module: SpeechModule>(_ transcriber: Module, text: @escaping @Sendable (Module.Result) -> String, on file: URL,
                                           after done: PartialTranscript, save: @escaping @Sendable (PartialTranscript) async -> Void,
                                           progress: @escaping @Sendable (Double) -> Void) async throws -> Transcript {
        // The language model is downloaded by iOS once and shared between apps.
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()
        }

        let audio = try AVAudioFile(forReading: file)
        let length = Double(audio.length) / audio.processingFormat.sampleRate
        let analyzer = SpeechAnalyzer(modules: [transcriber],
                                      options: keepsModel ? .init(priority: .userInitiated, modelRetention: .processLifetime) : nil)
        let collector = Task {
            var partial = done
            var lastSave = Date.now
            var offset: TimeInterval?
            do {
                for try await result in transcriber.results where result.isFinal {
                    // The times count from the start of the file. If they should count from where this run started, move them.
                    if offset == nil { offset = result.range.start.seconds < done.end - 5 ? done.end : 0 }
                    let end = result.range.end.seconds + (offset ?? 0)
                    partial.add(text(result), from: result.range.start.seconds + (offset ?? 0), to: end)
                    if length > 0 { progress(end / length) }
                    if Date.now.timeIntervalSince(lastSave) > 15 {
                        lastSave = .now
                        await save(partial)
                    }
                }
            } catch {
                await save(partial)
                throw error
            }
            // Also when the run was stopped: then this is where the next one goes on.
            await save(partial)
            return partial.segments
        }

        return try await withTaskCancellationHandler {
            do {
                if done.end > 0 {
                    try await resume(audio, from: done.end, with: analyzer, transcriber)
                } else if let end = try await analyzer.analyzeSequence(from: audio) {
                    try await analyzer.finalizeAndFinish(through: end)
                } else {
                    await analyzer.cancelAndFinishNow()
                }
                try Task.checkCancellation()
            } catch {
                await analyzer.cancelAndFinishNow()
                // Lets it save what it has heard, but does not wait for ever.
                let limit = Task {
                    try await Task.sleep(for: .seconds(3))
                    collector.cancel()
                }
                _ = try? await collector.value
                limit.cancel()
                throw error
            }
            let segments = try await collector.value
            guard !segments.isEmpty else { throw TranscriptionError.nothingHeard }
            return Transcript(segments: segments)
        } onCancel: {
            Task { await analyzer.cancelAndFinishNow() }
        }
    }

    private func resume(_ audio: AVAudioFile, from start: TimeInterval, with analyzer: SpeechAnalyzer, _ transcriber: any SpeechModule) async throws {
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]),
              let slices = AudioSlices(file: audio, from: start, format: format) else { throw TranscriptionError.unavailable }
        while !slices.isAtEnd {
            try Task.checkCancellation()
            // Waiting after each slice keeps the engine from holding hours of audio in memory.
            let end = try await analyzer.analyzeSequence(slices.next(seconds: 300))
            try await analyzer.finalize(through: end)
        }
        try await analyzer.finalizeAndFinishThroughEndOfInput()
    }
}
