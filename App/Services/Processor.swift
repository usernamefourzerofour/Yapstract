import BackgroundTasks
import Foundation
import Observation
import YapstractCore

/// Turns downloaded episodes into transcripts and summaries, one at a time.
/// Runs while the app is open, and in the background when iOS allows it (usually while charging).
@MainActor @Observable
final class Processor {
    static let shared = Processor()
    static let refreshID = "dk.erik.yapstract.refresh"
    static let processID = "dk.erik.yapstract.process"
    static let continueID = "dk.erik.yapstract.continue"

    private let transcriber: any Transcriber = AppleTranscriber()
    let summarizer = Summarizer()
    private var work: Task<Void, Never>?
    /// How far the current step of the current episode is, from 0 to 1. Nil until something is known.
    private(set) var progress: Double?

    /// The episode being worked on.
    private var current: Episode?
    private var startsAgain = false
    private var isContinued = false
    private var isPaused = false

    /// The episodes the user has started come first. The others wait when the phone has to save power.
    private var next: Episode? {
        let waiting = Library.shared.episodes(in: [.waiting])
        return waiting.first { !$0.isAutomaticDownload } ?? (Power.shared.allowsAutomaticWork ? waiting.first : nil)
    }

    func start() {
        guard !isPaused else { return }
        if work != nil {
            // Finished work is saved, so an automatic episode can give way to one the user has started.
            if current?.isAutomaticDownload == true, next?.isAutomaticDownload == false { stop(andStartAgain: true) }
            return
        }
        work = Task {
            while !Task.isCancelled, let episode = next {
                current = episode
                guard await process(episode) else { break }
            }
            current = nil
            work = nil
            scheduleBackgroundWork()
            if startsAgain {
                startsAgain = false
                start()
            }
        }
    }

    private func stop(andStartAgain startsAgain: Bool) {
        self.startsAgain = startsAgain
        work?.cancel()
    }

    /// Stops the work, which is saved, and keeps it stopped until `resume`.
    func pause() async {
        isPaused = true
        stop(andStartAgain: false)
        await work?.value
    }

    func resume() {
        isPaused = false
        start()
    }

    func powerChanged() {
        if !Power.shared.allowsAutomaticWork, current?.isAutomaticDownload == true {
            stop(andStartAgain: false)
        } else if work != nil {
            startsAgain = true
        } else {
            start()
        }
    }

    /// Episodes that were being worked on when the app was closed go back in the queue.
    func recover() {
        for episode in Library.shared.episodes(in: [.transcribing, .summarizing]) { episode.stage = .waiting }
        timeOldSummaries()
        Library.shared.save()
        start()
    }

    /// Once: summaries from before build 12 have the time where a long part starts, not where the point is.
    private func timeOldSummaries() {
        let key = "hasTimedSummaries"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        for episode in Library.shared.episodes(in: [.done]) {
            guard let summary = episode.summary, let transcript = episode.transcript else { continue }
            let parts = transcript.chunks(maxCharacters: summarizer.maxCharacters).map(\.start)
            episode.summary = summary.timed(by: transcript, partStarts: parts)
        }
    }

    private func report(_ value: Double, on id: String, in stage: Episode.Stage) {
        // A late report from the previous step must not count for the next one.
        guard Library.shared.episode(id: id)?.stage == stage, value.isFinite else { return }
        let percent = (min(max(value, 0), 1) * 100).rounded(.down) / 100
        if percent > progress ?? -1 { progress = percent }
    }

    /// Returns false when the queue should stop for now and be continued later.
    private func process(_ episode: Episode) async -> Bool {
        let id = episode.id
        do {
            if episode.transcript == nil {
                guard let file = episode.localFile else {
                    Library.shared.download(episode, automatic: episode.isAutomaticDownload)
                    return true
                }
                progress = nil
                episode.stage = .transcribing
                Library.shared.save()
                let language = episode.podcast?.language ?? "en"
                let done = episode.partialTranscript.flatMap { $0.language == language ? $0 : nil } ?? PartialTranscript(language: language)
                let transcript: Transcript
                do {
                    transcript = try await transcriber.transcribe(file, after: done, save: { partial in
                        await self.save(partial, of: id)
                    }, progress: { value in
                        Task { @MainActor in self.report(value, on: id, in: .transcribing) }
                    })
                } catch where done.end > 0 && !Task.isCancelled {
                    // Going on from the saved part did not work, so hear the episode from the start.
                    print("Resuming the transcription failed: \(error)")
                    guard Library.shared.episode(id: id) != nil else { return true }
                    episode.partialTranscriptData = nil
                    episode.stage = .waiting
                    Library.shared.save()
                    return true
                }
                guard Library.shared.episode(id: id) != nil else { return true }
                episode.transcript = transcript
                episode.partialTranscriptData = nil
            }
            guard let transcript = episode.transcript else { return true }
            progress = nil
            episode.stage = .summarizing
            Library.shared.save()
            let summary = try await summarizer.summarize(transcript, title: episode.title, podcast: episode.podcast?.title ?? "",
                                                         language: summarizer.language(for: episode.podcast?.language ?? "en"),
                                                         after: episode.partialNotes, save: { notes in
                await self.save(notes, of: id)
            }, progress: { value in
                Task { @MainActor in self.report(value, on: id, in: .summarizing) }
            })
            guard Library.shared.episode(id: id) != nil else { return true }
            episode.summary = summary
            episode.partialNotesData = nil
            episode.stage = .done
            Library.shared.save()
            Library.shared.cleanUp()
            return true
        } catch {
            // The podcast may have been removed meanwhile.
            guard Library.shared.episode(id: id) != nil else { return true }
            if Task.isCancelled || error is CancellationError || ModelError(error) == .temporary {
                episode.stage = .waiting
                Library.shared.save()
                return false
            }
            // Another try has to ask the model about every part again.
            if case SummaryError.refused = error { episode.partialNotesData = nil }
            episode.fail(error)
            Library.shared.save()
            return true
        }
    }

    private func save(_ partial: PartialTranscript, of id: String) {
        guard let episode = Library.shared.episode(id: id), episode.stage == .transcribing else { return }
        episode.partialTranscript = partial
        Library.shared.save()
    }

    private func save(_ notes: PartialNotes, of id: String) {
        guard let episode = Library.shared.episode(id: id), episode.stage == .summarizing else { return }
        episode.partialNotes = notes
        Library.shared.save()
    }

    // MARK: Background

    /// Asks iOS to let the work the user has just started go on when they leave the app. iOS shows the progress.
    func continueInBackground(_ episode: Episode) {
        guard !isContinued else { return }
        let request = BGContinuedProcessingTaskRequest(identifier: Self.continueID, title: Self.continueTitle, subtitle: episode.title)
        // Fails in the Simulator. The work then only runs while the app is open, or when iOS finds time for it.
        do { try BGTaskScheduler.shared.submit(request) } catch { print("The work cannot go on in the background: \(error)") }
    }

    private static let continueTitle = "Yapping it down"

    private func runContinued(_ task: BGContinuedProcessingTask) {
        isContinued = true
        let job = Task {
            var ids: Set<String> = []
            var shownID: String?
            task.progress.totalUnitCount = 1
            while !Task.isCancelled {
                let episodes = Library.shared.episodes(in: [.downloading, .waiting, .transcribing, .summarizing]).filter { !$0.isAutomaticDownload }
                guard !episodes.isEmpty else { break }
                start()
                ids.formUnion(episodes.map(\.id))
                let left = episodes.map { 1 - share(of: $0) }.reduce(0, +)
                task.progress.totalUnitCount = Int64(ids.count * 1000)
                task.progress.completedUnitCount = Int64((Double(ids.count) - left) * 1000)
                // Only for a new episode: iOS may open the Dynamic Island each time the text is set. The ring shows the progress.
                if let shown = current ?? episodes.first, shown.id != shownID {
                    shownID = shown.id
                    task.updateTitle(Self.continueTitle, subtitle: shown.title)
                }
                try? await Task.sleep(for: .seconds(1))
            }
            isContinued = false
            task.setTaskCompleted(success: !Task.isCancelled)
        }
        task.expirationHandler = {
            Task { @MainActor in
                job.cancel()
                self.work?.cancel()
            }
        }
    }

    /// How much of the whole way from download to summary is done.
    private func share(of episode: Episode) -> Double {
        switch episode.stage {
        case .downloading: 0.1 * (Downloader.shared.progress[episode.id] ?? 0)
        case .transcribing: 0.1 + 0.7 * (progress ?? 0)
        case .summarizing: 0.8 + 0.2 * (progress ?? 0)
        default: episode.transcriptData == nil ? 0.1 : 0.8
        }
    }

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
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.continueID, using: .main) { task in
            guard let task = task as? BGContinuedProcessingTask else { return }
            MainActor.assumeIsolated { self.runContinued(task) }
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

        let waiting = Library.shared.episodes(in: [.waiting, .downloading, .transcribing, .summarizing])
        guard !waiting.isEmpty else { return }
        let processing = BGProcessingTaskRequest(identifier: Self.processID)
        processing.requiresNetworkConnectivity = false
        processing.requiresExternalPower = Power.shared.onlyWhenCharging && !waiting.contains { !$0.isAutomaticDownload }
        try? BGTaskScheduler.shared.submit(processing)
    }
}
