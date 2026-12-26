import SwiftUI
import WidgetKit

/// The talking mouth on a watch face. A tap opens the app.
@main
struct YapstractWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "dk.erik.yapstract.open", provider: Provider()) { _ in
            WidgetView().containerBackground(.clear, for: .widget)
        }
        .configurationDisplayName("Yapstract")
        .description("Opens your podcasts.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryInline])
    }
}

/// The complication never changes, so there is one entry.
struct Provider: TimelineProvider {
    struct Entry: TimelineEntry { let date: Date }

    func placeholder(in context: Context) -> Entry { Entry(date: .now) }
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) { completion(Entry(date: .now)) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        completion(Timeline(entries: [Entry(date: .now)], policy: .never))
    }
}

private struct WidgetView: View {
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryInline: Label("Yapstract", systemImage: "mouth.fill")
        case .accessoryCorner: MouthIcon().widgetLabel("Yapstract")
        default: MouthIcon()
        }
    }
}

struct MouthIcon: View {
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        ZStack {
            if mode == .fullColor {
                Circle().fill(Color(red: 1, green: 0.788, blue: 0.122))
                Mouth(part: .whole).fill(Color(red: 0.09, green: 0.075, blue: 0.039))
                Mouth(part: .teeth).fill(.white)
                Mouth(part: .tongue).fill(Color(red: 1, green: 0.486, blue: 0.612))
            } else {
                // Tinted faces only keep how opaque each part is.
                AccessoryWidgetBackground().clipShape(.circle)
                Group {
                    Mouth(part: .whole).fill(.white.opacity(0.4))
                    Mouth(part: .teeth).fill(.white)
                    Mouth(part: .tongue).fill(.white)
                }
                .widgetAccentable()
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityLabel("Yapstract")
    }
}

/// The mouth of `design/icon.svg`, which is drawn on a 1024 by 1024 canvas.
struct Mouth: Shape {
    enum Part { case whole, teeth, tongue }
    let part: Part

    func path(in rect: CGRect) -> Path {
        var whole = Path()
        whole.move(to: CGPoint(x: 236, y: 268))
        whole.addLine(to: CGPoint(x: 788, y: 268))
        whole.addArc(tangent1End: CGPoint(x: 852, y: 268), tangent2End: CGPoint(x: 852, y: 332), radius: 64)
        whole.addLine(to: CGPoint(x: 852, y: 410))
        whole.addCurve(to: CGPoint(x: 540, y: 762), control1: CGPoint(x: 852, y: 624), control2: CGPoint(x: 722, y: 748))
        whole.addLine(to: CGPoint(x: 404, y: 872))
        whole.addCurve(to: CGPoint(x: 366, y: 852), control1: CGPoint(x: 386, y: 886), control2: CGPoint(x: 364, y: 874))
        whole.addLine(to: CGPoint(x: 374, y: 738))
        whole.addCurve(to: CGPoint(x: 172, y: 410), control1: CGPoint(x: 246, y: 694), control2: CGPoint(x: 172, y: 578))
        whole.addLine(to: CGPoint(x: 172, y: 332))
        whole.addArc(tangent1End: CGPoint(x: 172, y: 268), tangent2End: CGPoint(x: 236, y: 268), radius: 64)
        whole.closeSubpath()
        let teeth = Path(roundedRect: CGRect(x: 236, y: 228, width: 552, height: 164), cornerRadius: 48).intersection(whole)
        let tongue = Path(ellipseIn: CGRect(x: 324, y: 550, width: 472, height: 340)).intersection(whole)
        let path = switch part {
        case .whole: whole
        case .teeth: teeth
        case .tongue: tongue
        }
        let scale = min(rect.width, rect.height) / 1024
        return path.applying(CGAffineTransform(translationX: rect.minX, y: rect.minY).scaledBy(x: scale, y: scale))
    }
}
