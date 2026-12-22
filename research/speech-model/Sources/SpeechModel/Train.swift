import Foundation
import MetalPerformanceShadersGraph
import SmartRadioCore

/// Trainiert das Netz aus `SpeechNet` mit Adam.
final class Trainer {
    private let graph = MPSGraph()
    private let device = MTLCreateSystemDefaultDevice()!
    private let queue: MTLCommandQueue
    private let x, y, rate: MPSGraphTensor
    private let variables: [MPSGraphTensor]
    private let shapes: [[NSNumber]]
    private let loss: MPSGraphTensor
    private var updates: [MPSGraphOperation] = []

    /// Die Ableitungen gelingen nur mit fester Anzahl.
    static let batch = 128

    init() {
        let batch = NSNumber(value: Self.batch)
        queue = device.makeCommandQueue()!
        let g = graph
        x = g.placeholder(shape: [batch, 1, NSNumber(value: SpeechNet.steps), NSNumber(value: SpeechNet.bands)], dataType: .float32, name: nil)
        y = g.placeholder(shape: [batch, 3], dataType: .float32, name: nil)
        rate = g.placeholder(shape: [1], dataType: .float32, name: nil)
        var variables: [MPSGraphTensor] = [], values: [MPSGraphTensor] = [], shapes: [[NSNumber]] = []
        func variable(_ shape: [Int], inputs: Int) -> MPSGraphTensor {
            let count = shape.reduce(1, *), spread = inputs == 0 ? 0 : (6 / Float(inputs)).squareRoot()
            let start = (0..<count).map { _ in spread == 0 ? 0 : Float.random(in: -spread...spread) }
            let dims = shape.map { NSNumber(value: $0) }
            let v = g.variable(with: start.withUnsafeBytes { Data($0) }, shape: dims, dataType: .float32, name: nil)
            let value = g.read(v, name: nil)
            variables.append(v); values.append(value); shapes.append(dims)
            return value
        }
        var h = x
        for c in SpeechNet.convolutions {
            let w = variable([1, c.kernel, c.inputs, c.outputs], inputs: c.kernel * c.inputs)
            let b = variable([1, 1, 1, c.outputs], inputs: 0)
            let d = MPSGraphConvolution2DOpDescriptor(strideInX: c.stride, strideInY: 1, dilationRateInX: 1, dilationRateInY: 1, groups: 1,
                                                      paddingStyle: .explicit, dataLayout: .NHWC, weightsLayout: .HWIO)!
            h = g.reLU(with: g.addition(g.convolution2D(h, weights: w, descriptor: d, name: nil), b, name: nil), name: nil)
        }
        let channels = SpeechNet.convolutions.last!.outputs
        let flat: [NSNumber] = [batch, NSNumber(value: channels)]
        let mean = g.reshape(g.mean(of: h, axes: [1, 2], name: nil), shape: flat, name: nil)
        let last = SpeechNet.convolutions.reduce(SpeechNet.steps) { ($0 - $1.kernel) / $1.stride + 1 }
        let pool = MPSGraphPooling2DOpDescriptor(kernelWidth: last, kernelHeight: 1, strideInX: 1, strideInY: 1, paddingStyle: .explicit, dataLayout: .NHWC)!
        let peak = g.reshape(g.maxPooling2D(withSourceTensor: h, descriptor: pool, name: nil), shape: flat, name: nil)
        h = g.concatTensors([mean, peak], dimension: 1, name: nil)
        let w1 = variable([2 * channels, SpeechNet.hidden], inputs: 2 * channels), b1 = variable([1, SpeechNet.hidden], inputs: 0)
        h = g.reLU(with: g.addition(g.matrixMultiplication(primary: h, secondary: w1, name: nil), b1, name: nil), name: nil)
        let w2 = variable([SpeechNet.hidden, 3], inputs: 4 * SpeechNet.hidden), b2 = variable([1, 3], inputs: 0)
        let z = g.addition(g.matrixMultiplication(primary: h, secondary: w2, name: nil), b2, name: nil)
        // Kreuzentropie mit weichen Zielwerten: log(1 + e^z) − z·y.
        let one = g.constant(1, dataType: .float32)
        let soft = g.logarithm(with: g.addition(one, g.exponent(with: z, name: nil), name: nil), name: nil)
        let each = g.subtraction(soft, g.multiplication(z, y, name: nil), name: nil)
        loss = g.mean(of: each, axes: [0, 1], name: nil)
        self.variables = variables; self.shapes = shapes

        let gradients = g.gradients(of: loss, with: values, name: nil)
        func power(_ beta: Double) -> MPSGraphTensor {
            let p = g.variable(with: withUnsafeBytes(of: Float(1)) { Data($0) }, shape: [1], dataType: .float32, name: nil)
            let next = g.multiplication(p, g.constant(beta, dataType: .float32), name: nil)
            updates.append(g.assign(p, tensor: next, name: nil))
            return g.subtraction(one, next, name: nil)
        }
        let (fix1, fix2) = (power(0.9), power(0.999))
        for (i, v) in variables.enumerated() {
            let zero = Data(count: 4 * shapes[i].reduce(1) { $0 * $1.intValue })
            let m = g.variable(with: zero, shape: shapes[i], dataType: .float32, name: nil)
            let s = g.variable(with: zero, shape: shapes[i], dataType: .float32, name: nil)
            func mix(_ a: MPSGraphTensor, _ b: MPSGraphTensor, _ beta: Double) -> MPSGraphTensor {
                g.addition(g.multiplication(a, g.constant(beta, dataType: .float32), name: nil),
                           g.multiplication(b, g.constant(1 - beta, dataType: .float32), name: nil), name: nil)
            }
            let grad = gradients[values[i]]!
            let m2 = mix(m, grad, 0.9), s2 = mix(s, g.square(with: grad, name: nil), 0.999)
            let change = g.division(g.division(m2, fix1, name: nil),
                                    g.addition(g.squareRoot(with: g.division(s2, fix2, name: nil), name: nil), g.constant(1e-7, dataType: .float32), name: nil), name: nil)
            let decayed = g.multiplication(v, g.constant(shapes[i].count > 1 && i % 2 == 0 ? 1e-4 : 0, dataType: .float32), name: nil)
            let next = g.subtraction(v, g.multiplication(rate, g.addition(change, decayed, name: nil), name: nil), name: nil)
            updates += [g.assign(m, tensor: m2, name: nil), g.assign(s, tensor: s2, name: nil), g.assign(v, tensor: next, name: nil)]
        }
    }

    private func tensor(_ values: [Float], _ shape: [Int]) -> MPSGraphTensorData {
        MPSGraphTensorData(device: MPSGraphDevice(mtlDevice: device), data: values.withUnsafeBytes { Data($0) },
                           shape: shape.map { NSNumber(value: $0) }, dataType: .float32)
    }

    func step(_ batchX: [Float], _ batchY: [Float], rate r: Float) -> Float {
        // Ohne eigenen Pool sammeln sich die Zwischenergebnisse aller Schritte an, viele Gigabyte.
        autoreleasepool {
            let n = batchY.count / 3
            let result = graph.run(with: queue, feeds: [x: tensor(batchX, [n, 1, SpeechNet.steps, SpeechNet.bands]),
                                                        y: tensor(batchY, [n, 3]), rate: tensor([r], [1])],
                                   targetTensors: [loss], targetOperations: updates)
            var value: Float = 0
            result[loss]!.mpsndarray().readBytes(&value, strideBytes: nil)
            return value
        }
    }

    func weights() -> [[Float]] {
        let reads = variables.map { graph.read($0, name: nil) }
        let out = graph.run(with: queue, feeds: [:], targetTensors: reads, targetOperations: nil)
        return zip(reads, shapes).map { read, shape in
            var values = [Float](repeating: 0, count: shape.reduce(1) { $0 * $1.intValue })
            out[read]!.mpsndarray().readBytes(&values, strideBytes: nil)
            return values
        }
    }
}

/// Ein Byte je Gewicht, siehe `SpeechNet.init(packed:)`.
func pack(_ weights: [[Float]]) -> Data {
    var data = Data()
    for layer in weights {
        let scale = max(layer.map(abs).max() ?? 0, 1e-9) / 127
        withUnsafeBytes(of: scale.bitPattern.littleEndian) { data.append(contentsOf: $0) }
        data.append(contentsOf: layer.map { UInt8(bitPattern: Int8(($0 / scale).rounded())) })
    }
    return data
}
