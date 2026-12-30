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
            PlayButton(size: 30)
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
    private static let reach: CGFloat = 7

    var body: some View {
        let isPlaying = item.map { player.isPlaying($0.id) } ?? player.isPlaying
        Button {
            if let item { player.toggle(item) } else { player.toggle() }
        } label: {
            // All of it is in the label, as only that takes the taps, and so does a little space around the circle.
            Label(isPlaying ? "Pause" : "Play", systemImage: isPlaying ? "pause.fill" : "play.fill")
                .labelStyle(.iconOnly)
                .font(.system(size: size * 0.42))
                .foregroundStyle(Theme.onAccent)
                .frame(width: size, height: size)
                .background(Theme.accent, in: .circle)
                .padding(Self.reach)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(-Self.reach)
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
    @State private var extras: EpisodeExtras?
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
                pages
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
        .task(id: player.item?.id) {
            extras = nil
            guard let id = player.item?.id else { return }
            extras = phone.storedExtras(of: id)
            if let new = await phone.loadExtras(of: id), !Task.isCancelled { extras = new }
        }
    }

    /// The buttons at the bottom: what plays next, the chapters and the show notes, for as far as there are any.
    private var pages: some View {
        let chapters = EpisodeExtras.entries(extras, points: player.item.flatMap { phone.state.item($0.id) ?? $0 }?.keyPoints ?? [])
        return HStack(spacing: 6) {
            NavigationLink { EpisodesPage(page: .queue) } label: {
                pageLabel("text.line.first.and.arrowtriangle.forward", phone.state.queue?.count ?? 0)
            }
            .accessibilityLabel("Up next")
            if chapters.contains(where: { $0.start != nil }) {
                NavigationLink { ChaptersPage(entries: chapters) } label: { pageLabel("list.bullet") }
                    .accessibilityLabel("Chapters")
            }
            if let notes = extras?.notes, !notes.isEmpty {
                NavigationLink { NotesPage(text: notes) } label: { pageLabel("doc.plaintext") }
                    .accessibilityLabel("Show notes")
            }
        }
    }

    private func pageLabel(_ image: String, _ count: Int = 0) -> some View {
        HStack(spacing: 4) {
            Image(systemName: image)
            if count > 0 { Text(count, format: .number).monospacedDigit() }
        }
        .font(.yap(.footnote, .heavy)).foregroundStyle(Theme.accent)
        .frame(minWidth: 44, minHeight: 30)
        .contentShape(.rect)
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

/// The system's volume control, which only shows while the Digital Crown turns.
/// The control does not tell when it is turned, so between turns the crown is with a view that does, and the first
/// movement hands it over.
private struct VolumeControl: View {
    @State private var control = WKInterfaceVolumeControl(origin: .local)
    @State private var turns = 0.0
    @State private var isShown = false
    @FocusState private var isWaiting: Bool

    var body: some View {
        Representable(control: control)
            // Not quite 0, as the system could then take the crown from it.
            .opacity(isShown ? 1 : 0.02)
            .animation(.easeOut(duration: 0.2), value: isShown)
            .allowsHitTesting(false)
            .frame(width: 34, height: 34)
            .background {
                Color.clear
                    .focusable(!isShown)
                    .focused($isWaiting)
                    .focusEffectDisabled()
                    .digitalCrownRotation($turns, from: -1_000_000, through: 1_000_000, sensitivity: .high, isHapticFeedbackEnabled: false)
                    .digitalCrownAccessory(.hidden)
                    .accessibilityHidden(true)
            }
            .onChange(of: turns) { isShown = true }
            .task(id: isShown) {
                guard isShown else {
                    while !Task.isCancelled {
                        // Taps elsewhere take the crown away.
                        isWaiting = true
                        try? await Task.sleep(for: .seconds(1))
                    }
                    return
                }
                isWaiting = false
                for _ in 0..<6 {
                    control.focus()
                    guard (try? await Task.sleep(for: .milliseconds(500))) != nil else { return }
                }
                control.resignFocus()
                isShown = false
            }
    }

    private struct Representable: WKInterfaceObjectRepresentable {
        let control: WKInterfaceVolumeControl

        func makeWKInterfaceObject(context: Context) -> WKInterfaceVolumeControl { control }
        func updateWKInterfaceObject(_ control: WKInterfaceVolumeControl, context: Context) {}
    }
}
