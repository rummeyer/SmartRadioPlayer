import SmartRadioCore
import SwiftUI

struct HistoryView: View {
    @EnvironmentObject private var radio: RadioController

    var body: some View {
        if radio.history.isEmpty {
            ContentUnavailableView("Noch nichts gehört", systemImage: "clock",
                                   description: Text("Gespielte Titel erscheinen hier – mit Shazam-Infos, sobald erkannt."))
        } else {
            List {
                ForEach(radio.history) { item in
                    HStack(spacing: 12) {
                        ArtworkView(url: item.track?.artworkURL, size: 40)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                            Text(item.subtitle).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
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
                        if let url = item.track?.appleMusicURL ?? item.track?.webURL {
                            Link(destination: url) { Image(systemName: "arrow.up.right.square") }
                                .help("In Apple Music öffnen")
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            .scrollContentBackground(.hidden)
            .padding(.horizontal, 10)
            .contextMenu { Button("Verlauf leeren") { radio.clearHistory() } }
        }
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
                Section("Erkannte Werbeblöcke (\(radio.snapshot.segments.count))") {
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
