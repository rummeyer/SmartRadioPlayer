import Foundation

/// Zerlegt einen Shoutcast/Icecast-Stream mit `Icy-MetaData: 1` in Audio- und Metadaten-Blöcke.
/// Nach jeweils `metaInt` Audiobytes folgt ein Längenbyte (×16) und der Metadatenblock.
public struct ICYParser {
    public enum Event: Equatable {
        case audio(Data)
        case metadata(String)
    }

    private enum State { case audio, length, meta }

    public let metaInt: Int
    private var state: State = .audio
    private var audioLeft: Int
    private var metaLeft = 0
    private var meta = Data()

    public init(metaInt: Int) {
        self.metaInt = metaInt
        self.audioLeft = metaInt
    }

    public mutating func feed(_ data: Data) -> [Event] {
        guard metaInt > 0 else { return data.isEmpty ? [] : [.audio(data)] }
        var events: [Event] = []
        var audio = Data()
        let bytes = [UInt8](data)
        var i = 0
        while i < bytes.count {
            switch state {
            case .audio:
                let n = min(audioLeft, bytes.count - i)
                audio.append(contentsOf: bytes[i..<i + n])
                i += n
                audioLeft -= n
                if audioLeft == 0 { state = .length }
            case .length:
                metaLeft = Int(bytes[i]) * 16
                i += 1
                if metaLeft == 0 {
                    state = .audio
                    audioLeft = metaInt
                } else {
                    state = .meta
                    meta.removeAll(keepingCapacity: true)
                }
            case .meta:
                let n = min(metaLeft, bytes.count - i)
                meta.append(contentsOf: bytes[i..<i + n])
                i += n
                metaLeft -= n
                if metaLeft == 0 {
                    if !audio.isEmpty {
                        events.append(.audio(audio))
                        audio = Data()
                    }
                    events.append(.metadata(Self.decode(meta)))
                    state = .audio
                    audioLeft = metaInt
                }
            }
        }
        if !audio.isEmpty { events.append(.audio(audio)) }
        return events
    }

    private static func decode(_ data: Data) -> String {
        let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252)
            ?? String(data: data, encoding: .isoLatin1) ?? ""
        return text.trimmingCharacters(in: CharacterSet(charactersIn: "\0"))
    }

    /// Extrahiert `StreamTitle='…';` aus einem Metadatenblock.
    public static func streamTitle(in metadata: String) -> String? {
        guard let start = metadata.range(of: "StreamTitle='") else { return nil }
        let rest = metadata[start.upperBound...]
        if let end = rest.range(of: "';") { return String(rest[..<end.lowerBound]) }
        if rest.hasSuffix("'") { return String(rest.dropLast()) }
        return String(rest)
    }
}
