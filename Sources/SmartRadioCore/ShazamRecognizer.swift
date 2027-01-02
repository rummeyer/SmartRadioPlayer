import AVFoundation
import Foundation
import MusicKit
import ShazamKit

public struct RecognizedTrack: Codable, Hashable, Sendable {
    public var title: String
    public var artist: String?
    public var artworkURL: URL?
    public var appleMusicURL: URL?
    public var webURL: URL?
    public var shazamID: String?
    /// Länge der Originalfassung in Sekunden.
    public var duration: Double?
    /// Album laut Apple Music, so wie es dort heißt; zum Anzeigen `shownAlbum`.
    public var album: String?

    public init(title: String, artist: String?, artworkURL: URL?, appleMusicURL: URL?, webURL: URL?, shazamID: String?,
                duration: Double? = nil, album: String? = nil) {
        self.title = title
        self.artist = artist
        self.artworkURL = artworkURL
        self.appleMusicURL = appleMusicURL
        self.webURL = webURL
        self.shazamID = shazamID
        self.duration = duration
        self.album = album
    }

    /// Das Album, wenn es mehr sagt als der Titel: nicht bei Singles („Song - Single“) und nicht, wenn es heißt wie der Song.
    /// Ohne Interpret auch nicht: An seiner Stelle steht dann der Sender.
    public var shownAlbum: String? {
        guard artist != nil, let album, !album.isEmpty, !album.lowercased().hasSuffix(" - single"),
              album.caseInsensitiveCompare(title) != .orderedSame else { return nil }
        return album
    }

    /// Shazam nennt manche Aufnahmen nur unter ihrem Titel aus einem anderen Land (etwa auf Japanisch).
    /// Meldet der Sender den Song in lateinischer Schrift, gilt dessen Titel bzw. Interpret; Cover und Links bleiben.
    public func readable(for streamTitle: String) -> RecognizedTrack {
        guard !Self.isForeignScript(streamTitle) else { return self }
        let station = splitStreamTitle(streamTitle)
        var track = self
        if let album, Self.isForeignScript(album) { track.album = nil }
        if Self.isForeignScript(title), !station.main.isEmpty {
            track.title = station.main
            track.artist = station.secondary ?? artist
        } else if let artist, Self.isForeignScript(artist), let secondary = station.secondary {
            track.artist = secondary
        }
        return track
    }

    /// Songs ohne Eintrag bei Apple Music haben dort keine Länge; Shazam nennt sie aber in seinem Link
    /// (`trackLength` in Millisekunden).
    static func length(in webURL: URL?) -> Double? {
        guard let webURL,
              let value = URLComponents(url: webURL, resolvingAgainstBaseURL: false)?
                  .queryItems?.first(where: { $0.name == "trackLength" })?.value,
              let milliseconds = Double(value), milliseconds.isFinite, milliseconds > 0 else { return nil }
        return milliseconds / 1000
    }

    /// Mehrere Stücke unter einem Titel des Senders: Er benennt alle zusammen; Cover und Links bleiben die des ersten Teils.
    /// Ohne Länge und Album, denn die des ersten Teils gelten nicht für das Ganze.
    public func asSuite(named streamTitle: String) -> RecognizedTrack {
        let station = splitStreamTitle(streamTitle)
        var track = self
        track.title = station.main
        track.artist = station.secondary ?? artist
        track.duration = nil
        track.album = nil
        return track
    }

    /// Überwiegend Buchstaben, die nicht zur lateinischen Schrift gehören.
    static func isForeignScript(_ text: String) -> Bool {
        let letters = text.unicodeScalars.filter(\.properties.isAlphabetic)
        let latin = letters.filter { $0.value < 0x250 || (0x1E00...0x1EFF).contains($0.value) }
        return latin.count * 2 < letters.count
    }
}

public struct ShazamMatch: Sendable {
    public let track: RecognizedTrack
    /// Stelle in der Originalfassung, an der der Ausschnitt beginnt (Sekunden);
    /// negativ, wenn der Song erst im Ausschnitt anfängt.
    public let offset: Double
    /// Tonhöhe wie im Original. Gemessen: echte Treffer unter 0,0001 Abweichung, falsche (oder verstimmte
    /// Kopien unter fremdem Namen) fast immer über 0,0015.
    public let isExact: Bool

    public init(track: RecognizedTrack, offset: Double, skew: Double) {
        self.track = track
        self.offset = offset
        isExact = abs(skew) < 0.001
    }
}

/// Erkennt Musik per Shazam direkt aus gepufferten MP3-Frames – kein Mikrofon, kein Abgreifen
/// der Ausgabe. Weil der Puffer der Wiedergabe vorausläuft, ist ein Titel oft schon erkannt,
/// bevor er zu hören ist.
public final class ShazamRecognizer: @unchecked Sendable {
    /// Länge der Ausschnitte in Sekunden, so lang wie erlaubt: Über 12 s lehnt Shazam ab (Fehler 201), unter 11,5 s
    /// erkennt es viele Songs gar nicht. Gemessen an zwei Spielmusiken: mit 11 s 0 von 23, mit 11,5–12 s 22 bis 23 Treffer.
    public static let pieceLength = 11.8
    private static let maximumLength = 11.95

    public init() {}

    public func match(frames: [AudioFrame]) async throws -> ShazamMatch? {
        guard !frames.isEmpty else { return nil }
        var duration = 0.0
        let url = try Array(frames.prefix { frame in
            duration += frame.duration
            return duration <= Self.maximumLength
        }).writeTemporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }

        let signature = try await SHSignatureGenerator.signature(from: AVURLAsset(url: url))
        let result = await SHSession().result(from: signature)
        switch result {
        case .match(let match):
            guard let item = match.mediaItems.first else { return nil }
            let track = RecognizedTrack(title: item.title ?? String(localized: "Unbekannter Titel"), artist: item.artist,
                                   artworkURL: item.artworkURL, appleMusicURL: item.appleMusicURL,
                                   webURL: item.webURL, shazamID: item.shazamID,
                                   duration: item.songs.first?.duration ?? RecognizedTrack.length(in: item.webURL),
                                   album: item.songs.first?.albumTitle)
            return ShazamMatch(track: track, offset: item.matchOffset, skew: Double(item.frequencySkew))
        case .noMatch:
            return nil
        case .error(let error, _):
            throw error
        @unknown default:
            return nil
        }
    }
}

/// Kündigt der Sender mehrere Stücke als eines an („Filmsuite“, „Medley“)?
public func isSuite(_ streamTitle: String) -> Bool {
    streamTitle.range(of: #"(suite|medley|potpourri)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
}

/// "Komponist - Werk" → (Werk, Komponist)
public func splitStreamTitle(_ title: String) -> (main: String, secondary: String?) {
    guard let r = title.range(of: " - ") else { return (title, nil) }
    let left = String(title[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
    let right = String(title[r.upperBound...]).trimmingCharacters(in: .whitespaces)
    guard !left.isEmpty, !right.isEmpty else { return (title, nil) }
    return (right, left)
}
