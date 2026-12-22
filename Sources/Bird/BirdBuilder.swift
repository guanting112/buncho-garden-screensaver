import Foundation
import simd

extension BirdModel {
    static func build() -> BirdModel {
        let m = BirdModel()
        var g = RNG(20240417)
        let surf = m.surfaceNets(0.085)  // feathers are spread over the fine surface, a coarser one is enough below them
        m.addSkin(m.surfaceNets(0.160))
        m.addBeak()
        m.addEyes()
        m.addLegs()
        m.buildBed()
        m.scatterFeathers(surf, &g)
        m.buildQuills(&g)
        return m
    }

    struct Surface { var p: [F3], n: [F3], tri: [UInt32] }

    /// Naive surface nets over the plumage SDF, then projected back onto the exact surface.
    func surfaceNets(_ h: Float) -> Surface {
        let lo = F3(-7.0, 1.2, -3.2), nx = Int(11.39 / h), ny = Int(9.52 / h), nz = Int(6.46 / h)
        var val = [Float](repeating: 0, count: nx * ny * nz)
        val.withUnsafeMutableBufferPointer { bp in
            let q = bp.baseAddress!
            DispatchQueue.concurrentPerform(iterations: nz) { z in
                for y in 0..<ny {
                    for x in 0..<nx { q[x + nx * (y + ny * z)] = BirdShape.sdf(lo + F3(Float(x), Float(y), Float(z)) * h) }
                }
            }
        }
        var id = [Int32](repeating: -1, count: nx * ny * nz), P: [F3] = []
        for z in 0..<nz - 1 {
            for y in 0..<ny - 1 {
                for x in 0..<nx - 1 {
                    var c = F3.zero, n: Float = 0
                    let b = x + nx * (y + ny * z)
                    var mask = 0
                    for k in 0..<8 { if val[b + (k & 1) + nx * ((k >> 1 & 1) + ny * (k >> 2))] < 0 { mask |= 1 << k } }
                    if mask == 0 || mask == 255 { continue }
                    for (a, e) in Self.edges {
                        let va = val[b + (a & 1) + nx * ((a >> 1 & 1) + ny * (a >> 2))],
                            vb = val[b + (e & 1) + nx * ((e >> 1 & 1) + ny * (e >> 2))]
                        if (va < 0) != (vb < 0) {
                            let t = va / (va - vb), pa = F3(Float(a & 1), Float(a >> 1 & 1), Float(a >> 2)),
                                pb = F3(Float(e & 1), Float(e >> 1 & 1), Float(e >> 2))
                            c += pa + (pb - pa) * t
                            n += 1
                        }
                    }
                    id[b] = Int32(P.count)
                    P.append(lo + (F3(Float(x), Float(y), Float(z)) + c / n) * h)
                }
            }
        }
        var tri: [UInt32] = []
        for z in 1..<nz - 1 {
            for y in 1..<ny - 1 {
                for x in 1..<nx - 1 {
                    let b = x + nx * (y + ny * z), s0 = val[b] < 0
                    for ax in 0..<3 {
                        let st = [1, nx, nx * ny]
                        if (val[b + st[ax]] < 0) == s0 { continue }
                        let u = st[(ax + 1) % 3], v = st[(ax + 2) % 3], q = [id[b], id[b - u], id[b - u - v], id[b - v]]
                        if q.contains(-1) { continue }
                        let i = q.map { UInt32($0) }
                        tri += s0 ? [i[0], i[1], i[2], i[0], i[2], i[3]] : [i[0], i[2], i[1], i[0], i[3], i[2]]
                    }
                }
            }
        }
        var N = [F3](repeating: .zero, count: P.count)
        for k in 0..<P.count {
            for _ in 0..<2 {
                let gr = BirdShape.grad(P[k], BirdShape.sdf)
                P[k] -= gr * BirdShape.sdf(P[k])
            }
            N[k] = BirdShape.grad(P[k], BirdShape.sdf)
        }
        return Surface(p: P, n: N, tri: tri)
    }
    static let edges: [(Int, Int)] = [
        (0, 1), (2, 3), (4, 5), (6, 7), (0, 2), (1, 3), (4, 6), (5, 7), (0, 4), (1, 5), (2, 6), (3, 7),
    ]

    /// Under-plumage: the smooth body slightly inset below the feather tips.
    func addSkin(_ s: Surface) {
        let base = UInt32(verts.count)
        for k in 0..<s.p.count {
            let L = BirdShape.featherLen(s.p[k]), inset = min(0.16, L * 0.20)
            add(s.p[k] - s.n[k] * inset, s.n[k], .zero, BirdMat.plume, Self.skin(s.p[k]))
        }
        idx += s.tri.map { $0 + base }
    }

    // MARK: beak
    /// Profile of the bill in the side view. t runs from the base (0) to the tip (1).
    static func culmen(_ t: Float) -> F2 {
        let a = F2(3.34, 9.62), b = F2(4.50, 9.50), c = F2(5.16, 8.86), d = F2(5.36, 8.13)
        return bez(a, b, c, d, t)
    }
    static func tomium(_ t: Float) -> F2 {
        let a = F2(3.34, 8.38), b = F2(3.95, 8.56), c = F2(4.74, 8.40), d = F2(5.34, 8.14)
        return bez(a, b, c, d, t)
    }
    static func gonys(_ t: Float) -> F2 {
        let a = F2(3.34, 7.80), b = F2(4.05, 7.70), c = F2(4.74, 7.86), d = F2(5.21, 8.16)
        return bez(a, b, c, d, t)
    }
    /// Bill cross-section measure: 1 on the bill surface, larger outside.
    static func billRadius(_ p: F3) -> Float {
        var t: Float = 0
        for _ in 0..<12 { t = clampf(t + (p.x - culmen(t).x) / 3.2, 0, 1) }
        let a = culmen(t).y, b = gonys(t).y, w = 0.595 * pow(max(1 - pow(t, 1.45), 0), 0.76) + 0.012,
            y = (p.y - (a + b) / 2) / max((a - b) / 2, 1e-3), z = p.z / w
        return pow(pow(abs(y), 1.9) + pow(abs(z), 1.9), 1 / 1.9)
    }
    static func bez(_ a: F2, _ b: F2, _ c: F2, _ d: F2, _ t: Float) -> F2 {
        let u = 1 - t
        return a * (u * u * u) + b * (3 * u * u * t) + c * (3 * u * t * t) + d * (t * t * t)
    }
    func addBeak() {
        let nt = 30, na = 26
        func half(_ t: Float) -> Float { 0.595 * pow(max(1 - pow(t, 1.45), 0), 0.76) + 0.012 }
        // upper mandible: an arch from tomium over the culmen, closed by a palate
        for part in 0..<2 {
            let base = UInt32(verts.count)
            var P: [[F3]] = []
            for i in 0...nt {
                let t = pow(Float(i) / Float(nt), 0.85), c = Self.culmen(t), o = Self.tomium(min(t, part == 0 ? 1 : 0.985)),
                    l = Self.gonys(t)
                var ring: [F3] = []
                for j in 0...na {
                    let a = Float(j) / Float(na) * PI, cs = cos(a), sn = sin(a)
                    if part == 0 {
                        let w = half(t) * (1 + 0.02 * sn), ex = pow(abs(cs), 0.86) * (cs < 0 ? -1 : 1),
                            y = mix(o.y, c.y, pow(sn, 0.80))
                        ring.append(F3(mix(o.x, c.x, pow(sn, 0.8)), y, ex * w))
                    } else {
                        let w = half(t) * 0.90, ex = pow(abs(cs), 0.80) * (cs < 0 ? -1 : 1)
                        ring.append(F3(mix(o.x, l.x, pow(sn, 0.7)), mix(o.y - 0.010, l.y, pow(sn, 0.74)), ex * w))
                    }
                }
                P.append(ring)
            }
            let bone = part == 0 ? Bone.head : Bone.jaw
            for i in 0...nt {
                for j in 0...na {
                    let a = P[min(i + 1, nt)][j] - P[max(i - 1, 0)][j], b = P[i][min(j + 1, na)] - P[i][max(j - 1, 0)]
                    var n = cross(b, a)
                    if n.len < 1e-6 { n = F3(1, 0, 0) }
                    n = n.norm
                    let out = F3(0, P[i][j].y - Self.tomium(Float(i) / Float(nt)).y, P[i][j].z)
                    if dot(n, out + F3(0.05, 0, 0)) < 0 { n = -n }
                    add(P[i][j], n, F2(Float(i) / Float(nt), Float(j) / Float(na)), BirdMat.beak, [(bone, 1)], extra: Float(part))
                }
            }
            let r = UInt32(na + 1)
            for i in 0..<UInt32(nt) {
                for j in 0..<UInt32(na) {
                    let a = base + i * r + j
                    quad(a, a + 1, a + r + 1, a + r)
                }
            }
            // inner surface (palate / tongue side)
            let b2 = UInt32(verts.count), ni = 5
            for i in 0...nt {
                let L = P[i][0], R = P[i][na]
                for j in 0...ni {
                    let f = Float(j) / Float(ni), q = mix(L, R, f),
                        sag = sin(f * PI) * abs(L.z - R.z) * 0.16 * (part == 0 ? 1 : -1)
                    add(q + F3(0, sag, 0), F3(0, part == 0 ? -1 : 1, 0), F2(Float(i) / Float(nt), f), BirdMat.mouth, [(bone, 1)])
                }
            }
            let r2 = UInt32(ni + 1)
            for i in 0..<UInt32(nt) {
                for j in 0..<UInt32(ni) {
                    let a = b2 + i * r2 + j
                    quad(a, a + 1, a + r2 + 1, a + r2)
                }
            }
        }
    }

    // MARK: eyes
    /// Outward axis of the eye socket on the right side.
    static let eyeAxis: F3 = {
        let n = BirdShape.grad(BirdShape.eye + F3(0, 0, 0.3), BirdShape.plain)
        return (n * F3(1, 0.7, 1) + F3(0.05, 0.02, 0.35)).norm
    }()
    func addEyes() {
        for sd in [Float(1), -1] {
            var ax = Self.eyeAxis
            var c = BirdShape.eye
            // sit the eyeball so that it bulges slightly out of the plumage
            for _ in 0..<12 { c += ax * (-0.02 - BirdShape.plain(c)) * 0.9 }
            c -= ax * (BirdShape.eyeR * 0.62)
            ax.z *= sd
            c.z *= sd
            let u = cross(F3(0, 1, 0), ax).norm, v = cross(ax, u)
            // eyeball: full sphere with a slight corneal bulge along the axis; uv = tangent-plane coordinates
            let b = UInt32(verts.count), n = 18, k = 32
            for i in 0...n {
                let th = Float(i) / Float(n) * PI * 0.62
                for j in 0...k {
                    let ph = Float(j) / Float(k) * TAU, d = ax * cos(th) + (u * cos(ph) + v * sin(ph)) * sin(th),
                        bulge = 0.10 * exp(-th * th / 0.30)
                    add(
                        c + d * BirdShape.eyeR * (1 + bulge * 0.35), d, F2(sin(th) * cos(ph), sin(th) * sin(ph)), BirdMat.eye,
                        [(Bone.head, 1)], extra: th)
                }
            }
            let r = UInt32(k + 1)
            for i in 0..<UInt32(n) {
                for j in 0..<UInt32(k) {
                    let a = b + i * r + j
                    quad(a, a + 1, a + r + 1, a + r)
                }
            }
            // orbital ring: beaded torus
            let t0 = UInt32(verts.count), nu = 72, nv = 8, ringTh: Float = rad(58)
            for i in 0...nu {
                let ph = Float(i) / Float(nu) * TAU, dir = u * cos(ph) + v * sin(ph),
                    cen = c + ax * cos(ringTh) * BirdShape.eyeR * 1.10 + dir * sin(ringTh) * BirdShape.eyeR * 1.035
                let bead = 0.5 + 0.5 * pnoise(F3(cos(ph) * 9, sin(ph) * 9, sd * 3)),
                    rr: Float = 0.040 * (0.90 + 0.16 * bead + 0.12 * pnoise(F3(cos(ph), sin(ph), sd) * 3))
                for j in 0...nv {
                    let a = Float(j) / Float(nv) * TAU, d = dir * cos(a) + ax * sin(a)
                    add(
                        cen + dir * cos(a) * rr * 1.12 + ax * sin(a) * rr * 0.95, d, F2(ph, a), BirdMat.ring, [(Bone.head, 1)],
                        extra: bead)
                }
            }
            let r3 = UInt32(nv + 1)
            for i in 0..<UInt32(nu) {
                for j in 0..<UInt32(nv) {
                    let a = t0 + i * r3 + j
                    quad(a, a + 1, a + r3 + 1, a + r3)
                }
            }
            // eyelid shell; the shader reveals it from below by the blink amount. uv.y = height -1...1 across the opening
            let l0 = UInt32(verts.count), m = 12
            for i in 0...m {
                let th = Float(i) / Float(m) * rad(66)
                for j in 0...k {
                    let ph = Float(j) / Float(k) * TAU, d = ax * cos(th) + (u * cos(ph) + v * sin(ph)) * sin(th)
                    add(
                        c + d * BirdShape.eyeR * 1.075, d, F2(sin(th) * cos(ph) / sin(rad(62)), sin(th) * sin(ph) / sin(rad(62))),
                        BirdMat.lid, [(Bone.head, 1)])
                }
            }
            for i in 0..<UInt32(m) {
                for j in 0..<UInt32(k) {
                    let a = l0 + i * r + j
                    quad(a, a + 1, a + r + 1, a + r)
                }
            }
        }
    }

    // MARK: legs
    struct Toe { var yaw: Float, len: Float, rad: Float, claw: Float }
    static let toes: [Toe] = [
        Toe(yaw: 0, len: 1.36, rad: 0.112, claw: 0.44), Toe(yaw: rad(31), len: 0.96, rad: 0.100, claw: 0.36),
        Toe(yaw: rad(-29), len: 1.02, rad: 0.100, claw: 0.36), Toe(yaw: PI, len: 0.80, rad: 0.112, claw: 0.52),
    ]
    /// Rest direction of toe k (0 middle, 1 inner, 2 outer, 3 hind) for a side (+1 right).
    static func toeDir(_ k: Int, _ side: Float) -> F3 {
        let a = toes[k].yaw + rad(-6)
        return F3(cos(a), 0, -sin(a) * side)
    }
    func addLegs() {
        for sd in [1, -1] {
            let s = Float(sd), B = Bone.leg(sd), K = BirdShape.knee * F3(1, 1, s), A = BirdShape.ankle * F3(1, 1, s),
                F = BirdShape.foot * F3(1, 1, s)
            func ringTube(
                _ pts: [F3], _ rx: [Float], _ rz: [Float], _ mat: UInt32, side: F3, bone: (Int) -> [(Int, Float)], vScale: Float,
                sides: Int = 18
            ) {
                let b = UInt32(verts.count)
                var dist: Float = 0
                for i in 0..<pts.count {
                    let t =
                        i == 0
                        ? (pts[1] - pts[0]).norm
                        : (i == pts.count - 1 ? (pts[i] - pts[i - 1]).norm : (pts[i + 1] - pts[i - 1]).norm)
                    let z = (side - t * dot(side, t)).norm, f = cross(z, t)
                    if i > 0 { dist += (pts[i] - pts[i - 1]).len }
                    for j in 0...sides {
                        let a = Float(j) / Float(sides) * TAU, d = f * cos(a) * rx[i] + z * sin(a) * rz[i],
                            n = (f * cos(a) / max(rx[i], 1e-4) + z * sin(a) / max(rz[i], 1e-4)).norm
                        add(pts[i] + d, n, F2(Float(j) / Float(sides), dist * vScale), mat, bone(i))
                    }
                }
                let r = UInt32(sides + 1)
                for i in 0..<UInt32(pts.count - 1) {
                    for j in 0..<UInt32(sides) {
                        let a = b + i * r + j
                        quad(a, a + 1, a + r + 1, a + r)
                    }
                }
            }
            let zAx = F3(0, 0, 1), n = 26
            // lower tibia into tarsus, bending smoothly at the ankle
            var pts: [F3] = [], rx: [Float] = [], rz: [Float] = [], bn: [[(Int, Float)]] = []
            for i in 0...10 {
                let t = mix(0.52, 1, Float(i) / 10)
                pts.append(mix(K, A, t))
                let e = sstep(0.8, 1, t)
                rx.append(mix(0.17, 0.150, e))
                rz.append(mix(0.16, 0.128, e))
                let w = 0.5 * sstep(0.90, 1.0, t)
                bn.append([(B, 1 - w), (B + 1, w)])
            }
            for i in 1...n {
                let t = Float(i) / Float(n)
                pts.append(mix(A, F, t))
                let j = 1 - sstep(0, 0.16, t), e = sstep(0.80, 1, t)
                rx.append(0.108 + 0.040 * j + 0.030 * e)
                rz.append(0.092 + 0.034 * j + 0.046 * e)
                let w = 0.5 * (1 - sstep(0, 0.09, t))
                bn.append([(B, w), (B + 1, 1 - w)])
            }
            ringTube(pts, rx, rz, BirdMat.leg, side: zAx, bone: { bn[$0] }, vScale: 1)
            // toes
            for k in 0..<4 {
                let T = Self.toes[k], d = Self.toeDir(k, s), side = cross(F3(0, 1, 0), d), st = F - F3(0, 0.03, 0) + d * 0.02,
                    b0 = B + 2 + k * 2, m = 22
                var p: [F3] = [], r1: [Float] = [], r2: [Float] = [], bb: [[(Int, Float)]] = []
                for i in 0...m {
                    let t = Float(i) / Float(m), pads = 0.5 + 0.5 * cos(t * TAU * (k == 0 ? 3 : 2)),
                        r = T.rad * mix(1.08, 0.70, t) * (0.93 + 0.13 * pads)
                    p.append(st + d * T.len * t + F3(0, mix(0.0, T.rad * 0.70 - F.y + 0.03, sstep(0, 0.22, t)), 0))
                    r1.append(r * (i == 0 ? 0.6 : 1))
                    r2.append(r * 0.98)
                    let w = sstep(0.42, 0.62, t)
                    bb.append([(b0, 1 - w), (b0 + 1, w)])
                }
                ringTube(p, r1, r2, BirdMat.leg, side: side, bone: { bb[$0] }, vScale: 1.0, sides: 14)
                // claw
                var q = p.last! - d * 0.05, e: Float = rad(16), cp: [F3] = [], c1: [Float] = [], c2: [Float] = []
                let nc = 12
                for i in 0...nc {
                    let t = Float(i) / Float(nc)
                    cp.append(q)
                    let r = T.rad * 0.62 * pow(1 - t, 0.75) + 0.006
                    c1.append(r * 1.05)
                    c2.append(r * 0.72)
                    q += (d * cos(e) + F3(0, sin(e), 0)) * T.claw / Float(nc)
                    e -= rad(62) / Float(nc)
                }
                ringTube(cp, c1, c2, BirdMat.claw, side: side, bone: { _ in [(b0 + 1, 1)] }, vScale: 1.0 / T.claw, sides: 10)
            }
        }
    }

    // MARK: wing bed
    /// Tabulates the folded-wing surface for the right wing: x' along the body, b = arc length away from the spine.
    func buildBed() {
        let W = Self.bedW, H = Self.bedH, X = BirdShape.wingX, U = cross(F3(0, 0, 1), X)  // U = "up" perpendicular to the wing axis
        bedPos = [F4](repeating: .zero, count: W * H)
        bedNrm = bedPos
        var P = [F4](repeating: .zero, count: W * H), N = P
        P.withUnsafeMutableBufferPointer { pb in
            N.withUnsafeMutableBufferPointer { nb in
                let pp = pb.baseAddress!, np = nb.baseAddress!
                DispatchQueue.concurrentPerform(iterations: W) { i in
                    let x = mix(Self.bedX0, Self.bedX1, Float(i) / Float(W - 1))
                    var o = BirdShape.shoulder
                    o.z = 0
                    o += X * x
                    // the deepest point of the cross-section serves as the centre of the sweep
                    var c = o, best: Float = 1e9
                    for k in stride(from: Float(-0.8), through: 3.2, by: 0.05) {
                        let q = o - U * k, v = max(BirdShape.wingBed(q), -0.35 * (3.6 - k))
                        if v < best {
                            best = v
                            c = q
                        }
                    }
                    var pts: [F3] = [], arc: [Float] = []
                    let n = 160
                    for k in 0...n {
                        let a = Float(k) / Float(n) * rad(176), d = U * cos(a) + F3(0, 0, 1) * sin(a)
                        var r0: Float = 0, r1: Float = 0
                        while r1 < 4 {
                            r1 += 0.06
                            if BirdShape.wingBed(c + d * r1) > 0 { break }
                            r0 = r1
                        }
                        for _ in 0..<9 {
                            let m = (r0 + r1) / 2
                            if BirdShape.wingBed(c + d * m) > 0 { r1 = m } else { r0 = m }
                        }
                        let p = c + d * r0
                        arc.append(k == 0 ? 0 : arc[k - 1] + (p - pts[k - 1]).len)
                        pts.append(p)
                    }
                    for j in 0..<H {
                        let b = mix(Self.bedB0, Self.bedB1, Float(j) / Float(H - 1)), q: F3
                        if b <= 0 {
                            q = pts[0] + F3(0, 0, b)
                        } else if let k = arc.firstIndex(where: { $0 >= b }), k > 0 {
                            q = mix(pts[k - 1], pts[k], (b - arc[k - 1]) / max(arc[k] - arc[k - 1], 1e-5))
                        } else {
                            q = pts[n]
                        }
                        pp[j * W + i] = F4(q, clampf(BirdShape.neckT(q), 0, 1))
                        np[j * W + i] = F4(BirdShape.grad(q, BirdShape.wingBed), 0)
                    }
                }
            }
        }
        bedPos = P
        bedNrm = N
        // relax normals so overlapping vanes shade smoothly
        for _ in 0..<3 {
            var t = bedNrm
            for j in 0..<H {
                for i in 0..<W {
                    var s = F4.zero
                    for (dx, dy) in [(0, 0), (1, 0), (-1, 0), (0, 1), (0, -1)] {
                        s += bedNrm[min(max(j + dy, 0), H - 1) * W + min(max(i + dx, 0), W - 1)]
                    }
                    t[j * W + i] = F4(F3(s.x, s.y, s.z).norm, 0)
                }
            }
            bedNrm = t
        }
    }
    /// Approximate wing-plane coordinates of a body-space point on the right flank.
    func bedCoord(_ p: F3) -> F2? {
        let W = Self.bedW, H = Self.bedH,
            x = dot(F3(p.x, p.y, 0) - F3(BirdShape.shoulder.x, BirdShape.shoulder.y, 0), BirdShape.wingX),
            fi = (x - Self.bedX0) / (Self.bedX1 - Self.bedX0) * Float(W - 1)
        if fi < 0 || fi > Float(W - 1) { return nil }
        let i = Int(fi)
        var best: Float = 1e9, bj = 0
        for j in 0..<H {
            let q = bedPos[j * W + i], d = (F3(q.x, q.y, q.z) - F3(p.x, p.y, abs(p.z))).len
            if d < best {
                best = d
                bj = j
            }
        }
        return best < 0.9 ? F2(x, mix(Self.bedB0, Self.bedB1, Float(bj) / Float(H - 1))) : nil
    }

    // MARK: contour feathers
    func scatterFeathers(_ s: Surface, _ g: inout RNG) {
        var cum: [Float] = [0]
        cum.reserveCapacity(s.tri.count / 3 + 1)
        for t in stride(from: 0, to: s.tri.count, by: 3) {
            let a = s.p[Int(s.tri[t])], b = s.p[Int(s.tri[t + 1])], c = s.p[Int(s.tri[t + 2])]
            cum.append(cum.last! + cross(b - a, c - a).len * 0.5)
        }
        let area = cum.last!, cell: Float = 0.32
        var grid: [SIMD3<Int32>: [Int]] = [:]
        let eyeC = [BirdShape.eye, BirdShape.eye * F3(1, 1, -1)]
        for _ in 0..<Int(area * 1500) {
            let r = g.f() * area
            var lo = 0, hi = cum.count - 1
            while hi - lo > 1 {
                let m = (lo + hi) / 2
                if cum[m] <= r { lo = m } else { hi = m }
            }
            let u = sqrt(g.f()), v = g.f(), i = lo * 3, ia = Int(s.tri[i]), ib = Int(s.tri[i + 1]), ic = Int(s.tri[i + 2]),
                w0 = 1 - u, w1 = u * (1 - v), w2 = u * v
            let p = s.p[ia] * w0 + s.p[ib] * w1 + s.p[ic] * w2
            var n = (s.n[ia] * w0 + s.n[ib] * w1 + s.n[ic] * w2).norm
            // keep the bill, the eyes and the bare lower leg free
            if min((p - eyeC[0]).len, (p - eyeC[1]).len) < 0.335 { continue }
            if p.x < -5.66 { continue }
            if p.x < -3.2 {  // coverts lie flat above and below the tail plane
                let up = F3(-sin(0.415), cos(0.415), 0), h = dot(p - F3(-3.30, 3.30, 0), up), k = sstep(-3.2, -4.3, p.x)
                n = (n + up * mix(-0.55, 1.3, sstep(-0.62, -0.10, h)) * k).norm
            }
            if p.x > 3.40 {
                let t = clampf((p.x - 3.40) / 1.9, 0, 1), top = Self.culmen(t).y, bot = Self.gonys(t).y,
                    edge =
                        3.54 + 0.10 * pnoise(F3(p.y * 5, p.z * 5, 3)) + 0.12 * sstep(9.0, 9.5, p.y) + 0.05 * sstep(8.5, 8.0, p.y)
                if p.x > edge && p.y < top + 0.05 && p.y > bot - 0.05 { continue }
                if p.x > 3.86 { continue }
            }
            let L = BirdShape.featherLen(p) * g.r(0.86, 1.14), rad = L * (L < 0.45 ? 0.30 : 0.215),
                key = SIMD3<Int32>(Int32(floor(p.x / cell)), Int32(floor(p.y / cell)), Int32(floor(p.z / cell)))
            var ok = true
            search: for dz in -1...1 {
                for dy in -1...1 {
                    for dx in -1...1 {
                        if let l = grid[key &+ SIMD3(Int32(dx), Int32(dy), Int32(dz))] {
                            for k in l {
                                if (feathers[k].p - p).len < min(rad, 0.31) {
                                    ok = false
                                    break search
                                }
                            }
                        }
                    }
                }
            }
            if !ok { continue }
            var t = BirdShape.flow(p, n)
            t = Quat(n, g.s() * 0.13).act(t)
            // curvature of the surface along the feather
            let e: Float = 0.25, q = p + t * e, n2 = BirdShape.grad(q, BirdShape.sdf),
                curv = clampf(dot(n2 - n, t) / e, -0.2, p.x < -3.2 ? 0.06 : 0.7)
            let tipP = p + t * L * 0.65
            if min((tipP - eyeC[0]).len, (tipP - eyeC[1]).len) < 0.345 { continue }
            let root = p - n * min(0.16, L * 0.18) - t * L * 0.35
            var under: Float = 0
            if let c0 = bedCoord(p) {
                let c = c0 - F2(Self.foldBack, 0)
                let front = sstep(1.05, 0.55, c.x), top = sstep(0.75, 1.15, c.y), lim = mix(3.45, 1.75, sstep(-0.8, -5.2, c.x)),
                    low = sstep(lim, lim - 0.4, c.y)
                under = front * top * low * sstep(-5.9, -4.9, c.x)
                // mantle feathers close the back over the scapulars; neck feathers cover the bend of the wing
                let edge = mix(1.05, 1.45, sstep(-3.2, 0.2, c.x)),
                    over = sstep(edge + 0.12, edge - 0.30, c.y) * sstep(-5.7, -3.7, c.x) * sstep(1.75, 0.95, c.x),
                    fr = sstep(0.45, 0.85, c.x) * sstep(1.75, 1.25, c.x) * sstep(3.9, 3.3, c.y) * sstep(1.0, 1.7, c.y)
                let up = max(over, fr)
                if up > 0.05 { under = -up }
            }
            let reg = BirdShape.headness(p), lift = g.r(0.10, 0.19) * mix(1, 0.25, sstep(-3.0, -4.6, p.x))
            var bend = curv
            if p.x > -3.4 {
                let want = L * g.r(0.030, 0.062), l0 = lift * mix(1, 0.55, reg)
                var a: Float = -1.25, b: Float = 0.55
                for _ in 0..<14 {
                    let m = (a + b) / 2
                    if BirdShape.sdf(root + t * (L * cos(m)) + n * (L * sin(m))) > want { b = m } else { a = m }
                }
                bend = clampf(((l0 - (a + b) / 2) * 2 - 0.10) / L, -1.2, 2.6)
            }
            let (bi, bw) = packBones(Self.skin(p)), ao = clampf(BirdShape.sdf(p + n * 0.7) / 0.7, 0.3, 1)
            let wd = L * (reg > 0.5 ? 0.62 : 0.72) * (p.x < -4.2 ? 0.62 : 1)
            grid[key, default: []].append(feathers.count)
            feathers.append(
                ContourFeather(
                    px: root.x, py: root.y, pz: root.z, len: L, nx: n.x, ny: n.y, nz: n.z, wid: wd, tx: t.x, ty: t.y, tz: t.z,
                    curv: bend, bones: bi, weights: bw, seed: g.f(), lift: lift, ao: ao, under: under, region: reg, soft: g.f()))
        }
        // three fifths of the body feathers look just as dense and are a lot faster to draw
        feathers.removeAll { $0.region < 0.5 && ($0.seed * 57.31 + $0.soft * 13.7).truncatingRemainder(dividingBy: 1) > 0.60 }
        // short velvety feathers lie over the base of the bill, so there is no hard seam
        var rim = 0
        for _ in 0..<60000 where rim < 1500 {
            let r = g.f() * area
            var lo = 0, hi = cum.count - 1
            while hi - lo > 1 {
                let m = (lo + hi) / 2
                if cum[m] <= r { lo = m } else { hi = m }
            }
            let i = lo * 3,
                p = (s.p[Int(s.tri[i])] + s.p[Int(s.tri[i + 1])] + s.p[Int(s.tri[i + 2])]) / 3 + F3(g.s(), g.s(), g.s()) * 0.03
            if p.x < 3.2 || p.x > 4.05 { continue }
            let e = Self.billRadius(p)
            if e < 0.97 || e > 1.13 { continue }
            let n = BirdShape.grad(p, BirdShape.sdf), c = F3(p.x, (Self.culmen(0.1).y + Self.gonys(0.1).y) / 2, 0),
                out = ((p - c) * F3(0, 1, 1)).norm
            var t = F3(1, 0, 0) + out * 0.20 + g.dir() * 0.30
            t = (t - n * dot(t, n) * 0.55).norm
            let nn = (n * 0.8 + out * 0.6 - t * dot(n * 0.8 + out * 0.6, t)).norm, L = g.r(0.10, 0.17),
                root = p - t * L * 0.60 - n * 0.035,
                (bi, bw) = packBones([(p.y < Self.tomium(0.1).y - 0.12 ? Bone.jaw : Bone.head, 1)])
            feathers.append(
                ContourFeather(
                    px: root.x, py: root.y, pz: root.z, len: L, nx: nn.x, ny: nn.y, nz: nn.z, wid: L * 0.55, tx: t.x, ty: t.y,
                    tz: t.z, curv: 0.6, bones: bi, weights: bw, seed: g.f(), lift: 0.05, ao: 0.95, under: 0, region: 1,
                    soft: g.f()))
            rim += 1
        }
        // head first: each tip covers the roots behind it, so later feathers fail the depth test early
        feathers.sort { dot($0.p, F3(0.8, 0.5, 0)) > dot($1.p, F3(0.8, 0.5, 0)) }
    }

    // MARK: flight feathers
    /// Shift of the folded wing towards the tail.
    static let foldBack: Float = -0.42
    func buildQuills(_ g: inout RNG) {
        func q(
            _ k: Quill.Kind, _ L: Float, _ W: Float, _ h: Float, _ asym: Float, _ fr: F2, _ fa: Float, _ or: F2, _ oa: Float,
            _ ord: Float
        ) {
            quills.append(
                Quill(
                    kind: k, len: L, wid: W, height: h, asym: asym, foldRoot: fr + F2(Self.foldBack, 0), foldAng: rad(fa),
                    openRoot: or, openAng: rad(oa), order: ord))
        }
        // skeleton in the wing plane, folded and open: elbow, wrist, hand tip
        let Ef = F2(-1.95, 1.75), Wf = F2(0.62, 3.02), Hf = F2(-0.95, 3.32), Eo = F2(-0.75, 2.35), Wo = F2(0.55, 4.25),
            Ho = F2(0.15, 5.65)
        for i in 0..<9 {
            let t = Float(i) / 8, L: Float = [4.55, 4.72, 4.90, 5.08, 5.25, 5.38, 5.42, 5.30, 5.02][i]
            q(
                .primary, L, mix(0.98, 0.70, t), 0.050 - 0.0050 * Float(i), mix(0.36, 0.20, t), mix(Wf, Hf, 0.12 + 0.88 * t),
                mix(-15, -21.5, t), mix(Wo, Ho, 0.06 + 0.94 * t), mix(24, 80, pow(t, 0.92)), t)
        }
        for i in 0..<6 {
            let t = Float(i) / 5
            q(
                .secondary, mix(4.15, 3.80, t), 1.16, 0.066 + 0.0060 * Float(i), 0.40, mix(Wf, Ef, 0.05 + 0.75 * t),
                mix(-14, -10, t), mix(Wo, Eo, 0.05 + 0.80 * t), mix(17, 3, t), t)
        }
        for i in 0..<3 {
            let t = Float(i) / 2
            q(
                .tertial, mix(3.60, 2.55, t), mix(1.32, 1.22, t), 0.112 + 0.013 * Float(i), 0.46,
                mix(F2(-1.70, 1.66), F2(-1.25, 1.05), t), mix(-9, -4, t), mix(F2(-0.80, 2.05), F2(-0.72, 1.45), t), mix(0, -5, t),
                t)
        }
        for i in 0..<8 {
            let t = Float(i) / 7
            q(
                .priCovert, mix(1.55, 1.75, t), 0.46, 0.074 - 0.003 * Float(i), 0.32,
                mix(Wf, Hf, 0.02 + 0.80 * t) + F2(0.12, 0.04), mix(-14, -18, t), mix(Wo, Ho, 0.02 + 0.80 * t) + F2(0.12, 0.05),
                mix(26, 76, t), t)
        }
        for i in 0..<9 {
            let t = Float(i) / 8
            q(
                .greater, mix(1.70, 2.00, t), 0.94, 0.150 + 0.006 * Float(i), 0.42, mix(Wf, Ef, 0.02 + 0.98 * t) + F2(0.20, 0.02),
                mix(-12, -7, t), mix(Wo, Eo, 0.02 + 0.98 * t) + F2(0.20, 0.02), mix(18, 0, t), t)
        }
        for i in 0..<9 {
            let t = Float(i) / 8
            q(
                .median, 1.18, 0.88, 0.215 + 0.004 * Float(i), 0.48, mix(Wf, Ef, 0.0 + 0.98 * t) + F2(0.42, -0.12 - 0.12 * t),
                mix(-9, -4, t), mix(Wo, Eo, t) + F2(0.42, -0.02), mix(16, 0, t), t)
        }
        for r in 0..<6 {
            for i in 0..<11 {
                let t = (Float(i) + (r % 2 == 0 ? 0.25 : 0.75)) / 11.0, j = F2(g.s(), g.s()) * 0.09
                q(
                    .lesser, 0.80 - 0.05 * Float(r), 0.70 - 0.03 * Float(r), 0.240 + 0.008 * Float(r) + 0.004 * g.f(), 0.5,
                    mix(Wf, Ef, t) + F2(0.40 + 0.11 * Float(r), -0.14 - 0.16 * Float(r) - 0.06 * t) + j,
                    mix(-7, 0, t) + g.s() * 5, mix(Wo, Eo, t) + F2(0.55 + 0.10 * Float(r), -0.02 * Float(r)) + j, mix(18, 0, t), t
                )
            }
        }
        // scapulars drape over the inner wing edge and close the back
        for r in 0..<3 {
            for i in 0..<12 {
                let t = (Float(i) + (r % 2 == 0 ? 0.2 : 0.7)) / 12, x = mix(0.95, -3.4, t), b = 0.12 + 0.34 * Float(r) + 0.10 * t
                q(
                    .median, 1.35, 1.10, mix(0.285, 0.05, sstep(0.55, 1.0, t)) - 0.014 * Float(r) + 0.004 * g.f(), 0.5,
                    F2(x, b) + F2(g.s(), g.s()) * 0.05, g.s() * 4 - 2, F2(x * 0.45 + 0.1, b + 0.75), 0, t)
            }
        }
        for i in 0..<3 {
            let t = Float(i) / 2
            q(
                .alula, mix(1.1, 1.5, t), 0.36, 0.088 - 0.006 * Float(i), 0.3, Wf + F2(0.05 - 0.1 * t, 0.16 + 0.03 * t), -8,
                Wo + F2(0.16, 0.10 + 0.16 * t), mix(48, 68, t), t)
        }
        for r in 0..<3 {
            for i in 0..<10 {
                let t = Float(i) / 9, tip = t > 0.5, u = tip ? (t - 0.5) * 2 : 1 - t * 2
                q(
                    .under, 1.05 - 0.18 * Float(r), 0.72, -0.05 - 0.02 * Float(r), 0.5, mix(Wf, Ef, t) + F2(0.1, 0), -6,
                    (tip ? mix(Wo, Ho, u) : mix(Wo, Eo, u)) + F2(0.18 + 0.16 * Float(r), 0), tip ? mix(24, 66, u) : mix(14, 0, u),
                    t)
            }
        }
        for side in [Float(1), -1] {
            for i in 0..<6 {
                let t = Float(i) / 5
                tail.append(
                    Quill(
                        kind: .tail, len: mix(5.95, 5.30, t), wid: mix(0.95, 0.80, t), height: 0.07 - 0.024 * Float(i),
                        asym: mix(0.48, 0.30, t), foldRoot: F2(0, side * mix(0.05, 0.30, t)),
                        foldAng: side * rad(mix(0.5, 4.2, t)), openRoot: F2(0, side * mix(0.08, 0.42, t)),
                        openAng: side * rad(mix(4, 40, t)), order: t * side))
            }
        }
    }
}
