import SwiftUI
import YapstractCore

/// The look: yellow and black, with summaries as speech bubbles.
enum Theme {
    static let sun = Color(hex: 0xFFC91F)
    static let ink = Color(hex: 0x17130A)
    static let tongue = Color(hex: 0xFF7C9C)
    /// Behind the feed.
    static let feed = Color(light: 0xFFC91F, dark: 0x17130A)
    /// Behind every other page.
    static let paper = Color(light: 0xFFFBEF, dark: 0x17130A)
    static let bubble = Color(light: 0xFFFFFF, dark: 0x2B2516)
    static let track = Color(light: 0xEFE3BC, dark: 0x4A4027)
    /// The main buttons: black on light, yellow on dark.
    static let button = Color(light: 0x17130A, dark: 0xFFC91F)
    static let buttonLabel = Color(light: 0xFFC91F, dark: 0x17130A)

    /// The large titles of the pages are drawn by UIKit.
    @MainActor static func setUpNavigationTitles() {
        let weight = 0x77676874 // "wght", the font's weight axis
        let font = UIFont(descriptor: UIFontDescriptor(fontAttributes: [
            .name: "Gabarito-Regular", UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): [weight: 900],
        ]), size: 40)
        UINavigationBar.appearance().largeTitleTextAttributes = [.font: UIFontMetrics(forTextStyle: .largeTitle).scaledFont(for: font)]
    }
}

private extension Color {
    init(hex: UInt32) { self.init(uiColor: UIColor(hex: hex)) }
    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { UIColor(hex: $0.userInterfaceStyle == .dark ? dark : light) })
    }
}

private extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

extension Font {
    /// Gabarito, in the system's sizes, so it follows the text size the user has chosen.
    static func yap(_ style: Font.TextStyle, _ weight: Font.Weight = .medium) -> Font {
        let size: CGFloat = switch style {
        case .largeTitle: 34
        case .title: 28
        case .title2: 24
        case .title3: 21
        case .headline, .body: 17
        case .subheadline: 15
        case .footnote: 14
        default: 13
        }
        return .custom("Gabarito", size: size, relativeTo: style).weight(weight)
    }
}

/// A speech bubble with its tail below, pointing out to the left or the right. The tail is outside the shape's frame.
struct Bubble: Shape {
    static let tail: CGFloat = 16
    let pointsLeft: Bool

    func path(in rect: CGRect) -> Path {
        var tail = Path()
        tail.move(to: CGPoint(x: 34, y: rect.height - 4))
        tail.addLine(to: CGPoint(x: 28, y: rect.height + Self.tail - 3))
        tail.addQuadCurve(to: CGPoint(x: 32, y: rect.height + Self.tail - 1), control: CGPoint(x: 27, y: rect.height + Self.tail + 2))
        tail.addLine(to: CGPoint(x: 66, y: rect.height - 4))
        tail.closeSubpath()
        if !pointsLeft { tail = tail.applying(CGAffineTransform(scaleX: -1, y: 1).concatenating(.init(translationX: rect.width, y: 0))) }
        let body = Path(roundedRect: CGRect(origin: .zero, size: rect.size), cornerRadius: 26, style: .continuous)
        return body.union(tail).offsetBy(dx: rect.minX, dy: rect.minY)
    }
}

struct SectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.yap(.title3, .heavy)).foregroundStyle(Color.primary).textCase(nil)
    }
}

/// A time to jump to.
struct TimePill: View {
    let time: TimeInterval

    var body: some View {
        Text(TimeText.clock(time)).font(.yap(.footnote, .heavy)).monospacedDigit().foregroundStyle(Theme.ink)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .frame(minWidth: 50)
            .background(Theme.sun, in: .capsule)
    }
}

/// The step an episode is at, with a bar when it is known how far.
struct EpisodeProgress: View {
    let episode: Episode

    var body: some View {
        if let progress = episode.progress {
            VStack(spacing: 6) {
                HStack {
                    Text(episode.statusText)
                    Spacer()
                    Text(progress, format: .percent.precision(.fractionLength(0))).monospacedDigit()
                }
                .font(.yap(.subheadline, .bold))
                GeometryReader { area in
                    Capsule().fill(Theme.track).overlay(alignment: .leading) {
                        Capsule().fill(Theme.tongue).frame(width: max(12, area.size.width * progress))
                    }
                }
                .frame(height: 12)
            }
            .accessibilityElement()
            .accessibilityLabel(episode.statusText)
            .accessibilityValue(Text(progress, format: .percent.precision(.fractionLength(0))))
        } else {
            Text(episode.statusText).font(.yap(.subheadline)).foregroundStyle(.secondary)
        }
    }
}

struct MainButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.yap(.body, .heavy))
            .foregroundStyle(Theme.buttonLabel)
            .padding(.horizontal, 22).frame(minHeight: 50)
            .background(Theme.button, in: .capsule)
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

extension View {
    /// The page colour behind a list or a form.
    func page(_ color: Color = Theme.paper) -> some View {
        scrollContentBackground(.hidden).background(color.ignoresSafeArea())
    }
}
