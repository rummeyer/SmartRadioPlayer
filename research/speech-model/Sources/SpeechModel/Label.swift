import AVFoundation
import CoreMedia
import SmartRadioCore
import SoundAnalysis

/// Merkmale und Apples Urteil für alle Fenster einer Aufnahme.
struct Dataset {
    static let width = SpeechNet.steps * SpeechNet.bands
    var features: [Float] = []
    /// Sprache, Musik, Gesang.
    var labels: [Float] = []
    var count: Int { labels.count / 3 }

    static func load(_ base: URL) throws -> Dataset {
        func floats(_ ext: String) throws -> [Float] {
            try Data(contentsOf: base.appendingPathExtension(ext)).withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        }
        return Dataset(features: try floats("x"), labels: try floats("y"))
    }

    func save(_ base: URL) throws {
        try features.withUnsafeBytes { Data($0) }.write(to: base.appendingPathExtension("x"))
        try labels.withUnsafeBytes { Data($0) }.write(to: base.appendingPathExtension("y"))
    }
}

final class Collector: NSObject, SNResultsObserving {
    var labels: [[Float]] = []
    func request(_ request: SNRequest, didProduce result: SNResult) {
        guard let r = result as? SNClassificationResult else { return }
        func value(_ id: String) -> Float { Float(r.classification(forIdentifier: id)?.confidence ?? 0) }
        labels.append([value("speech"), value("music"), max(value("singing"), value("choir_singing"), value("rapping"))])
    }
    func request(_ request: SNRequest, didFailWithError error: Error) { print("Fehler:", error) }
}

/// Fenster im Abstand von 1,5 s. Beide Seiten bekommen dieselben Abtastwerte, in Stücken zu 60 s wie in der App.
/// `bed`: Musik, die mit wechselnder Lautstärke darunterliegt, wie bei Ansagen und Werbung.
func label(_ file: URL, bed: URL? = nil) throws -> Dataset {
    let bedAudio = try bed.map { try AVAudioFile(forReading: $0) }
    var minute = 0
    let audio = try AVAudioFile(forReading: file)
    let format = audio.processingFormat, step = SpeechDetector.windowDuration / 2
    var set = Dataset()
    let length = AVAudioFrameCount(60 * format.sampleRate)
    guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: length) else { return set }
    while audio.framePosition < audio.length {
        buffer.frameLength = 0
        do { try audio.read(into: buffer, frameCount: length) } catch { break }
        guard buffer.frameLength == length, let channels = buffer.floatChannelData else { break }
        var samples = [Float](repeating: 0, count: Int(length))
        for c in 0..<Int(format.channelCount) { for i in samples.indices { samples[i] += channels[c][i] } }
        if let bedAudio {
            guard bedAudio.processingFormat.sampleRate == format.sampleRate,
                  let music = AVAudioPCMBuffer(pcmFormat: bedAudio.processingFormat, frameCapacity: length) else { print("Abtastrate verschieden"); return set }
            do { try bedAudio.read(into: music, frameCount: length) } catch { break }
            guard music.frameLength == length, let under = music.floatChannelData else { break }
            var bed = [Float](repeating: 0, count: Int(length))
            for c in 0..<Int(bedAudio.processingFormat.channelCount) { for i in bed.indices { bed[i] += under[c][i] } }
            func level(_ v: [Float]) -> Float { (v.reduce(0) { $0 + $1 * $1 } / Float(v.count)).squareRoot() + 1e-6 }
            let decibels: [Float] = [-20, -14, -10, -7, -4, 0]
            let gain = level(samples) / level(bed) * pow(10, decibels[minute % decibels.count] / 20)
            for i in samples.indices { samples[i] = 0.5 * (samples[i] + gain * bed[i]) }
            for c in 0..<Int(format.channelCount) { for i in samples.indices { channels[c][i] = samples[i] / Float(format.channelCount) } }
        }
        minute += 1
        let analyzer = SNAudioStreamAnalyzer(format: format), collector = Collector()
        let request = try SNClassifySoundRequest(classifierIdentifier: .version1)
        request.windowDuration = CMTime(seconds: SpeechDetector.windowDuration, preferredTimescale: 1000)
        request.overlapFactor = 0.5
        try analyzer.add(request, withObserver: collector)
        analyzer.analyze(buffer, atAudioFramePosition: 0)
        analyzer.completeAnalysis()
        let x = SpeechNet.features(samples, sampleRate: format.sampleRate, step: step)
        for (x, y) in zip(x, collector.labels) { set.features += x; set.labels += y }
        if abs(x.count - collector.labels.count) > 1 { print("ungleich:", x.count, collector.labels.count) }
    }
    return set
}
