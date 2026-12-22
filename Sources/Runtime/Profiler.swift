import Foundation
import Metal

/// Per-pass GPU timing through counter sampling; only used by the benchmark tool.
final class Profiler {
    private let buf: MTLCounterSampleBuffer
    private var names: [String] = []
    private(set) var sum: [String: (Double, Double, Int)] = [:], order: [String] = []
    init?(_ dev: MTLDevice) {
        guard dev.supportsCounterSampling(.atStageBoundary),
            let set = dev.counterSets?.first(where: { $0.name == MTLCommonCounterSet.timestamp.rawValue })
        else { return nil }
        let d = MTLCounterSampleBufferDescriptor()
        d.counterSet = set
        d.storageMode = .shared
        d.sampleCount = 128
        guard let b = try? dev.makeCounterSampleBuffer(descriptor: d) else { return nil }
        buf = b
    }
    func begin() { names = [] }
    func attach(_ d: MTLRenderPassDescriptor, _ n: String) {
        if names.count >= 31 { return }
        let i = names.count * 4, a = d.sampleBufferAttachments[0]!
        a.sampleBuffer = buf
        a.startOfVertexSampleIndex = i
        a.endOfVertexSampleIndex = i + 1
        a.startOfFragmentSampleIndex = i + 2
        a.endOfFragmentSampleIndex = i + 3
        names.append(n)
    }
    func attach(_ d: MTLComputePassDescriptor, _ n: String) {
        if names.count >= 31 { return }
        let i = names.count * 4, a = d.sampleBufferAttachments[0]!
        a.sampleBuffer = buf
        a.startOfEncoderSampleIndex = i + 2
        a.endOfEncoderSampleIndex = i + 3
        names.append(n)
    }
    func collect() {
        guard let data = try? buf.resolveCounterRange(0..<names.count * 4) else { return }
        data.withUnsafeBytes { p in
            let t = p.bindMemory(to: MTLCounterResultTimestamp.self)
            func ms(_ a: Int, _ b: Int) -> Double {
                let x = t[a].timestamp, y = t[b].timestamp
                return x == 0 || y == 0 || x == UInt64.max || y == UInt64.max || y < x ? 0 : Double(y - x) / 1e6
            }
            for (k, n) in names.enumerated() {
                let v = ms(k * 4, k * 4 + 1), f = ms(k * 4 + 2, k * 4 + 3), o = sum[n] ?? (0, 0, 0)
                if o.2 == 0 { order.append(n) }
                sum[n] = (o.0 + v, o.1 + f, o.2 + 1)
            }
        }
    }
}
