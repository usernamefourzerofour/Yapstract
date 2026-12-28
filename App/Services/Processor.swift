import BackgroundTasks
import Foundation
import Observation
import YapstractCore

/// Turns downloaded episodes into transcripts and summaries: several at a time while the phone charges, else one.
/// Runs while the app is open, and in the background when iOS allows it (usually while charging).
@MainActor @Observable
final class Processor {
    static let shared = Processor()
    static let refreshID = "dk.erik.yapstract.refresh"
    static let processID = "dk.erik.yapstract.process"
    static let continueID = "dk.erik.yapstract.continue"

    private let transcriber: any Transcriber = AppleTranscriber()
    let summarizer = Summarizer()
    private struct Running {
        var job: WorkPlan.Job
        var task: Task<Void, Never>
        var isStopping = false
    }

    private enum Outcome { case done, stopped, crowded }

    /// The work in progress, by the episode's id.
    private var running: [String: Running] = [:]
    /// How far the current step of each episode is, from 0 to 1. Missing until something is known.
    private var progress: [String: Double] = [:]
    /// Look for more work when the jobs that are being stopped have ended.
    private var startsAgain = false
    private var isStopped = false
    private var isContinued = false
    private var isPaused = false
    /// iOS did not allow several transcriptions at once, so this run of the app does one at a time.
    private var isCrowded = false

    func progress(of id: String) -> Double? { progress[id] }

    private var limits: WorkPlan.Limits {
        guard Power.shared.isCharging, !Power.shared.isLow, !Power.shared.isHot else { return .one }
        return isCrowded ? .init(transcribing: 1, total: 2) : .several
    }

    /// Starts as much of the waiting work as fits. Automatic work waits when the phone has to save power.
    func start() {
        guard !isPaused else { return }
        isStopped = false
        let waiting = Library.shared.episodes(in: [.waiting])
            .filter { running[$0.id] == nil && (!$0.isAutomaticDownload || Power.shared.allowsAutomaticWork) }
            .map { WorkPlan.Job(id: $0.id, step: $0.transcriptData == nil ? .transcribe : .summarize, isAutomatic: $0.isAutomaticDownload) }
        let plan = WorkPlan.next(waiting: waiting, running: running.values.map(\.job), limits: limits)
        for job in plan.start { run(job) }
        if running.values.contains(where: \.isStopping) {
            startsAgain = true
        } else if let job = plan.stop {
            // Finished work is saved, so an automatic episode can give way to one the user has started.
            stop(job.id)
            startsAgain = true
        }
    }

    private func run(_ job: WorkPlan.Job) {
        let task = Task {
            let outcome = if let episode = Library.shared.episode(id: job.id) { await process(episode, job.step) } else { Outcome.done }
            running[job.id] = nil
            progress[job.id] = nil
            if outcome == .crowded { isCrowded = true }
            if outcome != .stopped || startsAgain, !isStopped {
                startsAgain = false
                start()
            }
            if running.isEmpty { scheduleBackgroundWork() }
        }
        running[job.id] = Running(job: job, task: task)
    }

    private func stop(_ id: String) {
        running[id]?.isStopping = true
        running[id]?.task.cancel()
    }

    /// Everything stops until the next call to `start`.
    private func stopAll() {
        isStopped = true
        startsAgain = false
        for id in running.keys { stop(id) }
    }

    /// Returns when nothing runs any more.
    private func finish() async {
        while let next = running.values.first { await next.task.value }
    }

    /// Stops the work, which is saved, and keeps it stopped until `resume`.
    func pause() async {
        isPaused = true
        stopAll()
        await finish()
    }

    func resume() {
        isPaused = false
        start()
    }

    func powerChanged() {
        if !Power.shared.allowsAutomaticWork {
            for (id, item) in running where item.job.isAutomatic { stop(id) }
        }
        Task { await Downloader.shared.resume() }
        start()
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
        guard value.isFinite else { return }
        let percent = (min(max(value, 0), 1) * 100).rounded(.down) / 100
        // Most streaming updates leave the displayed percentage unchanged. Only fetch
        // the episode when it advances, and ignore late reports from the previous step.
        guard percent > (progress[id] ?? -1), Library.shared.episode(id: id)?.stage == stage else { return }
        progress[id] = percent
    }

    /// Does one step. After the transcription the episode waits again, for its summary.
    private func process(_ episode: Episode, _ step: WorkPlan.Step) async -> Outcome {
        let id = episode.id
        do {
            if step == .transcribe {
                guard let file = episode.localFile else {
                    Library.shared.download(episode, automatic: episode.isAutomaticDownload)
                    return .done
                }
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
                } catch where !Task.isCancelled && !(error is TranscriptionError) && running.values.contains(where: { $0.job.id != id && $0.job.step == .transcribe }) {
                    // Probably too many at once. Alone, a real problem shows itself.
                    print("Transcribing several at once failed: \(error)")
                    guard Library.shared.episode(id: id) != nil else { return .done }
                    episode.stage = .waiting
                    Library.shared.save()
                    return .crowded
                } catch where done.end > 0 && !Task.isCancelled {
                    // Going on from the saved part did not work, so hear the episode from the start.
                    print("Resuming the transcription failed: \(error)")
                    guard Library.shared.episode(id: id) != nil else { return .done }
                    episode.partialTranscriptData = nil
                    episode.stage = .waiting
                    Library.shared.save()
                    return .done
                }
                guard Library.shared.episode(id: id) != nil else { return .done }
                episode.transcript = transcript
                episode.partialTranscriptData = nil
                episode.stage = .waiting
                Library.shared.save()
                return .done
            }
            guard let transcript = episode.transcript else { return .done }
            episode.stage = .summarizing
            Library.shared.save()
            let summary = try await summarizer.summarize(transcript, title: episode.title, podcast: episode.podcast?.title ?? "",
                                                         language: summarizer.language(for: episode.podcast?.language ?? "en"),
                                                         after: episode.partialNotes, save: { notes in
                await self.save(notes, of: id)
            }, progress: { value in
                Task { @MainActor in self.report(value, on: id, in: .summarizing) }
            })
            guard Library.shared.episode(id: id) != nil else { return .done }
            episode.summary = summary
            Player.shared.updateChapters(of: episode)
            episode.partialNotesData = nil
            episode.stage = .done
            Library.shared.save()
            Library.shared.cleanUp()
            return .done
        } catch {
            // The podcast may have been removed meanwhile.
            guard Library.shared.episode(id: id) != nil else { return .done }
            if Task.isCancelled || error is CancellationError || ModelError(error) == .temporary {
                episode.stage = .waiting
                Library.shared.save()
                return .stopped
            }
            // Another try has to ask the model about every part again.
            if case SummaryError.refused = error { episode.partialNotesData = nil }
            episode.fail(error)
            Library.shared.save()
            return .done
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
                if !episodes.contains(where: { $0.id == shownID }), let shown = episodes.first(where: { running[$0.id] != nil }) ?? episodes.first {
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
                self.stopAll()
            }
        }
    }

    /// How much of the whole way from download to summary is done.
    private func share(of episode: Episode) -> Double {
        switch episode.stage {
        case .downloading: 0.1 * (Downloader.shared.progress[episode.id] ?? 0)
        case .transcribing: 0.1 + 0.7 * (progress[episode.id] ?? 0)
        case .summarizing: 0.8 + 0.2 * (progress[episode.id] ?? 0)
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
                    await Downloader.shared.resume()
                    await self.workThroughAll()
                }
            }
        }
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.continueID, using: .main) { task in
            guard let task = task as? BGContinuedProcessingTask else { return }
            MainActor.assumeIsolated { self.runContinued(task) }
        }
    }

    /// Also what is downloaded meanwhile. Gives up when no download has moved for two minutes.
    private func workThroughAll() async {
        var last: [String: Double] = [:]
        var stillFor = 0
        while !Task.isCancelled {
            start()
            await finish()
            guard Library.shared.episodes(in: [.downloading]).contains(where: { !$0.isWaitingForPower }) else { return }
            let now = Downloader.shared.progress
            stillFor = now == last ? stillFor + 5 : 0
            last = now
            guard stillFor < 120 else { return }
            try? await Task.sleep(for: .seconds(5))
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
                self.stopAll()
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
        processing.requiresNetworkConnectivity = !waiting.contains { $0.stage != .downloading }
        processing.requiresExternalPower = waiting.allSatisfy {
            $0.isAutomaticDownload && ($0.stage == .downloading ? Power.shared.downloadsOnlyWhenCharging : Power.shared.onlyWhenCharging)
        }
        try? BGTaskScheduler.shared.submit(processing)
    }
}
