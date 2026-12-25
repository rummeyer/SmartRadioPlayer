import AppKit
import SmartRadioCore
import SwiftUI

struct MenuBarView: View {
    @EnvironmentObject private var radio: RadioController
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let now = radio.nowPlaying
        Text(now.title)
        Text(now.subtitle)
        if radio.snapshot.delay != nil {
            Text("\(radio.isLive ? "Live" : "−" + formatDuration(radio.displayedDelay)) · \(radio.snapshot.skips.count)× übersprungen")
        } else {
            Text("\(formatDuration(radio.snapshot.bufferedDuration)) gepuffert")
        }
        Divider()
        Button(radio.showsPause ? LocalizedStringKey("Pause") : LocalizedStringKey("Abspielen")) { radio.togglePlay() }
            .disabled(radio.isPreloading)
        Button(radio.isStreamingPaused ? LocalizedStringKey("Puffern fortsetzen") : LocalizedStringKey("Puffern anhalten")) { radio.toggleStreaming() }
            .disabled(!radio.hasStation)
        Button("Vorheriger Titel") { radio.previousTrack() }
            .disabled(radio.previousTrackStart == nil)
        Button("Nächster Titel") { radio.nextTrack() }
            .disabled(radio.nextTrackStart == nil)
        Button("30 s zurück") { radio.seek(-30) }
        Button("Zu Live springen") { radio.goLive() }
        Button(radio.isCurrentFavorite ? LocalizedStringKey("Aus Favoriten entfernen") : LocalizedStringKey("Als Favorit markieren")) {
            radio.toggleFavorite()
        }
        if let song = radio.currentSong {
            SongRatingMenuItems(liked: radio.isFavorite(song), dislikeEnabled: radio.skipsDisliked, disliked: radio.isDisliked(song),
                                like: { radio.toggleFavorite(song) }, dislike: { radio.toggleDislike(song) })
        }
        SleepTimerMenu(radio: radio)
        Menu("Sender") {
            ForEach(radio.stations) { station in
                Button((station.id == radio.station.id ? "✓ " : "") + station.name) {
                    radio.choose(station)
                    if radio.pendingSwitch != nil { AppControl.showMainWindow() }      // dort steht die Frage
                }
            }
        }
        Picker("Wenn keine Musik läuft", selection: $radio.mode) {
            ForEach(SkipMode.allCases) { Text(LocalizedStringKey($0.label)).tag($0) }
        }
        Button("Mit Shazam erkennen") { radio.recognizeNow() }
        Divider()
        Button("Fenster öffnen") { AppControl.showMainWindow() }
        Button("Mini-Player") { MiniPlayer.show(openWindow) }
        SettingsLink { Text("Einstellungen …") }
        Button("Beenden") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
