import Foundation
import simd

/// Walkable ground reconstructed from the baked height map.
final class Terrain {
    let nx: Int, nz: Int, step: Float, lo: F2
    private var foot: [Float], raw: [Float], mat: [UInt8]
    private(set) var walk: [Bool]
    /// Cells where a bird can be seen completely.
    private(set) var seen: [Bool]

    init(_ f: PlateFile, visible: (F3) -> Bool) {
        let (b, d) = f.blob("height")!, NX = b.w, NZ = b.h, n = NX * NZ, st = f.meta.heightStep,
            L = F2(f.meta.heightLo[0], f.meta.heightLo[1])
        var rw = [Float](repeating: 0, count: n), mt = [UInt8](repeating: 255, count: n)
        d.withUnsafeBytes { p in
            let q = p.bindMemory(to: Float.self)
            for k in 0..<n {
                rw[k] = q[k * 2]
                mt[k] = UInt8(clampf(q[k * 2 + 1], 0, 255))
            }
        }
        // feet sink slightly into moss, rest on stone
        func soft(_ m: UInt8) -> Bool { m == 1 || m == 0 || m == 17 || m == 21 || m == 8 || m == 11 || m == 20 }
        var ft = rw
        let R = 3
        for z in 0..<NZ {
            for x in 0..<NX {
                let k = z * NX + x
                if !soft(mt[k]) { continue }
                var s: Float = 0, c: Float = 0, m: Float = 1e9
                for j in max(z - R, 0)...min(z + R, NZ - 1) {
                    for i in max(x - R, 0)...min(x + R, NX - 1) {
                        let v = rw[j * NX + i]
                        if v < -0.5 { continue }
                        s += v
                        c += 1
                        m = min(m, v)
                    }
                }
                ft[k] = c > 0 ? mix(s / c, m, 0.05) : -1
            }
        }
        var wk = [Bool](repeating: false, count: n), sn = wk
        let W = 6, floor = f.meta.extra["floor"]?.first ?? -0.5  // lower ground is out of reach
        for z in W..<NZ - W {
            for x in W..<NX - W {
                var a: Float = 1e9, b: Float = -1e9, ok = true
                for dz in stride(from: -W, through: W, by: 2) {
                    for dx in stride(from: -W, through: W, by: 2) {
                        let k = (z + dz) * NX + x + dx, m = mt[k]
                        if rw[k] < floor || m == 3 || m == 4 || m == 16 || m == 9 { ok = false }
                        if m == 8 && abs(dx) < 5 && abs(dz) < 5 { ok = false }
                        a = min(a, ft[k])
                        b = max(b, ft[k])
                    }
                }
                wk[z * NX + x] = ok && b - a < (mt[z * NX + x] == 11 ? 0.022 : 0.017)
            }
        }
        for z in stride(from: 0, to: NZ, by: 4) {
            for x in stride(from: 0, to: NX, by: 4) {
                let v = visible(F3(L.x + Float(x) * st, ft[z * NX + x], L.y + Float(z) * st))
                for j in z..<min(z + 4, NZ) { for i in x..<min(x + 4, NX) { sn[j * NX + i] = v } }
            }
        }
        nx = NX
        nz = NZ
        step = st
        lo = L
        raw = rw
        mat = mt
        foot = ft
        walk = wk
        seen = sn
    }
    private func cell(_ p: F2) -> (Int, Int, F2)? {
        let q = (p - lo) / step - F2(0.5, 0.5), i = Int(q.x.rounded(.down)), j = Int(q.y.rounded(.down))
        return i < 0 || j < 0 || i >= nx - 1 || j >= nz - 1 ? nil : (i, j, q - F2(Float(i), Float(j)))
    }
    func height(_ p: F2) -> Float {
        guard let (i, j, f) = cell(p) else { return 0 }
        let k = j * nx + i
        return mix(mix(foot[k], foot[k + 1], f.x), mix(foot[k + nx], foot[k + nx + 1], f.x), f.y)
    }
    /// Height of the visible surface, used by the bill.
    func surface(_ p: F2) -> Float {
        guard let (i, j, _) = cell(p) else { return 0 }
        return mix(raw[j * nx + i], foot[j * nx + i], 0.5)
    }
    func canStand(_ p: F2) -> Bool {
        guard let (i, j, _) = cell(p) else { return false }
        return walk[j * nx + i]
    }
    func inView(_ p: F2) -> Bool {
        guard let (i, j, _) = cell(p) else { return false }
        return seen[j * nx + i]
    }
    func material(_ p: F2) -> UInt8 {
        guard let (i, j, _) = cell(p) else { return 255 }
        return mat[j * nx + i]
    }
    func randomSpot(_ g: inout RNG, near: F2? = nil, radius: Float = 0.3, tries: Int = 60) -> F2? {
        for _ in 0..<tries {
            let p = near.map { $0 + g.disk() * radius } ?? F2(lo.x + g.f() * Float(nx) * step, lo.y + g.f() * Float(nz) * step)
            if canStand(p) && inView(p) { return p }
        }
        return nil
    }
}
