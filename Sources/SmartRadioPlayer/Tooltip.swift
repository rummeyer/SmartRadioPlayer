import SwiftUI

extension View {
    /// Kurzer Hinweis, wenn der Mauszeiger stehen bleibt. Auf dem Mac der des Systems; iPadOS zeigt `help` nicht an
    /// (nur VoiceOver liest es vor), dort zeichnet ihn der nächste `TipHost`.
    func tip(_ text: Text) -> some View {
        #if os(macOS)
        help(text)
        #else
        help(text).modifier(PointerTip(text: text))
        #endif
    }

    func tip(_ key: LocalizedStringKey) -> some View { tip(Text(key)) }

    /// Zeigt die Hinweise dieser Ansicht. Jedes Sheet braucht einen eigenen, sonst lägen sie dahinter.
    @ViewBuilder
    func showsTips() -> some View {
        #if os(macOS)
        self
        #else
        if UIDevice.current.userInterfaceIdiom == .pad { modifier(TipHost()) } else { self }
        #endif
    }
}

#if os(iOS)
/// Merkt sich, worauf der Zeiger steht. Die Knöpfe selbst ändern sich dabei nicht: Neu gezeichnete Menüs verschlucken Berührungen.
@MainActor
final class TipModel: ObservableObject {
    struct Tip {
        let text: Text
        let location: CGPoint
    }

    static let space = "tips"
    /// In den Klicktests berührt der Zeiger einen Knopf nur für Millisekunden.
    private static let staysForTests = LaunchOption.value("tipsStay") == "1"

    @Published private(set) var shown: Tip?
    /// Alles unter dem Zeiger, z. B. eine Zeile und das Symbol darin; das Innerste zählt.
    private var hovered: [Namespace.ID: (depth: Int, text: Text)] = [:]
    private var current: Namespace.ID?
    private var location = CGPoint.zero
    private var timer: Task<Void, Never>?

    func hover(_ id: Namespace.ID, depth: Int, text: Text, at point: CGPoint) {
        location = point
        if Self.staysForTests { hovered.removeAll() }
        hovered[id] = (depth, text)
        update()
    }

    func leave(_ id: Namespace.ID) {
        guard !Self.staysForTests, hovered.removeValue(forKey: id) != nil else { return }
        update()
    }

    /// Geklickt, und der Hinweis stimmt nicht mehr: erst wieder zeigen, wenn der Zeiger neu darauf kommt.
    func textChanged(_ id: Namespace.ID) { if current == id { hide() } }

    private func update() {
        let top = hovered.max { $0.value.depth < $1.value.depth }
        guard top?.key != current else { return }
        current = top?.key
        hide()
        guard let id = top?.key else { return }
        timer = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled, let self, let text = self.hovered[id]?.text else { return }
            self.shown = Tip(text: text, location: self.location)
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled, !Self.staysForTests { self.shown = nil }
        }
    }

    private func hide() {
        timer?.cancel()
        if shown != nil { shown = nil }
    }
}

private struct TipModelKey: EnvironmentKey { static let defaultValue: TipModel? = nil }
private struct TipDepthKey: EnvironmentKey { static let defaultValue = 0 }

private extension EnvironmentValues {
    var tips: TipModel? {
        get { self[TipModelKey.self] }
        set { self[TipModelKey.self] = newValue }
    }
    var tipDepth: Int {
        get { self[TipDepthKey.self] }
        set { self[TipDepthKey.self] = newValue }
    }
}

private struct PointerTip: ViewModifier {
    @Environment(\.tips) private var tips
    @Environment(\.tipDepth) private var depth
    @Namespace private var id
    let text: Text

    func body(content: Content) -> some View {
        if let tips {
            content
                .environment(\.tipDepth, depth + 1)
                .onContinuousHover(coordinateSpace: .named(TipModel.space)) { phase in
                    if case .active(let point) = phase { tips.hover(id, depth: depth, text: text, at: point) } else { tips.leave(id) }
                }
                .onChange(of: text) { tips.textChanged(id) }
                .onDisappear { tips.leave(id) }
        } else {
            content
        }
    }
}

private struct TipHost: ViewModifier {
    @StateObject private var model = TipModel()

    func body(content: Content) -> some View {
        content
            .environment(\.tips, model)
            .overlay { TipBubble(model: model) }
            .coordinateSpace(.named(TipModel.space))
    }
}

/// Nur sie beobachtet das Modell.
private struct TipBubble: View {
    @ObservedObject var model: TipModel

    var body: some View {
        ZStack {
            if let tip = model.shown {
                TipLayout(point: tip.location) {
                    tip.text
                        .font(.footnote)
                        .foregroundStyle(Color.primary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.windowSurface)
                                .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
                        )
                        .accessibilityIdentifier("tip")
                }
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: model.shown == nil)
        .allowsHitTesting(false)
    }
}

/// Unter dem Zeiger, am unteren Rand darüber, nie über den Rand hinaus.
private struct TipLayout: Layout {
    let point: CGPoint

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let margin = 8.0, offer = ProposedViewSize(width: min(bounds.width - 2 * margin, 320), height: nil)
        for view in subviews {
            let size = view.sizeThatFits(offer)
            let x = min(max(point.x - size.width / 2, margin), max(margin, bounds.width - size.width - margin))
            let below = point.y + 22
            let y = below + size.height + margin <= bounds.height ? below : point.y - 16 - size.height
            view.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y), proposal: offer)
        }
    }
}
#endif
