import Foundation
import Observation
import WatchKit
import YapstractCore

/// Episodes kept on the watch, so they play without the iPhone and without a connection.
@MainActor @Observable
final class WatchDownloads: NSObject {
    static let shared = WatchDownloads()
    nonisolated static let sessionID = "dk.erik.yapstract.watch.downloads"

    struct Download: Codable {
        var item: WatchState.Item
        /// Nil until the audio is here.
        var fileName: String?
    }

    private(set) var downloads: [Download] = []
    /// How far the running downloads are, from 0 to 1, by episode.
    private(set) var progress: [String: Double] = [:]
    var failure: String?

    @ObservationIgnored private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.background(withIdentifier: Self.sessionID)
        configuration.sessionSendsLaunchEvents = true
        return URLSession(configuration: configuration, delegate: self, delegateQueue: .main)
    }()

    nonisolated private static let folder: URL = {
        var url = URL.applicationSupportDirectory.appending(path: "Audio")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        return url
    }()

    private static var list: URL { folder.appending(path: "downloads.json") }

    private override init() {
        super.init()
        downloads = (try? JSONDecoder().decode([Download].self, from: Data(contentsOf: Self.list))) ?? []
    }

    /// Reconnects to downloads that ran while the app was closed, and restarts the ones that were lost.
    func resume() async {
        let running = Set(await session.allTasks.compactMap(\.taskDescription))
        for download in downloads where download.fileName == nil && !running.contains(download.item.id) { request(download.item) }
    }

    func download(of id: String) -> Download? { downloads.first { $0.item.id == id } }

    func file(of id: String) -> URL? { download(of: id)?.fileName.map { Self.folder.appending(path: $0) } }

    func start(_ item: WatchState.Item) {
        guard download(of: item.id) == nil else { return }
        downloads.append(Download(item: item))
        save()
        request(item)
        // For when the iPhone is away.
        Task { await PhoneLink.shared.loadExtras(of: item.id) }
    }

    /// Deletes the audio, or stops the download.
    func remove(_ id: String) {
        if let file = file(of: id) { try? FileManager.default.removeItem(at: file) }
        downloads.removeAll { $0.item.id == id }
        progress[id] = nil
        save()
        session.getAllTasks { tasks in tasks.filter { $0.taskDescription == id }.forEach { $0.cancel() } }
    }

    /// The feed on the watch is short, so a download keeps its own copy of the summary and the position.
    func update(from state: WatchState) {
        var changed = false
        for index in downloads.indices {
            guard var item = state.item(downloads[index].item.id) else { continue }
            // Only the long text may have been left out this time.
            if item.longText == nil, item.overview == downloads[index].item.overview { item.longText = downloads[index].item.longText }
            guard downloads[index].item != item,
                  // Its summary may have been left out this time, for lack of space.
                  item.overview != nil || downloads[index].item.overview == nil else { continue }
            downloads[index].item = item
            changed = true
        }
        if changed { save() }
    }

    func setPosition(_ position: TimeInterval, of id: String) {
        guard let index = downloads.firstIndex(where: { $0.item.id == id }) else { return }
        downloads[index].item.position = position
        save()
    }

    private func request(_ item: WatchState.Item) {
        guard let url = item.audioURL else { return }
        let task = session.downloadTask(with: url)
        task.taskDescription = item.id
        task.resume()
    }

    private func save() {
        do {
            try JSONEncoder().encode(downloads).write(to: Self.list, options: .atomic)
        } catch {
            print("Saving the downloads failed: \(error)")
        }
    }

    private func finish(_ id: String, _ result: Result<String, Error>) {
        progress[id] = nil
        guard let index = downloads.firstIndex(where: { $0.item.id == id }) else {
            // Removed in the meantime.
            if case .success(let name) = result { try? FileManager.default.removeItem(at: Self.folder.appending(path: name)) }
            return
        }
        switch result {
        case .success(let name): downloads[index].fileName = name
        case .failure(let error):
            failure = "\(downloads[index].item.title): \(error.localizedDescription)"
            downloads.remove(at: index)
        }
        save()
    }
}

// The delegate queue is the main queue.
extension WatchDownloads: URLSessionDownloadDelegate {
    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                                totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let id = downloadTask.taskDescription, totalBytesExpectedToWrite > 0 else { return }
        let part = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        MainActor.assumeIsolated {
            // Whole percents, so the list is not redrawn for every packet.
            let rounded = (part * 100).rounded(.down) / 100
            if progress[id] != rounded, download(of: id) != nil { progress[id] = rounded }
        }
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let id = downloadTask.taskDescription else { return }
        let result = Result {
            if let response = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(response.statusCode) {
                throw URLError(.badServerResponse)
            }
            let type = downloadTask.originalRequest?.url?.pathExtension ?? ""
            let name = UUID().uuidString + "." + (type.isEmpty ? "mp3" : type.lowercased())
            try FileManager.default.moveItem(at: location, to: Self.folder.appending(path: name))
            return name
        }
        MainActor.assumeIsolated { finish(id, result) }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, (error as? URLError)?.code != .cancelled, let id = task.taskDescription else { return }
        MainActor.assumeIsolated { finish(id, .failure(error)) }
    }
}
