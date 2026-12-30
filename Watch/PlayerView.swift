import AVFoundation
import Combine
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
    /// The page of an episode has no mini player while that episode is in the player.
    func roomForMiniPlayer(unless id: String? = nil) -> some View { modifier(MiniPlayerRoom(page: id)) }
}

extension EnvironmentValues {
    /// Set to true to open the player. Nil where it is open already.
    @Entry var showsPlayer: Binding<Bool>?
}

private struct MiniPlayerRoom: ViewModifier {
    @Environment(WatchPlayer.self) private var player
    let page: String?

    func body(content: Content) -> some View {
        content.contentMargins(.bottom, player.item == nil || player.item?.id == page ? nil : 52, for: .scrollContent)
    }
}

struct PlayButton: View {
    @Environment(WatchPlayer.self) private var player
    /// The episode in the player when nil.
    var item: WatchState.Item?
    let size: CGFloat
    /// The player's page is dark in the light look too.
    var isOnPicture = false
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
                .foregroundStyle(isOnPicture ? Theme.ink : Theme.onAccent)
                .frame(width: size, height: size)
                .background(isOnPicture ? Theme.sun : Theme.accent, in: .circle)
                .padding(Self.reach)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(-Self.reach)
    }
}

/// One page without scrolling, so the Digital Crown is free for the volume. The podcast's picture is behind all of it,
/// so the page is dark in the light look too.
struct PlayerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(PhoneLink.self) private var phone
    @Environment(WatchPlayer.self) private var player
    @State private var path = NavigationPath()
    /// Set while a finger is on the timeline.
    @State private var target: TimeInterval?
    @State private var extras: EpisodeExtras?
    @State private var picture: CGImage?
    /// False while one of the other pages is open.
    @State private var isOnPicture = true

    var body: some View {
        let chapters = chapters
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                // Before the space around the buttons.
                words(chapters).layoutPriority(1)
                timeline(chapters)
                Spacer(minLength: 0)
                if chapters.isEmpty {
                    HStack(spacing: 0) { back; PlayButton(size: 50, isOnPicture: true); forward }.font(.title2)
                    Spacer(minLength: 0)
                    HStack(spacing: 6) {
                        queue
                        chapterList
                    }
                    .frame(maxWidth: 120, maxHeight: 30)
                } else {
                    HStack(spacing: 0) { queue; back; PlayButton(size: 44, isOnPicture: true); forward; chapterList }.font(.title3)
                }
            }
            .overlay(alignment: .top) { VolumeControl() }
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .padding(.horizontal, 4).padding(.bottom, 6)
            .ignoresSafeArea(edges: .bottom)
            .containerBackground(for: .navigation) { background }
            // When the other page has slid away.
            .task {
                try? await Task.sleep(for: .seconds(0.35))
                if !Task.isCancelled { isOnPicture = true }
            }
            .onDisappear { isOnPicture = false }
            .episodeDestinations($path)
        }
        .environment(\.showsPlayer, nil)
        // The picture is dark enough for the clock.
        .overlay(alignment: .topTrailing) { if !isOnPicture { ClockCorner().ignoresSafeArea().transition(.identity) } }
        // The system fills the close button with the tint.
        .tint(Theme.brown)
        // For the close button, on the dark picture. The other pages follow the iPhone.
        .environment(\.colorScheme, .dark)
        .onChange(of: player.item == nil) { _, ended in if ended { dismiss() } }
        .task(id: player.item?.artworkURL) { picture = await ArtworkCache.shared.image(for: player.item?.artworkURL, pixels: 500) }
        .task(id: player.item?.id) {
            extras = nil
            guard let id = player.item?.id else { return }
            extras = phone.storedExtras(of: id)
            if let new = await phone.loadExtras(of: id), !Task.isCancelled { extras = new }
        }
    }

    private var background: some View {
        Color.black
            .overlay { if let picture { Image(decorative: picture, scale: 1).resizable().scaledToFill() } }
            // Dark enough for white text on a white picture.
            .overlay {
                LinearGradient(stops: [.init(color: .black.opacity(0.66), location: 0.4), .init(color: .black.opacity(0.88), location: 0.72),
                                       .init(color: .black.opacity(0.94), location: 1)], startPoint: .top, endPoint: .bottom)
            }
            .clipped()
            .ignoresSafeArea()
    }

    /// The chapters one can jump to.
    private var chapters: [ChapterList.Entry] {
        let points = player.item.flatMap { phone.state.item($0.id) ?? $0 }?.keyPoints ?? []
        return EpisodeExtras.entries(extras, points: points).filter { $0.start != nil }
    }

    private var length: TimeInterval { player.duration > 0 ? player.duration : player.item?.duration ?? 0 }
    private var time: TimeInterval { target ?? player.time }
    private var part: Double { length > 0 ? min(max(time / length, 0), 1) : 0 }

    // MARK: Title and chapter

    /// As much as there is room for: the title goes before the chapter, and both before the podcast's name.
    @ViewBuilder private func words(_ chapters: [ChapterList.Entry]) -> some View {
        if chapters.isEmpty {
            ViewThatFits(in: .vertical) {
                title(.title3, lines: 2, showsPodcast: true)
                title(.title3, lines: 1, showsPodcast: true)
                title(.headline, lines: 1, showsPodcast: false)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            ViewThatFits(in: .vertical) {
                words(chapters, titleLines: 2, chapterLines: 2)
                words(chapters, titleLines: 2, chapterLines: 1)
                words(chapters, titleLines: 1, chapterLines: 1)
                words(chapters, titleLines: 1, chapterLines: 1, showsPodcast: false)
            }
        }
    }

    private func words(_ chapters: [ChapterList.Entry], titleLines: Int, chapterLines: Int, showsPodcast: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            title(.headline, lines: titleLines, showsPodcast: showsPodcast)
            Spacer(minLength: 3)
            bubble(chapters, lines: chapterLines)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func title(_ style: Font.TextStyle, lines: Int, showsPodcast: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(player.item?.title ?? "").font(.yap(style, .black)).lineLimit(lines)
            if showsPodcast {
                Text(player.item?.podcast ?? "").font(.yap(.footnote, .bold)).foregroundStyle(.white.opacity(0.85)).lineLimit(1)
            }
        }
        .padding(.horizontal, 4)
    }

    /// The chapter that plays, in a bubble that points at its place on the timeline. Opens the list of them all.
    private func bubble(_ chapters: [ChapterList.Entry], lines: Int) -> some View {
        let current = chapters.last { ($0.start ?? 0) <= time }
        let shown = current ?? chapters[0]
        return NavigationLink { ChaptersPage(entries: chapters).followsPhone().onAppear { isOnPicture = false } } label: {
            HStack(spacing: 4) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(current == nil ? "NEXT" : "NOW") · \(TimeText.clock(shown.start ?? 0))")
                        .font(.yap(.caption, .heavy)).monospacedDigit().opacity(0.7)
                    Text(shown.text).font(.yap(.footnote, .heavy)).lineLimit(lines)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.bold())
            }
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(Theme.sun, in: .rect(cornerRadius: 13))
            .overlay {
                GeometryReader { area in
                    Path { tip in
                        // Clear of the round corners.
                        let x = min(max(area.size.width * part, 20), area.size.width - 20)
                        tip.move(to: CGPoint(x: x - 7, y: area.size.height - 0.5))
                        tip.addLine(to: CGPoint(x: x + 7, y: area.size.height - 0.5))
                        tip.addLine(to: CGPoint(x: x, y: area.size.height + 6))
                    }
                    .fill(Theme.sun)
                }
            }
            .contentShape(.rect)
        }
        .accessibilityHint("Opens the chapters")
    }

    // MARK: Buttons

    private var back: some View {
        Button { player.skip(-15) } label: { Image(systemName: "gobackward.15").buttonArea() }.accessibilityLabel("Back 15 seconds")
    }

    private var forward: some View {
        Button { player.skip(30) } label: { Image(systemName: "goforward.30").buttonArea() }.accessibilityLabel("Forward 30 seconds")
    }

    private var queue: some View {
        let count = phone.state.queue?.count ?? 0
        return NavigationLink { EpisodesPage(page: .queue).followsPhone().onAppear { isOnPicture = false } } label: {
            HStack(spacing: 2) {
                Image(systemName: "text.line.first.and.arrowtriangle.forward")
                if count > 0 { Text(count, format: .number).monospacedDigit() }
            }
            .font(.yap(.footnote, .heavy)).foregroundStyle(Theme.sun)
            .buttonArea()
        }
        .accessibilityLabel("Up next, \(count)")
    }

    /// Without chapters, the page tells where they come from and can ask for them.
    private var chapterList: some View {
        NavigationLink { ChaptersPage(entries: chapters).followsPhone().onAppear { isOnPicture = false } } label: {
            Image(systemName: "book").font(.yap(.footnote, .heavy)).foregroundStyle(Theme.sun).buttonArea()
        }
        .accessibilityLabel("Chapters")
    }

    // MARK: Timeline

    private func timeline(_ chapters: [ChapterList.Entry]) -> some View {
        VStack(spacing: 0) {
            GeometryReader { area in
                segments(chapters)
                    .frame(height: target == nil ? 7 : 12)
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
            .frame(height: 22)
            HStack {
                Text(TimeText.clock(time)).foregroundStyle(target == nil ? Color.white : Theme.tongue)
                Spacer()
                if length > 0 { Text("\(TimeText.length(max(length - time, 0))) left").foregroundStyle(.white.opacity(0.85)) }
            }
            .font(.yap(.caption, .bold)).monospacedDigit()
            .padding(.top, -3).padding(.horizontal, 4)
        }
        .animation(.snappy(duration: 0.15), value: target == nil)
        .accessibilityElement()
        .accessibilityLabel("Position")
        .accessibilityValue(TimeText.clock(time))
        .accessibilityAdjustableAction { player.skip($0 == .increment ? 30 : -15) }
    }

    /// A piece for each chapter, as in the iPhone's player.
    private func segments(_ chapters: [ChapterList.Entry]) -> some View {
        Canvas { context, size in
            let starts = [0] + chapters.compactMap(\.start).filter { $0 > 0 && $0 < length }
            var played = context
            played.clip(to: Path(CGRect(x: 0, y: 0, width: size.width * part, height: size.height)))
            for (index, start) in starts.enumerated() {
                let isLast = index + 1 == starts.count
                let left = length > 0 ? size.width * start / length : 0
                let right = isLast ? size.width : size.width * starts[index + 1] / length - 2.5
                let rect = CGRect(x: left, y: 0, width: max(right - left, 1), height: size.height)
                let shape = Path(roundedRect: rect, cornerRadius: min(rect.width, size.height) / 2)
                context.fill(shape, with: .color(.white.opacity(0.25)))
                played.fill(shape, with: .color(Theme.tongue))
            }
        }
    }
}

private extension View {
    /// As large as there is room for, to be easy to hit.
    func buttonArea() -> some View { frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect) }
}

/// The Digital Crown turns the volume, and a bar next to it shows how loud it is while it changes, as in Apple's own apps.
/// Only the system's control can set the volume. It has no bar, so it is there unseen and the bar follows the volume.
private struct VolumeControl: View {
    @State private var control = WKInterfaceVolumeControl(origin: .local)
    @State private var volume = Double(AVAudioSession.sharedInstance().outputVolume)
    @State private var isShown = false
    @State private var changes = 0
    private let isOnLeft = WKInterfaceDevice.current().crownOrientation == .left

    var body: some View {
        Capsule().fill(.white.opacity(0.3))
            .overlay(alignment: .bottom) {
                Capsule().fill(.green).frame(height: Self.height * volume)
            }
            .clipShape(.capsule)
            .frame(width: 6, height: Self.height)
            .padding(3)
            .background(.black, in: .capsule)
            .opacity(isShown ? 1 : 0)
            .animation(.easeOut(duration: 0.2), value: isShown)
            .animation(.easeOut(duration: 0.1), value: volume)
            .background {
                // Not quite 0, as the system could then take the crown from it.
                Representable(control: control).frame(width: 34, height: 34).opacity(0.02)
            }
            .frame(maxWidth: .infinity, alignment: isOnLeft ? .leading : .trailing)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onReceive(AVAudioSession.sharedInstance().publisher(for: \.outputVolume).removeDuplicates().dropFirst().receive(on: DispatchQueue.main)) {
                volume = Double($0)
                changes += 1
            }
            .task(id: changes) {
                guard changes > 0 else { return }
                isShown = true
                guard (try? await Task.sleep(for: .seconds(1.5))) != nil else { return }
                isShown = false
            }
            .task {
                while !Task.isCancelled {
                    // Taps elsewhere take the crown away.
                    control.focus()
                    try? await Task.sleep(for: .seconds(1))
                }
            }
            .onDisappear { control.resignFocus() }
    }

    private static let height: CGFloat = 52

    private struct Representable: WKInterfaceObjectRepresentable {
        let control: WKInterfaceVolumeControl

        func makeWKInterfaceObject(context: Context) -> WKInterfaceVolumeControl { control }
        func updateWKInterfaceObject(_ control: WKInterfaceVolumeControl, context: Context) {}
    }
}
