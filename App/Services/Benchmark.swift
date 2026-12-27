import AVFoundation
import Foundation
import Observation
import UIKit
import YapstractCore

/// Measures on this phone how many episodes are best worked on at the same time. Nothing in the library is changed.
@MainActor @Observable
final class Benchmark {
    static let shared = Benchmark()
    static let atOnce = 1...4

    struct Row: Identifiable {
        enum Kind { case speech, summary, both }
        let id = UUID()
        var kind: Kind
        var title: String
        var result: BenchmarkResult
        /// Hours of audio in an hour, or parts of a transcript in a minute.
        var speed: String
        var heat: String
        var isRepeat = false
    }

    private(set) var rows: [Row] = []
    /// What is being measured now. Nil when nothing runs.
    private(set) var step: String?
    private(set) var problem: String?
    private(set) var conditions = ""
    private var task: Task<Void, Never>?

    var isRunning: Bool { task != nil }

    enum Problem: LocalizedError {
        case noAudio
        var errorDescription: String? { "There is no episode to use in this language. Add a podcast first." }
    }

    /// The languages of the podcasts in the library, as codes such as "da".
    var languages: [String] {
        Set(Library.shared.allPodcasts().compactMap { Self.code($0.language) }).sorted()
    }

    private static func code(_ language: String) -> String? { Locale(identifier: language).language.languageCode?.identifier }

    func start(in language: String) {
        guard task == nil else { return }
        rows = []
        problem = nil
        conditions = Self.describeConditions()
        task = Task {
            UIApplication.shared.isIdleTimerDisabled = true
            step = "Waiting for other work to stop"
            await Processor.shared.pause()
            do { try await run(in: language) } catch {
                if !Task.isCancelled { problem = error.localizedDescription }
            }
            step = nil
            task = nil
            UIApplication.shared.isIdleTimerDisabled = false
            Processor.shared.resume()
        }
    }

    func stop() { task?.cancel() }

    func best(_ kind: Row.Kind) -> Int? {
        let results = rows.filter { $0.kind == kind && !$0.isRepeat }.map(\.result)
        return results.count == Self.atOnce.count ? BenchmarkResult.best(results)?.jobs : nil
    }

    /// The results as text, to share.
    var report: String {
        let lines = rows.map { row in
            "\(row.title): \(row.speed), \(String(format: "%.1f", row.result.seconds)) s"
                + (row.result.failed > 0 ? ", \(row.result.failed) of \(row.result.jobs) failed" : "") + ", heat: \(row.heat)"
        }
        return (["Yapstract benchmark", conditions] + lines + (problem.map { ["Problem: \($0)"] } ?? [])).joined(separator: "\n")
    }

    // MARK: Measuring

    private func run(in code: String) async throws {
        let episodes = (try? Library.shared.context.fetch(.init(sortBy: [.init(\Episode.published, order: .reverse)]))) ?? []
            .filter { Self.code($0.podcast?.language ?? "") == code }
        let downloaded = episodes.first { $0.localFile.map { FileManager.default.fileExists(atPath: $0.path) } ?? false }
        guard let episode = downloaded ?? episodes.first, let language = episode.podcast?.language else { throw Problem.noAudio }
        conditions += "\nLanguage: \(language)"
        var file = downloaded?.localFile
        var temporary: URL?
        defer { if let temporary { try? FileManager.default.removeItem(at: temporary) } }
        if file == nil {
            step = "Downloading an episode"
            let (location, response) = try await URLSession.shared.download(from: episode.audioURL)
            // The audio reader goes by the file's extension.
            let named = URL.temporaryDirectory.appending(path: "benchmark-" + (response.suggestedFilename ?? "audio.mp3"))
            try? FileManager.default.removeItem(at: named)
            try FileManager.default.moveItem(at: location, to: named)
            (file, temporary) = (named, named)
        }
        guard let file else { throw Problem.noAudio }
        step = "Preparing the audio"
        let (clip, length) = try await Task.detached { try Self.cut(file) }.value
        defer { try? FileManager.default.removeItem(at: clip) }

        // The first run also loads the models, so it is not counted.
        step = "Warming up"
        let transcriber = AppleTranscriber(keepsModel: true)
        let heard = try await transcriber.transcribe(clip, after: PartialTranscript(language: language), save: { _ in }, progress: { _ in })
        let hear: @Sendable () async throws -> Void = {
            _ = try await transcriber.transcribe(clip, after: PartialTranscript(language: language), save: { _ in }, progress: { _ in })
        }
        let audioSpeed = { (result: BenchmarkResult) in String(format: "%.0f× real time", result.rate * length) }
        for count in Self.atOnce {
            try await measure(.speech, "Transcribing \(count) at once", Array(repeating: hear, count: count), speed: audioSpeed)
        }
        // Slower than the first time: then heat, and not the number at once, explains part of the difference.
        try await measure(.speech, "Transcribing 1 again", [hear], speed: audioSpeed, isRepeat: true)

        let summarizer = Summarizer()
        try summarizer.checkAvailability()
        let source = episode.transcript ?? episodes.lazy.compactMap(\.transcript).first ?? heard
        guard let part = source.chunks(maxCharacters: summarizer.maxCharacters).first?.text else { return }
        let written = summarizer.language(for: language)
        let read: @Sendable () async throws -> Void = { try await summarizer.readPart(part, in: written) }
        let partSpeed = { (result: BenchmarkResult) in String(format: "%.1f parts a minute", result.rate * 60) }
        step = "Warming up"
        try await read()
        for count in Self.atOnce {
            try await measure(.summary, "Summarising \(count) at once", Array(repeating: read, count: count), speed: partSpeed)
        }
        try await measure(.summary, "Summarising 1 again", [read], speed: partSpeed, isRepeat: true)

        // One episode can be summarised while the next is transcribed.
        let alone = rows.filter { $0.result.jobs == 1 && $0.isRepeat && $0.result.failed == 0 }.map(\.result.seconds)
        guard alone.count == 2 else { return }
        try await measure(.both, "One of each at once", [hear, read]) {
            String(format: "%.2f× as fast as one after the other", (alone[0] + alone[1]) / $0.seconds)
        }
        // What the app does while charging.
        try await measure(.both, "Two transcribing, one summarising", [hear, hear, read]) {
            String(format: "%.2f× as fast as one after the other", (alone[0] * 2 + alone[1]) / $0.seconds)
        }
    }

    private func measure(_ kind: Row.Kind, _ title: String, _ jobs: [@Sendable () async throws -> Void],
                         speed: (BenchmarkResult) -> String, isRepeat: Bool = false) async throws {
        try Task.checkCancellation()
        step = title
        let clock = ContinuousClock()
        let begin = clock.now
        var errors: [String] = []
        await withTaskGroup(of: String?.self) { group in
            for job in jobs {
                group.addTask {
                    do {
                        try await job()
                        return nil
                    } catch { return error.localizedDescription }
                }
            }
            for await error in group { if let error { errors.append(error) } }
        }
        let time = begin.duration(to: clock.now)
        try Task.checkCancellation()
        let seconds = Double(time.components.seconds) + Double(time.components.attoseconds) / 1e18
        let result = BenchmarkResult(jobs: jobs.count, failed: errors.count, seconds: seconds)
        rows.append(Row(kind: kind, title: title, result: result, speed: speed(result), heat: Self.heat, isRepeat: isRepeat))
        if let first = errors.first { problem = "\(title): \(first)" }
    }

    /// Four minutes from the middle, where there is usually speech, or all of a short episode.
    private nonisolated static func cut(_ file: URL) throws -> (URL, TimeInterval) {
        let audio = try AVAudioFile(forReading: file)
        let format = audio.processingFormat
        let frames = min(AVAudioFramePosition(240 * format.sampleRate), audio.length)
        audio.framePosition = (audio.length - frames) / 2
        let clip = URL.temporaryDirectory.appending(path: "benchmark.caf")
        try? FileManager.default.removeItem(at: clip)
        let output = try AVAudioFile(forWriting: clip, settings: format.settings)
        var left = frames
        while left > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 65_536) {
            try audio.read(into: buffer, frameCount: AVAudioFrameCount(min(left, 65_536)))
            guard buffer.frameLength > 0 else { break }
            try output.write(from: buffer)
            left -= AVAudioFramePosition(buffer.frameLength)
        }
        return (clip, Double(frames - left) / format.sampleRate)
    }

    private static var heat: String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: "normal"
        case .fair: "warm"
        case .serious: "hot"
        case .critical: "too hot"
        @unknown default: "unknown"
        }
    }

    private static func describeConditions() -> String {
        var system = utsname()
        uname(&system)
        let model = withUnsafeBytes(of: &system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return "\(model), iOS \(UIDevice.current.systemVersion), \(Power.shared.isCharging ? "charging" : "on battery")"
            + (Power.shared.isLow ? ", Low Power Mode" : "")
    }
}
