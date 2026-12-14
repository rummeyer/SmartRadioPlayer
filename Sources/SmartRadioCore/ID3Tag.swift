import Foundation

/// Minimaler ID3v2.3-Tag (Titel, Interpret, Album) für gespeicherte MP3-Dateien.
public enum ID3Tag {
    public static func make(title: String?, artist: String?, album: String?) -> Data {
        var frames = Data()
        for (id, value) in [("TIT2", title), ("TPE1", artist), ("TALB", album)] {
            guard let value, !value.isEmpty else { continue }
            frames.append(textFrame(id, value))
        }
        guard !frames.isEmpty else { return Data() }
        var tag = Data("ID3".utf8)
        tag.append(contentsOf: [3, 0, 0])               // Version 2.3, keine Flags
        tag.append(syncsafe(frames.count))
        tag.append(frames)
        return tag
    }

    private static func textFrame(_ id: String, _ value: String) -> Data {
        // Kodierung 1 = UTF-16 mit BOM
        var body = Data([1])
        body.append(contentsOf: [0xFF, 0xFE])
        body.append(value.data(using: .utf16LittleEndian) ?? Data())
        var frame = Data(id.utf8)
        let n = UInt32(body.count)
        frame.append(contentsOf: [UInt8(n >> 24), UInt8((n >> 16) & 0xFF), UInt8((n >> 8) & 0xFF), UInt8(n & 0xFF)])
        frame.append(contentsOf: [0, 0])                 // Frame-Flags
        frame.append(body)
        return frame
    }

    private static func syncsafe(_ value: Int) -> Data {
        Data([UInt8((value >> 21) & 0x7F), UInt8((value >> 14) & 0x7F), UInt8((value >> 7) & 0x7F), UInt8(value & 0x7F)])
    }
}
