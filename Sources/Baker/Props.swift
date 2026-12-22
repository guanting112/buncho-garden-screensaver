import Foundation
import simd

/// Procedural models for the garden. Units are metres, +Y is up.
enum Props {
    // MARK: basic shapes
    /// Tube along a polyline with per-point radius; uv = (around 0...1, distance along in metres).
    static func tube(
        _ pts: [F3], _ rad: [Float], sides: Int, into m: MeshData, caps: Bool = true, uvScale: Float = 1, uvY: Float? = nil
    ) {
        guard pts.count > 1 else { return }
        var t = (pts[1] - pts[0]).norm, nrm = t.anyPerp, dist: Float = 0
        var prev: UInt32 = 0
        let firstRing = UInt32(m.v.count)
        for k in 0..<pts.count {
            let tn = k == 0 ? t : (k == pts.count - 1 ? (pts[k] - pts[k - 1]).norm : (pts[k + 1] - pts[k - 1]).norm)
            nrm = (nrm - tn * dot(nrm, tn)).norm
            t = tn
            let bi = cross(t, nrm)
            if k > 0 { dist += (pts[k] - pts[k - 1]).len }
            let base = UInt32(m.v.count)
            for s in 0...sides {
                let a = Float(s) / Float(sides) * TAU, n = nrm * cos(a) + bi * sin(a)
                m.add(pts[k] + n * rad[k], n, F2(Float(s) / Float(sides), uvY ?? dist * uvScale))
            }
            if k > 0 { for s in 0..<UInt32(sides) { m.quad(prev + s, prev + s + 1, base + s + 1, base + s) } }
            prev = base
        }
        if caps {
            for (ring, sg, e) in [(firstRing, Float(-1), 0), (prev, Float(1), pts.count - 1)] {
                let tn = (e == 0 ? (pts[1] - pts[0]) : (pts[e] - pts[e - 1])).norm * sg
                let c = m.add(pts[e], tn, F2(0.5, uvY ?? 0))
                for s in 0..<UInt32(sides) {
                    let a = m.v[Int(ring + s)], b = m.v[Int(ring + s + 1)]
                    let i0 = m.add(a.p, tn, a.uv), i1 = m.add(b.p, tn, b.uv)
                    m.tri(c, i0, i1)
                }
            }
        }
    }
    /// Axis aligned box with slightly bevelled edges.
    static func box(_ size: F3, bevel b: Float = 0.002, into m: MeshData = MeshData(), at c: F3 = .zero, rot: Quat = .id)
        -> MeshData
    {
        let h = size * 0.5
        for ax in 0..<3 {
            for sg in [Float(-1), 1] {
                var n = F3.zero
                n[ax] = sg
                let u = (ax + 1) % 3, v = (ax + 2) % 3
                func corner(_ su: Float, _ sv: Float, _ inset: Bool) -> F3 {
                    var p = F3.zero
                    p[ax] = sg * h[ax]
                    p[u] = su * (h[u] - b)
                    p[v] = sv * (h[v] - b)
                    return p
                }
                let q = [corner(-1, -1, true), corner(1, -1, true), corner(1, 1, true), corner(-1, 1, true)]
                let id = q.map { m.add(c + rot.act($0), rot.act(n), F2($0[u], $0[v])) }
                m.quad(id[0], id[1], id[2], id[3])
                // bevel strips shared with the neighbouring faces
                for (axis2, s2) in [(u, Float(1)), (u, Float(-1))] {
                    let w = v
                    var a0 = F3.zero, a1 = F3.zero, b0 = F3.zero, b1 = F3.zero
                    a0[ax] = sg * h[ax]
                    a0[axis2] = s2 * (h[axis2] - b)
                    a0[w] = -(h[w] - b)
                    a1 = a0
                    a1[w] = h[w] - b
                    b0[ax] = sg * (h[ax] - b)
                    b0[axis2] = s2 * h[axis2]
                    b0[w] = -(h[w] - b)
                    b1 = b0
                    b1[w] = h[w] - b
                    var bn = F3.zero
                    bn[ax] = sg
                    bn[axis2] = s2
                    bn = bn.norm
                    let ids = [a0, a1, b1, b0].map { m.add(c + rot.act($0), rot.act(bn), .zero) }
                    m.quad(ids[0], ids[1], ids[2], ids[3])
                }
            }
        }
        return m
    }
    /// Direction grid on a cube-sphere.
    static func cubeSphere(_ n: Int, _ f: (F3) -> F3) -> MeshData {
        let m = MeshData()
        let faces: [(F3, F3, F3)] = [
            (F3(1, 0, 0), F3(0, 1, 0), F3(0, 0, 1)), (F3(-1, 0, 0), F3(0, 0, 1), F3(0, 1, 0)),
            (F3(0, 1, 0), F3(0, 0, 1), F3(1, 0, 0)), (F3(0, -1, 0), F3(1, 0, 0), F3(0, 0, 1)),
            (F3(0, 0, 1), F3(1, 0, 0), F3(0, 1, 0)), (F3(0, 0, -1), F3(0, 1, 0), F3(1, 0, 0)),
        ]
        var lookup: [SIMD3<Int32>: UInt32] = [:]
        for (nz, ux, vy) in faces {
            var grid = [UInt32]()
            for y in 0...n {
                for x in 0...n {
                    let a = tan((Float(x) / Float(n) - 0.5) * PI / 2), b = tan((Float(y) / Float(n) - 0.5) * PI / 2)
                    let d = (nz + ux * a + vy * b).norm,
                        key = SIMD3<Int32>(
                            Int32((d.x * 1e5).rounded()), Int32((d.y * 1e5).rounded()), Int32((d.z * 1e5).rounded()))
                    if let k = lookup[key] {
                        grid.append(k)
                    } else {
                        let id = m.add(f(d), d, .zero)
                        lookup[key] = id
                        grid.append(id)
                    }
                }
            }
            for y in 0..<n {
                for x in 0..<n {
                    let a = UInt32(y * (n + 1) + x)
                    m.quad(grid[Int(a)], grid[Int(a) + 1], grid[Int(a) + n + 2], grid[Int(a) + n + 1])
                }
            }
        }
        m.recomputeNormals()
        return m
    }

    // MARK: stones
    /// Flat-topped stepping stone; origin at the centre of its top surface.
    static func steppingStone(size: F3, seed: Float, rings: Int = 260, segs: Int = 560) -> MeshData {
        let m = MeshData(), pw: Float = 0.24
        for r in 0...rings {
            // spend most rings on the top surface and the shoulder
            let s = Float(r) / Float(rings), ang = (s < 0.72 ? s / 0.72 * 0.5 : 0.5 + (s - 0.72) / 0.28 * 0.5) * PI
            for k in 0..<segs {
                let th = Float(k) / Float(segs) * TAU, dir = F3(cos(th), 0, sin(th))
                let out =
                    1 + 0.16 * pnoise(dir * 1.1 + F3(seed, 0, 0)) + 0.07 * pnoise(dir * 2.7 + F3(seed, 5, 0)) + 0.025
                    * pnoise(dir * 7 + F3(seed, 9, 0))
                var rho = pow(sin(ang), pw * 1.25), y = cos(ang) >= 0 ? pow(cos(ang), pw) : -pow(-cos(ang), pw)
                if s < 0.6 { rho = min(rho, 1) }
                y = (y - 1) * 0.5
                var p = F3(cos(th) * rho * out * size.x, y * size.y, sin(th) * rho * out * size.z)
                let q = p + F3(seed * 3.3, 0, seed)
                let n = F3(cos(th) * rho * 0.6, cos(ang) + 0.2, sin(th) * rho * 0.6).norm
                let amp: Float = 0.0045 + 0.010 * sstep(0.55, 1, rho)
                p += n * (fbm(q * 9, 5) * amp * 1.1 + fbm(q * 42, 4) * 0.0030 + pnoise(q * 210) * 0.0004)
                p.y -= 0.004 * sstep(0.25, 0.75, ridged(q * 3.1, 4))  // shallow worn cracks
                m.add(p, n, .zero)
            }
        }
        let sg = UInt32(segs)
        for r in 0..<UInt32(rings) {
            for k in 0..<sg {
                let a = r * sg + k, b = r * sg + (k + 1) % sg
                m.quad(a, b, b + sg, a + sg)
            }
        }
        m.recomputeNormals()
        return m
    }
    /// Natural garden rock made from cut planes with eroded edges.
    static func rock(size: F3, seed: UInt64, n: Int, cuts: Int = 13, rough: Float = 1) -> MeshData {
        var g = RNG(seed)
        var pl: [(F3, Float)] = []
        for _ in 0..<cuts {
            let d = g.dir()
            pl.append((d, g.r(0.62, 0.96)))
        }
        let o = F3(Float(seed % 97), 3, 1)
        return cubeSphere(n) { d in
            var r: Float = 1.05
            for (pn, h) in pl {
                let c = dot(d, pn)
                if c > 0.05 { r = smin(r, h / c, 0.10) }
            }
            let q = d * r + o
            r *= 1 + rough * (0.16 * fbm(q * 1.7, 3) + 0.10 * (ridged(q * 3.2, 5) - 0.55) + 0.035 * fbm(q * 11, 5))
            return d * r * size
        }
    }
    static func pebble(seed: UInt64) -> MeshData { rock(size: F3(1, 0.72, 0.9), seed: seed, n: 4, cuts: 9, rough: 0.8) }

    // MARK: moss
    /// Upright star moss (Polytrichum-like). uv = (along leaf, height in sprig); stems have uv.y < 0.
    static func mossSprig(_ g: inout RNG, h: Float, leaf L: Float, count: Int) -> MeshData {
        let m = MeshData()
        let bend = F3(g.s(), 0, g.s()) * 0.22 * h
        func at(_ t: Float) -> F3 { F3(0, h * t, 0) + bend * t * t }
        tube([at(0), at(0.5), at(1)], [0.00032, 0.00028, 0.00018], sides: 3, into: m, caps: false, uvY: -0.5)
        for k in 0..<count {
            let t = (Float(k) + 0.5) / Float(count), az = Float(k) * 2.39996 + g.s() * 0.35
            let el = mix(rad(-12), rad(72), pow(t, 1.7)) + g.s() * 0.22, len = L * mix(0.75, 1.0, sin(t * PI)) * g.r(0.8, 1.12)
            let out = F3(cos(az), 0, sin(az)), side = F3(-sin(az), 0, cos(az)), w = len * 0.085 * g.r(0.85, 1.2)
            var p = at(0.12 + 0.88 * t), e = el
            let curl = mix(1.0, 0.25, t) * g.r(0.4, 1.3)
            var last: (UInt32, UInt32)? = nil
            let prof: [Float] = [0.75, 1.0, 0.72, 0.0], N = 3
            for s in 0...N {
                let x = Float(s) / Float(N), d = out * cos(e) + F3(0, 1, 0) * sin(e), n = (F3(0, 1, 0) * cos(e) - out * sin(e))
                if s == N {
                    let tip = m.add(p, n, F2(1, t))
                    m.tri(last!.0, last!.1, tip)
                } else {
                    let hw = w * prof[s], a = m.add(p - side * hw, (n - side * 0.35).norm, F2(x, t)),
                        b = m.add(p + side * hw, (n + side * 0.35).norm, F2(x, t))
                    if let l = last { m.quad(l.0, l.1, b, a) }
                    last = (a, b)
                }
                p += d * len / Float(N)
                e -= curl * 0.42
            }
        }
        return m
    }
    /// Creeping feather moss frond lying roughly in the xz plane along +x.
    static func mossFrond(_ g: inout RNG, len: Float) -> MeshData {
        let m = MeshData()
        let nb = 30
        var pts: [F3] = [], p = F3.zero, a: Float = 0, e: Float = g.r(0.1, 0.35)
        for _ in 0...nb {
            pts.append(p)
            a += g.s() * 0.10
            e = e * 0.93 + g.s() * 0.05
            p += F3(cos(a) * cos(e), sin(e), sin(a) * cos(e)) * len / Float(nb)
        }
        func scales(_ q: [F3], _ width: Float, _ tt: Float) {
            for k in 0..<(q.count - 1) {
                let d = (q[k + 1] - q[k]).norm, s0 = cross(F3(0, 1, 0), d).norm, up = cross(d, s0),
                    f = 1 - Float(k) / Float(q.count)
                for j in 0..<3 {
                    let ang = Float(j - 1) * 1.25 + g.s() * 0.3, s = s0 * sin(ang) + up * cos(ang),
                        w = width * (0.55 + 0.45 * f) * g.r(0.8, 1.2)
                    let tip = q[k] + d * w * 1.9 + s * w * 0.95, n = (s + up * 0.4).norm, l = cross(d, s) * w * 0.42
                    let x = m.add(q[k] - l, n, F2(0.2, tt)), y = m.add(q[k] + l, n, F2(0.2, tt)),
                        z = m.add(q[k] + (tip - q[k]) * 0.55 + l * 0.8, n, F2(0.7, tt)), w2 = m.add(tip, n, F2(1, tt)),
                        z2 = m.add(q[k] + (tip - q[k]) * 0.55 - l * 0.8, n, F2(0.7, tt))
                    m.quad(x, y, z, z2)
                    m.tri(z2, z, w2)
                }
            }
        }
        scales(pts, 0.00085, 0.9)
        for k in 2..<nb - 1 {
            let f = Float(k) / Float(nb), bl = len * 0.26 * pow(sin(PI * min(f * 0.92 + 0.12, 1)), 0.7) * g.r(0.7, 1.15),
                sg: Float = k % 2 == 0 ? 1 : -1
            let d0 = (pts[k + 1] - pts[k]).norm, s = cross(F3(0, 1, 0), d0).norm * sg
            var q = pts[k], bp = [q]
            var up: Float = g.r(-0.1, 0.35)
            let ns = max(3, Int(bl / 0.00075))
            let ba = g.r(0.85, 1.15)
            for j in 0..<ns {
                let d = (s * sin(ba) + d0 * (cos(ba) + 0.35 * Float(j) / Float(ns)) + F3(0, up, 0)).norm
                q += d * bl / Float(ns)
                up -= 0.05
                bp.append(q)
            }
            scales(bp, 0.00068, 0.55 + 0.45 * f)
        }
        return m
    }

    // MARK: leaves
    static let lobeAng: [Float] = [0, 0.70, -0.70, 1.40, -1.40, 2.10, -2.10]
    static let lobeLen: [Float] = [1.0, 0.94, 0.94, 0.74, 0.74, 0.40, 0.40]
    /// Japanese maple leaf of unit radius in the xz plane (main lobe toward +z), bent by `curl`.
    static func mapleLeaf(_ g: inout RNG, segs: Int, curl: Float, stem: Bool = true) -> MeshData {
        let m = MeshData()
        let c1 = g.r(0.4, 1.3) * curl, c2 = g.s() * curl * 0.8, tw = g.s() * curl * 0.5, sd = g.r(0, 50)
        let lobeDroop = (0..<7).map { _ in g.r(-0.3, 1.0) * curl }
        func bend(_ x: Float, _ z: Float, _ lobe: Int, _ off: Float) -> F3 {
            let r = sqrt(x * x + z * z)
            var y = -c1 * r * r * 0.42 + c2 * x * z * 0.5 + tw * x * r * 0.4 - lobeDroop[lobe] * pow(r, 3) * 0.30
            y += abs(off) * 0.55 * min(curl, 1.2) + pnoise(F3(x * 2.4 + sd, 0, z * 2.4)) * 0.07 * curl
            let k = 1 - 0.10 * min(curl, 1.5) * r
            return F3(x * k, y, z * k)
        }
        for li in 0..<7 {
            let a = lobeAng[li], L = lobeLen[li] * g.r(0.94, 1.05), ax = F2(sin(a), cos(a)), pr = F2(cos(a), -sin(a)),
                W: Float = 0.150 * L
            for sg in [Float(-1), 1] {
                var last: (UInt32, UInt32)? = nil
                for s in 0...segs {
                    let x = Float(s) / Float(segs), r = x * L
                    let f = pow(max(x, 0) / 0.46, 1.25) * pow((1 - x) / 0.54, 1.18) * 1.0
                    var w = W * max(min(f, 1.02), 0)
                    if segs > 8 { w *= 1 + 0.22 * (1 - fract01(x * 9)) * sstep(0.25, 0.5, x) }
                    let lim = r * tan(0.352)
                    w = min(w + 0.004 * (1 - x), max(lim, 0))
                    if li >= 5 && sg * a > 0 { w = min(W * f, r * 0.5) }
                    let c = ax * r, o = ax * r + pr * w * sg
                    let ia = m.add(bend(c.x, c.y, li, 0), F3(0, 1, 0), c), ib = m.add(bend(o.x, o.y, li, w), F3(0, 1, 0), o)
                    if let l = last { m.quad(l.0, l.1, ib, ia) }
                    last = (ia, ib)
                }
            }
        }
        m.recomputeNormals()
        if stem {
            var p = F3(0, 0, 0), d = F3(g.s() * 0.2, -0.1 - 0.4 * curl * g.f(), -1).norm, pts = [p]
            for _ in 0..<5 {
                p += d * 0.17
                d = (d + F3(g.s() * 0.12, g.s() * 0.15, 0)).norm
                pts.append(p)
            }
            let s = MeshData()
            tube(pts, [0.016, 0.013, 0.012, 0.012, 0.013, 0.018], sides: 4, into: s, caps: false)
            for k in 0..<s.v.count { s.v[k].uv = F2(0.001, 0.001) }
            m.append(s)
        }
        return m
    }
    @inline(__always) static func fract01(_ x: Float) -> Float { x - floor(x) }
    /// Simple folded elliptical leaf along +x, unit length. uv = (along, across).
    static func ovalLeaf(width: Float, fold: Float, droop: Float, segs: Int = 4) -> MeshData {
        let m = MeshData()
        var last: [UInt32]? = nil
        for s in 0...segs {
            let x = Float(s) / Float(segs), w = width * pow(sin(PI * pow(x, 0.8)), 0.8) * (s == 0 || s == segs ? 0.12 : 1),
                y = -droop * x * x
            let ids = [
                m.add(F3(x, y + fold * w, -w), F3(0, 1, fold).norm, F2(x, -0.5)), m.add(F3(x, y, 0), F3(0, 1, 0), F2(x, 0)),
                m.add(F3(x, y + fold * w, w), F3(0, 1, -fold).norm, F2(x, 0.5)),
            ]
            if let l = last {
                m.quad(l[0], l[1], ids[1], ids[0])
                m.quad(l[1], l[2], ids[2], ids[1])
            }
            last = ids
        }
        return m
    }
    /// Notched cherry petal along +x, unit length, uv relative to the base.
    static func cherryPetal(cup: Float, n: Int = 7, k: Int = 6) -> MeshData {
        let m = MeshData()
        for i in 0...n {
            for j in 0...k {
                let x = Float(i) / Float(n), v = Float(j) / Float(k) * 2 - 1,
                    w = 0.40 * pow(sin(PI * min(0.06 + x * 0.80, 1)), 0.75)
                let xx = x - 0.10 * sstep(0.7, 1, x) * (1 - min(abs(v) * 2.6, 1)) - 0.10 * x * v * v
                m.add(F3(xx, cup * (v * v * 0.16 + 0.22 * (x - 0.5) * (x - 0.5)), v * w), F3(0, 1, 0), F2(xx, v * w))
            }
        }
        let r = UInt32(k + 1)
        for i in 0..<UInt32(n) {
            for j in 0..<UInt32(k) {
                let a = i * r + j
                m.quad(a, a + 1, a + r + 1, a + r)
            }
        }
        m.recomputeNormals()
        return m
    }
    static func grassTuft(_ g: inout RNG, blades: Int, len: Float, width: Float) -> MeshData {
        let m = MeshData()
        for _ in 0..<blades {
            let az = g.f() * TAU, out = F3(cos(az), 0, sin(az)), side = F3(-sin(az), 0, cos(az)), L = len * g.r(0.55, 1.15),
                w = width * g.r(0.7, 1.2)
            var p = out * g.f() * len * 0.10, e = rad(g.r(62, 88)), last: (UInt32, UInt32)? = nil
            let dr = g.r(0.10, 0.30), N = 7
            for s in 0...N {
                let x = Float(s) / Float(N), hw = w * 0.5 * (1 - pow(x, 2.6)) + 0.00005, n = F3(0, 1, 0) * cos(e) - out * sin(e)
                let a = m.add(p - side * hw, (n - side * 0.4).norm, F2(x, 0)),
                    b = m.add(p + side * hw, (n + side * 0.4).norm, F2(x, 1))
                if let l = last { m.quad(l.0, l.1, b, a) }
                last = (a, b)
                p += (out * cos(e) + F3(0, sin(e), 0)) * L / Float(N)
                e -= dr * (0.4 + 1.2 * x)
            }
        }
        return m
    }
    static func fern(_ g: inout RNG, len: Float) -> MeshData {
        let m = MeshData(), N = 26
        var p = F3.zero, e = rad(g.r(48, 66)), pts: [F3] = [], dirs: [F3] = []
        let bend = g.r(0.045, 0.070), side = F3(0, 0, 1)
        for _ in 0...N {
            let d = F3(cos(e), sin(e), 0)
            pts.append(p)
            dirs.append(d)
            p += d * len / Float(N)
            e -= bend
        }
        tube(pts, (0...N).map { mix(0.0011, 0.0003, Float($0) / Float(N)) }, sides: 4, into: m, caps: false, uvY: 0.2)
        for k in 4..<N {
            for sg in [Float(-1), 1] {
                let f = Float(k) / Float(N), pl = len * 0.30 * pow(1 - f, 0.75) * sstep(0.05, 0.28, f) * g.r(0.9, 1.08) + 0.002,
                    d = dirs[k], up = cross(side, d).norm, np = max(3, Int(pl / 0.0045))
                for j in 0..<np {
                    let t = Float(j) / Float(np), q = pts[k] + (side * sg * 0.96 + d * 0.28) * pl * t - up * pl * 0.22 * t * t,
                        w = pl * 0.16 * (1 - t * 0.85) + 0.0006
                    for s2 in [Float(-1), 1] {
                        let o = d * s2, b0 = m.add(q, up, F2(t, 0)),
                            b1 = m.add(q + side * sg * pl / Float(np) * 0.9, up, F2(t, 0)),
                            tip = m.add(
                                q + o * w + side * sg * pl / Float(np) * 0.75 - up * w * 0.15, (up + o * 0.2).norm, F2(t, 1))
                        m.tri(b0, b1, tip)
                    }
                }
            }
        }
        return m
    }

    // MARK: lantern
    /// Hexagonal loft. Each profile entry is (radius, height, hexness 0...1, corner lift).
    static func hexLoft(
        _ prof: [(r: Float, y: Float, hex: Float, lift: Float)], noise nz: Float = 0.004, seed: Float = 0, sides: Int = 120
    ) -> MeshData {
        let m = MeshData()
        // Resample the profile so stone noise has vertices to act on.
        var p2: [(r: Float, y: Float, hex: Float, lift: Float)] = []
        for k in 0..<prof.count - 1 {
            let a = prof[k], b = prof[k + 1], L = sqrt((a.r - b.r) * (a.r - b.r) + (a.y - b.y) * (a.y - b.y)),
                n = max(1, Int(L / 0.010))
            for j in 0..<n {
                let t = Float(j) / Float(n)
                p2.append((mix(a.r, b.r, t), mix(a.y, b.y, t), mix(a.hex, b.hex, t), mix(a.lift, b.lift, t)))
            }
        }
        p2.append(prof.last!)
        for e in p2 {
            for s in 0..<sides {
                let th = Float(s) / Float(sides) * TAU, sec = fract01(th / (TAU / 6)) * (TAU / 6) - TAU / 12
                let hx = cos(TAU / 12) / cos(sec), corner = pow(abs(sec) / (TAU / 12), 5),
                    R = e.r * mix(0.955, hx, e.hex) * (1 - 0.018 * pow(corner, 3) * e.hex)
                var p = F3(cos(th) * R, e.y + e.lift * corner, sin(th) * R)
                let q = p + F3(seed, 0, 0), nn = F3(cos(th), 0.3, sin(th))
                p += nn * (fbm(q * 14, 5) * nz * 2 + fbm(q * 70, 3) * nz * 0.8)
                m.add(p, F3(0, 1, 0))
            }
        }
        let sg = UInt32(sides)
        for r in 0..<UInt32(p2.count - 1) {
            for k in 0..<sg {
                let a = r * sg + k, b = r * sg + (k + 1) % sg
                m.quad(a, b, b + sg, a + sg)
            }
        }
        m.recomputeNormals()
        return m
    }
    /// Snow-viewing lantern (yukimi-doro): wide hexagonal roof on curved legs, about 0.75 m tall.
    static func yukimiLantern() -> MeshData {
        let m = MeshData()
        // legs
        for k in 0..<3 {
            let a = Float(k) / 3 * TAU + 0.35, o = F3(cos(a), 0, sin(a))
            var pts: [F3] = [], rr: [Float] = []
            for j in 0...14 {
                let t = Float(j) / 14
                pts.append(o * mix(0.255, 0.130, pow(t, 0.55)) + F3(0, mix(-0.03, 0.215, t), 0))
                rr.append(mix(0.036, 0.052, t))
            }
            tube(pts, rr, sides: 18, into: m)
        }
        m.append(
            hexLoft(
                [
                    (0.02, 0.185, 1, 0), (0.150, 0.190, 1, 0), (0.205, 0.215, 1, 0), (0.212, 0.245, 1, 0), (0.200, 0.262, 1, 0),
                    (0.02, 0.266, 1, 0),
                ], seed: 2))
        // fire box: posts, rails and lattice openings
        let fy0: Float = 0.262, fy1: Float = 0.432, R: Float = 0.128
        for k in 0..<6 {
            let a0 = Float(k) / 6 * TAU, a1 = Float(k + 1) / 6 * TAU, p0 = F3(cos(a0), 0, sin(a0)) * R,
                p1 = F3(cos(a1), 0, sin(a1)) * R, mid = (p0 + p1) * 0.5, d = (p1 - p0).norm
            let q = Quat(basis: d, F3(0, 1, 0), cross(d, F3(0, 1, 0)))
            _ = box(F3(0.026, fy1 - fy0, 0.026), bevel: 0.004, into: m, at: p0 + F3(0, (fy0 + fy1) / 2, 0), rot: q)
            _ = box(F3((p1 - p0).len, 0.030, 0.020), bevel: 0.004, into: m, at: mid + F3(0, fy0 + 0.015, 0), rot: q)
            _ = box(F3((p1 - p0).len, 0.030, 0.020), bevel: 0.004, into: m, at: mid + F3(0, fy1 - 0.015, 0), rot: q)
            if k % 2 == 1 {
                _ = box(
                    F3((p1 - p0).len, fy1 - fy0, 0.014), bevel: 0.002, into: m, at: mid * 0.97 + F3(0, (fy0 + fy1) / 2, 0), rot: q
                )
            } else {
                _ = box(F3(0.010, fy1 - fy0, 0.012), bevel: 0.002, into: m, at: mid + F3(0, (fy0 + fy1) / 2, 0), rot: q)
                _ = box(F3((p1 - p0).len, 0.010, 0.012), bevel: 0.002, into: m, at: mid + F3(0, (fy0 + fy1) / 2, 0), rot: q)
            }
        }
        // roof with lifted corners, then the finial
        m.append(
            hexLoft(
                [
                    (0.02, 0.436, 1, 0), (0.18, 0.428, 1, 0), (0.335, 0.424, 1, 0.030), (0.362, 0.432, 1, 0.040),
                    (0.366, 0.450, 1, 0.044), (0.345, 0.468, 1, 0.036), (0.270, 0.505, 1, 0.014), (0.185, 0.548, 1, 0.004),
                    (0.110, 0.588, 1, 0), (0.070, 0.606, 0.8, 0), (0.02, 0.610, 0.4, 0),
                ], noise: 0.004, seed: 5))
        m.append(
            hexLoft(
                [
                    (0.055, 0.600, 0, 0), (0.060, 0.616, 0, 0), (0.040, 0.628, 0, 0), (0.044, 0.638, 0, 0), (0.060, 0.660, 0, 0),
                    (0.062, 0.680, 0, 0), (0.048, 0.704, 0, 0), (0.022, 0.722, 0, 0), (0.004, 0.738, 0, 0),
                ], noise: 0.0015, seed: 8, sides: 48))
        return m
    }
    /// Tall Kasuga lantern, about 1.75 m.
    static func kasugaLantern() -> MeshData {
        let m = MeshData()
        m.append(
            hexLoft(
                [
                    (0.02, -0.05, 1, 0), (0.30, -0.05, 1, 0), (0.30, 0.10, 1, 0), (0.27, 0.13, 1, 0), (0.24, 0.17, 0.5, 0),
                    (0.17, 0.205, 0, 0), (0.02, 0.21, 0, 0),
                ], seed: 1))
        m.append(
            hexLoft(
                [
                    (0.118, 0.20, 0, 0), (0.128, 0.215, 0, 0), (0.112, 0.235, 0, 0), (0.104, 0.27, 0, 0), (0.101, 0.50, 0, 0),
                    (0.118, 0.515, 0, 0), (0.122, 0.54, 0, 0), (0.118, 0.565, 0, 0), (0.101, 0.58, 0, 0), (0.104, 0.82, 0, 0),
                    (0.120, 0.86, 0, 0), (0.10, 0.88, 0, 0),
                ], seed: 3, sides: 64))
        m.append(
            hexLoft(
                [
                    (0.02, 0.87, 0, 0), (0.13, 0.875, 0.2, 0), (0.20, 0.92, 0.8, 0), (0.235, 0.965, 1, 0), (0.235, 1.02, 1, 0),
                    (0.20, 1.035, 1, 0), (0.02, 1.036, 1, 0),
                ], seed: 2))
        let fy0: Float = 1.03, fy1: Float = 1.27, R: Float = 0.150
        for k in 0..<6 {
            let a0 = Float(k) / 6 * TAU, a1 = Float(k + 1) / 6 * TAU, p0 = F3(cos(a0), 0, sin(a0)) * R,
                p1 = F3(cos(a1), 0, sin(a1)) * R, mid = (p0 + p1) * 0.5, d = (p1 - p0).norm
            let q = Quat(basis: d, F3(0, 1, 0), cross(d, F3(0, 1, 0)))
            _ = box(F3(0.034, fy1 - fy0, 0.034), bevel: 0.005, into: m, at: p0 + F3(0, (fy0 + fy1) / 2, 0), rot: q)
            _ = box(F3((p1 - p0).len, 0.045, 0.026), bevel: 0.005, into: m, at: mid + F3(0, fy0 + 0.022, 0), rot: q)
            _ = box(F3((p1 - p0).len, 0.045, 0.026), bevel: 0.005, into: m, at: mid + F3(0, fy1 - 0.022, 0), rot: q)
            if k % 3 != 0 {
                _ = box(
                    F3((p1 - p0).len, fy1 - fy0, 0.018), bevel: 0.002, into: m, at: mid * 0.97 + F3(0, (fy0 + fy1) / 2, 0), rot: q
                )
            }
        }
        m.append(
            hexLoft(
                [
                    (0.02, 1.27, 1, 0), (0.20, 1.262, 1, 0), (0.300, 1.262, 1, 0.045), (0.325, 1.275, 1, 0.060),
                    (0.325, 1.300, 1, 0.066), (0.295, 1.325, 1, 0.050), (0.215, 1.375, 1, 0.015), (0.130, 1.440, 1, 0),
                    (0.075, 1.475, 0.6, 0), (0.02, 1.48, 0.4, 0),
                ], seed: 5))
        m.append(
            hexLoft(
                [
                    (0.060, 1.47, 0, 0), (0.075, 1.495, 0, 0), (0.050, 1.515, 0, 0), (0.052, 1.525, 0, 0), (0.078, 1.560, 0, 0),
                    (0.080, 1.590, 0, 0), (0.060, 1.625, 0, 0), (0.028, 1.655, 0, 0), (0.004, 1.685, 0, 0),
                ], noise: 0.0015, seed: 8, sides: 48))
        return m
    }

    // MARK: tree
    struct Twig { var p: F3, d: F3, group: Int }
    /// Recursive broadleaf skeleton; returns the wood mesh and twig ends where leaves attach.
    static func tree(
        _ g: inout RNG, base: F3, height: Float, radius: Float, spread: Float, levels: Int, lean: F3 = .zero, flat: Float = 0.55
    ) -> (MeshData, [Twig]) {
        let m = MeshData()
        var tw: [Twig] = []
        func grow(_ p0: F3, _ d0: F3, _ r0: Float, _ L: Float, _ lv: Int, _ grp: Int) {
            var p = p0, d = d0, pts = [p0], rr = [r0]
            let n = lv == levels ? 9 : 6
            for k in 1...n {
                let t = Float(k) / Float(n)
                var j = g.dir() * (lv == levels ? 0.10 : 0.20)
                if lv < levels { j.y += -flat * d.y * 0.35 + 0.03 }
                d = (d + j).norm
                p += d * L / Float(n)
                pts.append(p)
                rr.append(r0 * mix(1, 0.62, t))
                if lv > 0 && (lv == levels ? k > 3 : k > 1) {
                    let nb = lv == 1 ? 2 : (g.chance(0.75) ? 1 : 2)
                    for _ in 0..<nb {
                        let az = g.f() * TAU, pr = d.anyPerp, b2 = cross(d, pr)
                        var c = d * g.r(0.35, 0.75) + (pr * cos(az) + b2 * sin(az)) * spread
                        c.y = mix(c.y, c.y * (1 - flat) + 0.10, lv < levels ? 1 : 0.4)
                        grow(p, c.norm, rr.last! * g.r(0.42, 0.62), L * g.r(0.46, 0.68), lv - 1, lv == levels ? g.i(4) : grp)
                    }
                }
                if lv <= 1 { tw.append(Twig(p: p, d: d, group: grp)) }
            }
            tube(pts, rr, sides: lv == levels ? 20 : (lv >= 2 ? 9 : 5), into: m, caps: false)
        }
        grow(base, (F3(0, 1, 0) + lean).norm, radius, height, levels, 0)
        return (m, tw)
    }

    // MARK: bamboo
    static func culm(radius r: Float, length L: Float, half: Bool = false, node: Float = 0.27, sides: Int = 14) -> MeshData {
        let m = MeshData()
        var ys: [Float] = [0], y: Float = 0
        while y < L {
            y += node
            if y < L { ys += [y - 0.010, y - 0.003, y, y + 0.004, y + 0.012] }
        }
        ys.append(L)
        let n = half ? sides / 2 : sides
        for (k, yy) in ys.enumerated() {
            let md = abs(Props.fract01(yy / node + 0.5) - 0.5) * node,
                rr = r * (1 + 0.055 * exp(-md * md / 0.00002) - 0.02 * exp(-md * md / 0.0003))
            let b = UInt32(m.v.count)
            for s in 0...n {
                let a = Float(s) / Float(sides) * TAU + (half ? 0 : 0)
                m.add(F3(cos(a) * rr, yy, sin(a) * rr), F3(cos(a), 0, sin(a)), F2(Float(s) / Float(sides), yy))
            }
            if k > 0 {
                let p = b - UInt32(n + 1)
                for s in 0..<UInt32(n) { m.quad(p + s, p + s + 1, b + s + 1, b + s) }
            }
        }
        return m
    }
}
