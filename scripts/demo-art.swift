// Zeichnet erfundene Senderlogos (s1–s31) und Cover (c0–c9) für die App-Store-Screenshots. Die Cover entstehen aus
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

// MARK: Weitere Senderlogos: füllen die Senderliste auf dem iPad.

func line(_ points: [(Double, Double)]) -> NSBezierPath {
    let p = NSBezierPath()
    p.lineCapStyle = .round; p.lineJoinStyle = .round
    p.move(to: NSPoint(x: points[0].0, y: points[0].1))
    for q in points.dropFirst() { p.line(to: NSPoint(x: q.0, y: q.1)) }
    return p
}
/// Geschlossene Form aus Kurven: Start, dann je (Kontrollpunkt, Kontrollpunkt, Ziel).
func shape(_ start: (Double, Double), _ curves: [((Double, Double), (Double, Double), (Double, Double))]) -> NSBezierPath {
    let p = NSBezierPath()
    p.move(to: NSPoint(x: start.0, y: start.1))
    for c in curves { p.curve(to: NSPoint(x: c.2.0, y: c.2.1), controlPoint1: NSPoint(x: c.0.0, y: c.0.1), controlPoint2: NSPoint(x: c.1.0, y: c.1.1)) }
    p.close()
    return p
}

try draw("s13") {     // Nachthimmel
    gradient([rgb(0x07142E), rgb(0x133C5E)], 90)
    for (i, color) in [0x36F1A5, 0x3BD6E8, 0xA66BFF].enumerated() {
        stroke(rgb(color, 0.85), 110, wave(y: 520 + Double(i) * 130, height: 70, length: 150, shift: Double(i) * 0.7))
    }
    fill(rgb(0x050B18), polygon([(0, 0), (0, 260), (230, 420), (420, 250), (640, 400), (1000, 180), (1000, 0)]))
}
try draw("s14") {     // Zugvogel
    gradient([rgb(0xFF8A5B), rgb(0xFFD9A0)], 90)
    for (x, y, s) in [(500.0, 470.0, 1.0), (240, 760, 0.42), (770, 780, 0.34)] {
        fill(rgb(0x2B2D5B), shape((x, y - 90 * s), [
            ((x - 80 * s, y + 160 * s), (x - 260 * s, y + 210 * s), (x - 420 * s, y + 90 * s)),
            ((x - 260 * s, y + 90 * s), (x - 130 * s, y - 20 * s), (x, y - 230 * s)),
            ((x + 130 * s, y - 20 * s), (x + 260 * s, y + 90 * s), (x + 420 * s, y + 90 * s)),
            ((x + 260 * s, y + 210 * s), (x + 80 * s, y + 160 * s), (x, y - 90 * s))]))
    }
}
try draw("s15") {     // Vinylgarten
    fill(rgb(0xBFE3C0), NSBezierPath(rect: full))
    for i in 0..<8 { let a = Double(i) * .pi / 4; fill(rgb(0xF0568C), circle(500 + cos(a) * 290, 500 + sin(a) * 290, 145)) }
    fill(rgb(0x1C1C22), circle(500, 500, 265))
    for r in [165.0, 200, 235] { stroke(rgb(0x45454F), 7, circle(500, 500, r)) }
    fill(rgb(0xFFD23F), circle(500, 500, 110)); fill(rgb(0x1C1C22), circle(500, 500, 22))
}
try draw("s16") {     // Gipfelfunk
    gradient([rgb(0x8FD3F4), rgb(0x2B6CB0)], 90)
    fill(rgb(0x5B7C99), polygon([(380, 0), (760, 640), (1140, 0)]))
    fill(rgb(0x24405C), polygon([(-140, 0), (400, 800), (900, 0)]))
    fill(.white, polygon([(400, 800), (265, 600), (345, 640), (400, 570), (460, 645), (525, 600)]))
    for r in [90.0, 160] {
        let p = NSBezierPath(); p.lineCapStyle = .round
        p.appendArc(withCenter: NSPoint(x: 400, y: 800), radius: r, startAngle: 20, endAngle: 70)
        stroke(.white, 28, p)
    }
}
try draw("s17") {     // Taktwerk
    fill(rgb(0x14213D), NSBezierPath(rect: full))
    fill(rgb(0xF4A261), polygon([(370, 860), (630, 860), (800, 130), (200, 130)]))
    fill(rgb(0x14213D), polygon([(415, 780), (585, 780), (680, 330), (320, 330)]))
    stroke(.white, 34, line([(500, 330), (690, 800)]))
    fill(rgb(0xE63946), circle(625, 640, 62))
}
try draw("s18") {     // Kirschblüte
    fill(rgb(0xFFE5EC), NSBezierPath(rect: full))
    for i in 0..<5 { let a = Double(i) * 72 * .pi / 180 + .pi / 2; fill(rgb(0xFF8FAB), circle(500 + cos(a) * 215, 490 + sin(a) * 215, 185)) }
    for i in 0..<5 {
        let a = Double(i) * 72 * .pi / 180 + .pi / 2 + .pi / 5
        stroke(rgb(0xC9184A), 18, line([(500, 490), (500 + cos(a) * 170, 490 + sin(a) * 170)])); fill(rgb(0xFFD23F), circle(500 + cos(a) * 185, 490 + sin(a) * 185, 32))
    }
    fill(rgb(0xC9184A), circle(500, 490, 62))
}
try draw("s19") {     // Knisterfeuer
    gradient([rgb(0x2B0F2E), rgb(0x55204A)], 90)
    func flame(_ s: Double, _ color: Int) {
        fill(rgb(color), shape((500, 230), [
            ((500 - 420 * s, 230), (500 - 330 * s, 230 + 380 * s), (500 - 90 * s, 230 + 460 * s)),
            ((500 - 40 * s, 230 + 560 * s), (500 - 60 * s, 230 + 620 * s), (500 - 20 * s, 230 + 720 * s)),
            ((500 + 160 * s, 230 + 600 * s), (500 + 420 * s, 230), (500, 230))]))
    }
    flame(0.95, 0xFF5A1F); flame(0.66, 0xFFA62B); flame(0.38, 0xFFE58A)
    stroke(rgb(0xA0623A), 78, line([(230, 130), (770, 245)])); stroke(rgb(0x7B4527), 78, line([(230, 245), (770, 130)]))
}
try draw("s20") {     // Blaue Stunde
    gradient([rgb(0xF7A072), rgb(0x3A5BA0), rgb(0x101D4A)], 90)
    text(german ? "20\nUHR" : "8\nPM", "AvenirNext-Heavy", 390, .white, x: 500, y: 560, align: .center, spacing: -4, leading: 0.86)
}
try draw("s21") {     // Sofa Swing
    fill(rgb(0xF6C453), NSBezierPath(rect: full))
    let green = rgb(0x1D5C63), light = rgb(0x2F8F9D)
    fill(green, box(190, 330, 620, 400, 110)); fill(light, box(240, 300, 255, 200, 50)); fill(light, box(505, 300, 255, 200, 50))
    fill(green, box(90, 240, 170, 330, 85)); fill(green, box(740, 240, 170, 330, 85)); fill(green, box(160, 220, 680, 130, 30))
    fill(rgb(0x6B3E1E), box(200, 130, 50, 100, 14)); fill(rgb(0x6B3E1E), box(750, 130, 50, 100, 14))
}
try draw("s22") {     // Discokugel
    gradient([rgb(0x3A0CA3), rgb(0xF72585)], 60)
    stroke(.white, 16, line([(500, 1000), (500, 800)]))
    clipped(circle(500, 470, 345)) {
        gradient([rgb(0x8D99AE), rgb(0xF8F9FF)], 60)
        for y in stride(from: 125.0, through: 815, by: 98) { stroke(rgb(0x5C6784), 13, line([(100, y), (900, y)])) }
        for w in [0.0, 120, 235, 315] { stroke(rgb(0x5C6784), 13, NSBezierPath(ovalIn: NSRect(x: 500 - w, y: 125, width: 2 * w, height: 690))) }
    }
    fill(.white, star(300, 700, 170)); fill(.white, star(760, 330, 120))
}
try draw("s23") {     // Orbit 24
    fill(rgb(0x0D1B2A), NSBezierPath(rect: full))
    fill(rgb(0xFFB703), circle(500, 500, 235))
    NSGraphicsContext.saveGraphicsState()
    let turn = NSAffineTransform(); turn.translateX(by: 500, yBy: 500); turn.rotate(byDegrees: 24); turn.concat()
    stroke(rgb(0x8ECAE6), 46, NSBezierPath(ovalIn: NSRect(x: -420, y: -125, width: 840, height: 250)))
    clipped(box(-300, 0, 600, 300)) { fill(rgb(0xFFB703), circle(0, 0, 235)) }
    NSGraphicsContext.restoreGraphicsState()
    fill(.white, circle(210, 800, 26)); fill(.white, circle(800, 210, 20)); fill(.white, circle(150, 270, 16))
}
try draw("s24") {     // Eulennest
    gradient([rgb(0x5F4B8B), rgb(0xE69A8D)], 90)
    let brown = rgb(0x4A2C2A)
    fill(brown, polygon([(200, 900), (420, 760), (580, 760), (800, 900), (800, 500), (200, 500)])); fill(brown, box(200, 100, 600, 700, 280))
    fill(rgb(0xD9A679), box(320, 130, 360, 370, 170))
    for x in [365.0, 635] { fill(.white, circle(x, 600, 145)); fill(rgb(0xFFB703), circle(x, 600, 100)); fill(rgb(0x1C1C1C), circle(x, 600, 58)) }
    fill(rgb(0xFF8800), polygon([(445, 530), (555, 530), (500, 410)]))
}
try draw("s25") {     // Segelwind
    gradient([rgb(0xE8F6FF), rgb(0x7CC6FE)], 90)
    fill(rgb(0xE63946), polygon([(520, 890), (520, 330), (850, 330)])); fill(.white, polygon([(480, 820), (480, 330), (210, 330)]))
    fill(rgb(0x1D3557), polygon([(150, 290), (870, 290), (730, 130), (280, 130)]))
    fill(rgb(0x2A7FBA), { let p = wave(y: 150, height: 26, length: 60, shift: 0); p.line(to: NSPoint(x: 1060, y: 0)); p.line(to: NSPoint(x: -60, y: 0)); p.close(); return p }())
}
try draw("s26") {     // Regenschirm
    fill(rgb(0x264653), NSBezierPath(rect: full))
    for (x, y) in [(150.0, 880.0), (390, 930), (640, 890), (870, 930), (130, 330), (880, 300), (270, 170), (740, 130)] { stroke(rgb(0x7FC8D8), 24, line([(x, y), (x - 25, y - 70)])) }
    clipped(circle(500, 440, 370)) {
        clipped(box(0, 440, 1000, 400)) {
            for (i, color) in [0xE76F51, 0xF4A261, 0xE9C46A, 0xF4A261, 0xE76F51].enumerated() { fill(rgb(color), box(130 + Double(i) * 148, 440, 148, 400)) }
        }
    }
    stroke(.white, 36, line([(500, 440), (500, 190), (520, 145), (570, 130), (620, 150), (640, 200)]))
}
try draw("s27") {     // Heißluftradio
    gradient([rgb(0xFFF3B0), rgb(0x64C5EB)], 90)
    stroke(rgb(0x6B3E1E), 14, line([(380, 370), (440, 210)])); stroke(rgb(0x6B3E1E), 14, line([(620, 370), (560, 210)]))
    let balloon = shape((500, 330), [((330, 330), (190, 520), (190, 640)), ((190, 820), (330, 930), (500, 930)),
                                     ((670, 930), (810, 820), (810, 640)), ((810, 520), (670, 330), (500, 330))])
    fill(rgb(0xE84855), balloon)
    clipped(balloon) { for (x, w) in [(310.0, 90.0), (455, 90), (600, 90)] { fill(rgb(0xFFFD82), box(x, 300, w, 700)) } }
    fill(rgb(0x8B5E34), box(425, 100, 150, 125, 26))
}
try draw("s28") {     // Walgesang
    gradient([rgb(0x023E8A), rgb(0x48CAE4)], 90)
    let whale = rgb(0xE8F7FF)
    fill(whale, shape((110, 470), [((110, 700), (420, 760), (600, 600)), ((680, 520), (740, 480), (800, 560)),
                                   ((790, 680), (720, 720), (690, 760)), ((790, 770), (840, 730), (860, 690)),
                                   ((890, 730), (930, 760), (980, 750)), ((970, 690), (930, 600), (890, 560)),
                                   ((860, 330), (680, 220), (430, 220)), ((230, 220), (110, 320), (110, 470))]))
    fill(rgb(0x023E8A), circle(265, 480, 32))
    for x in [330.0, 400, 470, 540] { stroke(rgb(0x90CFE8), 18, line([(x, 250), (x + 40, 340)])) }
    stroke(whale, 34, line([(330, 760), (330, 850), (250, 900)])); stroke(whale, 34, line([(330, 850), (410, 900)]))
}
try draw("s29") {     // Pixelpop
    fill(rgb(0x1A1A2E), NSBezierPath(rect: full))
    for (row, cells) in ["0110110", "1111111", "1211111", "1111111", "0111110", "0011100", "0001000"].enumerated() {
        for (column, cell) in cells.enumerated() where cell != "0" {
            fill(rgb(cell == "2" ? 0xFFFFFF : 0xFF2E63), box(155 + Double(column) * 99, 745 - Double(row) * 99, 92, 92))
        }
    }
}
try draw("s30") {     // Glühwürmchen
    gradient([rgb(0x0B2B26), rgb(0x1F5F4A)], 90)
    for (x, y, r) in [(330.0, 640.0, 105.0), (680, 740, 70), (640, 370, 125), (270, 270, 60), (850, 540, 45)] {
        for (scale, alpha) in [(1.9, 0.15), (1.45, 0.3)] { fill(rgb(0xFFF275, alpha), circle(x, y, r * scale)) }
        fill(rgb(0xFFF275), circle(x, y, r))
    }
}
try draw("s31") {     // Honigwabe
    fill(rgb(0xFFF1C1), NSBezierPath(rect: full))
    for (x, y, color) in [(500.0, 500.0, 0xF08A00), (500, 818, 0xFFB627), (500, 182, 0xFFB627), (225, 659, 0xFFC94D), (225, 341, 0xFFB627),
                          (775, 659, 0xFFB627), (775, 341, 0xFFC94D)] {
        fill(rgb(color), polygon((0..<6).map { (x + cos(Double($0) * .pi / 3) * 168, y + sin(Double($0) * .pi / 3) * 168) }))
    }
}
