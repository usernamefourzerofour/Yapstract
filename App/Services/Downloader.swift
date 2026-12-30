import Foundation

/// Downloads audio in a background session, so downloads go on while the app is suspended.
final class Downloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    static let shared = Downloader()
    static let sessionID = "dk.erik.yapstract.downloads"

    /// Set by the app delegate when iOS wakes the app for this session. Main thread only.
    var backgroundCompletion: (() -> Void)?

    /// How far the running downloads are, from 0 to 1. Main thread only.
    private(set) var progress: [String: Double] = [:]

    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.background(withIdentifier: Self.sessionID)
        configuration.sessionSendsLaunchEvents = true
        return URLSession(configuration: configuration, delegate: self, delegateQueue: .main)
    }()

    /// The episodes this process has started or found a task for. Main thread only.
    private var known: Set<String> = []

    /// Makes the downloads fit the power there is: automatic ones wait when they may not run, and go on from where they
    /// were when they may. Also restarts the ones that were lost while the app was closed.
    @MainActor func resume() async {
        let tasks = await session.allTasks
        Power.shared.read()
        let byID = Dictionary(grouping: tasks, by: \.taskDescription)
        known.formUnion(tasks.compactMap(\.taskDescription))
        for episode in Library.shared.episodes(in: [.downloading]) {
            let own = byID[episode.id] ?? []
            if episode.isWaitingForPower {
                own.filter { $0.state == .running }.forEach { $0.suspend() }
            } else if known.contains(episode.id) {
                own.filter { $0.state == .suspended }.forEach { $0.resume() }
            } else {
                start(id: episode.id, url: episode.audioURL, automatic: episode.isAutomaticDownload)
            }
        }
    }

    /// Automatic downloads use cellular data only if the user allows it, and never Low Data Mode. When there is
    /// no power for them, `resume` starts them later.
    @MainActor func start(id: String, url: URL, automatic: Bool) {
        if automatic {
            guard Power.shared.allowsAutomaticDownloads else { return }
            begin(id: id, url: url, automatic: true)
        } else {
            known.insert(id)
            Task {
                // One that waits for power or wi-fi would hold this one back.
                for task in await session.allTasks where task.taskDescription == id { task.cancel() }
                begin(id: id, url: url, automatic: false)
            }
        }
    }

    @MainActor private func begin(id: String, url: URL, automatic: Bool) {
        known.insert(id)
        var request = URLRequest(url: url)
        request.allowsExpensiveNetworkAccess = !automatic || Connection.shared.usesCellularData
        request.allowsConstrainedNetworkAccess = !automatic
        let task = session.downloadTask(with: request)
        task.taskDescription = id
        task.resume()
    }

    /// A task keeps the network rules it was started with, so a changed setting needs new tasks.
    @MainActor func restartAutomaticDownloads() async {
        let byID = Dictionary(grouping: await session.allTasks, by: \.taskDescription)
        for episode in Library.shared.episodes(in: [.downloading]) where episode.isAutomaticDownload {
            byID[episode.id]?.forEach { $0.cancel() }
            known.remove(episode.id)
            start(id: episode.id, url: episode.audioURL, automatic: true)
        }
    }

    @MainActor func cancel(id: String) {
        cancel(ids: [id])
    }

    @MainActor func cancel(ids: Set<String>) {
        guard !ids.isEmpty else { return }
        known.subtract(ids)
        session.getAllTasks { tasks in
            for task in tasks {
                if let id = task.taskDescription, ids.contains(id) { task.cancel() }
            }
        }
    }

    // The delegate queue is the main queue.

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let id = downloadTask.taskDescription, totalBytesExpectedToWrite > 0 else { return }
        progress[id] = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let id = downloadTask.taskDescription else { return }
        progress[id] = nil
        known.remove(id)
        let response = downloadTask.response as? HTTPURLResponse
        MainActor.assumeIsolated {
            guard let episode = Library.shared.episode(id: id) else { return }
            defer {
                Library.shared.save()
                Processor.shared.start(isAwake: !episode.isAutomaticDownload)
            }
            do {
                if let response, !(200..<300).contains(response.statusCode) { throw URLError(.badServerResponse) }
                let type = (episode.audioURL.pathExtension.isEmpty ? "mp3" : episode.audioURL.pathExtension).lowercased()
                let name = UUID().uuidString + "." + type
                try FileManager.default.moveItem(at: location, to: AudioFiles.folder.appending(path: name))
                episode.fileName = name
                episode.stage = .waiting
                // Now, because the audio may be deleted later.
                Task { await ChapterLoader.load(for: episode) }
            } catch {
                episode.fail(error)
            }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, (error as? URLError)?.code != .cancelled, let id = task.taskDescription else { return }
        known.remove(id)
        progress[id] = nil
        MainActor.assumeIsolated {
            Library.shared.episode(id: id)?.fail(error)
            Library.shared.save()
        }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        backgroundCompletion?()
        backgroundCompletion = nil
    }
}
