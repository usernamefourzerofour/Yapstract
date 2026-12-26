import SwiftUI
import YapstractCore

/// The position in the episode, divided where its chapters begin. Drag or tap to move.
struct ChapterBar: View {
    @Binding var time: TimeInterval
    let duration: TimeInterval
    let chapters: [Chapter]
    let onEditingChanged: (Bool) -> Void
    @State private var isDragging = false

    private var fraction: Double { min(max(time / duration, 0), 1) }

    var body: some View {
        GeometryReader { area in
            let width = area.size.width
            Canvas { context, size in
                let starts = [0] + chapters.map(\.start).filter { $0 > 0 && $0 < duration }
                let played = CGRect(x: 0, y: 0, width: size.width * fraction, height: size.height)
                let height: CGFloat = isDragging ? 12 : 8
                for (index, start) in starts.enumerated() {
                    let end = index + 1 < starts.count ? starts[index + 1] : duration
                    let left = size.width * start / duration
                    let gap: CGFloat = index + 1 < starts.count ? 3 : 0
                    let rect = CGRect(x: left, y: (size.height - height) / 2,
                                      width: max(size.width * end / duration - left - gap, 1), height: height)
                    let shape = Path(roundedRect: rect, cornerRadius: min(height, rect.width) / 2)
                    context.fill(shape, with: .color(Theme.track))
                    var front = context
                    front.clip(to: Path(played))
                    front.fill(shape, with: .color(start <= time && time < end ? Theme.tongue : .accentColor))
                }
            }
            .overlay(alignment: .leading) {
                Circle().fill(Theme.button).shadow(color: .black.opacity(0.25), radius: 3, y: 1)
                    .frame(width: 24, height: 24)
                    .offset(x: (width - 24) * fraction)
            }
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    if !isDragging {
                        isDragging = true
                        onEditingChanged(true)
                    }
                    time = min(max(drag.location.x / width, 0), 1) * duration
                }
                .onEnded { _ in
                    isDragging = false
                    onEditingChanged(false)
                })
        }
        .frame(height: 44)
        .accessibilityElement()
        .accessibilityLabel("Position")
        .accessibilityValue(TimeText.clock(time))
        .accessibilityAdjustableAction { direction in
            onEditingChanged(true)
            time = min(max(time + (direction == .increment ? 30 : -15), 0), duration)
            onEditingChanged(false)
        }
    }
}
