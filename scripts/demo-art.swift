// Zeichnet erfundene Senderlogos (s1–s8) und Cover (c0–c9) für die App-Store-Screenshots.
// Aufruf: swift scripts/demo-art.swift <Ordner>
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
struct Random { var s: UInt64; mutating func next(_ r: ClosedRange<Double>) -> Double {
    s = s &* 6364136223846793005 &+ 1442695040888963407
    return r.lowerBound + Double(s >> 33) / Double(1 << 31) * (r.upperBound - r.lowerBound) } }
func color(_ h: Double, _ s: Double, _ b: Double, _ a: Double = 1) -> NSColor {
    NSColor(calibratedHue: h.truncatingRemainder(dividingBy: 1), saturation: s, brightness: b, alpha: a) }

func draw(_ name: String, hue: Double, seed: UInt64, kind: Int, logo: Bool) throws {
    let n = 800.0
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(n), pixelsHigh: Int(n), bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let rect = NSRect(x: 0, y: 0, width: n, height: n)
    if logo { NSBezierPath(roundedRect: rect, xRadius: 150, yRadius: 150).addClip() }
    NSGradient(starting: color(hue, 0.65, logo ? 0.75 : 0.35), ending: color(hue + 0.09, 0.55, logo ? 0.95 : 0.9))!.draw(in: rect, angle: 70)
    var r = Random(s: seed &* 7919)
    let light = color(hue + 0.12, 0.18, 1, logo ? 1 : 0.85)
    switch kind % 5 {
    case 0:  // Wellen
        for i in 0..<(logo ? 3 : 7) {
            let p = NSBezierPath(); let y = n * (0.22 + Double(i) * (logo ? 0.2 : 0.09))
            p.move(to: NSPoint(x: -20, y: y))
            for x in stride(from: 0.0, through: n + 20, by: 10) { p.line(to: NSPoint(x: x, y: y + sin(x / 95 + Double(i) * 0.8) * 42)) }
            p.lineWidth = logo ? 52 : 14; light.withAlphaComponent(logo ? 1 : 0.35 + Double(i) * 0.08).setStroke(); p.stroke()
        }
    case 1:  // Mond über Hügeln
        light.setFill(); NSBezierPath(ovalIn: NSRect(x: n * 0.5, y: n * 0.5, width: n * 0.28, height: n * 0.28)).fill()
        for i in 0..<3 {
            color(hue + 0.03, 0.7, 0.42 - Double(i) * 0.1).setFill()
            NSBezierPath(ovalIn: NSRect(x: r.next(-300...100), y: -430 - Double(i) * 70, width: 1050, height: 780)).fill()
        }
    case 2:  // Ringe
        for i in 0..<(logo ? 3 : 8) {
            let d = n * (logo ? 0.24 : 0.12) * Double(i + 1)
            let p = NSBezierPath(ovalIn: NSRect(x: (n - d) / 2, y: (n - d) / 2, width: d, height: d))
            p.lineWidth = logo ? 44 : 12; light.withAlphaComponent(logo ? 1 : 0.9 - Double(i) * 0.09).setStroke(); p.stroke()
        }
    case 3:  // Balken wie ein Equalizer
        let bars = logo ? 5 : 11, w = n * 0.72 / Double(bars)
        for i in 0..<bars {
            let h = r.next(n * 0.18...n * 0.62)
            light.withAlphaComponent(logo ? 1 : 0.85).setFill()
            NSBezierPath(roundedRect: NSRect(x: n * 0.14 + Double(i) * w + w * 0.15, y: (n - h) / 2, width: w * 0.7, height: h),
                         xRadius: w * 0.35, yRadius: w * 0.35).fill()
        }
    default: // Dreiecke
        for i in 0..<(logo ? 2 : 6) {
            let p = NSBezierPath(); let x = logo ? 130 + Double(i) * 190 : r.next(-100...560), s = logo ? 360.0 : r.next(240...460)
            p.move(to: NSPoint(x: x, y: 210)); p.line(to: NSPoint(x: x + s, y: 210)); p.line(to: NSPoint(x: x + s / 2, y: 210 + s)); p.close()
            color(hue + Double(i) * 0.05, 0.25, 1, logo ? 0.8 : 0.45).setFill(); p.fill()
        }
    }
    NSGraphicsContext.restoreGraphicsState()
    try rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name + ".png"))
}
for i in 1...8 { try draw("s\(i)", hue: [0.05, 0.75, 0.36, 0.45, 0.6, 0.1, 0.55, 0.85][i - 1], seed: UInt64(i + 40), kind: i - 1, logo: true) }
for i in 0...9 { try draw("c\(i)", hue: [0.58, 0.08, 0, 0.95, 0.66, 0.5, 0, 0.06, 0.47, 0.8][i], seed: UInt64(i + 3), kind: [0, 3, 0, 4, 1, 2, 0, 3, 0, 1][i], logo: false) }
