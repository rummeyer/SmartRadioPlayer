import Foundation

/// Ein Paket aus einem Ogg-Strom: ein Kopf (Codec, Kommentare) oder ein Stück Audio.
struct OggPacket: Equatable {
    /// Logischer Strom; bei Radio wechselt er mit jedem neuen Song („chained Ogg“).
    let serial: UInt32
    /// Erstes Paket eines logischen Stroms: Danach kommen dessen Köpfe neu.
    let isFirst: Bool
    let data: Data
}

/// Zerlegt einen Ogg-Strom in Pakete, egal in welchen Stücken die Daten ankommen.
/// Seiten mit falscher Prüfsumme fallen weg; danach sucht er das nächste „OggS“.
struct OggReader {
    private var buffer = Data()
    /// Ein Paket, das über das Ende einer Seite hinausgeht.
    private var partial = Data()
    private var partialSerial: UInt32?
    /// Das laufende Paket hat keinen Anfang (Seite davor fehlte) oder ist zu groß: bis zu seinem Ende verwerfen.
    private var discarding = false
    /// Größer ist kein Paket eines Radiosenders (Köpfe mit Cover eingeschlossen).
    static let maxPacket = 1 << 20
    /// Bei so viel Daten ohne gültige Seite ist es kein Ogg.
    static let giveUpAfter = 64 * 1024
    private(set) var sawPage = false
    private var skipped = 0

    static func looksLikeOgg(_ data: Data) -> Bool { data.starts(with: [0x4F, 0x67, 0x67, 0x53]) }

    /// `nil`, wenn lange keine gültige Seite kam.
    mutating func feed(_ data: Data) -> [OggPacket]? {
        buffer.append(data)
        var packets: [OggPacket] = []
        while true {
            guard let start = Self.find(buffer) else {
                // Die letzten drei Bytes könnten der Anfang von „OggS“ sein.
                let drop = max(0, buffer.count - 3)
                skipped += drop
                buffer.removeFirst(drop)
                break
            }
            if start > 0 {
                skipped += start
                buffer.removeFirst(start)
            }
            guard buffer.count >= 27 else { break }
            let version = buffer[buffer.startIndex + 4]
            let segments = Int(buffer[buffer.startIndex + 26])
            guard buffer.count >= 27 + segments else { break }
            let table = [UInt8](buffer[buffer.startIndex + 27 ..< buffer.startIndex + 27 + segments])
            let bodyLength = table.reduce(0) { $0 + Int($1) }
            let pageLength = 27 + segments + bodyLength
            guard buffer.count >= pageLength else { break }
            let page = Data(buffer.prefix(pageLength))
            guard version == 0, Self.checksumMatches(page) else {
                // Kein echter Seitenanfang: ein Byte weiter suchen.
                skipped += 1
                buffer.removeFirst(1)
                continue
            }
            buffer.removeFirst(pageLength)
            sawPage = true
            skipped = 0
            packets += read(page: page, table: table)
        }
        if !sawPage, skipped > Self.giveUpAfter { return nil }
        return packets
    }

    private mutating func read(page: Data, table: [UInt8]) -> [OggPacket] {
        let bytes = [UInt8](page)
        let flags = bytes[5]
        let serial = UInt32(bytes[14]) | UInt32(bytes[15]) << 8 | UInt32(bytes[16]) << 16 | UInt32(bytes[17]) << 24
        let isFirstPage = flags & 0x02 != 0
        // Fortsetzung nur, wenn sie zum selben Strom gehört; sonst ist der Rest verloren.
        let continued = flags & 0x01 != 0
        if !continued || partialSerial != serial {
            // Fortsetzung, deren Anfang fehlt: Das Stück gehört zu keinem ganzen Paket.
            discarding = continued
            partial = Data()
        } else if partial.isEmpty {
            // Derselbe Strom, aber das vorige Paket war zu Ende: Die Seite mit dem Anfang fehlt.
            discarding = true
        }
        var packets: [OggPacket] = []
        var offset = 27 + table.count
        var firstOfPage = isFirstPage
        for lace in table {
            if !discarding { partial.append(contentsOf: bytes[offset ..< offset + Int(lace)]) }
            offset += Int(lace)
            if partial.count > Self.maxPacket {
                discarding = true
                partial = Data()
            }
            if lace < 255 {
                if !discarding { packets.append(OggPacket(serial: serial, isFirst: firstOfPage, data: partial)) }
                firstOfPage = false
                discarding = false
                partial = Data()
            }
        }
        partialSerial = serial
        return packets
    }

    private static func find(_ data: Data) -> Int? {
        guard data.count >= 4 else { return nil }
        return data.withUnsafeBytes { raw -> Int? in
            let p = raw.bindMemory(to: UInt8.self)
            for i in 0 ... p.count - 4 where p[i] == 0x4F && p[i + 1] == 0x67 && p[i + 2] == 0x67 && p[i + 3] == 0x53 {
                return i
            }
            return nil
        }
    }

    private static let crcTable: [UInt32] = (0 ..< 256).map { i -> UInt32 in
        var r = UInt32(i) << 24
        for _ in 0 ..< 8 { r = r & 0x8000_0000 != 0 ? (r << 1) ^ 0x04C1_1DB7 : r << 1 }
        return r
    }

    /// Ein Paket als Ogg-Seiten (eine, außer es ist länger als 255 × 255 Bytes), für Decoder, die Seiten lesen.
    static func pages(for packet: Data, serial: UInt32 = 1, sequence: inout UInt32, first: Bool) -> Data {
        let bytes = [UInt8](packet)
        let perPage = 255 * 255
        var out = Data()
        var start = 0
        repeat {
            let end = min(bytes.count, start + perPage)
            let part = bytes[start ..< end]
            var lacing = [UInt8](repeating: 255, count: part.count / 255)
            // Ein Rest unter 255 schließt das Paket; geht es auf der nächsten Seite weiter, fehlt er hier.
            if end == bytes.count { lacing.append(UInt8(part.count % 255)) }
            var flags: UInt8 = 0
            if start > 0 { flags |= 1 }
            if first, start == 0 { flags |= 2 }
            var page: [UInt8] = Array("OggS".utf8) + [0, flags] + [UInt8](repeating: 0, count: 8)
            for shift in stride(from: 0, to: 32, by: 8) { page.append(UInt8(truncatingIfNeeded: serial >> UInt32(shift))) }
            for shift in stride(from: 0, to: 32, by: 8) { page.append(UInt8(truncatingIfNeeded: sequence >> UInt32(shift))) }
            page += [0, 0, 0, 0, UInt8(lacing.count)] + lacing + part
            let crc = checksum(page)
            for k in 0 ..< 4 { page[22 + k] = UInt8(truncatingIfNeeded: crc >> UInt32(8 * k)) }
            out.append(contentsOf: page)
            sequence &+= 1
            start = end
        } while start < bytes.count
        return out
    }

    static func checksumMatches(_ page: Data) -> Bool {
        var bytes = [UInt8](page)
        let stored = UInt32(bytes[22]) | UInt32(bytes[23]) << 8 | UInt32(bytes[24]) << 16 | UInt32(bytes[25]) << 24
        bytes[22] = 0; bytes[23] = 0; bytes[24] = 0; bytes[25] = 0
        return checksum(bytes) == stored
    }

    /// Prüfsumme einer Seite, deren Prüfsummenfeld auf 0 steht.
    static func checksum(_ bytes: [UInt8]) -> UInt32 {
        var crc: UInt32 = 0
        for byte in bytes { crc = (crc << 8) ^ crcTable[Int((crc >> 24) ^ UInt32(byte))] }
        return crc
    }
}
