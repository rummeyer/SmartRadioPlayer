import SmartRadioCore
import SwiftUI

struct HistoryView: View {
    @EnvironmentObject private var radio: RadioController
    @Environment(\.layoutWidth) private var layoutWidth

    /// Titel im Vorlauf; läuft am Live-Ende gerade keine Musik, trotzdem zeigen, wo aufgenommen wird.
    private var upcomingWithRecording: [TitleInfo] {
        var upcoming = radio.upcomingTitles
        if let live = radio.snapshot.titleEvents.last, live.isAd, let play = radio.snapshot.playTime,
           live.time > play + 0.5 {
            upcoming.append(live)
        }
        return upcoming
    }

    var body: some View {
        let upcoming = upcomingWithRecording
        if radio.history.isEmpty && upcoming.isEmpty {
            ContentUnavailableView("Noch nichts gehört", systemImage: "clock",
                                   description: Text("Gespielte Titel erscheinen hier – mit Shazam-Infos, sobald erkannt."))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List {
                if !upcoming.isEmpty && !layoutWidth.isFlat {
                    Section("Im Vorlauf") {
                        // Nächster Titel zuerst.
                        ForEach(upcoming) { event in
                            UpcomingRow(event: event, playTime: radio.snapshot.playTime ?? 0,
                                        duration: radio.titleDuration(at: event.time)
                                            ?? (radio.snapshot.liveTime - event.time),
                                        recording: event.time == radio.snapshot.titleEvents.last?.time)
                                .contentShape(Rectangle())
                                .onTapGesture { radio.jump(to: event.time) }
                                .help("Hierhin springen")
                                .contextMenu {
                                    Button("Hierhin springen") { radio.jump(to: event.time) }
                                    Button("Als MP3 sichern …") {
                                        let parts = splitStreamTitle(event.title)
                                        radio.saveMP3(eventTime: event.time, title: parts.main, artist: parts.secondary)
                                    }
                                    .disabled(event.isAd || !radio.canSave(eventTime: event.time))
                                }
                        }
                    }
                }
                if layoutWidth.isFlat {
                    // Flaches Fenster: ohne Überschrift, nur die Titel.
                    playedRows
                } else {
                    Section("Gespielt") { playedRows }
                }
            }
            .scrollContentBackground(.hidden)
            .padding(.horizontal, 10)
            .contextMenu { Button("Verlauf leeren") { radio.clearHistory() } }
        }
    }

    private var playedRows: some View {
                    ForEach(radio.history) { item in
                        HistoryRow(item: item, jumpable: radio.canJump(to: item), current: radio.isCurrent(item),
                                   recording: radio.isCurrent(item)
                                       && item.eventTime == radio.snapshot.titleEvents.last?.time)
                            .contentShape(Rectangle())
                            .onTapGesture { if radio.canJump(to: item) { radio.jump(to: item.eventTime) } }
                            .help(radio.canJump(to: item) ? Text("Hierhin springen") : Text("Nicht mehr im Puffer"))
                            .contextMenu {
                                Button("Hierhin springen") { radio.jump(to: item.eventTime) }
                                    .disabled(!radio.canJump(to: item))
                                Button("Als MP3 sichern …") { radio.saveMP3(item) }
                                    .disabled(!radio.canSave(item))
                                if let url = item.track?.appleMusicURL ?? item.track?.webURL {
                                    Link("In Apple Music öffnen", destination: url)
                                }
                                Divider()
                                Button("Verlauf leeren") { radio.clearHistory() }
                            }
                    }
    }
}

private struct UpcomingRow: View {
    let event: TitleInfo
    let playTime: Double
    /// Länge; beim gerade aufgenommenen Titel die bisher aufgenommene Länge.
    let duration: Double
    /// Dieser Titel wird gerade aufgenommen (Live-Ende).
    var recording = false

    var body: some View {
        let parts = event.isAd ? (main: String(localized: "Keine Musik"), secondary: Optional(event.title))
                               : splitStreamTitle(event.title)
        HStack(spacing: 12) {
            Image(systemName: "play.circle")
                .font(.system(size: 22))
                .foregroundStyle(.secondary)
                .frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    if recording { RecordingDot() }
                    Text(parts.main).font(.system(size: 13, weight: .medium)).lineLimit(1)
                }
                Text(parts.secondary ?? "").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Text("in \(formatDuration(event.time - playTime))")
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(.secondary)
            DurationLabel(seconds: duration, running: recording)
        }
        .padding(.vertical, 2)
    }
}

/// Titellänge rechts in der Zeile; „…“ hinter noch laufenden Titeln.
private struct DurationLabel: View {
    let seconds: Double?
    var running = false

    var body: some View {
        Text(seconds.map { formatDuration($0) + (running ? " …" : "") } ?? (running ? "…" : ""))
            .font(.system(size: 12).monospacedDigit())
            .foregroundStyle(.secondary)
            .frame(width: 58, alignment: .trailing)
    }
}

/// Kleiner, sanft pulsierender roter Punkt: hier wird gerade aufgenommen.
private struct RecordingDot: View {
    @State private var dim = false

    var body: some View {
        Circle()
            .fill(Color.red)
            .frame(width: 7, height: 7)
            .opacity(dim ? 0.3 : 1)
            .onAppear {
                withAnimation(.easeInOut(duration: 1).repeatForever(autoreverses: true)) { dim = true }
            }
            .help("Wird gerade aufgenommen")
    }
}

private struct HistoryRow: View {
    let item: HistoryItem
    let jumpable: Bool
    let current: Bool
    /// Läuft gerade und wird zugleich noch aufgenommen (Wiedergabe nahe Live).
    var recording = false

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                ArtworkView(url: item.track?.artworkURL, size: 40)
                if current {
                    Image(systemName: "speaker.wave.2.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(RoundedRectangle(cornerRadius: 4).fill(.black.opacity(0.45)))
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    if recording { RecordingDot() }
                    Text(item.title).font(.system(size: 13, weight: current ? .semibold : .medium)).lineLimit(1)
                }
                Text(item.subtitle).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Group {
                if item.track != nil {
                    Image(systemName: "shazam.logo.fill")
                        .foregroundStyle(Color(red: 0.0, green: 0.53, blue: 1.0))
                        .help("Von Shazam erkannt")
                }
            }
            .frame(width: 18)
            VStack(alignment: .trailing, spacing: 2) {
                Text(item.date.formatted(date: .omitted, time: .shortened))
                Text(item.stationName)
            }
            .font(.system(size: 10))
            .foregroundStyle(.secondary)
            DurationLabel(seconds: item.duration, running: item.duration == nil && current)
            // Feste Breite, damit Uhrzeit und Länge in allen Zeilen bündig stehen.
            Group {
                if let url = item.track?.appleMusicURL ?? item.track?.webURL {
                    Link(destination: url) { Image(systemName: "arrow.up.right.square") }
                        .help("In Apple Music öffnen")
                }
            }
            .frame(width: 18)
        }
        .padding(.vertical, 2)
        .opacity(jumpable || current ? 1 : 0.55)
    }
}

struct AdsView: View {
    @EnvironmentObject private var radio: RadioController

    private func stats(spacing: CGFloat) -> some View {
        HStack(spacing: spacing) {
            Stat(label: "Hinter Live", value: radio.snapshot.delay.map(formatDuration) ?? "—")
            Stat(label: "Gepuffert", value: formatDuration(radio.snapshot.bufferedDuration))
            Stat(label: "Übersprungen",
                 value: "\(radio.snapshot.skippedCount)× · \(formatDuration(radio.snapshot.skippedSeconds))")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 0) {
                // Passt nicht alles nebeneinander, rückt der Abstand zusammen.
                ViewThatFits(in: .horizontal) {
                    stats(spacing: 32)
                    stats(spacing: 16)
                }
                Spacer(minLength: 8)
                ConnectionBadge(state: radio.connection)
            }
            .padding(.horizontal, 22)
            .padding(.top, 16)

            List {
                Section("Erkannte Abschnitte ohne Musik (\(radio.snapshot.segments.count))") {
                    if radio.snapshot.segments.isEmpty {
                        Text("Noch keine").foregroundStyle(.secondary)
                    }
                    ForEach(radio.snapshot.segments.reversed()) { segment in
                        SegmentRow(segment: segment, snapshot: radio.snapshot)
                    }
                }
                Section("Ereignisse") {
                    ForEach(radio.recentEvents.prefix(100)) { entry in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(entry.date.formatted(date: .omitted, time: .standard))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                            Text(entry.event.displayKind)
                                .font(.caption.bold())
                                .frame(width: 110, alignment: .leading)
                            Text(entry.event.displayDetail).lineLimit(1)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .padding(.horizontal, 10)
        }
    }
}

private struct Stat: View {
    let label: LocalizedStringKey
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Text(value).font(.title3.monospacedDigit()).lineLimit(1)
        }
    }
}

private struct SegmentRow: View {
    let segment: AdSegment
    let snapshot: EngineSnapshot

    var body: some View {
        HStack {
            Image(systemName: segment.end == nil ? "dot.radiowaves.left.and.right" : "megaphone")
                .foregroundStyle(segment.end == nil ? .orange : .red)
            Text("vor \(formatDuration(snapshot.liveTime - segment.start))").monospacedDigit()
            Text("· \(formatDuration(segment.duration(liveTime: snapshot.liveTime)))").monospacedDigit()
            if segment.end == nil { Text("läuft").foregroundStyle(.orange) }
            Spacer()
            Text(segment.title).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}

struct ConnectionBadge: View {
    let state: ICYStreamClient.State

    var body: some View {
        Label(text, systemImage: "circle.fill")
            .font(.caption)
            .foregroundStyle(color)
    }

    private var text: LocalizedStringKey {
        switch state {
        case .idle: "Getrennt"
        case .connecting: "Verbinde …"
        case .streaming: "Nimmt auf"
        case .reconnecting(let s): "Neuverbindung in \(Int(s)) s"
        case .failed(let reason): "Fehler: \(reason)"
        }
    }

    private var color: Color {
        switch state {
        case .streaming: .green
        case .connecting, .reconnecting: .orange
        case .idle, .failed: .red
        }
    }
}

/// Ereignisse in der Sprache der Oberfläche (die Protokolldatei bleibt bei den festen Kürzeln).
extension EngineEvent {
    var displayKind: String {
        switch self {
        case .note: String(localized: "Hinweis")
        case .title: String(localized: "Titel")
        case .segment(.opened): String(localized: "Keine Musik")
        case .segment(.closed): String(localized: "Musik")
        case .segment(.discarded): String(localized: "Verworfen")
        case .skipped: String(localized: "Übersprungen")
        }
    }

    var displayDetail: String {
        switch self {
        case .note(let text, _):
            text
        case .title(let title, _):
            title
        case .segment(.opened(let s)):
            s.title == "Sprache" ? String(localized: "Sprache erkannt") : s.title
        case .segment(.closed(let s)):
            String(localized: "nach \(formatDuration(s.duration(liveTime: s.end ?? s.start)))")
        case .segment(.discarded(_, let reason)):
            reason
        case .skipped(let from, let to, let title):
            title.isEmpty ? formatDuration(to - from) : "\(formatDuration(to - from)) · \(title)"
        }
    }
}
