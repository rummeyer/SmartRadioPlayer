import SmartRadioCore
import SwiftUI

/// Inhalt des Menüs „Wiedergabe“ mit den Tastenkürzeln, auf dem Mac und auf dem iPad mit Tastatur.
struct PlaybackMenu: View {
    @ObservedObject var radio: RadioController

    var body: some View {
        Button(radio.showsPause ? LocalizedStringKey("Pause") : LocalizedStringKey("Abspielen")) { radio.togglePlay() }
            .keyboardShortcut("p", modifiers: .command)
            .disabled(radio.isPreloading)
        Button(radio.isStreamingPaused ? LocalizedStringKey("Puffern fortsetzen") : LocalizedStringKey("Puffern anhalten")) { radio.toggleStreaming() }
            .keyboardShortcut(".", modifiers: .command)
            .disabled(!radio.hasStation)
        Button("30 s zurück") { radio.seek(-30) }
            .keyboardShortcut(.leftArrow, modifiers: .command)
        Button("30 s vor") { radio.seek(30) }
            .keyboardShortcut(.rightArrow, modifiers: .command)
        Button("Vorheriger Titel") { radio.previousTrack() }
            .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
            .disabled(radio.previousTrackStart == nil)
        Button("Nächster Titel") { radio.nextTrack() }
            .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
            .disabled(radio.nextTrackStart == nil)
        Button("Zu Live springen") { radio.goLive() }
            .keyboardShortcut("l", modifiers: .command)
        Button(radio.isCurrentFavorite ? LocalizedStringKey("Aus Favoriten entfernen") : LocalizedStringKey("Als Favorit markieren")) {
            radio.toggleFavorite()
        }
        .keyboardShortcut("d", modifiers: .command)
        if let song = radio.currentSong {
            SongRatingMenuItems(liked: radio.isFavorite(song), dislikeEnabled: radio.skipsDisliked, disliked: radio.isDisliked(song),
                                like: { radio.toggleFavorite(song) }, dislike: { radio.toggleDislike(song) }, shortcut: true)
        }
        SleepTimerMenu(radio: radio)
        Divider()
        Picker("Wenn keine Musik läuft", selection: $radio.mode) {
            ForEach(SkipMode.allCases) { Text(LocalizedStringKey($0.label)).tag($0) }
        }
        Button("Mit Shazam erkennen") { radio.recognizeNow() }
            .keyboardShortcut("i", modifiers: .command)
    }
}
