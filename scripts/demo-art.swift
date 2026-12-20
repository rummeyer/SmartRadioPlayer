// Zeichnet erfundene Senderlogos (s1–s12) und Cover (c0–c9) für die App-Store-Screenshots. Die Cover entstehen aus
// gemeinfreien Fotos (CC0, siehe appstore/demo-photos/SOURCES.md), alles andere ist selbst gezeichnet.
// Aufruf: swift scripts/demo-art.swift <Ordner> [de|en]
import AppKit
import CoreImage.CIFilterBuiltins

let out = URL(fileURLWithPath: CommandLine.arguments[1])
let german = CommandLine.arguments.dropFirst(2).first != "en"
let photos = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("appstore/demo-photos")
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
let n = 1000.0, full = NSRect(x: 0, y: 0, width: n, height: n)

func rgb(_ hex: Int, _ alpha: Double = 1) -> NSColor {
    NSColor(srgbRed: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255, alpha: alpha)
}

func draw(_ name: String, _ body: () -> Void) throws {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(n), pixelsHigh: Int(n), bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let context = NSGraphicsContext(bitmapImageRep: rep)!
    context.imageInterpolation = .high
    NSGraphicsContext.current = context
    if name.hasPrefix("s") { NSBezierPath(roundedRect: full, xRadius: 190, yRadius: 190).addClip() }
    body()
    NSGraphicsContext.restoreGraphicsState()
    try rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name + ".png"))
}

func fill(_ color: NSColor, _ path: NSBezierPath) { color.setFill(); path.fill() }
func stroke(_ color: NSColor, _ width: Double, _ path: NSBezierPath) { color.setStroke(); path.lineWidth = width; path.stroke() }
func circle(_ x: Double, _ y: Double, _ r: Double) -> NSBezierPath { NSBezierPath(ovalIn: NSRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)) }
func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ r: Double = 0) -> NSBezierPath {
    NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r)
}
func gradient(_ colors: [NSColor], _ angle: Double, _ rect: NSRect = full) { NSGradient(colors: colors)!.draw(in: rect, angle: angle) }
func clipped(_ path: NSBezierPath, _ body: () -> Void) {
    NSGraphicsContext.saveGraphicsState(); path.addClip(); body(); NSGraphicsContext.restoreGraphicsState()
}

/// `y` ist die Grundlinie der ersten Zeile. Zu breite Zeilen werden kleiner gesetzt.
func text(_ string: String, _ font: String, _ size: Double, _ color: NSColor, x: Double, y: Double, width: Double = 880,
          align: NSTextAlignment = .left, spacing: Double = 0, leading: Double = 1.02) {
    let lines = string.components(separatedBy: "\n")
    func line(_ s: String, _ size: Double) -> NSAttributedString {
        NSAttributedString(string: s, attributes: [.font: NSFont(name: font, size: size)!, .foregroundColor: color, .kern: spacing * size / 100])
    }
    let widest = lines.map { line($0, size).size().width }.max() ?? 1, size = min(size, size * width / widest)
    for (i, s) in lines.enumerated() {
        let l = line(s, size), w = l.size().width - spacing * size / 100
        let left = align == .left ? x : align == .right ? x - w : x - w / 2
        l.draw(at: NSPoint(x: left, y: y - Double(i) * size * leading + NSFont(name: font, size: size)!.descender))
    }
}

/// Das Foto quadratisch beschnitten; `center` verschiebt den Ausschnitt (0…1).
func photo(_ name: String, in rect: NSRect = full, center: Double = 0.5, zoom: Double = 1, tone: (dark: Int, light: Int)? = nil,
           saturation: Float = 1, contrast: Float = 1, brightness: Float = 0) {
    var image = CIImage(contentsOf: photos.appendingPathComponent(name + ".jpg"))!
    let controls = CIFilter.colorControls()
    controls.inputImage = image; controls.saturation = saturation; controls.contrast = contrast; controls.brightness = brightness
    image = controls.outputImage!
    if let tone {
        let map = CIFilter.falseColor()
        map.inputImage = image; map.color0 = CIColor(color: rgb(tone.dark))!; map.color1 = CIColor(color: rgb(tone.light))!
        image = map.outputImage!
    }
    let size = image.extent.size, side = min(size.width, size.height) / zoom
    let crop = CGRect(x: (size.width - side) * center, y: (size.height - side) / 2, width: side, height: side)
    let cg = CIContext().createCGImage(image, from: crop)!
    // Etwas größer, sonst bleibt am Rand eine feine Linie.
    NSImage(cgImage: cg, size: rect.size).draw(in: rect.insetBy(dx: -4, dy: -4))
}

// MARK: Cover

try draw("c0") {
    photo("lanterns", saturation: 1.15)
    gradient([rgb(0x0B0714, 0.95), rgb(0x0B0714, 0)], 90, NSRect(x: 0, y: 0, width: n, height: 560))
    text(german ? "Laternen\nim Regen" : "Lanterns\nin the Rain", "Didot-Italic", 150, rgb(0xFFF3DC), x: 70, y: 300)
    text("JONNA FALKENRIED", "AvenirNext-DemiBold", 34, rgb(0xFFC46B), x: 74, y: 58, spacing: 22)
}
try draw("c1") {
    fill(rgb(0xF3E3C7), NSBezierPath(rect: full))
    clipped(circle(500, 585, 350)) { photo("breakfast", in: NSRect(x: 140, y: 225, width: 720, height: 720), center: 0.62, saturation: 1.1) }
    stroke(rgb(0xD9482B), 16, circle(500, 585, 374))
    text(german ? "ZWEITES FRÜHSTÜCK" : "SECOND BREAKFAST", "Futura-CondensedExtraBold", 118, rgb(0xD9482B), x: 500, y: 82, align: .center, spacing: 2)
    text(german ? "Die Dachbodenband" : "The Attic Lights Club", "Futura-Medium", 34, rgb(0x3B2A20), x: 500, y: 28, align: .center, spacing: 4)
}
try draw("c3") {
    photo("cassette", zoom: 1.45, tone: (0x3A0B2E, 0xFF9B54), contrast: 1.15)
    text(german ? "SOMMER AUF" : "SUMMER ON", "AvenirNext-Heavy", 130, rgb(0xFFF1D6), x: 500, y: 830, align: .center, spacing: -2)
    text(german ? "KASSETTE" : "CASSETTE", "AvenirNext-Heavy", 180, rgb(0xFFF1D6), x: 500, y: 88, align: .center, spacing: -2)
    text("MILO SANDKORN", "AvenirNext-Bold", 32, rgb(0x3A0B2E), x: 500, y: 38, align: .center, spacing: 30)
}
try draw("c4") {
    photo("train", saturation: 1.2, contrast: 1.05)
    gradient([rgb(0x040A24, 0.9), rgb(0x040A24, 0)], 90, NSRect(x: 0, y: 0, width: n, height: 500))
    text(german ? "NACHTZUG\nNACH\nIRGENDWO" : "NIGHT TRAIN\nTO\nSOMEWHERE", "AvenirNextCondensed-Heavy", 128, .white, x: 70, y: 312, spacing: 1, leading: 0.9)
    text(german ? "TILDA WOLKENSTEIN" : "TILDA CLOUDSTONE", "AvenirNext-Medium", 30, rgb(0xFFD84D), x: 930, y: 918, align: .right, spacing: 20)
}
try draw("c5") {
    photo("planes", saturation: 1.1, contrast: 1.08, brightness: 0.02)
    gradient([rgb(0x1B2A5B, 0), rgb(0xF2785C, 0.5), rgb(0x27356F, 0.94)], 90)
    text(german ? "OSTWINDQUARTETT" : "EASTWIND FOUR", "AvenirNext-DemiBold", 32, rgb(0xFFF6EA), x: 500, y: 918, align: .center, spacing: 30)
    text(german ? "Papierflieger" : "Paper Planes\nat Dawn", "Didot-Bold", german ? 170 : 155, rgb(0xFFF6EA), x: 500, y: german ? 760 : 782, width: 900, align: .center, leading: 0.95)
}
try draw("c7") {
    photo("coffee", tone: (0x2A0F0A, 0xF7C873), contrast: 1.1)
    text(german ? "Kaffee\num drei" : "Coffee\nat Three", "Baskerville-BoldItalic", 190, rgb(0x2A0F0A), x: 64, y: 800, leading: 0.9)
    text(german ? "NELE BIRNBAUM" : "NELE PEARWOOD", "AvenirNext-DemiBold", 32, rgb(0xFFF4DD), x: 395, y: 300, align: .center, spacing: 24)
}
try draw("c8") {
    photo("tides", saturation: 1.25, contrast: 1.05)
    text(german ? "ZWISCHEN\nDEN\nWELLEN" : "BETWEEN\nTHE\nTIDES", "Futura-Bold", 168, .white, x: 60, y: 400, leading: 0.94)
    text(german ? "Arvid Moosgrün" : "Arvid Mossgreen", "Futura-Medium", 40, rgb(0x0B3C49), x: 64, y: 912, spacing: 4)
}
try draw("c9") {
    fill(rgb(0x0E1B3D), NSBezierPath(rect: full))
    let window = NSRect(x: 90, y: 270, width: 820, height: 640)
    clipped(NSBezierPath(rect: window)) { photo("tram", in: NSRect(x: 90, y: 180, width: 820, height: 820), center: 0.25, saturation: 1.2) }
    text(german ? "Letzte Straßenbahn" : "Last Tram Home", "Baskerville-SemiBoldItalic", 130, rgb(0xFFCE5C), x: 500, y: 130, width: 820, align: .center)
    text(german ? "DIE DACHBODENBAND" : "THE ATTIC LIGHTS CLUB", "AvenirNext-Medium", 30, .white, x: 500, y: 66, align: .center, spacing: 20)
}

// MARK: Senderlogos: groß und einfach, sie erscheinen meist briefmarkengroß.

func wave(y: Double, height: Double, length: Double, shift: Double) -> NSBezierPath {
    let p = NSBezierPath()
    p.move(to: NSPoint(x: -60, y: y + sin(-60 / length + shift) * height))
    for x in stride(from: -50.0, through: n + 60, by: 10) { p.line(to: NSPoint(x: x, y: y + sin(x / length + shift) * height)) }
    return p
}
func star(_ x: Double, _ y: Double, _ r: Double, inner: Double = 0.22) -> NSBezierPath {
    let p = NSBezierPath()
    p.move(to: NSPoint(x: x, y: y + r))
    for i in 1...4 {
        let a = Double(i) * .pi / 2, m = a - .pi / 4
        let tip = NSPoint(x: x + sin(a) * r, y: y + cos(a) * r), waist = NSPoint(x: x + sin(m) * r * inner, y: y + cos(m) * r * inner)
        p.curve(to: tip, controlPoint1: waist, controlPoint2: waist)
    }
    p.close()
    return p
}

try draw("s1") {      // Kupferwelle
    gradient([rgb(0x7A2E12), rgb(0xD9763A), rgb(0xFFC48A)], 60)
    for (i, y) in [210.0, 330, 450].enumerated() {
        stroke(rgb([0xFFE3C2, 0xFFD0A0, 0xFFB877][i]), 62, wave(y: y, height: 48, length: 105, shift: Double(i) * 1.1))
    }
    text("KW", "Futura-Bold", 400, .white, x: 500, y: 600, align: .center, spacing: -5)
}
try draw("s2") {      // Funkelfunk
    gradient([rgb(0x1B0A4A), rgb(0x6A1BD1), rgb(0xFF3FA4)], 55)
    fill(rgb(0xFFF04A), star(420, 480, 400))
    fill(.white, star(790, 770, 170)); fill(rgb(0x7CF5FF), star(800, 230, 120))
}
try draw("s3") {      // Radio Morgentau
    gradient([rgb(0x0B8F6A), rgb(0x9BE37B), rgb(0xFFF2A8)], 90)
    let drop = NSBezierPath()
    drop.move(to: NSPoint(x: 500, y: 900))
    drop.curve(to: NSPoint(x: 500, y: 130), controlPoint1: NSPoint(x: 560, y: 720), controlPoint2: NSPoint(x: 1010, y: 130))
    drop.curve(to: NSPoint(x: 500, y: 900), controlPoint1: NSPoint(x: -10, y: 130), controlPoint2: NSPoint(x: 440, y: 720))
    fill(.white, drop)
    clipped(drop) {
        fill(rgb(0xFFB52E), circle(500, 330, 170))
        fill(rgb(0x0B8F6A), box(0, 0, 1000, 330))
        for (i, y) in [250.0, 185].enumerated() { stroke(.white, 22, wave(y: y, height: 14, length: 45, shift: Double(i))) }
    }
}
try draw("s4") {      // Kaktus & Klavier
    fill(rgb(0xFF7A59), NSBezierPath(rect: full))
    fill(rgb(0xFFD166), circle(740, 730, 130))
    let green = rgb(0x0F5C4C)
    fill(green, box(400, 250, 200, 620, 100))
    stroke(green, 110, { let p = NSBezierPath(); p.lineCapStyle = .round; p.lineJoinStyle = .round
        p.move(to: NSPoint(x: 450, y: 450)); p.line(to: NSPoint(x: 250, y: 450)); p.line(to: NSPoint(x: 250, y: 610)); return p }())
    stroke(green, 110, { let p = NSBezierPath(); p.lineCapStyle = .round; p.lineJoinStyle = .round
        p.move(to: NSPoint(x: 550, y: 380)); p.line(to: NSPoint(x: 750, y: 380)); p.line(to: NSPoint(x: 750, y: 510)); return p }())
    fill(.white, box(0, 0, 1000, 270))
    for i in 1..<7 { fill(rgb(0x1C1C1C), box(Double(i) * 1000 / 7 - 5, 0, 10, 270)) }
    for i in [1, 2, 4, 5, 6] { fill(rgb(0x1C1C1C), box(Double(i) * 1000 / 7 - 44, 110, 88, 160, 8)) }
}
try draw("s5") {      // Papiermond
    gradient([rgb(0x0A1B4D), rgb(0x2F4FB5)], 90)
    clipped(circle(470, 500, 350)) {
        fill(rgb(0xFFF1CE), NSBezierPath(rect: full))
        fill(rgb(0xE9D3A0), { let p = NSBezierPath(); p.move(to: NSPoint(x: 120, y: 420)); p.line(to: NSPoint(x: 430, y: 100)); p.line(to: NSPoint(x: 300, y: 620)); p.close(); return p }())
    }
    let night = NSGradient(colors: [rgb(0x0A1B4D), rgb(0x2F4FB5)])!
    clipped(circle(640, 590, 290)) { night.draw(in: full, angle: 90) }
    fill(rgb(0xFFD75E), star(700, 620, 150)); fill(.white, star(890, 400, 70))
}
try draw("s6") {      // Schallplatte
    fill(rgb(0xFFC72C), NSBezierPath(rect: full))
    fill(rgb(0x16161A), circle(500, 500, 420))
    for r in stride(from: 250.0, through: 390, by: 35) { stroke(rgb(0x3A3A42), 7, circle(500, 500, r)) }
    fill(rgb(0xE63946), circle(500, 500, 200))
    text("6", "Futura-Bold", 260, .white, x: 500, y: 408, align: .center)
}
try draw("s7") {      // Neonsonne
    gradient([rgb(0x12002B), rgb(0x4B0E7A)], 90)
    clipped(circle(500, 560, 330)) {
        gradient([rgb(0xFF2E93), rgb(0xFFB347)], 90, NSRect(x: 170, y: 230, width: 660, height: 660))
        for (i, y) in [290.0, 360, 440, 530].enumerated() { fill(rgb(0x2E0752), box(0, y, 1000, 34 - Double(i) * 6)) }
    }
    for x in stride(from: -600.0, through: 1600, by: 200) {
        let p = NSBezierPath(); p.move(to: NSPoint(x: 500 + (x - 500) * 0.35, y: 230)); p.line(to: NSPoint(x: x, y: 0)); stroke(rgb(0x2DE2E6), 10, p)
    }
    for y in [230.0, 150, 60] { stroke(rgb(0x2DE2E6), 10, { let p = NSBezierPath(); p.move(to: NSPoint(x: 0, y: y)); p.line(to: NSPoint(x: 1000, y: y)); return p }()) }
}
try draw("s8") {      // Leuchtturm
    gradient([rgb(0x123B5D), rgb(0x0B2239)], 90)
    let beam = NSBezierPath(); beam.move(to: NSPoint(x: 500, y: 730)); beam.line(to: NSPoint(x: 1050, y: 980)); beam.line(to: NSPoint(x: 1050, y: 560)); beam.close()
    beam.move(to: NSPoint(x: 500, y: 730)); beam.line(to: NSPoint(x: -50, y: 980)); beam.line(to: NSPoint(x: -50, y: 560)); beam.close()
    fill(rgb(0xFFE27A, 0.9), beam)
    let tower = NSBezierPath(); tower.move(to: NSPoint(x: 410, y: 650)); tower.line(to: NSPoint(x: 590, y: 650)); tower.line(to: NSPoint(x: 660, y: 120)); tower.line(to: NSPoint(x: 340, y: 120)); tower.close()
    fill(.white, tower)
    clipped(tower) { for y in [180.0, 360, 540] { fill(rgb(0xE5383B), box(0, y, 1000, 90)) } }
    fill(rgb(0xFFD43B), box(430, 648, 140, 146)); fill(rgb(0xE5383B), { let p = NSBezierPath(); p.move(to: NSPoint(x: 390, y: 790)); p.line(to: NSPoint(x: 500, y: 910)); p.line(to: NSPoint(x: 610, y: 790)); p.close(); return p }())
    fill(rgb(0x2A9DB5), { let p = wave(y: 130, height: 26, length: 60, shift: 0); p.line(to: NSPoint(x: 1060, y: 0)); p.line(to: NSPoint(x: -60, y: 0)); p.close(); return p }())
}
func polygon(_ points: [(Double, Double)]) -> NSBezierPath {
    let p = NSBezierPath()
    p.move(to: NSPoint(x: points[0].0, y: points[0].1))
    for q in points.dropFirst() { p.line(to: NSPoint(x: q.0, y: q.1)) }
    p.close()
    return p
}
try draw("s9") {      // Polarfuchs
    gradient([rgb(0x0B3954), rgb(0x3BCEAC)], 70)
    fill(.white, polygon([(150, 860), (430, 660), (570, 660), (850, 860), (880, 470), (500, 110), (120, 470)]))
    fill(rgb(0xFFB3C1), polygon([(210, 770), (360, 655), (205, 590)])); fill(rgb(0xFFB3C1), polygon([(790, 770), (640, 655), (795, 590)]))
    fill(rgb(0xCFE8EF), polygon([(120, 470), (500, 110), (400, 400)])); fill(rgb(0xCFE8EF), polygon([(880, 470), (500, 110), (600, 400)]))
    fill(rgb(0x0B3954), circle(340, 500, 42)); fill(rgb(0x0B3954), circle(660, 500, 42))
    fill(rgb(0x0B3954), polygon([(430, 215), (570, 215), (500, 130)]))
}
try draw("s10") {     // Tintenfisch Beats
    gradient([rgb(0xFF5D8F), rgb(0xFF97B7)], 90)
    let ink = rgb(0x3D1A78)
    for (i, x) in [230.0, 365, 500, 635, 770].enumerated() {
        let p = NSBezierPath(), side = [-1.0, -0.6, 0, 0.6, 1][i]
        p.lineCapStyle = .round
        p.move(to: NSPoint(x: 500 + (x - 500) * 0.8, y: 480))
        p.curve(to: NSPoint(x: x + side * 130, y: [250.0, 140, 110, 140, 250][i]),
                controlPoint1: NSPoint(x: x, y: 330), controlPoint2: NSPoint(x: x - side * 30, y: 190))
        stroke(ink, 88, p)
    }
    fill(ink, circle(500, 610, 290))
    fill(.white, circle(400, 590, 72)); fill(.white, circle(600, 590, 72)); fill(ink, circle(415, 580, 34)); fill(ink, circle(615, 580, 34))
    let band = NSBezierPath(); band.appendArc(withCenter: NSPoint(x: 500, y: 620), radius: 325, startAngle: 5, endAngle: 175)
    stroke(rgb(0xFFE45E), 46, band)
    fill(rgb(0xFFE45E), box(125, 490, 110, 230, 50)); fill(rgb(0xFFE45E), box(765, 490, 110, 230, 50))
}
try draw("s11") {     // Wolkenkiosk
    gradient([rgb(0x39A0ED), rgb(0xBDE7FF)], 90)
    fill(rgb(0xFFE066), circle(720, 730, 150))
    fill(.white, box(130, 330, 740, 230, 115)); fill(.white, circle(390, 580, 180)); fill(.white, circle(610, 550, 145))
    for (i, h) in [60.0, 130, 190, 110, 160, 80].enumerated() { fill(rgb(0x1565C0), box(252 + Double(i) * 88, 455 - h / 2, 48, h, 24)) }
}
try draw("s12") {     // Zitronen-Lounge
    fill(rgb(0x1F7A5C), NSBezierPath(rect: full))
    fill(rgb(0xFFC800), circle(500, 500, 400)); fill(rgb(0xFFF8D6), circle(500, 500, 350))
    for i in 0..<8 {
        let wedge = NSBezierPath(), middle = Double(i) * 45 + 22.5, a = middle * .pi / 180
        let tip = NSPoint(x: 500 + cos(a) * 45, y: 500 + sin(a) * 45)
        wedge.move(to: tip)
        wedge.appendArc(withCenter: tip, radius: 250, startAngle: middle - 17, endAngle: middle + 17)
        wedge.close(); wedge.lineJoinStyle = .round
        fill(rgb(0xFFDD33), wedge); stroke(rgb(0xFFDD33), 26, wedge)
    }
}
