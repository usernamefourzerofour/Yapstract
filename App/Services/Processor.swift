import BackgroundTasks
import Foundation
import FoundationModels
import YapstractCore

/// Turns downloaded episodes into transcripts and summaries, one at a time.
/// Runs while the app is open, and in the background when iOS allows it (usually while charging).
@MainActor
final class Processor {
    static let shared = Processor()
    static let refreshID = "dk.erik.yapstract.refresh"
    static let processID = "dk.erik.yapstract.process"

    private let transcriber: any Transcriber = AppleTranscriber()
    private let summarizer = Summarizer()
    private var work: Task<Void, Never>?

    func start() {
        guard work == nil else { return }
        work = Task {
            while !Task.isCancelled, let episode = Library.shared.episodes(in: [.waiting]).first {
                guard await process(episode) else { break }
            }
            work = nil
            // Something may have arrived, or been put back, while the last episode finished.
            scheduleBackgroundWork()
        }
    }

    /// Episodes that were being worked on when the app was closed go back in the queue.
    func recover() {
        for episode in Library.shared.episodes(in: [.transcribing, .summarizing]) { episode.stage = .waiting }
        Library.shared.save()
        start()
    }

    /// Returns false when the queue should stop for now and be continued later.
    private func process(_ episode: Episode) async -> Bool {
        let id = episode.id
        do {
            if episode.transcript == nil {
                guard let file = episode.localFile else {
                    Library.shared.download(episode, automatic: true)
                    return true
                }
                episode.stage = .transcribing
                Library.shared.save()
                let transcript = try await transcriber.transcribe(file, language: episode.podcast?.language ?? "en")
                guard Library.shared.episode(id: id) != nil else { return true }
                episode.transcript = transcript
            }
            guard let transcript = episode.transcript else { return true }
            episode.stage = .summarizing
            Library.shared.save()
            let summary = try await summarizer.summarize(transcript, title: episode.title, podcast: episode.podcast?.title ?? "")
            guard Library.shared.episode(id: id) != nil else { return true }
            episode.summary = summary
            episode.stage = .done
            Library.shared.save()
            return true
        } catch {
            // The podcast may have been removed meanwhile.
            guard Library.shared.episode(id: id) != nil else { return true }
            if Task.isCancelled || error is CancellationError || Self.isTemporary(error) {
                episode.stage = .waiting
                Library.shared.save()
                return false
            }
            episode.fail(error)
            Library.shared.save()
            return true
        }
    }

    /// iOS limits how much an app may use the language model in the background.
    private static func isTemporary(_ error: Error) -> Bool {
        guard let error = error as? LanguageModelSession.GenerationError else { return false }
        switch error {
        case .rateLimited, .assetsUnavailable, .concurrentRequests: return true
        default: return false
        }
    }

    // MARK: Background

    /// Must run before the app has finished launching.
    func registerBackgroundTasks() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.refreshID, using: .main) { task in
            MainActor.assumeIsolated { self.run(task) { await Library.shared.refresh() } }
        }
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.processID, using: .main) { task in
            MainActor.assumeIsolated {
                self.run(task) {
                    self.start()
                    await self.work?.value
                }
            }
        }
    }

    private func run(_ task: BGTask, _ operation: @escaping @MainActor () async -> Void) {
        scheduleBackgroundWork()
        let job = Task {
            await operation()
            task.setTaskCompleted(success: !Task.isCancelled)
        }
        task.expirationHandler = {
            Task { @MainActor in
                job.cancel()
                self.work?.cancel()
            }
        }
    }

    func scheduleBackgroundWork() {
        let refresh = BGAppRefreshTaskRequest(identifier: Self.refreshID)
        refresh.earliestBeginDate = Date(timeIntervalSinceNow: 60 * 60)
        try? BGTaskScheduler.shared.submit(refresh)

        guard !Library.shared.episodes(in: [.waiting, .downloading, .transcribing, .summarizing]).isEmpty else { return }
        let processing = BGProcessingTaskRequest(identifier: Self.processID)
        processing.requiresNetworkConnectivity = false
        processing.requiresExternalPower = false
        try? BGTaskScheduler.shared.submit(processing)
    }
}
