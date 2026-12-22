import Foundation
import Metal
import simd

struct WaterU { var c = F4.zero, rim = F4.zero, s0 = F4.zero, s1 = F4.zero }
struct DropU { var a: F4, v: F4 }

/// The basin: drops falling from the spout, rings spreading over the surface, and whatever the birds stir up.
final class WaterSystem {
    let c: F2, level: Float, R: Float, rim: Float, s0: F3, s1: F3, sr: Float
    private struct Drop { var p: F3, v: F3, r: Float, splash: Bool }
    private struct Source { var p: F2, age: Float, push: Float, r: Float, f: Float }
    private var drops: [Drop] = [], src: [Source] = [], grow: Float = 0, period: Float = 1.2, g = RNG(77)
    static let grid = 256, rate = 300.0
    var pending = 0.0  // simulated time not yet applied to the ripple grid

    init?(_ e: [String: [Float]]) {
        guard let w = e["water"], w.count >= 5, let s = e["spout"], s.count >= 7 else { return nil }
        c = F2(w[0], w[2])
        level = w[1]
        R = w[3]
        rim = w[4]
        s0 = F3(s[0], s[1], s[2])
        s1 = F3(s[3], s[4], s[5])
        sr = s[6]
    }
    /// Metres per texel of the ripple grid.
    var cell: Float { 2 * (R + 0.006) / Float(Self.grid) }
    func inside(_ p: F2, margin m: Float = 0) -> Bool { (p - c).len < R - m }
    func disturb(_ p: F2, _ strength: Float, radius: Float = 0.0045, freq: Float = 10) {
        if inside(p, margin: 0.002) {
            src.append(Source(p: p, age: 0, push: strength, r: radius, f: freq))
            if src.count > 8 { src.removeFirst() }
        }
    }

    func step(_ dt: Float) {
        pending = min(pending + Double(dt), 0.05)
        grow += dt / period
        if grow > 1 {
            grow = 0
            period = g.r(0.75, 1.9)
            drops.append(Drop(p: s0 - F3(0, 0.0035, 0), v: F3(0, -0.12, 0), r: 0.0021, splash: false))
        }
        for i in drops.indices {
            drops[i].v.y -= 9.81 * dt
            drops[i].p += drops[i].v * dt
        }
        for d in drops where d.p.y <= level {
            let q = F2(d.p.x, d.p.z)
            if d.splash {
                disturb(q, 0.000020, radius: 0.0030, freq: 14)
            } else {
                disturb(q, 0.000250)
                for _ in 0..<(2 + g.i(3)) {
                    let a = g.f() * TAU, s = g.r(0.06, 0.20)
                    drops.append(
                        Drop(
                            p: F3(q.x, level + 0.001, q.y), v: F3(cos(a) * s, g.r(0.35, 0.72), sin(a) * s),
                            r: g.r(0.0005, 0.0010), splash: true))
                }
            }
        }
        drops.removeAll { $0.p.y <= level || $0.p.y < level - 0.2 }
        for i in src.indices { src[i].age += dt }
        src.removeAll { $0.age > 0.5 }
    }
    /// A few droplets thrown up by a bill.
    func spray(_ p: F3, _ n: Int) {
        for _ in 0..<n {
            let a = g.f() * TAU, s = g.r(0.05, 0.25)
            drops.append(Drop(p: p, v: F3(cos(a) * s, g.r(0.10, 0.55), sin(a) * s), r: g.r(0.0005, 0.0011), splash: true))
        }
    }

    var dropsGPU: [DropU] {
        var o = drops.map { DropU(a: F4($0.p, $0.r), v: F4($0.v, $0.splash ? 2 : 0)) }
        if grow > 0.25 {
            let k = sstep(0.25, 1, grow)
            o.append(DropU(a: F4(s0 - F3(0, 0.0005 + 0.0026 * k, 0), 0.0011 + 0.0011 * k), v: F4(0, 0, 0, 1)))
        }
        return o
    }
    func uniforms(birds: [Bird]) -> WaterU {
        var bits = 0
        for (i, b) in birds.enumerated() { bits |= b.variety.rawValue << (2 * i) }
        return WaterU(c: F4(c.x, level, c.y, R), rim: F4(rim, sr, Float(birds.count), Float(bits)), s0: F4(s0, 0), s1: F4(s1, 0))
    }
    /// Forces for one ripple step `ago` seconds before now.
    func forces(ago: Float) -> [F4] {
        src.compactMap { s in
            let t = s.age - ago
            if t < 0 || t > 0.42 { return nil }
            let k = cell, q = (s.p - c) / k
            return F4(q.x, q.y, s.push * cos(TAU * s.f * t) * exp(-t * 9), k * k / (s.r * s.r))
        }
    }
}

/// GPU side of the ripples; one per display.
final class Ripples {
    private var a: MTLTexture, b: MTLTexture
    let slope: MTLTexture
    private let pStep: MTLComputePipelineState, pSlope: MTLComputePipelineState
    private var clear = true
    init(dev: MTLDevice, lib: MTLLibrary) throws {
        let n = WaterSystem.grid
        func t(_ f: MTLPixelFormat) -> MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: n, height: n, mipmapped: false)
            d.usage = [.shaderRead, .shaderWrite]
            d.storageMode = .shared
            return dev.makeTexture(descriptor: d)!
        }
        a = t(.rg32Float)
        b = t(.rg32Float)
        slope = t(.rgba16Float)
        pStep = try dev.makeComputePipelineState(function: lib.makeFunction(name: "waveKS")!)
        pSlope = try dev.makeComputePipelineState(function: lib.makeFunction(name: "waveNormalKS")!)
        let z = [Float](repeating: 0, count: n * n * 2)
        for x in [a, b] { x.replace(region: MTLRegionMake2D(0, 0, n, n), mipmapLevel: 0, withBytes: z, bytesPerRow: n * 8) }
    }
    func encode(_ e: MTLComputeCommandEncoder, _ w: WaterSystem) {
        let h = 1 / WaterSystem.rate, steps = min(Int(w.pending / h), 15)
        w.pending -= Double(steps) * h
        let n = WaterSystem.grid, sz = MTLSize(width: n, height: n, depth: 1), tg = MTLSize(width: 16, height: 16, depth: 1),
            speed: Float = 0.225, k = speed * Float(h) / w.cell
        struct P {
            var s: (F4, F4, F4, F4, F4, F4, F4, F4) = (.zero, .zero, .zero, .zero, .zero, .zero, .zero, .zero), k = F4.zero
        }
        e.setComputePipelineState(pStep)
        for i in 0..<steps {
            var p = P()
            let f = w.forces(ago: Float(Double(steps - 1 - i) * h + w.pending))
            withUnsafeMutableBytes(of: &p.s) { r in
                let q = r.bindMemory(to: F4.self)
                for (j, v) in f.prefix(8).enumerated() { q[j] = v }
            }
            p.k = F4(k * k, exp(-Float(h) * 1.5), Float(min(f.count, 8)), w.R / w.cell)
            e.setBytes(&p, length: MemoryLayout<P>.stride, index: 0)
            e.setTexture(a, index: 0)
            e.setTexture(b, index: 1)
            e.dispatchThreads(sz, threadsPerThreadgroup: tg)
            swap(&a, &b)
        }
        e.setComputePipelineState(pSlope)
        var q = F4(0.5 / w.cell, w.R / w.cell, 0, 0)
        e.setBytes(&q, length: 16, index: 0)
        e.setTexture(a, index: 0)
        e.setTexture(slope, index: 1)
        e.dispatchThreads(sz, threadsPerThreadgroup: tg)
    }
}
