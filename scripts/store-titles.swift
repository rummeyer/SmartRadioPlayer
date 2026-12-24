// Setzt die App-Store-Screenshots in einen Geräterahmen mit Überschrift darüber.
// Quelle: appstore/screenshots/<Sprache>/ (iPhone, 1206 × 2622) und <Sprache>/ipad/ (2064 × 2752)
// Ergebnis: appstore/screenshots/<Sprache>/titled/{iphone,ipad}
// Aufruf: swift scripts/store-titles.swift
import AppKit

// *Wort* = hervorgehoben
let texts: [String: [String: (title: String, sub: String)]] = [
    "de": [
        "1-player": ("Radio, das bei\nder *Musik* bleibt", "Überspringt Werbung, Nachrichten und Moderation"),
        "2-stations": ("Alle deine *Sender*\nan einem Ort", "Mit Ordnern und Favoriten"),
        "3-history": ("Sieh, was als\n*Nächstes* kommt", "Und spring direkt zum Song im Vorlauf"),
        "4-no-music": ("Sieh, was\n*übersprungen* wurde", "Jede Stelle mit ihrer Dauer"),
        "5-widgets": ("Dein Radio auf dem\n*Home-Bildschirm*", "Widgets für Player und Sender"),
    ],
    "en": [
        "1-player": ("Radio that stays\nwith the *music*", "Skips ads, news and talk"),
        "2-stations": ("All your *stations*\nin one place", "With folders and favorites"),
        "3-history": ("See what’s\ncoming *next*", "And jump straight to a buffered song"),
        "4-no-music": ("See what\nwas *skipped*", "Every part and how long it was"),
        "5-widgets": ("Your radio on the\n*Home Screen*", "Widgets for player and stations"),
    ],
]

struct Layout {
    let titleSize, subSize, top, deviceTop, screenWidth, radius, bezel: CGFloat
    let island: Bool
}
let layouts = [
    "iphone": Layout(titleSize: 117, subSize: 46, top: 119, deviceTop: 539, screenWidth: 960, radius: 137, bezel: 24, island: true),
    "ipad": Layout(titleSize: 132, subSize: 60, top: 84, deviceTop: 590, screenWidth: 1660, radius: 50, bezel: 40, island: false),
]

func rgb(_ hex: Int) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
}

func font(_ size: CGFloat, _ weight: NSFont.Weight) -> NSFont {
    let base = NSFont.systemFont(ofSize: size, weight: weight)
    return NSFont(descriptor: base.fontDescriptor.withDesign(.rounded) ?? base.fontDescriptor, size: size) ?? base
}

func styled(_ text: String, _ font: NSFont, _ color: NSColor) -> NSAttributedString {
    let style = NSMutableParagraphStyle()
    style.alignment = .center
    style.lineHeightMultiple = 0.95
    let result = NSMutableAttributedString()
    for (i, part) in text.components(separatedBy: "*").enumerated() {
        result.append(NSAttributedString(string: part, attributes: [
            .font: font, .foregroundColor: i % 2 == 1 ? rgb(0xFFD27A) : color, .paragraphStyle: style,
        ]))
    }
    return result
}

/// Zeichnet mittig ab `y` und verkleinert die Schrift, bis keine Zeile umbricht. Gibt die Unterkante zurück.
func draw(_ text: String, size: CGFloat, weight: NSFont.Weight, color: NSColor, y: CGFloat, width: CGFloat) -> CGFloat {
    var size = size
    var string = styled(text, font(size, weight), color)
    while string.size().width > width * 0.9 {
        size -= 2
        string = styled(text, font(size, weight), color)
    }
    let height = ceil(string.size().height)
    string.draw(in: NSRect(x: 0, y: y, width: width, height: height))
    return y + height
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
for (lang, entries) in texts {
    for (device, layout) in layouts {
        let shots = root.appendingPathComponent("appstore/screenshots/\(lang)")
        let out = shots.appendingPathComponent("titled/\(device)")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        for (name, text) in entries {
            let source = shots.appendingPathComponent(device == "iphone" ? "\(name).jpg" : "\(device)/\(name).jpg")
            guard let data = try? Data(contentsOf: source), let shot = NSBitmapImageRep(data: data) else { fail("Fehlt: \(source.path)") }
            let width = CGFloat(shot.pixelsWide), height = CGFloat(shot.pixelsHigh)
            // Ohne Alphakanal: Apple lehnt transparente Bilder ab.
            guard let cg = CGContext(data: nil, width: shot.pixelsWide, height: shot.pixelsHigh, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                     bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { fail("Kein Zeichenbereich") }
            cg.interpolationQuality = .high
            cg.translateBy(x: 0, y: height)
            cg.scaleBy(x: 1, y: -1)
            NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)

            NSGradient(starting: rgb(0xB4552B), ending: rgb(0x4A1C0C))!.draw(in: NSRect(x: 0, y: 0, width: width, height: height), angle: 90)
            let bottom = draw(text.title, size: layout.titleSize, weight: .bold, color: .white, y: layout.top, width: width)
            _ = draw(text.sub, size: layout.subSize, weight: .medium, color: rgb(0xF4E6C8), y: bottom + 16, width: width)

            let screen = NSRect(x: (width - layout.screenWidth) / 2, y: layout.deviceTop,
                                width: layout.screenWidth, height: layout.screenWidth * height / width)
            let body = NSBezierPath(roundedRect: screen.insetBy(dx: -layout.bezel, dy: -layout.bezel),
                                    xRadius: layout.radius + layout.bezel, yRadius: layout.radius + layout.bezel)
            cg.saveGState()
            cg.setShadow(offset: CGSize(width: 0, height: -20), blur: 90, color: NSColor.black.withAlphaComponent(0.5).cgColor)
            rgb(0x111111).setFill()
            body.fill()
            cg.restoreGState()
            rgb(0x8A8078).setStroke()
            body.lineWidth = 5
            body.stroke()

            cg.saveGState()
            NSBezierPath(roundedRect: screen, xRadius: layout.radius, yRadius: layout.radius).addClip()
            shot.draw(in: screen, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
            if layout.island {
                let scale = layout.screenWidth / 402   // Punkte des 6,3-Zoll-iPhones
                NSColor.black.setFill()
                NSBezierPath(roundedRect: NSRect(x: width / 2 - 62 * scale, y: screen.minY + 14 * scale, width: 124 * scale, height: 36 * scale),
                             xRadius: 18 * scale, yRadius: 18 * scale).fill()
            }
            cg.restoreGState()

            guard let image = cg.makeImage(),
                  let jpeg = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.95]) else { fail("Kein Bild: \(name)") }
            try jpeg.write(to: out.appendingPathComponent("\(name).jpg"))
        }
    }
}
