import SwiftUI
import YapstractCore

/// The position in the episode, divided where its chapters begin. Drag or tap to move.
struct ChapterBar: View {
    @Binding var time: TimeInterval
    let duration: TimeInterval
    let chapters: [ChapterList.Stop]
    let onEditingChanged: (Bool) -> Void
    @State private var isDragging = false

    private var fraction: Double { min(max(time / duration, 0), 1) }

    var body: some View {
        GeometryReader { area in
            let width = area.size.width
            Canvas { context, size in
                let starts = [0] + chapters.map(\.start).filter { $0 > 0 && $0 < duration }
                let played = CGRect(x: 0, y: 0, width: size.width * fraction, height: size.height)
                let height: CGFloat = isDragging ? 14 : 10
                for (index, start) in starts.enumerated() {
                    let end = index + 1 < starts.count ? starts[index + 1] : duration
                    let left = size.width * start / duration
                    let gap: CGFloat = index + 1 < starts.count ? 3 : 0
                    let rect = CGRect(x: left, y: (size.height - height) / 2,
                                      width: max(size.width * end / duration - left - gap, 1), height: height)
                    let shape = Path(roundedRect: rect, cornerRadius: min(3, rect.width / 2))
                    let isCurrent = start <= time && time < end
                    if !isCurrent, rect.maxX <= played.maxX {
                        context.fill(shape, with: .color(.accentColor))
                    } else {
                        context.fill(shape, with: .color(isCurrent ? Theme.tongue.opacity(0.45) : Theme.track))
                        if played.maxX > rect.minX {
                            var front = context
                            front.clip(to: Path(played))
                            front.fill(shape, with: .color(isCurrent ? Theme.tongue : .accentColor))
                        }
                    }
                }
            }
            .overlay(alignment: .leading) {
                Circle().fill(Theme.button).shadow(color: .black.opacity(0.25), radius: 3, y: 1)
                    .frame(width: 20, height: 20)
                    .offset(x: (width - 20) * fraction)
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
