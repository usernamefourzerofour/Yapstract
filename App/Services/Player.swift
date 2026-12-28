import AVFoundation
import MediaPlayer
import Observation
import UIKit
import YapstractCore

@MainActor @Observable
final class Player {
    static let shared = Player()
    static let rates: [Float] = [0.8, 1, 1.2, 1.5, 1.8, 2]

    enum SleepTimer: Hashable {
        case at(Date)
        case endOfEpisode
    }

    private(set) var episode: Episode?
    /// Pauses the playback when it runs out. Nil when it is off.
    var sleepTimer: SleepTimer?
    private(set) var isPlaying = false
    private(set) var time: TimeInterval = 0
    private(set) var duration: TimeInterval = 0
    private(set) var chapters: [ChapterList.Stop] = []
    var rate: Float = UserDefaults.standard.object(forKey: "rate") as? Float ?? 1 {
        didSet {
            UserDefaults.standard.set(rate, forKey: "rate")
            player.defaultRate = rate
            if isPlaying { player.rate = rate }
            updateNowPlaying()
            WatchBridge.shared.update()
        }
    }

    private let player = AVPlayer()
    private var lastSave = Date.distantPast
    @ObservationIgnored private var artwork: (url: URL, picture: MPMediaItemArtwork)?
    private var observers: [Any] = []

    private init() {
        player.defaultRate = rate
        observers.append(player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 2), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time.seconds) }
        })
        observers.append(player.observe(\.timeControlStatus) { [weak self] _, _ in
            Task { @MainActor in self?.playbackChanged() }
        })
        observe(AVPlayerItem.didPlayToEndTimeNotification) { player, note in
            if (note.object as? AVPlayerItem) === player.player.currentItem { player.finished() }
        }
        observe(AVAudioSession.interruptionNotification) { player, note in
            let options = AVAudioSession.InterruptionOptions(rawValue: note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            let ended = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.ended.rawValue
            if ended, options.contains(.shouldResume) { player.play() }
        }
        setUpRemoteCommands()
    }

    private func observe(_ name: Notification.Name, _ action: @escaping @MainActor (Player, Notification) -> Void) {
        observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated { if let self { action(self, note) } }
        })
    }

    /// When the podcast's chapters have been loaded, a summary is ready, or another choice is made in Settings.
    func updateChapters(of changed: Episode? = nil) {
        guard let episode, changed == nil || changed?.id == episode.id else { return }
        chapters = episode.chapterList(with: episode.chapters).stops
    }

    // MARK: Controls

    func play(_ new: Episode, at start: TimeInterval? = nil) {
        if episode?.id != new.id {
            savePosition()
            episode = new
            if new.queuePosition != nil {
                new.queuePosition = nil
                Library.shared.save()
            }
            duration = new.duration ?? 0
            time = start ?? new.position
            updateChapters(of: new)
            Task {
                await ChapterLoader.load(for: new)
                updateChapters(of: new)
            }
            // Plays the downloaded file, or streams when there is none.
            player.replaceCurrentItem(with: AVPlayerItem(url: new.localFile ?? new.audioURL))
            if time > 0 { seek(to: time) }
        } else if let start {
            seek(to: start)
        }
        play()
    }

    func play() {
        guard episode != nil else { return }
        // Ran out while the playback was paused.
        if case .at(let end) = sleepTimer, end <= .now { sleepTimer = nil }
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, policy: .longFormAudio)
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            print("Audio session: \(error)")
        }
        player.play()
        loadArtwork()
    }

    func pause() {
        player.pause()
        savePosition()
    }

    func toggle() { isPlaying ? pause() : play() }

    func isPlaying(_ other: Episode) -> Bool { isPlaying && episode?.id == other.id }

    /// Pauses the episode if it is the one playing, else plays it.
    func toggle(_ other: Episode) { isPlaying(other) ? pause() : play(other) }

    func skip(_ seconds: TimeInterval) { seek(to: time + seconds) }

    func seek(to target: TimeInterval) {
        guard episode != nil else { return }
        time = max(0, duration > 0 ? min(target, duration) : target)
        player.seek(to: CMTime(seconds: time, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        savePosition()
        updateNowPlaying()
    }

    func stop() {
        savePosition()
        player.replaceCurrentItem(with: nil)
        episode = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    /// Continues from where the watch got to, unless the iPhone is playing the episode right now.
    func adopt(_ position: TimeInterval, for heard: Episode) {
        if episode?.id == heard.id {
            guard !isPlaying else { return }
            seek(to: position)
        } else {
            heard.position = position
            try? Library.shared.context.save()
        }
        WatchBridge.shared.update()
    }

    // MARK: State

    private func tick(_ seconds: TimeInterval) {
        guard episode != nil, isPlaying, seconds.isFinite else { return }
        time = seconds
        if let length = player.currentItem?.duration.seconds, length.isFinite, length > 0, length != duration {
            duration = length
            updateNowPlaying()
        }
        if Date.now.timeIntervalSince(lastSave) > 15 { savePosition() }
        if case .at(let end) = sleepTimer, end <= .now {
            sleepTimer = nil
            pause()
        }
    }

    private func playbackChanged() {
        let playing = player.timeControlStatus != .paused
        guard playing != isPlaying else { return }
        isPlaying = playing
        updateNowPlaying()
        WatchBridge.shared.update()
    }

    private func savePosition() {
        lastSave = .now
        guard let episode, !episode.isDeleted else { return }
        episode.position = time
        try? Library.shared.context.save()
    }

    private func finished() {
        guard let done = episode else { return }
        let sleeps = sleepTimer == .endOfEpisode
        if sleeps { sleepTimer = nil }
        // Switches before the old episode is let go, so the audio session stays active in the background.
        if !sleeps, let next = Library.shared.queue.first(where: { $0.id != done.id }) { play(next) }
        markPlayed(done)
    }

    func markPlayed(_ done: Episode) {
        if episode?.id == done.id { stop() }
        done.isPlayed = true
        done.queuePosition = nil
        done.isSaved = false
        done.position = 0
        Library.shared.save()
        // The transcript and summary stay.
        Library.shared.cleanUp()
    }

    // MARK: Lock screen, headphones and the watch's Now Playing

    private func setUpRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        func on(_ command: MPRemoteCommand, _ action: @escaping @MainActor (Player, MPRemoteCommandEvent) -> Void) {
            command.addTarget { [weak self] event in
                Task { @MainActor in if let self { action(self, event) } }
                return .success
            }
        }
        on(center.playCommand) { player, _ in player.play() }
        on(center.pauseCommand) { player, _ in player.pause() }
        on(center.togglePlayPauseCommand) { player, _ in player.toggle() }
        center.skipBackwardCommand.preferredIntervals = [15]
        on(center.skipBackwardCommand) { player, _ in player.skip(-15) }
        center.skipForwardCommand.preferredIntervals = [30]
        on(center.skipForwardCommand) { player, _ in player.skip(30) }
        on(center.changePlaybackPositionCommand) { player, event in
            if let event = event as? MPChangePlaybackPositionCommandEvent { player.seek(to: event.positionTime) }
        }
    }

    /// Tried again at every play, in case there was no connection.
    private func loadArtwork() {
        guard let url = episode?.podcast?.artworkURL, artwork?.url != url else { return }
        Task {
            guard let loaded = await ArtworkLoader.shared.load(ArtworkRequest(url: url, pixels: 600)),
                  episode?.podcast?.artworkURL == url else { return }
            artwork = (url, Self.artwork(loaded.image))
            updateNowPlaying()
        }
    }

    private func updateNowPlaying() {
        guard let episode else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: episode.title,
            MPMediaItemPropertyArtist: episode.podcast?.title ?? "",
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: time,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(rate) : 0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: Double(rate),
        ]
        if let artwork, artwork.url == episode.podcast?.artworkURL { info[MPMediaItemPropertyArtwork] = artwork.picture }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    /// Not on the main actor, because the system asks for the picture on a thread of its own.
    private nonisolated static func artwork(_ image: CGImage) -> MPMediaItemArtwork {
        let picture = UIImage(cgImage: image)
        return MPMediaItemArtwork(boundsSize: picture.size) { @Sendable _ in picture }
    }
}
