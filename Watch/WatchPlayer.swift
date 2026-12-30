import AVFoundation
import MediaPlayer
import Observation
import UIKit
import YapstractCore

/// Plays an episode, downloaded or streamed, on the watch itself: through its speaker or connected headphones.
@MainActor @Observable
final class WatchPlayer {
    static let shared = WatchPlayer()

    private(set) var item: WatchState.Item?
    private(set) var isPlaying = false
    private(set) var time: TimeInterval = 0
    /// 0 until the audio is loaded.
    private(set) var duration: TimeInterval = 0
    var failure: String?
    /// The episodes whose own page is on the screen, which has the buttons of the mini player.
    var openPages: [String] = []

    private let player = AVPlayer()
    private var lastSave = Date.distantPast
    @ObservationIgnored private var artwork: (url: URL, picture: MPMediaItemArtwork)?
    private var observers: [Any] = []
    private var itemObserver: NSKeyValueObservation?

    private init() {
        observers.append(player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 1), queue: .main) { [weak self] time in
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

    private func observe(_ name: Notification.Name, _ action: @escaping @MainActor (WatchPlayer, Notification) -> Void) {
        observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated { if let self { action(self, note) } }
        })
    }

    // MARK: Controls

    func play(_ new: WatchState.Item, at start: TimeInterval? = nil) {
        guard let url = WatchDownloads.shared.file(of: new.id) ?? new.audioURL else { return }
        if item?.id != new.id {
            savePosition()
            item = new
            if PhoneLink.shared.isQueued(new.id) { PhoneLink.shared.setQueued(false, new) }
            duration = 0
            time = start ?? PhoneLink.shared.position(of: new)
            let audio = AVPlayerItem(url: url)
            itemObserver = audio.observe(\.status) { [weak self] audio, _ in
                Task { @MainActor in self?.statusChanged(of: audio) }
            }
            player.replaceCurrentItem(with: audio)
            if time > 0 { seek(to: time) }
        } else if let start {
            seek(to: start)
        }
        play()
    }

    /// Moves a paused episode to where the iPhone has got to with it.
    func followPhone() {
        guard let item, !isPlaying, let position = PhoneLink.shared.phonePosition(of: item.id), abs(position - time) > 1 else { return }
        seek(to: position)
    }

    func play() {
        guard let item else { return }
        loadArtwork()
        Task {
            do {
                // Long-form audio keeps playing with the wrist down. The system picks the route: connected
                // headphones, else the speaker on watches that allow it, else it asks for headphones.
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playback, mode: .spokenAudio, policy: .longFormAudio)
                guard try await session.activate(options: []), self.item?.id == item.id else { return }
                PhoneLink.shared.pausePhone()
                player.defaultRate = PhoneLink.shared.state.rate ?? 1
                player.play()
            } catch {
                failure = error.localizedDescription
            }
        }
    }

    func pause() {
        guard item != nil else { return }
        player.pause()
        savePosition()
    }

    func toggle() { isPlaying ? pause() : play() }

    func isPlaying(_ id: String) -> Bool { isPlaying && item?.id == id }

    /// Pauses the episode if it is the one playing, else plays it.
    func toggle(_ other: WatchState.Item) { isPlaying(other.id) ? pause() : play(other) }

    func skip(_ seconds: TimeInterval) { seek(to: time + seconds) }

    func seek(to target: TimeInterval) {
        guard item != nil else { return }
        time = max(0, duration > 0 ? min(target, duration) : target)
        player.seek(to: CMTime(seconds: time, preferredTimescale: 600))
        updateNowPlaying()
    }

    // MARK: State

    private func tick(_ seconds: TimeInterval) {
        guard item != nil, isPlaying, seconds.isFinite else { return }
        time = seconds
        if let length = player.currentItem?.duration.seconds, length.isFinite, length > 0, length != duration {
            duration = length
            updateNowPlaying()
        }
        if Date.now.timeIntervalSince(lastSave) > 30 { savePosition() }
    }

    private func playbackChanged() {
        isPlaying = player.timeControlStatus != .paused
        updateNowPlaying()
    }

    private func statusChanged(of audio: AVPlayerItem) {
        guard audio === player.currentItem, audio.status == .failed else { return }
        failure = audio.error?.localizedDescription ?? "The episode could not be played."
        unload()
    }

    private func savePosition() {
        guard let item else { return }
        lastSave = .now
        WatchDownloads.shared.setPosition(time, of: item.id)
        PhoneLink.shared.report(.progress(id: item.id, position: time), for: item.id)
    }

    private func finished() {
        guard let item else { return }
        PhoneLink.shared.report(.finished(id: item.id), for: item.id)
        let next = PhoneLink.shared.state.queue?.first { $0.id != item.id }
        if let next {
            // Without `unload`, so the watch keeps the app running between the two.
            self.item = nil
            play(next)
        } else {
            unload()
        }
        WatchDownloads.shared.remove(item.id)
    }

    private func unload() {
        player.replaceCurrentItem(with: nil)
        item = nil
        time = 0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    // MARK: Now Playing, which also has the volume and the choice of speaker or headphones

    private func setUpRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        func on(_ command: MPRemoteCommand, _ action: @escaping @MainActor (WatchPlayer) -> Void) {
            command.addTarget { [weak self] _ in
                Task { @MainActor in if let self { action(self) } }
                return .success
            }
        }
        on(center.playCommand) { $0.play() }
        on(center.pauseCommand) { $0.pause() }
        on(center.togglePlayPauseCommand) { $0.toggle() }
        center.skipBackwardCommand.preferredIntervals = [15]
        on(center.skipBackwardCommand) { $0.skip(-15) }
        center.skipForwardCommand.preferredIntervals = [30]
        on(center.skipForwardCommand) { $0.skip(30) }
    }

    /// Tried again at every play, in case there was no connection.
    private func loadArtwork() {
        guard let url = item?.artworkURL, artwork?.url != url else { return }
        Task {
            guard let image = await ArtworkCache.shared.image(for: url), item?.artworkURL == url else { return }
            artwork = (url, Self.artwork(image))
            updateNowPlaying()
        }
    }

    private func updateNowPlaying() {
        guard let item else { return }
        // Without this, the system page in the Simulator shows a play button during playback.
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: item.title,
            MPMediaItemPropertyArtist: item.podcast,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: time,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(player.defaultRate) : 0,
        ]
        if let artwork, artwork.url == item.artworkURL { info[MPMediaItemPropertyArtwork] = artwork.picture }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    /// Not on the main actor, because the system asks for the picture on a thread of its own.
    private nonisolated static func artwork(_ image: CGImage) -> MPMediaItemArtwork {
        let picture = UIImage(cgImage: image)
        return MPMediaItemArtwork(boundsSize: picture.size) { @Sendable _ in picture }
    }
}
