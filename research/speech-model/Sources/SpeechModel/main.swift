import Foundation
import SmartRadioCore

// SpeechModel label <Ordner mit Aufnahmen>              → je Aufnahme .x und .y
// SpeechModel mix <Ordner> <Sprache> <Musik> [<Sprache> <Musik> …] → Sprache über Musik
// SpeechModel train <Ordner> <Ausgabe> [Runden] [nur zum Prüfen: name,name] [Wiederholungen für Sprechgesang]
setvbuf(stdout, nil, _IOLBF, 0)
let arguments = CommandLine.arguments
guard arguments.count > 2 else { fatalError("label <Ordner> | train <Ordner> <Ausgabe> [Runden] [Prüfsender]") }
let folder = URL(fileURLWithPath: arguments[2])
let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).sorted { $0.path < $1.path }

switch arguments[1] {
case "label":
    let recordings = files.filter { ["mp3", "aac"].contains($0.pathExtension) }
    DispatchQueue.concurrentPerform(iterations: recordings.count) { i in
        do {
            let set = try label(recordings[i])
            try set.save(recordings[i].deletingPathExtension())
            let speech = stride(from: 0, to: set.labels.count, by: 3).count { set.labels[$0] > 0.6 }
            print(recordings[i].lastPathComponent, set.count, "Fenster, Sprache", speech)
        } catch { print(recordings[i].lastPathComponent, error) }
    }
case "mix":
    let pairs = stride(from: 3, to: arguments.count - 1, by: 2).map { (arguments[$0], arguments[$0 + 1]) }
    DispatchQueue.concurrentPerform(iterations: pairs.count) { i in
        let (talk, music) = pairs[i]
        func file(_ name: String) -> URL { folder.appendingPathComponent(name) }
        do {
            let set = try label(file(talk), bed: file(music))
            try set.save(folder.appendingPathComponent("\(talk)+\(music)".replacingOccurrences(of: ".", with: "-")))
            print(talk, music, set.count, "Fenster, Sprache", stride(from: 0, to: set.labels.count, by: 3).count { set.labels[$0] > 0.6 })
        } catch { print(talk, music, error) }
    }
case "train":
    let rounds = arguments.count > 4 ? Int(arguments[4])! : 12
    let heldOut = Set(arguments.count > 5 ? arguments[5].split(separator: ",").map(String.init) : [])
    var (x, y, checkX, checkY): ([Float], [Float], [Float], [Float]) = ([], [], [], [])
    let width = Dataset.width, repeats = arguments.count > 6 ? Int(arguments[6])! : 4
    for file in files where file.pathExtension == "x" {
        let base = file.deletingPathExtension(), set = try Dataset.load(base)
        // Das letzte Fünftel jeder Aufnahme und einige Sender ganz sieht das Netz nie.
        let cut = heldOut.contains(base.lastPathComponent) ? 0 : set.count * 4 / 5
        x += set.features[..<(cut * width)]; y += set.labels[..<(cut * 3)]
        checkX += set.features[(cut * width)...]; checkY += set.labels[(cut * 3)...]
    }
    let count = y.count / 3, batch = Trainer.batch
    print(count, "Fenster zum Lernen,", checkY.count / 3, "zum Prüfen")
    let trainer = Trainer()
    // Was nach Sprache und Gesang zugleich klingt, ist selten und schwierig, und Musik zu überspringen ist der schlimmere
    // Fehler: Diese Fenster kommen öfter dran.
    let pool = (0..<count).flatMap { i in [Int](repeating: i, count: y[i * 3] > 0.35 && y[i * 3 + 2] > 0.35 ? repeats : 1) }
    let total = rounds * (pool.count / batch)
    var done = 0
    for round in 1...rounds {
        let order = pool.shuffled()
        var sum: Float = 0
        for b in 0..<pool.count / batch {
            var bx: [Float] = [], by: [Float] = []
            bx.reserveCapacity(batch * width)
            for i in order[b * batch..<(b + 1) * batch] {
                var part = Array(x[i * width..<(i + 1) * width])
                // Ein paar Bänder und Zeitschritte ausblenden, ein wenig anderer Klang: gegen Auswendiglernen.
                let band = Int.random(in: 0..<58), bands = Int.random(in: 0...6), from = Int.random(in: 0..<138), steps = Int.random(in: 0...12)
                for s in 0..<SpeechNet.steps { for k in band..<band + bands { part[s * SpeechNet.bands + k] = 0 } }
                for s in from..<from + steps { for k in 0..<SpeechNet.bands { part[s * SpeechNet.bands + k] = 0 } }
                let tilt = Float.random(in: -1...1) / 64
                for s in 0..<SpeechNet.steps { for k in 0..<SpeechNet.bands { part[s * SpeechNet.bands + k] += tilt * Float(k - 32) } }
                bx += part; by += y[i * 3..<(i + 1) * 3]
            }
            let rate = 0.0015 * 0.5 * (1 + cos(Float.pi * Float(done) / Float(total))) * min(1, Float(done + 1) / 200)
            sum += trainer.step(bx, by, rate: rate)
            done += 1
        }
        print("Runde", round, "Fehler", sum / Float(pool.count / batch))
    }
    let data = pack(trainer.weights())
    try data.write(to: URL(fileURLWithPath: arguments[3]))
    let net = SpeechNet(packed: data)!
    // Gegenprobe: Rechnet die App dasselbe wie das Training? Dann liegt der Fehler hier ähnlich.
    var check: Float = 0
    for i in stride(from: 0, to: count, by: 10) {
        let p = net.classify(x[i * width..<(i + 1) * width])
        for c in 0..<3 { let t = y[i * 3 + c], q = min(max(p[c], 1e-6), 1 - 1e-6); check -= t * log(q) + (1 - t) * log(1 - q) }
    }
    print("Fehler mit dem fertigen Netz:", check / Float(3 * ((count + 9) / 10)))
    var floor: Float = 0
    for t in y { let q = min(max(t, 1e-6), 1 - 1e-6); floor -= t * log(q) + (1 - t) * log(1 - q) }
    print("Kleinstmöglicher Fehler:", floor / Float(y.count))
    var errors = [Float](repeating: 0, count: 3), both = 0, missed = 0, wrong = 0
    for i in 0..<checkY.count / 3 {
        let p = net.classify(checkX[i * width..<(i + 1) * width]), t = Array(checkY[i * 3..<(i + 1) * 3])
        for c in 0..<3 { errors[c] += abs(p[c] - t[c]) }
        func isSpeech(_ v: [Float]) -> Bool {
            SpeechDetector.Window(start: 0, duration: 3, speech: Double(v[0]), music: Double(v[1]), vocals: Double(v[2])).isSpeech
        }
        switch (isSpeech(t), isSpeech(p)) {
        case (true, true): both += 1
        case (true, false): missed += 1
        case (false, true): wrong += 1
        default: break
        }
    }
    print("Abweichung Sprache, Musik, Gesang:", errors.map { $0 / Float(checkY.count / 3) })
    print("Sprachfenster: beide", both, "verpasst", missed, "zu viel", wrong)
case "compare":
    // Dieselben Regeln wie in der App, einmal mit Apples Urteil, einmal mit dem Netz. Nur das ungesehene letzte Fünftel.
    let net = SpeechNet(packed: try Data(contentsOf: URL(fileURLWithPath: arguments[3])))!
    let heldOut = Set(arguments.count > 4 ? arguments[4].split(separator: ",").map(String.init) : [])
    var sums = [0.0, 0, 0]
    for file in files where file.pathExtension == "x" {
        let base = file.deletingPathExtension(), set = try Dataset.load(base), width = Dataset.width
        let perMinute = 39      // so viele Fenster ergibt ein Stück von 60 s, jedes zweite schließt an
        let minutes = set.count / perMinute
        func sections(_ score: (Int) -> [Float]) -> [ClosedRange<Double>] {
            var timeline = SpeechTimeline(), found: [ClosedRange<Double>] = []
            for m in (heldOut.contains(base.lastPathComponent) ? 0 : minutes * 4 / 5)..<max(minutes, 1) where minutes > 0 {
                let scores = stride(from: 0, to: perMinute, by: 2).map { score(m * perMinute + $0) }
                let time = Double(m) * 60
                for s in timeline.add(SpeechDetector.windows(scores, startTime: time), signals: [], until: time + 60) {
                    found.removeAll { $0.lowerBound == s.range.lowerBound }
                    found.append(s.range)
                }
            }
            return found
        }
        let apple = sections { Array(set.labels[$0 * 3..<($0 + 1) * 3]) }
        let own = sections { net.classify(set.features[$0 * width..<($0 + 1) * width]) }
        func seconds(_ ranges: [ClosedRange<Double>]) -> Set<Int> { Set(ranges.flatMap { Int($0.lowerBound)..<Int($0.upperBound) }) }
        let a = seconds(apple), o = seconds(own)
        let (both, missed, extra) = (a.intersection(o).count, a.subtracting(o).count, o.subtracting(a).count)
        sums[0] += Double(both); sums[1] += Double(missed); sums[2] += Double(extra)
        func text(_ list: [ClosedRange<Double>], without other: Set<Int>) -> String {
            list.filter { seconds([$0]).isDisjoint(with: other) }.map { "\(Int($0.lowerBound))–\(Int($0.upperBound))" }.joined(separator: " ")
        }
        print(base.lastPathComponent, "beide \(both) s, verpasst \(missed) s, zu viel \(extra) s | ganz verpasst:", text(apple, without: o), "| nur Netz:", text(own, without: a))
    }
    print("Summe", sums)
case "show":
    let net = SpeechNet(packed: try Data(contentsOf: URL(fileURLWithPath: arguments[3])))!
    let set = try Dataset.load(folder.appendingPathComponent(arguments[4])), from = Int(arguments[5])!
    for i in from..<from + 24 {
        func text(_ v: [Float]) -> String { v.map { String(format: "%.2f", $0) }.joined(separator: " ") }
        print(i, text(Array(set.labels[i * 3..<(i + 1) * 3])), "|", text(net.classify(set.features[i * Dataset.width..<(i + 1) * Dataset.width])))
    }
default: fatalError("unbekannt")
}
