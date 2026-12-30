import BackgroundTasks
import Foundation
import Observation
import UIKit
import YapstractCore

/// Turns downloaded episodes into transcripts and summaries: several at a time while the phone charges, else one.
/// Runs while the app is open, and in the background when iOS allows it (usually while charging).
@MainActor @Observable
final class Processor {
    static let shared = Processor()
    static let refreshID = "dk.erik.yapstract.refresh"
    static let processID = "dk.erik.yapstract.process"
    static let chargingID = "dk.erik.yapstract.charging"
    static let continueID = "dk.erik.yapstract.continue"

    private let transcriber: any Transcriber = AppleTranscriber()
    let summarizer = Summarizer()
    private struct Running {
        var job: WorkPlan.Job
        var task: Task<Void, Never>
        var isStopping = false
        var episode: Episode? = nil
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
    /// The background tasks for long work that iOS lets run now.
    private var longTasks = 0
    /// The short time iOS gives the app after the user has left it.
    private var graceTask: UIBackgroundTaskIdentifier?
    /// Goes up each time some work is saved, to see whether anything still happens.
    private var savedWork = 0
    /// iOS did not allow several transcriptions at once, so this run of the app does one at a time.
    private var isCrowded = false

    func progress(of id: String) -> Double? { progress[id] }

    private var limits: WorkPlan.Limits {
        guard Power.shared.isCharging, !Power.shared.isLow, !Power.shared.isHot else { return .one }
        return isCrowded ? .init(transcribing: 1, total: 2) : .several
    }

    private var isInBackground: Bool { UIApplication.shared.applicationState == .background }

    /// In the background only while iOS keeps the app awake. Work that is put to sleep in the middle can fail.
    private var mayRun: Bool {
        !isInBackground || longTasks > 0 || isContinued || graceTask != nil || Player.shared.isPlaying
    }

    /// Starts as much of the waiting work as fits. Automatic work waits when the phone has to save power.
    /// `isAwake` when iOS has just woken the app for something the user has asked for, such as from the watch: the work then
    /// uses the short time there is, and the rest waits.
    func start(isAwake: Bool = false) {
        guard !isPaused else { return }
        guard mayRun || isAwake else { return scheduleBackgroundWork() }
        isStopped = false
        let waiting = Library.shared.episodes(in: [.waiting])
            .filter { running[$0.id] == nil && (!$0.isAutomaticDownload || Power.shared.allowsAutomaticWork) }
            .map { WorkPlan.Job(id: $0.id, step: $0.transcriptData == nil ? .transcribe : .summarize, isAutomatic: $0.isAutomaticDownload) }
        let plan = WorkPlan.next(waiting: waiting, running: running.values.map(\.job), limits: limits)
        for job in plan.start { run(job) }
        if isInBackground { stopBeforeSleep() }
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
            let episode = Library.shared.episode(id: job.id)
            running[job.id]?.episode = episode
            let outcome = if let episode { await process(episode, job.step) } else { Outcome.done }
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
        // The running task already owns the episode. Avoid a fetch per percentage point.
        guard percent > (progress[id] ?? -1), let episode = running[id]?.episode,
              episode.modelContext != nil, !episode.isDeleted, episode.stage == stage else { return }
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
                savedWork += 1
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
            savedWork += 1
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
        savedWork += 1
        Library.shared.saveLocally()
    }

    private func save(_ notes: PartialNotes, of id: String) {
        guard let episode = Library.shared.episode(id: id), episode.stage == .summarizing else { return }
        episode.partialNotes = notes
        savedWork += 1
        Library.shared.saveLocally()
    }

    // MARK: Background

    func enterBackground() {
        scheduleBackgroundWork()
        stopBeforeSleep()
    }

    /// Lets the work go on for as long as iOS keeps the app awake, and then stops it in good time, so that all is saved.
    private func stopBeforeSleep() {
        guard graceTask == nil, !running.isEmpty else { return }
        let id = UIApplication.shared.beginBackgroundTask {
            MainActor.assumeIsolated {
                self.stopAll()
                self.endGrace()
            }
        }
        guard id != .invalid else { return }
        graceTask = id
        Task {
            // The time left has no limit while an episode plays.
            // The first second also lets iOS note that the app is in the background.
            repeat {
                try? await Task.sleep(for: .seconds(1))
                if isInBackground, longTasks == 0, !isContinued, UIApplication.shared.backgroundTimeRemaining < 10 {
                    stopAll()
                    await finish()
                    break
                }
            } while graceTask == id && isInBackground && !running.isEmpty && longTasks == 0 && !isContinued
            if graceTask == id { endGrace() }
        }
    }

    private func endGrace() {
        guard let id = graceTask else { return }
        graceTask = nil
        UIApplication.shared.endBackgroundTask(id)
    }

    /// Asks iOS to let the work the user has just started go on when they leave the app. iOS shows the progress.
    func continueInBackground(_ episode: Episode) {
        guard !isContinued else { return }
        // iOS only accepts this while the app is open.
        guard !isInBackground else { return UserDefaults.standard.set(true, forKey: Self.continuesKey) }
        let request = BGContinuedProcessingTaskRequest(identifier: Self.continueID, title: Self.continueTitle, subtitle: episode.title)
        // Fails in the Simulator. The work then only runs while the app is open, or when iOS finds time for it.
        do { try BGTaskScheduler.shared.submit(request) } catch { print("The work cannot go on in the background: \(error)") }
    }

    private static let continuesKey = "continuesWhenOpened"

    /// For what the user asked for on the watch while the app was closed.
    func continueWhenOpened() {
        guard UserDefaults.standard.bool(forKey: Self.continuesKey) else { return }
        UserDefaults.standard.set(false, forKey: Self.continuesKey)
        if let episode = Library.shared.episodes(in: Self.unfinished).first(where: { !$0.isAutomaticDownload }) { continueInBackground(episode) }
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
            if isInBackground { stopBeforeSleep() }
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
            MainActor.assumeIsolated { self.runRefresh(task) }
        }
        // The same work, but iOS is asked for them on different terms.
        for id in [Self.processID, Self.chargingID] {
            BGTaskScheduler.shared.register(forTaskWithIdentifier: id, using: .main) { task in
                MainActor.assumeIsolated { self.runLong(task) }
            }
        }
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.continueID, using: .main) { task in
            guard let task = task as? BGContinuedProcessingTask else { return }
            MainActor.assumeIsolated { self.runContinued(task) }
        }
    }

    /// Half a minute, for looking for new episodes. iOS downloads them outside the app.
    private func runRefresh(_ task: BGTask) {
        scheduleBackgroundWork()
        let job = Task {
            let result = await Library.shared.refresh()
            BackgroundLog.shared.add("Checked \(Self.text(result))")
            scheduleBackgroundWork()
            task.setTaskCompleted(success: !Task.isCancelled)
        }
        task.expirationHandler = { job.cancel() }
    }

    /// Minutes, or hours at night: looks for new episodes, and downloads, transcribes and summarises what there is.
    private func runLong(_ task: BGTask) {
        longTasks += 1
        let isCharging = task.identifier == Self.chargingID
        let began = Date.now
        let done = Library.shared.episodes(in: [.done]).count
        BackgroundLog.shared.add("Started\(isCharging ? " while charging" : "")")
        scheduleBackgroundWork()
        let job = Task {
            Power.shared.read()
            await Downloader.shared.resume()
            start()
            let result = await Library.shared.refresh()
            await workThroughAll()
            longTasks -= 1
            let summaries = Library.shared.episodes(in: [.done]).count - done
            let left = Library.shared.episodes(in: Self.unfinished).count
            BackgroundLog.shared.add("\(Task.isCancelled ? "Stopped by iOS" : "Finished") after \(Duration.seconds(Date.now.timeIntervalSince(began)).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow))). Checked \(Self.text(result)), \(summaries) summaries made, \(left) episodes left")
            // What is left after a run that was not stopped cannot go on right away, such as downloads without Wi-Fi.
            scheduleBackgroundWork(after: Task.isCancelled ? 0 : 30 * 60)
            task.setTaskCompleted(success: !Task.isCancelled)
        }
        task.expirationHandler = {
            Task { @MainActor in
                job.cancel()
                self.stopAll()
            }
        }
    }

    private static func text(_ result: Library.RefreshResult) -> String {
        "\(result.checked) of \(result.podcasts) podcasts, \(result.new) new episodes"
    }

    private static let unfinished: [Episode.Stage] = [.waiting, .downloading, .transcribing, .summarizing]

    /// Also what is downloaded meanwhile, and what the language model puts off because it is busy.
    /// Gives up when nothing has moved for ten minutes.
    private func workThroughAll() async {
        var last: (downloads: [String: Double], work: Int) = ([:], savedWork)
        var stillSince = Date.now
        while !Task.isCancelled {
            Power.shared.read()
            start()
            await finish()
            guard !Task.isCancelled, Library.shared.episodes(in: [.downloading, .waiting]).contains(where: { !$0.isWaitingForPower }) else { return }
            let now = (downloads: Downloader.shared.progress, work: savedWork)
            if now != last { stillSince = .now }
            last = now
            guard Date.now.timeIntervalSince(stillSince) < 600 else { return }
            try? await Task.sleep(for: .seconds(10))
        }
    }

    func scheduleBackgroundWork(after delay: TimeInterval = 0) {
        let refresh = BGAppRefreshTaskRequest(identifier: Self.refreshID)
        refresh.earliestBeginDate = Date(timeIntervalSinceNow: 30 * 60)
        submit(refresh)

        let waiting = Library.shared.episodes(in: Self.unfinished)
        let needsNetwork = !waiting.contains { $0.stage != .downloading }

        // Always, also when nothing waits: it looks for new episodes itself. With power, iOS does not limit the processor use.
        let charging = BGProcessingTaskRequest(identifier: Self.chargingID)
        charging.requiresExternalPower = true
        charging.requiresNetworkConnectivity = needsNetwork
        charging.earliestBeginDate = Date(timeIntervalSinceNow: waiting.isEmpty ? 60 * 60 : delay)
        submit(charging)

        let runsOnBattery = waiting.contains {
            !$0.isAutomaticDownload || !($0.stage == .downloading ? Power.shared.downloadsOnlyWhenCharging : Power.shared.onlyWhenCharging)
        }
        guard runsOnBattery else { return BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.processID) }
        let processing = BGProcessingTaskRequest(identifier: Self.processID)
        processing.requiresNetworkConnectivity = needsNetwork
        processing.earliestBeginDate = Date(timeIntervalSinceNow: delay)
        submit(processing)
    }

    private func submit(_ request: BGTaskRequest) {
        do { try BGTaskScheduler.shared.submit(request) } catch { print("iOS did not accept \(request.identifier): \(error)") }
    }
}
