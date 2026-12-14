import SmartRadioCore
import SwiftUI

struct HistoryView: View {
    @EnvironmentObject private var radio: RadioController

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
        } else {
            List {
                if !upcoming.isEmpty {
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
                        }
                    }
                }
                Section("Gespielt") {
                    ForEach(radio.history) { item in
                        HistoryRow(item: item, jumpable: radio.canJump(to: item), current: radio.isCurrent(item),
                                   recording: radio.isCurrent(item)
                                       && item.eventTime == radio.snapshot.titleEvents.last?.time)
                            .contentShape(Rectangle())
                            .onTapGesture { if radio.canJump(to: item) { radio.jump(to: item.eventTime) } }
                            .help(radio.canJump(to: item) ? Text("Hierhin springen") : Text("Nicht mehr im Puffer"))
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .padding(.horizontal, 10)
            .contextMenu { Button("Verlauf leeren") { radio.clearHistory() } }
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
            Group {
                if recording {
                    RecordingDot()
                } else {
                    Image(systemName: "play.circle")
                        .font(.system(size: 22))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(parts.main).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Text(parts.secondary ?? "").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if recording {
                Text("Nimmt auf")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.red)
            }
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

/// Rot blinkender Aufnahmepunkt.
private struct RecordingDot: View {
    @State private var on = true

    var body: some View {
        Circle()
            .fill(Color.red)
            .frame(width: 14, height: 14)
            .overlay(Circle().stroke(Color.red.opacity(0.35), lineWidth: 4).scaleEffect(1.5))
            .opacity(on ? 1 : 0.2)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) { on = false }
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
                Text(item.title).font(.system(size: 13, weight: current ? .semibold : .medium)).lineLimit(1)
                Text(item.subtitle).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if recording {
                RecordingDot()
                Text("Nimmt auf")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.red)
            }
            if item.track != nil {
                Image(systemName: "shazam.logo.fill")
                    .foregroundStyle(Color(red: 0.0, green: 0.53, blue: 1.0))
                    .help("Von Shazam erkannt")
            }
            VStack(alignment: .trailing, spacing: 2) {
                Text(item.date.formatted(date: .omitted, time: .shortened))
                Text(item.stationName)
            }
            .font(.system(size: 10))
            .foregroundStyle(.secondary)
            DurationLabel(seconds: item.duration, running: item.duration == nil && current)
            if let url = item.track?.appleMusicURL ?? item.track?.webURL {
                Link(destination: url) { Image(systemName: "arrow.up.right.square") }
                    .help("In Apple Music öffnen")
            }
        }
        .padding(.vertical, 2)
        .opacity(jumpable || current ? 1 : 0.55)
    }
}

struct AdsView: View {
    @EnvironmentObject private var radio: RadioController

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 32) {
                Stat(label: "Hinter Live", value: radio.snapshot.delay.map(formatDuration) ?? "—")
                Stat(label: "Gepuffert", value: formatDuration(radio.snapshot.bufferedDuration))
                Stat(label: "Übersprungen",
                     value: "\(radio.snapshot.skippedCount)× · \(formatDuration(radio.snapshot.skippedSeconds))")
                Spacer()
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
                            Text(entry.event.kind)
                                .font(.caption.bold())
                                .frame(width: 110, alignment: .leading)
                            Text(entry.event.detail).lineLimit(1)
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
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.monospacedDigit())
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
