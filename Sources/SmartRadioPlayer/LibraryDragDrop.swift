import SwiftUI

/// Was in der Bibliothek gerade gezogen wird.
enum LibraryDrag: Equatable {
    case station(String)
    case folder(String)

    /// Beim Überfahren sind die gezogenen Daten noch nicht lesbar, deshalb hier gemerkt.
    @MainActor static var current: LibraryDrag?

    /// Sender als reine ID: Die versteht auch der Knopf „Startseite“.
    var payload: String {
        switch self {
        case .station(let id): id
        case .folder(let name): "smartradio-folder:" + name
        }
    }
}

enum DropSpot { case before, onto, after }

/// Macht Kachel oder Zeile ziehbar und zum Ablageziel: am Rand einsortieren, in der Mitte in einen Ordner.
/// Nur zusammen mit `onTapGesture`: Auf einem `Button` und mit `.draggable` beginnt macOS das Ziehen nicht.
struct LibraryDragDrop<Preview: View>: ViewModifier {
    let item: LibraryDrag
    /// Sortierrichtung: Kacheln nebeneinander, Zeilen untereinander.
    let axis: Axis
    let gap: CGFloat
    /// Sender auf Sender legt einen Ordner an (nur auf der Startseite).
    var canMakeFolder = false
    @Binding var spot: DropSpot?
    let onDrop: (LibraryDrag, DropSpot) -> Void
    @ViewBuilder let preview: () -> Preview
    @State private var length: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .onDrag {
                LibraryDrag.current = item
                return NSItemProvider(object: item.payload as NSString)
            } preview: {
                preview()
            }
            .background(GeometryReader { geo in
                let size = axis == .horizontal ? geo.size.width : geo.size.height
                Color.clear.onAppear { length = size }.onChange(of: size) { _, new in length = new }
            })
            .overlay(alignment: axis == .horizontal
                ? (spot == .before ? .leading : .trailing) : (spot == .before ? .top : .bottom)) { insertionMark }
            .onDrop(of: [.text], delegate: LibraryDropDelegate(
                spotAt: { location in
                    Self.spot(at: (axis == .horizontal ? location.x : location.y) / max(length, 1),
                              dragged: LibraryDrag.current, target: item, canMakeFolder: canMakeFolder)
                },
                spot: $spot, onDrop: onDrop))
    }

    /// Strich an der Stelle, an der das Gezogene landet.
    @ViewBuilder
    private var insertionMark: some View {
        if spot == .before || spot == .after {
            let shift = (spot == .before ? -1 : 1) * (gap / 2 + 1.5)
            Capsule().fill(Color.accentColor)
                .frame(width: axis == .horizontal ? 3 : nil, height: axis == .vertical ? 3 : nil)
                .offset(x: axis == .horizontal ? shift : 0, y: axis == .vertical ? shift : 0)
                .allowsHitTesting(false)
        }
    }

    /// `part`: Stelle über dem Ziel, 0 = Anfang, 1 = Ende. `nil`: hier lässt sich nichts ablegen.
    static func spot(at part: CGFloat, dragged: LibraryDrag?, target: LibraryDrag, canMakeFolder: Bool) -> DropSpot? {
        guard let dragged, dragged != target else { return nil }
        switch (dragged, target) {
        case (.station, .folder): return .onto
        case (.folder, .station): return nil
        case (.station, .station) where canMakeFolder: return part < 0.3 ? .before : part > 0.7 ? .after : .onto
        default: return part < 0.5 ? .before : .after
        }
    }
}

extension View {
    /// Füllt die Spalte und nimmt links und rechts den halben Abstand zur Nachbarkachel mit:
    /// Der Strich liegt so bei jeder Fensterbreite genau in der Mitte der Lücke.
    func gridCell() -> some View {
        frame(maxWidth: .infinity)
            .padding(.horizontal, 7)
            .contentShape(Rectangle())
    }
}

private struct LibraryDropDelegate: DropDelegate {
    let spotAt: (CGPoint) -> DropSpot?
    @Binding var spot: DropSpot?
    let onDrop: (LibraryDrag, DropSpot) -> Void

    func dropUpdated(info: DropInfo) -> DropProposal? {
        spot = spotAt(info.location)
        return DropProposal(operation: spot == nil ? .forbidden : .move)
    }

    func dropExited(info: DropInfo) { spot = nil }

    func performDrop(info: DropInfo) -> Bool {
        let target = spotAt(info.location)
        spot = nil
        guard let target, let dragged = LibraryDrag.current,
              let provider = info.itemProviders(for: [.text]).first else { return false }
        _ = provider.loadObject(ofClass: String.self) { text, _ in
            // Text aus anderen Programmen ignorieren.
            guard text == dragged.payload else { return }
            Task { @MainActor in onDrop(dragged, target) }
        }
        return true
    }
}
