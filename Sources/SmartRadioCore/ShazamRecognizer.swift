import AVFoundation
import Foundation
import ShazamKit

public struct RecognizedTrack: Codable, Equatable, Sendable {
    public var title: String
    public var artist: String?
    public var artworkURL: URL?
    public var appleMusicURL: URL?
    public var webURL: URL?
    public var shazamID: String?

    public init(title: String, artist: String?, artworkURL: URL?, appleMusicURL: URL?, webURL: URL?, shazamID: String?) {
        self.title = title
        self.artist = artist
        self.artworkURL = artworkURL
        self.appleMusicURL = appleMusicURL
        self.webURL = webURL
        self.shazamID = shazamID
    }
}

/// Erkennt Musik per Shazam direkt aus gepufferten MP3-Frames – kein Mikrofon, kein Abgreifen
/// der Ausgabe. Weil der Puffer der Wiedergabe vorausläuft, ist ein Titel oft schon erkannt,
/// bevor er zu hören ist.
public final class ShazamRecognizer: @unchecked Sendable {
    public init() {}

    public func recognize(frames: [AudioFrame]) async throws -> RecognizedTrack? {
        try await match(frames: frames)?.track
    }

    /// `offset`: Stelle in der Originalaufnahme, an der der Ausschnitt beginnt (Sekunden);
    /// negativ, wenn der Song erst im Ausschnitt anfängt.
    func match(frames: [AudioFrame]) async throws -> (track: RecognizedTrack, offset: Double)? {
        guard !frames.isEmpty else { return nil }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("smartradio-\(UUID().uuidString).\(frames[0].header.codec.fileExtension)")
        var data = Data()
        for frame in frames { data.append(frame.data) }
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let signature = try await SHSignatureGenerator.signature(from: AVURLAsset(url: url))
        let result = await SHSession().result(from: signature)
        switch result {
        case .match(let match):
            guard let item = match.mediaItems.first else { return nil }
            let track = RecognizedTrack(title: item.title ?? "Unbekannter Titel", artist: item.artist,
                                   artworkURL: item.artworkURL, appleMusicURL: item.appleMusicURL,
                                   webURL: item.webURL, shazamID: item.shazamID)
            return (track, item.matchOffset)
        case .noMatch:
            return nil
        case .error(let error, _):
            throw error
        @unknown default:
            return nil
        }
    }
}

/// "Komponist - Werk" → (Werk, Komponist)
public func splitStreamTitle(_ title: String) -> (main: String, secondary: String?) {
    guard let r = title.range(of: " - ") else { return (title, nil) }
    let left = String(title[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
    let right = String(title[r.upperBound...]).trimmingCharacters(in: .whitespaces)
    guard !left.isEmpty, !right.isEmpty else { return (title, nil) }
    return (right, left)
}
