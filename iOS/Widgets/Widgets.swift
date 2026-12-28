import AppIntents
import SwiftUI
import WidgetKit

@main
struct SmartRadioWidgets: WidgetBundle {
    var body: some Widget {
        RadioWidget()
        StationsWidget()
        if #available(iOS 18.0, *) {
            PlaybackControl()
            LikeControl()
        }
    }
}

struct ContentEntry: TimelineEntry {
    let date = Date()
    let content: WidgetContent
}

/// Immer nur der jetzige Stand: Die App lädt die Widgets neu, sobald sich etwas ändert.
struct ContentProvider: TimelineProvider {
    func placeholder(in context: Context) -> ContentEntry { ContentEntry(content: .example) }

    func getSnapshot(in context: Context, completion: @escaping (ContentEntry) -> Void) {
        let content = WidgetContent.load()
        completion(ContentEntry(content: context.isPreview && content.state == nil ? .example : content))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ContentEntry>) -> Void) {
        completion(Timeline(entries: [ContentEntry(content: .load())], policy: .never))
    }
}

extension WidgetContent {
    /// Für die Widget-Auswahl, solange die App noch leer ist.
    static var example: WidgetContent {
        WidgetContent(state: RadioState(station: "Smart Radio", title: String(localized: "Titel"), subtitle: String(localized: "Interpret"),
                                        isPlaying: true, canSkip: true),
                      stations: (1...8).map { WidgetStation(id: "\($0)", name: String(localized: "Sender")) })
    }
}

// MARK: - Was läuft

struct RadioWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Radio", provider: ContentProvider()) { entry in
            RadioWidgetView(content: entry.content).containerBackground(.background, for: .widget)
                .widgetURL(URL(string: "smartradio://player"))      // öffnet den Player, siehe `onOpenURL`
        }
        .configurationDisplayName("Radio")
        .description("Was gerade läuft, mit Wiedergabe und deinen Sendern.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
    }
}

struct RadioWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let content: WidgetContent

    var body: some View {
        if let state = content.state {
            switch family {
            case .accessoryRectangular: lockScreen(state)
            case .systemMedium: medium(state)
            default: small(state)
            }
        } else {
            EmptyHint()
        }
    }

    private func small(_ state: RadioState) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                Cover(name: state.cover, size: 62)
                Spacer(minLength: 0)
                PlayButton(state: state, size: 38)
            }
            Spacer(minLength: 0)
            SongText(state: state)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func medium(_ state: RadioState) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                Cover(name: state.cover, size: 62)
                SongText(state: state)
                Spacer(minLength: 0)
                // Drei Knöpfe: etwas kleiner und enger, damit der Titel Platz behält.
                HStack(spacing: 6) {
                    LikeButton(state: state, size: 34)
                    PlayButton(state: state, size: 34)
                    NextButton(state: state, size: 34)
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                ForEach(content.stations.prefix(6)) { station in
                    StationButton(station: station, isCurrent: station.id == content.stationID, size: 40, showsName: false)
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private func lockScreen(_ state: RadioState) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(state.title).font(.headline).widgetAccentable()
                Text(state.subtitle)
                if state.showsStation { Text(state.station).foregroundStyle(.secondary) }
            }
            .font(.caption)
            .lineLimit(1)
            Spacer(minLength: 0)
            Button(intent: PlaybackIntent(play: !state.isPlaying)) {
                Image(systemName: state.isPlaying ? "pause.fill" : "play.fill").font(.title3)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(state.isPlaying ? Text("Pause") : Text("Abspielen"))
        }
    }
}

// MARK: - Kontrollzentrum (ab iOS 18)

/// Stand für die Schalter: dieselbe Datei wie für die Widgets.
@available(iOS 18.0, *)
struct RadioStateValue: ControlValueProvider {
    let liked: Bool
    var previewValue: Bool { false }

    func currentValue() async throws -> Bool {
        let state = WidgetContent.load().state
        return liked ? state?.liked == true : state?.isPlaying == true
    }
}

@available(iOS 18.0, *)
struct PlaybackControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "Playback", provider: RadioStateValue(liked: false)) { playing in
            ControlWidgetToggle("Smart Radio", isOn: playing, action: PlaybackIntent()) { on in
                Label(on ? "Spielt" : "Angehalten", systemImage: on ? "pause.fill" : "play.fill")
            }
        }
        .displayName("Radio abspielen")
        .description("Spielt den Sender oder hält ihn an.")
    }
}

@available(iOS 18.0, *)
struct LikeControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "Like", provider: RadioStateValue(liked: true)) { liked in
            ControlWidgetToggle("Gefällt mir", isOn: liked, action: LikeIntent()) { on in
                Label("Gefällt mir", systemImage: on ? "hand.thumbsup.fill" : "hand.thumbsup")
            }
        }
        .displayName("Gefällt mir")
        .description("Merkt sich den laufenden Song unter den Lieblingssongs.")
    }
}

// MARK: - Sender

struct StationsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Stations", provider: ContentProvider()) { entry in
            StationsWidgetView(content: entry.content).containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Sender")
        .description("Deine Favoriten. Ein Tipp spielt den Sender ab.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct StationsWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let content: WidgetContent

    var body: some View {
        if content.stations.isEmpty {
            EmptyHint()
        } else {
            let columns = family == .systemMedium ? 4 : 2
            let rows = Array(content.stations.prefix(columns * 2))
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                ForEach(0..<2, id: \.self) { row in
                    GridRow {
                        ForEach(0..<columns, id: \.self) { column in
                            if let station = rows.dropFirst(row * columns + column).first {
                                StationButton(station: station, isCurrent: station.id == content.stationID, size: 44, showsName: true)
                                    .frame(maxWidth: .infinity)
                            } else {
                                Color.clear
                            }
                        }
                    }
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }
}

// MARK: - Bausteine

struct EmptyHint: View {
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "radio").font(.title2)
            Text("Sender in der App hinzufügen").font(.caption).multilineTextAlignment(.center)
        }
        .foregroundStyle(.secondary)
    }
}

struct Cover: View {
    let name: String?
    let size: CGFloat

    var body: some View {
        ZStack {
            Color.primary.opacity(0.08)
            if let image = SharedImage.load(name, points: size) {
                Image(uiImage: image).resizable().fullColor().aspectRatio(contentMode: .fit)
            } else {
                Image(systemName: "radio").font(.system(size: size * 0.4)).foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.16, style: .continuous))
        .accessibilityHidden(true)
    }
}

private extension Image {
    /// Getönter Home-Bildschirm (ab iOS 18): Cover und Logos bleiben farbig, sonst wären sie nur Flächen.
    @ViewBuilder
    func fullColor() -> some View {
        if #available(iOS 18.0, *) { widgetAccentedRenderingMode(.fullColor) } else { self }
    }
}

private extension RadioState {
    /// Ohne bekannten Titel steht der Sender schon in der ersten Zeile.
    var showsStation: Bool { station != title && station != subtitle }
}

struct SongText: View {
    let state: RadioState

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(state.title).font(.subheadline.weight(.semibold)).lineLimit(2).minimumScaleFactor(0.85)
            Text(state.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            if state.showsStation {
                Text(state.station).font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
            }
        }
    }
}

struct PlayButton: View {
    let state: RadioState
    let size: CGFloat

    var body: some View {
        Button(intent: PlaybackIntent(play: !state.isPlaying)) {
            RoundSymbol(name: state.isPlaying ? "pause.fill" : "play.fill", size: size)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(state.isPlaying ? Text("Pause") : Text("Abspielen"))
    }
}

/// Ohne laufenden Song ausgegraut.
struct LikeButton: View {
    let state: RadioState
    let size: CGFloat

    var body: some View {
        let liked = state.liked == true
        Button(intent: LikeIntent(like: !liked)) {
            RoundSymbol(name: liked ? "hand.thumbsup.fill" : "hand.thumbsup", size: size)
        }
        .buttonStyle(.plain)
        .disabled(state.liked == nil)
        .opacity(state.liked == nil ? 0.35 : 1)
        .accessibilityLabel(Text("Gefällt mir"))
        .accessibilityValue(liked ? Text("Ein") : Text("Aus"))
    }
}

struct NextButton: View {
    let state: RadioState
    let size: CGFloat

    var body: some View {
        Button(intent: NextSongIntent()) { RoundSymbol(name: "forward.fill", size: size) }
            .buttonStyle(.plain)
            .disabled(!state.canSkip)
            .opacity(state.canSkip ? 1 : 0.35)
            .accessibilityLabel(Text("Nächster Titel"))
    }
}

struct RoundSymbol: View {
    let name: String
    let size: CGFloat

    var body: some View {
        Image(systemName: name)
            .font(.system(size: size * 0.42))
            .frame(width: size, height: size)
            .background(Circle().fill(.primary.opacity(0.1)))
            .contentShape(Circle())
    }
}

struct StationButton: View {
    let station: WidgetStation
    let isCurrent: Bool
    let size: CGFloat
    let showsName: Bool

    var body: some View {
        Button(intent: PlayStationIntent(station: station.id)) {
            VStack(spacing: 6) {
                Cover(name: station.logo, size: size)
                    .overlay {
                        if isCurrent {
                            // Mit Abstand, damit er sich von jedem Logo abhebt.
                            RoundedRectangle(cornerRadius: size * 0.16 + 4, style: .continuous).strokeBorder(.red, lineWidth: 2).padding(-4)
                        }
                    }
                if showsName {
                    Text(station.name).font(.system(size: 10)).lineLimit(1).foregroundStyle(isCurrent ? .primary : .secondary)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(station.name))
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}
