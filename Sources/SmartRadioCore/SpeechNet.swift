import Accelerate
import AVFoundation
import Foundation

/// Kleines neuronales Netz, das Sprache, Musik und Gesang unterscheidet. Es rechnet nur auf der CPU und läuft damit auch,
/// wenn die App im Hintergrund ist: Apples Klangerkennung braucht die Grafikeinheit, und die sperrt iOS dort.
/// Gelernt hat es aus Radioaufnahmen und Apples Urteil darüber, siehe `research/speech-model`.
public struct SpeechNet: Sendable {
    /// Merkmale eines Fensters: `steps` Zeitschritte zu je 20 ms mit `bands` Frequenzbändern.
    public static let steps = 150, bands = 64
    static let sampleRate = 16_000.0
    private static let hop = 320, fftSize = 512

    /// Eine Faltung über die Zeit, danach ReLU.
    public struct Convolution: Sendable {
        public let kernel, stride, inputs, outputs: Int
    }

    public static let convolutions = [
        Convolution(kernel: 5, stride: 2, inputs: bands, outputs: 96),
        Convolution(kernel: 5, stride: 2, inputs: 96, outputs: 96),
        Convolution(kernel: 3, stride: 1, inputs: 96, outputs: 144),
        Convolution(kernel: 3, stride: 1, inputs: 144, outputs: 144),
    ]
    public static let hidden = 96, classes = 3

    /// Größen der Gewichte in der Reihenfolge, in der sie gespeichert sind: je Schicht Gewichte, dann Schwellen.
    public static let sizes: [Int] = convolutions.flatMap { [$0.kernel * $0.inputs * $0.outputs, $0.outputs] }
        + [2 * convolutions.last!.outputs * hidden, hidden, hidden * classes, classes]

    private let weights: [[Float]]

    public init?(weights: [[Float]]) {
        guard weights.map(\.count) == Self.sizes else { return nil }
        self.weights = weights
    }

    /// Je Schicht der Skalenfaktor (Float32), dann ein Byte je Gewicht.
    public init?(packed data: Data) {
        var weights: [[Float]] = [], at = data.startIndex
        for size in Self.sizes {
            guard data.endIndex - at >= 4 + size else { return nil }
            let bits = data[at..<at + 4].reversed().reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
            let scale = Float(bitPattern: bits)
            weights.append(data[at + 4..<at + 4 + size].map { Float(Int8(bitPattern: $0)) * scale })
            at += 4 + size
        }
        guard at == data.endIndex else { return nil }
        self.init(weights: weights)
    }

    /// Sprache, Musik, Gesang: je 0…1.
    public func classify(_ features: ArraySlice<Float>) -> [Float] {
        var x = Array(features), steps = Self.steps, layer = 0
        for c in Self.convolutions {
            let width = c.kernel * c.inputs, count = (steps - c.kernel) / c.stride + 1
            var patches: [Float] = []
            patches.reserveCapacity(count * width)
            for i in 0..<count { patches += x[i * c.stride * c.inputs..<i * c.stride * c.inputs + width] }
            x = Self.relu(Self.multiply(patches, rows: count, weights[layer], weights[layer + 1]))
            steps = count
            layer += 2
        }
        let channels = x.count / steps
        var pooled = [Float](repeating: 0, count: 2 * channels)
        for c in 0..<channels {
            let values = Swift.stride(from: c, to: x.count, by: channels).map { x[$0] }
            pooled[c] = vDSP.mean(values)
            pooled[channels + c] = vDSP.maximum(values)
        }
        let dense = Self.relu(Self.multiply(pooled, rows: 1, weights[layer], weights[layer + 1]))
        return Self.multiply(dense, rows: 1, weights[layer + 2], weights[layer + 3]).map { 1 / (1 + exp(-$0)) }
    }

    /// `x` (Zeilen × Eingänge) mal Gewichte (Eingänge × Ausgänge) plus Schwellen.
    private static func multiply(_ x: [Float], rows: Int, _ w: [Float], _ bias: [Float]) -> [Float] {
        var result = [Float](repeating: 0, count: rows * bias.count)
        vDSP_mmul(x, 1, w, 1, &result, 1, vDSP_Length(rows), vDSP_Length(bias.count), vDSP_Length(x.count / rows))
        for row in 0..<rows { for i in bias.indices { result[row * bias.count + i] += bias[i] } }
        return result
    }

    private static func relu(_ x: [Float]) -> [Float] { vDSP.threshold(x, to: 0, with: .zeroFill) }

    // MARK: Merkmale

    /// Merkmale aufeinanderfolgender Fenster von `SpeechDetector.windowDuration`; `step` ist ihr Abstand in Sekunden.
    /// Nur ganze Fenster.
    public static func features(_ samples: [Float], sampleRate: Double, step: Double = SpeechDetector.windowDuration) -> [[Float]] {
        let spectrogram = spectrogram(resample(samples, from: sampleRate))
        let length = steps * bands, stride = Int((step * Self.sampleRate / Double(hop)).rounded()) * bands
        guard spectrogram.count >= length else { return [] }
        return Swift.stride(from: 0, through: spectrogram.count - length, by: stride).map { start in
            // Die Lautstärke des Senders soll keine Rolle spielen.
            let part = Array(spectrogram[start..<start + length])
            return vDSP.add(-vDSP.mean(part), part)
        }
    }

    private static func resample(_ samples: [Float], from rate: Double) -> [Float] {
        guard rate != sampleRate, !samples.isEmpty,
              let from = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              let to = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
              let converter = AVAudioConverter(from: from, to: to),
              let input = AVAudioPCMBuffer(pcmFormat: from, frameCapacity: AVAudioFrameCount(samples.count)),
              let output = AVAudioPCMBuffer(pcmFormat: to, frameCapacity: AVAudioFrameCount(Double(samples.count) * sampleRate / rate) + 64)
        else { return samples }
        input.frameLength = input.frameCapacity
        samples.withUnsafeBufferPointer { input.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        nonisolated(unsafe) var next: AVAudioPCMBuffer? = input
        converter.convert(to: output, error: nil) { _, status in
            defer { next = nil }
            status.pointee = next == nil ? .endOfStream : .haveData
            return next
        }
        return Array(UnsafeBufferPointer(start: output.floatChannelData![0], count: Int(output.frameLength)))
    }

    /// Logarithmische Energie in den Frequenzbändern, Zeitschritt für Zeitschritt.
    private static func spectrogram(_ input: [Float]) -> [Float] {
        // Am Ende mit Stille auffüllen: Ein Fenster von 3 s soll genau 150 Schritte ergeben.
        let count = input.count / hop
        guard count > 0, let fft = vDSP.FFT(log2n: 9, radix: .radix2, ofType: DSPSplitComplex.self) else { return [] }
        let samples = input + [Float](repeating: 0, count: fftSize)
        let window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: fftSize, isHalfWindow: false)
        let filters = melFilters
        var result: [Float] = []
        result.reserveCapacity(count * bands)
        var re = [Float](repeating: 0, count: fftSize / 2), im = re, outRe = re, outIm = re, power = re
        for step in 0..<count {
            let part = vDSP.multiply(samples[step * hop..<step * hop + fftSize], window)
            for i in 0..<fftSize / 2 { (re[i], im[i]) = (part[2 * i], part[2 * i + 1]) }
            re.withUnsafeMutableBufferPointer { re in im.withUnsafeMutableBufferPointer { im in
                outRe.withUnsafeMutableBufferPointer { outRe in outIm.withUnsafeMutableBufferPointer { outIm in
                    let input = DSPSplitComplex(realp: re.baseAddress!, imagp: im.baseAddress!)
                    var output = DSPSplitComplex(realp: outRe.baseAddress!, imagp: outIm.baseAddress!)
                    fft.forward(input: input, output: &output)
                    output.imagp[0] = 0      // dort steht der Anteil der höchsten Frequenz
                    vDSP.squareMagnitudes(output, result: &power)
                } }
            } }
            for filter in filters {
                var sum: Float = 0
                for (i, weight) in filter.weights.enumerated() { sum += power[filter.first + i] * weight }
                result.append(log(sum + 1e-4))
            }
        }
        return result
    }

    /// Dreiecke, in der Mel-Skala gleich breit, von 60 bis 7600 Hz.
    private static let melFilters: [(first: Int, weights: [Float])] = {
        func mel(_ f: Double) -> Double { 2595 * log10(1 + f / 700) }
        func hertz(_ m: Double) -> Double { 700 * (pow(10, m / 2595) - 1) }
        let (low, high) = (mel(60), mel(7600))
        let edges = (0...bands + 1).map { hertz(low + (high - low) * Double($0) / Double(bands + 1)) * Double(fftSize) / sampleRate }
        return (0..<bands).map { b in
            let (from, middle, to) = (edges[b], max(edges[b + 1], edges[b] + 1), max(edges[b + 2], edges[b] + 2))
            let first = Int(from.rounded(.up)), last = min(Int(to), fftSize / 2 - 1)
            return (first, (first...last).map { i in
                let x = Double(i)
                return Float(max(0, x <= middle ? (x - from) / (middle - from) : (to - x) / (to - middle)))
            })
        }
    }()
}
