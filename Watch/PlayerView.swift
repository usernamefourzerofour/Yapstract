import AVFoundation
import SwiftUI
import WatchKit
import YapstractCore

struct MiniPlayer: View {
    @Environment(WatchPlayer.self) private var player
    let open: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Button(action: open) {
                Text(player.item?.title ?? "").font(.yap(.footnote, .bold)).lineLimit(1)
                    .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                    .contentShape(.rect)
            }
            .accessibilityHint("Opens the player")
            PlayButton(size: 28)
        }
        .buttonStyle(.plain)
        .padding(.leading, 14).padding(.trailing, 5)
        .background(Theme.track, in: .capsule)
        // Clear of the screen's round corners.
        .padding(.horizontal, 14).padding(.bottom, 8)
    }
}

extension View {
    /// Lets the last row of a list scroll clear of the mini player.
    func roomForMiniPlayer() -> some View { modifier(MiniPlayerRoom()) }
}

private struct MiniPlayerRoom: ViewModifier {
    @Environment(WatchPlayer.self) private var player

    func body(content: Content) -> some View {
        content.contentMargins(.bottom, player.item == nil ? nil : 52, for: .scrollContent)
    }
}

struct PlayButton: View {
    @Environment(WatchPlayer.self) private var player
    /// The episode in the player when nil.
    var item: WatchState.Item?
    let size: CGFloat

    var body: some View {
        let isPlaying = item.map { player.isPlaying($0.id) } ?? player.isPlaying
        Button(isPlaying ? "Pause" : "Play", systemImage: isPlaying ? "pause.fill" : "play.fill") {
            if let item { player.toggle(item) } else { player.toggle() }
        }
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .font(.system(size: size * 0.42))
            .foregroundStyle(Theme.onAccent)
            .frame(width: size, height: size)
            .background(Theme.accent, in: .circle)
    }
}

/// One page without scrolling, so the Digital Crown is free for the volume.
struct PlayerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(PhoneLink.self) private var phone
    @Environment(WatchPlayer.self) private var player
    @State private var path = NavigationPath()
    /// Set while a finger is on the timeline.
    @State private var target: TimeInterval?
    /// The 40 and 41 mm watches only have room for the title.
    private let isSmall = WKInterfaceDevice.current().screenBounds.height < 220

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 2) {
                HStack(spacing: 8) {
                    if !isSmall { Artwork(url: player.item?.artworkURL, size: 38) }
                    VStack(alignment: .leading, spacing: 0) {
                        if !isSmall {
                            Text(player.item?.podcast ?? "").font(.yap(.caption, .bold)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Text(player.item?.title ?? "").font(.yap(.footnote, .black)).lineLimit(isSmall ? 1 : 2)
                    }
                    Spacer(minLength: 0)
                }
                timeline
                Spacer(minLength: 0)
                HStack {
                    Button("Back 15 seconds", systemImage: "gobackward.15") { player.skip(-15) }.frame(width: 44, height: 44)
                    Spacer()
                    PlayButton(size: 46)
                    Spacer()
                    Button("Forward 30 seconds", systemImage: "goforward.30") { player.skip(30) }.frame(width: 44, height: 44)
                }
                .font(.title3)
                Spacer(minLength: 0)
                NavigationLink { EpisodesPage(page: .queue) } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "text.line.first.and.arrowtriangle.forward")
                        if let count = phone.state.queue?.count, count > 0 { Text(count, format: .number).monospacedDigit() }
                    }
                    .font(.yap(.footnote, .heavy)).foregroundStyle(Theme.accent)
                    .frame(minWidth: 44, minHeight: 30)
                    .contentShape(.rect)
                }
                .accessibilityLabel("Up next")
            }
            .overlay(alignment: .topTrailing) { VolumeControl() }
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .padding(.horizontal, 4).padding(.bottom, 4)
            .ignoresSafeArea(edges: .bottom)
            .page(Theme.paper)
            .episodeDestinations($path)
        }
        // The system fills the close button with the tint.
        .tint(Theme.track)
        .followsPhone()
        .onChange(of: player.item == nil) { _, ended in if ended { dismiss() } }
    }

    private var length: TimeInterval { player.duration > 0 ? player.duration : player.item?.duration ?? 0 }

    private var timeline: some View {
        let time = target ?? player.time
        return VStack(spacing: 0) {
            GeometryReader { area in
                Bar(part: length > 0 ? time / length : 0, height: target == nil ? 6 : 12)
                    .frame(maxHeight: .infinity)
                    .contentShape(.rect)
                    .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                        guard length > 0 else { return }
                        target = min(max(drag.location.x / area.size.width, 0), 1) * length
                    }.onEnded { _ in
                        if let target { player.seek(to: target) }
                        target = nil
                    })
            }
            // Taller than the bar, to be easy to hit.
            .frame(height: 24)
            HStack {
                Text(TimeText.clock(time)).foregroundStyle(target == nil ? Color.primary : Theme.tongue)
                Spacer()
                Text(TimeText.clock(length)).foregroundStyle(.secondary)
            }
            .font(.yap(.caption, .bold)).monospacedDigit()
        }
        .animation(.snappy(duration: 0.15), value: target == nil)
        .accessibilityElement()
        .accessibilityLabel("Position")
        .accessibilityValue(TimeText.clock(time))
        .accessibilityAdjustableAction { player.skip($0 == .increment ? 30 : -15) }
    }
}

/// Changes the volume with the Digital Crown for as long as it is on the screen, and shows the level next to the
/// crown while it changes. An app cannot show the system's own bar, only a ring that is always there, so that one is hidden.
private struct VolumeControl: View {
    @State private var control = WKInterfaceVolumeControl(origin: .local)
    @State private var volume: Float = 0
    @State private var isShown = false

    var body: some View {
        Representable(control: control)
            // Not quite 0, as the system could then take the crown from it.
            .opacity(0.02)
            .allowsHitTesting(false)
            .frame(width: 8, height: 48)
            .overlay {
                Capsule().fill(Theme.track).overlay(alignment: .bottom) {
                    Capsule().fill(.green).frame(height: 48 * CGFloat(volume))
                }
                .clipShape(.capsule)
                .opacity(isShown ? 1 : 0)
                .animation(.easeOut(duration: 0.2), value: isShown)
            }
            .task {
                while !Task.isCancelled {
                    // Taps elsewhere take the crown away.
                    control.focus()
                    try? await Task.sleep(for: .seconds(1))
                }
            }
            .task {
                // The first value is the level now, not a change.
                for await new in AVAudioSession.sharedInstance().publisher(for: \.outputVolume).dropFirst().values {
                    volume = new
                    isShown = true
                }
            }
            .task(id: volume) {
                guard isShown, (try? await Task.sleep(for: .seconds(1.5))) != nil else { return }
                isShown = false
            }
    }

    private struct Representable: WKInterfaceObjectRepresentable {
        let control: WKInterfaceVolumeControl

        func makeWKInterfaceObject(context: Context) -> WKInterfaceVolumeControl { control }
        func updateWKInterfaceObject(_ control: WKInterfaceVolumeControl, context: Context) {}
    }
}
