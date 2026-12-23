import Foundation
import Metal
import simd

struct WaterU { var c = F4.zero, rim = F4.zero, s0 = F4.zero, s1 = F4.zero }
struct DropU { var a: F4, v: F4 }

/// The basin: drops falling from the spout, rings spreading over the surface, and whatever the birds stir up when they drink or bathe.
final class WaterSystem {
    let c: F2, level: Float, R: Float, rim: Float, s0: F3, s1: F3, sr: Float
    private struct Drop { var p: F3, v: F3, r: Float, splash: Bool }
    private struct Source { var p: F2, age: Float, push: Float, r: Float, f: Float }
    private var drops: [Drop] = [], src: [Source] = [], grow: Float = 0, period: Float = 1.2, g = RNG(77)
    static let grid = 256, rate = 300.0, maxSources = 16, maxDrops = 480
    /// How deep a bathing bird stands in the water, in metres. The bowl is deeper, but nobody can see its feet.
    static let wade: Float = 0.026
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
            if src.count > Self.maxSources { src.removeFirst() }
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
        for d in drops where d.p.y <= level && inside(F2(d.p.x, d.p.z)) {
            let q = F2(d.p.x, d.p.z)
            if d.splash {
                // in a shower of droplets only some leave a ring, so that they do not push out the waves of the bird
                if src.count < Self.maxSources / 2 { disturb(q, 0.000020, radius: 0.0030, freq: 14) }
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
        drops.removeAll { $0.p.y <= level && inside(F2($0.p.x, $0.p.z)) || $0.p.y < level - 0.2 }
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
    /// Droplets flung from somewhere within `size` of `p`, on average with velocity `v`. Most are fine, a few are large.
    func fling(_ p: F3, _ n: Int, _ v: F3, loose: Float, size: Float = 0.008) {
        for _ in 0..<min(n, Self.maxDrops - drops.count) {
            let k = g.f()
            drops.append(
                Drop(
                    p: p + g.dir() * (size * g.f()), v: v * g.r(0.55, 1.25) + g.dir() * (loose * g.f()),
                    r: 0.00026 + 0.0011 * k * k * k * k, splash: true))
        }
    }
    /// A bird jumps into the water or out of it.
    func plunge(_ p: F2, _ k: Float) {
        if !inside(p) { return }
        disturb(p, -0.00030 * k, radius: 0.016, freq: 4)
        for i in 0..<5 {
            let a = (Float(i) + g.f()) / 5 * TAU, d = F2(cos(a), sin(a))
            disturb(p + d * 0.024, 0.00016 * k, radius: 0.008, freq: 7)
            fling(
                F3(p.x + d.x * 0.022, level + 0.002, p.y + d.y * 0.022), Int(9 * k), F3(d.x * 0.35, 0.75 * k, d.y * 0.35),
                loose: 0.35)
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
        e.setComputePipelineState(pStep)
        for i in 0..<steps {
            // the forces, then the constants; same layout as WaveP
            var p = [F4](w.forces(ago: Float(Double(steps - 1 - i) * h + w.pending)).prefix(WaterSystem.maxSources))
            let c = F4(k * k, exp(-Float(h) * 1.5), Float(p.count), w.R / w.cell)
            p += [F4](repeating: .zero, count: WaterSystem.maxSources - p.count) + [c]
            e.setBytes(p, length: p.count * MemoryLayout<F4>.stride, index: 0)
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
