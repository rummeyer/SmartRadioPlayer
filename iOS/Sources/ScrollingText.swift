import SwiftUI
import UIKit

/// Einzeiliger Text, der durchläuft, wenn er nicht passt: kurz stehen, einmal durch, von vorn.
/// Mit „Bewegung reduzieren“ bleibt er stehen und wird gekürzt.
struct ScrollingText: View {
    let text: String
    let style: Font.TextStyle
    var semibold = false
    var secondary = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var textWidth: CGFloat = 0
    @State private var width: CGFloat = 0

    private var scrolls: Bool { !reduceMotion && width > 0 && textWidth > width + 0.5 }

    var body: some View {
        Text(text)
            .lineLimit(1)
            .opacity(scrolls ? 0 : 1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                Text(text).lineLimit(1).fixedSize().hidden()
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { textWidth = $0 }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .overlay {
                if scrolls { Marquee(text: text, style: style, semibold: semibold, secondary: secondary).allowsHitTesting(false) }
            }
            .font(.system(style, weight: semibold ? .semibold : .regular))
            .foregroundStyle(secondary ? .secondary : .primary)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: text))
            .accessibilityAddTraits(.isStaticText)
    }
}

/// Der laufende Text. Core Animation bewegt ihn außerhalb der App: Er ruckelt nicht, wenn sie gerade rechnet oder zeichnet.
private struct Marquee: UIViewRepresentable {
    let text: String
    let style: Font.TextStyle
    let semibold: Bool
    let secondary: Bool

    func makeUIView(context: Context) -> MarqueeView { MarqueeView() }

    func updateUIView(_ view: MarqueeView, context: Context) {
        let traits = UITraitCollection(preferredContentSizeCategory: .init(context.environment.dynamicTypeSize))
        let size = UIFont.preferredFont(forTextStyle: style.uiStyle, compatibleWith: traits).pointSize
        view.show(text, font: .systemFont(ofSize: size, weight: semibold ? .semibold : .regular), color: secondary ? .secondaryLabel : .label)
    }

    /// Den Platz gibt der unsichtbare Text darunter vor.
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: MarqueeView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
}

private extension Font.TextStyle {
    /// Nur die hier gebrauchten.
    var uiStyle: UIFont.TextStyle {
        switch self {
        case .title3: .title3
        case .subheadline: .subheadline
        case .caption: .caption1
        default: .body
        }
    }
}

private final class MarqueeView: UIView {
    private static let gap: CGFloat = 48, fadeWidth: CGFloat = 14
    private static let pause = 3.0, pointsPerSecond = 30.0

    /// Zweimal hintereinander: Am Ende steht der zweite da, wo der erste anfing; den Sprung zurück sieht man nicht.
    private let labels = [UILabel(), UILabel()]
    private let strip = UIView()
    private let fade = CAGradientLayer()
    private var running: CGRect?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        clipsToBounds = true
        labels.forEach(strip.addSubview)
        addSubview(strip)
        fade.startPoint = CGPoint(x: 0, y: 0.5)
        fade.endPoint = CGPoint(x: 1, y: 0.5)
        layer.mask = fade
    }

    required init?(coder: NSCoder) { fatalError("nicht aus einer Datei") }

    func show(_ text: String, font: UIFont, color: UIColor) {
        guard labels[0].text != text || labels[0].font != font || labels[0].textColor != color else { return }
        for label in labels {
            label.text = text
            label.font = font
            label.textColor = color
        }
        running = nil
        setNeedsLayout()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        running = nil      // außerhalb des Fensters verwirft das System die Bewegung
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard window != nil, bounds.width > 0, running != bounds else { return }
        running = bounds
        let size = labels[0].intrinsicContentSize, distance = size.width + Self.gap
        for (i, label) in labels.enumerated() {
            label.frame = CGRect(x: CGFloat(i) * distance, y: 0, width: size.width, height: bounds.height)
        }
        strip.frame = CGRect(x: 0, y: 0, width: distance + size.width, height: bounds.height)
        fade.frame = bounds
        let edge = min(0.5, Self.fadeWidth / bounds.width)
        fade.locations = [0, edge as NSNumber, 1 - edge as NSNumber, 1]
        fade.colors = Self.fadeColors(left: 1)

        let duration = Self.pause + distance / Self.pointsPerSecond
        let start = Self.pause / duration
        run("transform.translation.x", values: [0, 0, -distance], times: [0, start, 1], duration, on: strip.layer)
        // Der linke Rand ist nur unterwegs weich, damit der Anfang im Stehen ganz zu lesen ist.
        let soft = 0.3 / duration
        run("colors", values: [1, 1, 0, 0, 1].map(Self.fadeColors), times: [0, start, start + soft, 1 - soft, 1], duration, on: fade)
    }

    private static func fadeColors(left: CGFloat) -> [CGColor] {
        [left, 1, 1, 0].map { UIColor.black.withAlphaComponent($0).cgColor }
    }

    private func run(_ keyPath: String, values: [Any], times: [Double], _ duration: Double, on layer: CALayer) {
        let animation = CAKeyframeAnimation(keyPath: keyPath)
        animation.values = values
        animation.keyTimes = times.map { $0 as NSNumber }
        animation.duration = duration
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false      // sonst steht der Text nach der Rückkehr aus dem Hintergrund
        // Langsames zeigt das System sonst mit weniger Bildern.
        animation.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 60, preferred: 60)
        layer.add(animation, forKey: keyPath)
    }
}
