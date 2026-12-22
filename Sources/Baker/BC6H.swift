import Foundation
import simd

/// Minimal BC6H (unsigned) encoder using only the single-region 10-bit mode. Input: linear RGB floats.
enum BC6H {
    static let wt: [Float] = [0, 4, 9, 13, 17, 21, 26, 30, 34, 38, 43, 47, 51, 55, 60, 64].map { $0 / 64 }
    static func encode(_ px: [F4], _ w: Int, _ h: Int) -> Data {
        let bw = (w + 3) / 4, bh = (h + 3) / 4
        var out = [UInt64](repeating: 0, count: bw * bh * 2)
        out.withUnsafeMutableBufferPointer { op in
            let o = op.baseAddress!
            px.withUnsafeBufferPointer { ip in
                let src = ip.baseAddress!
                DispatchQueue.concurrentPerform(iterations: bh) { by in
                    var c = [F3](repeating: .zero, count: 16)
                    for bx in 0..<bw {
                        var mean = F3.zero
                        for k in 0..<16 {
                            let x = min(bx * 4 + k % 4, w - 1), y = min(by * 4 + k / 4, h - 1), p = src[y * w + x]
                            // half-float bit patterns behave like a log scale, which is also the format's interpolation space
                            func q(_ v: Float) -> Float { Float(Float16(min(max(v, 0), 60000)).bitPattern) * 64 / 31 }
                            c[k] = F3(q(p.x), q(p.y), q(p.z))
                            mean += c[k]
                        }
                        mean /= 16
                        // principal axis by power iteration
                        var cxx: Float = 0, cxy: Float = 0, cxz: Float = 0, cyy: Float = 0, cyz: Float = 0, czz: Float = 0
                        for v in c {
                            let d = (v - mean) / 1024
                            cxx += d.x * d.x
                            cxy += d.x * d.y
                            cxz += d.x * d.z
                            cyy += d.y * d.y
                            cyz += d.y * d.z
                            czz += d.z * d.z
                        }
                        var ax = F3(0.6, 0.6, 0.5)
                        for _ in 0..<6 {
                            let n = F3(
                                cxx * ax.x + cxy * ax.y + cxz * ax.z, cxy * ax.x + cyy * ax.y + cyz * ax.z,
                                cxz * ax.x + cyz * ax.y + czz * ax.z)
                            let l = n.len
                            if l < 1e-9 { break }
                            ax = n / l
                        }
                        var lo: Float = 1e9, hi: Float = -1e9
                        for v in c {
                            let t = dot(v - mean, ax)
                            lo = min(lo, t)
                            hi = max(hi, t)
                        }
                        var e0 = mean + ax * lo, e1 = mean + ax * hi
                        func quant(_ e: F3) -> SIMD3<Int32> {
                            SIMD3<Int32>(
                                Int32(clampf((e.x / 64).rounded(.down), 0, 1023)),
                                Int32(clampf((e.y / 64).rounded(.down), 0, 1023)),
                                Int32(clampf((e.z / 64).rounded(.down), 0, 1023)))
                        }
                        func unq(_ q: SIMD3<Int32>) -> F3 {
                            func f(_ v: Int32) -> Float { v == 0 ? 0 : (v == 1023 ? 65535 : Float(((v << 16) + 0x8000) >> 10)) }
                            return F3(f(q.x), f(q.y), f(q.z))
                        }
                        var idx = [Int](repeating: 0, count: 16)
                        func assign(_ a: F3, _ b: F3) {
                            let d = b - a, l = dot(d, d)
                            for k in 0..<16 {
                                let t = l < 1 ? 0 : clampf(dot(c[k] - a, d) / l, 0, 1)
                                var bi = Int(t * 15 + 0.5)
                                var be = abs(wt[bi] - t)
                                for n in [bi - 1, bi + 1] where n >= 0 && n < 16 {
                                    let e = abs(wt[n] - t)
                                    if e < be {
                                        be = e
                                        bi = n
                                    }
                                }
                                idx[k] = bi
                            }
                        }
                        assign(e0, e1)
                        // one least-squares refinement of the end points
                        var a2: Float = 0, b2: Float = 0, ab: Float = 0, pa = F3.zero, pb = F3.zero
                        for k in 0..<16 {
                            let t = wt[idx[k]], s = 1 - t
                            a2 += s * s
                            b2 += t * t
                            ab += s * t
                            pa += c[k] * s
                            pb += c[k] * t
                        }
                        let det = a2 * b2 - ab * ab
                        if det > 1e-3 {
                            e0 = (pa * b2 - pb * ab) / det
                            e1 = (pb * a2 - pa * ab) / det
                        }
                        var q0 = quant(e0), q1 = quant(e1)
                        assign(unq(q0), unq(q1))
                        if idx[0] > 7 {
                            swap(&q0, &q1)
                            for k in 0..<16 { idx[k] = 15 - idx[k] }
                        }
                        var l0: UInt64 = 3, l1: UInt64 = 0
                        var pos = 5
                        func put(_ v: UInt64, _ n: Int) {
                            if pos < 64 {
                                l0 |= v << UInt64(pos)
                                if pos + n > 64 { l1 |= v >> UInt64(64 - pos) }
                            } else {
                                l1 |= v << UInt64(pos - 64)
                            }
                            pos += n
                        }
                        for v in [q0.x, q0.y, q0.z, q1.x, q1.y, q1.z] { put(UInt64(v), 10) }
                        put(UInt64(idx[0]), 3)
                        for k in 1..<16 { put(UInt64(idx[k]), 4) }
                        o[(by * bw + bx) * 2] = l0
                        o[(by * bw + bx) * 2 + 1] = l1
                    }
                }
            }
        }
        return out.withUnsafeBytes { Data($0) }
    }
}
