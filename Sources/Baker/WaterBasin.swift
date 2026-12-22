import Foundation
import simd

extension Props {
    /// Boulder with a flat top and a round bowl carved into it, origin at the centre of the top. uv.x tells how wet the spot is.
    static func basin(
        half: F2, height: Float, bowl c: F2, radius Rb: Float, depth: Float, seed: Float, rings: Int = 560, segs: Int = 1100
    ) -> MeshData {
        let m = MeshData()
        func outline(_ th: Float) -> Float {  // distance from the bowl centre to the edge of the boulder
            let d = F2(cos(th), sin(th))
            var a = Rb * 1.05, b: Float = 1.2
            for _ in 0..<22 {
                let t = (a + b) / 2, p = c + d * t, u = p.norm,
                    k = 1 + 0.10 * pnoise(F3(u.x * 1.2 + seed, 0, u.y * 1.2)) + 0.05 * pnoise(F3(u.x * 3 + seed, 4, u.y * 3)),
                    q = p / (half * k)
                if pow(abs(q.x), 2.5) + pow(abs(q.y), 2.5) < 1 { a = t } else { b = t }
            }
            return a
        }
        let ro = (0..<segs).map { outline(Float($0) / Float(segs) * TAU) }
        for r in 0...rings {
            let s = Float(r) / Float(rings)
            for k in 0..<segs {
                let th = Float(k) / Float(segs) * TAU, dir = F3(cos(th), 0, sin(th)), Ro = ro[k], sh: Float = 0.060
                var rad: Float, y: Float, n: F3, amp: Float
                if s < 0.26 {
                    let a = s / 0.26 * PI / 2
                    rad = (Rb - 0.004) * pow(sin(a), 0.85)
                    y = -0.012 - (depth - 0.012) * pow(cos(a), 0.62)
                    n = (F3(0, 1, 0) * (0.2 + cos(a)) - dir * sin(a)).norm
                    amp = 0.5
                } else if s < 0.32 {
                    let a = (s - 0.26) / 0.06 * PI / 2
                    rad = Rb - 0.004 + 0.013 * (1 - cos(a))
                    y = -0.012 * (1 - sin(a))
                    n = (F3(0, 1, 0) * sin(a) - dir * cos(a) * 0.8 + F3(0, 0.1, 0)).norm
                    amp = 0.45
                } else if s < 0.66 {
                    let a = (s - 0.32) / 0.34
                    rad = mix(Rb + 0.009, Ro - sh, a)
                    y = 0.003 * sin(a * PI) - 0.006 * a * a
                    n = F3(0, 1, 0)
                    amp = 0.55
                } else {
                    let a = (s - 0.66) / 0.34
                    let b = min(a / 0.42, 1) * PI / 2
                    rad = Ro - sh + sh * pow(sin(b), 0.8) + 0.020 * sin(min(a, 1) * PI) - 0.03 * sstep(0.6, 1, a)
                    y = -0.006 - sh * (1 - pow(max(cos(b), 0), 0.8)) - (height - sh) * max(0, (a - 0.42) / 0.58)
                    n = (F3(0, 1, 0) * cos(b) + dir * sin(b)).norm
                    amp = mix(0.6, 2.2, sstep(0, 0.5, a))
                }
                var p = F3(c.x, 0, c.y) + dir * rad + F3(0, y, 0)
                let q = p + F3(seed * 3.3, 0, seed)
                let bump: Float = fbm(q * 8, 5) * 0.0085 * amp, fine: Float = fbm(q * 38, 4) * 0.0036 * min(amp, 1.2)
                let grain: Float = pnoise(q * 190) * 0.0004
                p += n * (bump + fine + grain)
                p.y -= 0.0035 * sstep(0.35, 0.8, ridged(q * 3.0, 4)) * (s > 0.32 ? 1 : 0)
                let spill = sstep(0.5, 0.1, abs(atan2(sin(th - 1.95), cos(th - 1.95))))  // where the water runs over
                m.add(p, n, F2(s < 0.29 ? 1 : max(sstep(0.075, 0.010, rad - Rb), spill * sstep(1.4, 0.3, s)), 0))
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
    /// Broad pointed leaf on a stalk for plantain lilies, along +x, unit length.
    static func hostaLeaf(_ g: inout RNG) -> MeshData {
        let m = MeshData(), n = 12, k = 8, dr = g.r(0.35, 0.9), wv = g.r(0, 6)
        for i in 0...n {
            for j in 0...k {
                let x = Float(i) / Float(n), v = Float(j) / Float(k) * 2 - 1,
                    w = 0.36 * pow(sin(PI * pow(min(x * 0.98 + 0.01, 1), 0.62)), 0.8)
                m.add(
                    F3(x, 0.10 * abs(v) * w * 4 - dr * x * x * 0.7 + 0.016 * sin(x * 22 + wv) * abs(v), v * w), F3(0, 1, 0),
                    F2(x, v))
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
}

extension Kit {
    func fernClump(
        _ p: F3, fronds n: Int, len: Float, protos: [Int], tint: F3 = F3(1, 1, 1), facing: Float? = nil, spread: Float = TAU
    ) {
        for i in 0..<n {
            let a = (facing ?? 0) + (Float(i) + g.f()) / Float(n) * spread - (facing == nil ? 0 : spread / 2)
            s.place(
                g.pick(protos),
                M4(translation: p + F3(g.s(), 0, g.s()) * 0.012)
                    * M4(rot: Quat(F3(0, 1, 0), a) * Quat(F3(0, 0, 1), g.s() * 0.18) * Quat(F3(1, 0, 0), g.s() * 0.25))
                    * M4(scale: F3(1, 1, 1) * len * g.r(0.75, 1.15)), .fern, seed: g.f(), tint: tint * g.r(0.8, 1.2))
        }
    }
    func hosta(_ p: F3, leaves n: Int, len: Float, protos: [Int], tint: F3 = F3(1, 1, 1)) {
        for i in 0..<n {
            let a = Float(i) * 2.39996 + g.s() * 0.4, ring = Float(i) / Float(n), el = mix(1.05, 0.25, ring),
                st = len * mix(0.55, 0.75, ring), q = Quat(F3(0, 1, 0), a) * Quat(F3(0, 0, 1), el), tip = p + q.act(F3(st, 0, 0))
            let stalk = MeshData()
            Props.tube(
                [p, p + q.act(F3(st * 0.5, 0.01, 0)), tip], [0.0035, 0.0028, 0.0022], sides: 6, into: stalk, caps: false, uvY: 0.3
            )
            s.single(stalk, .fern, seed: 0.4, tint: tint)
            s.place(
                g.pick(protos),
                M4(translation: tip)
                    * M4(
                        rot: Quat(F3(0, 1, 0), a) * Quat(F3(0, 0, 1), el * 0.45 + g.s() * 0.15) * Quat(F3(1, 0, 0), g.s() * 0.25))
                    * M4(scale: F3(1, 1, 1) * len * g.r(0.8, 1.15)), .shrubLeaf, seed: g.f(), tint: tint * g.r(0.9, 1.25))
        }
    }
}

extension Shots {
    // MARK: shot 3 - stone basin with a bamboo spout in early summer
    static func waterBasin() -> Shot {
        let sc = SceneBuilder(), k = Kit(sc, seed: 41), top: Float = 0.205, bowl = F2(-0.105, -0.075), Rb: Float = 0.165,
            waterY = top - 0.0135
        let bs = F3(0.0, 0, -0.02)  // centre of the boulder
        func away(_ x: Float, _ z: Float) -> Float {
            let q = F2(x - bs.x, z - bs.z) / F2(0.43, 0.315)
            return q.len
        }
        func ground(_ x: Float, _ z: Float) -> Float {
            let b = 0.030 * fbm(F3(x * 1.7, 3.3, z * 1.7), 3) + 0.012 * pnoise(F3(x * 7, 2, z * 7))
            return b + 0.10 * sstep(-1.0, -2.6, z) + 0.16 * sstep(-3.0, -5.5, z) + 0.07 * sstep(0.7, 1.5, abs(x)) - 0.045
                * sstep(1.55, 1.1, away(x, z))
        }
        k.terrain(x: -2.4...2.4, z: -3.2...1.0, step: 0.010, ground)
        k.terrain(x: -9...9, z: -16 ... -3.15, step: 0.07, ground)
        // the basin and its water
        let stone = Props.basin(
            half: F2(0.415, 0.262), height: 0.30, bowl: bowl - F2(bs.x, bs.z), radius: Rb, depth: 0.105, seed: 4.2)
        sc.single(stone, .wetStone, seed: 0.31, tint: F3(0.74, 0.755, 0.75), a: 1, xf: M4(translation: bs + F3(0, top, 0)))
        // moss creeping up the flanks of the boulder
        for _ in 0..<260_000 {
            let v = stone.v[k.g.i(stone.v.count)], p = v.p, dn = -p.y
            if dn < 0.030 || v.u > 0.55 { continue }
            let f = fbm(p * 7 + F3(3, 1, 8), 4) + 0.30 * sstep(0.03, 0.17, dn) + 0.10 * k.g.s()
            if f < 0.155 { continue }
            sc.place(
                k.g.pick(k.g.chance(0.55) ? k.fronds : k.sprigs),
                M4(translation: bs + F3(0, top, 0) + p - v.n * 0.002)
                    * M4(rot: k.up((v.n + F3(0, 0.55, 0)).norm, yaw: k.g.f() * TAU, tilt: k.g.f() * 0.5))
                    * M4(scale: F3(1, 1, 1) * k.g.r(0.40, 0.78)), .moss, seed: k.g.f(), tint: F3(1.0, 1.02, 0.95))
        }
        let wm = MeshData(), n0 = wm.add(F3(bowl.x, waterY, bowl.y), F3(0, 1, 0))
        for i in 0...96 {
            let a = Float(i) / 96 * TAU
            wm.add(F3(bowl.x + cos(a) * (Rb + 0.012), waterY, bowl.y + sin(a) * (Rb + 0.012)), F3(0, 1, 0))
            if i > 0 { wm.tri(n0, n0 + UInt32(i), n0 + UInt32(i) + 1) }
        }
        sc.single(wm, .water, mask: RayMask.water)
        // bamboo spout resting on a post
        let tip = F3(-0.150, top + 0.108, -0.095), dir = F3(-0.66, 0.150, -0.58).norm, L: Float = 0.72, r: Float = 0.0125
        func pipe(_ rad: Float, _ a: Float, _ b: Float, inside: Bool) -> MeshData {
            let m = MeshData()
            let n = 60
            var pts: [F3] = [], rr: [Float] = []
            for i in 0...n {
                let t = mix(a, b, Float(i) / Float(n)), nd = abs(Props.fract01(t / 0.21 + 0.42) - 0.5) * 0.21
                pts.append(tip + dir * t)
                rr.append(rad * (inside ? 1 : 1 + 0.06 * exp(-nd * nd / 0.00002) - 0.02 * exp(-nd * nd / 0.0003)))
            }
            Props.tube(pts, rr, sides: 28, into: m, caps: false)
            return m
        }
        sc.single(pipe(r, 0, L, inside: false), .bambooDry, seed: 0.62, tint: F3(0.92, 1.02, 0.72))
        sc.single(pipe(r * 0.80, 0.0005, 0.12, inside: true), .bambooDry, seed: 0.2, tint: F3(0.42, 0.36, 0.26))
        let lip = MeshData()
        do {
            let u = dir.anyPerp, v = cross(dir, u)
            var l: (UInt32, UInt32)?
            for i in 0...28 {
                let a = Float(i) / 28 * TAU, e = u * cos(a) + v * sin(a), x = lip.add(tip + e * r, -dir, F2(0, 0.1)),
                    y = lip.add(tip + e * r * 0.80, -dir, F2(0, 0.1))
                if let q = l { lip.quad(q.0, q.1, y, x) }
                l = (x, y)
            }
        }
        sc.single(lip, .bambooDry, seed: 0.5, tint: F3(1.1, 1.0, 0.75))
        let post = tip + dir * 0.50
        sc.single(
            Props.culm(radius: 0.019, length: post.y + 0.13, node: 0.19, sides: 22), .bambooDry, seed: 0.1,
            tint: F3(0.85, 0.95, 0.70), xf: M4(translation: F3(post.x, -0.05, post.z)))
        let tie = MeshData()
        for j in 0..<5 {
            let a0 = Float(j) * 0.0052 - 0.010
            Props.tube(
                (0...20).map { i in
                    let a = Float(i) / 20 * TAU
                    return post + F3(cos(a) * 0.0212, a0 + 0.005 * sin(a * 2), sin(a) * 0.0212)
                }, [Float](repeating: 0.0026, count: 21), sides: 6, into: tie, caps: false)
        }
        sc.single(tie, .rope)
        // companions: lower stones, river pebbles, moss
        let stones: [(F3, F3, UInt64, Float)] = [
            (F3(0.62, 0.030, -0.42), F3(0.24, 0.115, 0.18), 97, 0.4), (F3(-0.74, 0.050, -0.30), F3(0.20, 0.15, 0.20), 83, 1.2),
            (F3(0.86, 0.12, -1.95), F3(0.30, 0.25, 0.24), 90, 0.9), (F3(-0.95, 0.13, -1.95), F3(0.34, 0.27, 0.28), 27, 2.2),
            (F3(0.14, 0.04, -1.15), F3(0.22, 0.10, 0.17), 104, 0.2),
        ]
        for t in stones {
            sc.single(
                Props.rock(size: t.1, seed: t.2, n: 130, cuts: 16, rough: 0.8), .rock, seed: Float(t.2) * 0.137,
                tint: F3(0.78, 0.82, 0.80), xf: M4(translation: t.0) * M4(rot: Quat(F3(0, 1, 0), t.3)))
        }
        let river = (0..<10).map { i in
            sc.mesh(Props.rock(size: F3(1, 0.62, 0.8), seed: UInt64(300 + i), n: 12, cuts: 5, rough: 0.12))
        }
        k.scatter(x: -0.80...0.80, z: -0.62...0.62, spacing: 0.020) { x, z in
            let d = away(x, z)
            if d < 0.93 || d > 1.50 + 0.25 * pnoise(F3(x * 5, 0, z * 5)) { return }
            let q = k.g.r(0.009, 0.020)
            sc.place(
                k.g.pick(river),
                M4(translation: F3(x, ground(x, z) + q * 0.35, z))
                    * M4(rot: k.up(F3(0, 1, 0), yaw: k.g.f() * TAU, tilt: k.g.f() * 0.4)) * M4(scale: F3(1, 1, 1) * q), .wetStone,
                seed: k.g.f(), tint: mix(F3(0.30, 0.32, 0.36), F3(0.62, 0.60, 0.56), k.g.f() * k.g.f()), a: 0)
        }
        func solid(_ x: Float, _ z: Float) -> Bool {
            for t in stones where F2((x - t.0.x) / t.1.x, (z - t.0.z) / t.1.z).len < 0.92 { return true }
            return false
        }
        let cover: (Float, Float) -> Float = { x, z in
            solid(x, z) ? 0 : sstep(1.42, 1.62, away(x, z) + 0.12 * pnoise(F3(x * 6, 5, z * 6)))
        }
        k.moss(x: -1.2...1.2, z: -1.0...0.5, scale: 1.3, ground, cover: cover)
        k.moss(x: -1.9...1.9, z: -2.6 ... -1.0, scale: 1.9, ground, cover: cover)
        k.moss(x: -4.2...4.2, z: -8 ... -2.6, scale: 4.2, ground, cover: cover)
        // ferns and hostas around the stones
        let ferns = (0..<8).map { _ in sc.mesh(Props.fern(&k.g, len: 1)) },
            hostas = (0..<6).map { _ in sc.mesh(Props.hostaLeaf(&k.g)) }
        for (p, n, l) in [
            (F3(-0.60, 0.02, -0.52), 15, Float(0.27)), (F3(0.80, 0.03, -0.72), 14, 0.26), (F3(-0.98, 0.05, -0.95), 14, 0.32),
            (F3(0.42, 0.03, -0.98), 12, 0.22), (F3(1.35, 0.08, -2.0), 14, 0.36), (F3(-0.35, 0.05, -1.65), 13, 0.26),
            (F3(-2.0, 0.1, -2.9), 14, 0.42), (F3(0.70, 0.1, -3.0), 13, 0.36),
        ] { k.fernClump(p, fronds: n, len: l, protos: ferns) }
        for (p, n, l) in [
            (F3(0.60, 0.02, -0.86), 13, Float(0.15)), (F3(-0.78, 0.03, -1.32), 14, 0.17), (F3(1.05, 0.04, -0.80), 13, 0.17),
            (F3(-1.75, 0.08, -2.35), 15, 0.22), (F3(1.9, 0.1, -2.9), 14, 0.22),
        ] { k.hosta(p, leaves: n, len: l, protos: hostas, tint: F3(1.35, 1.45, 1.2)) }
        // lantern, bamboo grove and hedges in the distance
        let lx: Float = 0.40, lz: Float = -3.55
        sc.single(
            Props.yukimiLantern(), .lantern, seed: 0.2,
            xf: M4(translation: F3(lx, ground(lx, lz) - 0.01, lz)) * M4(rot: Quat(F3(0, 1, 0), 0.25))
                * M4(scale: F3(1, 1, 1) * 0.70))
        let culms = (0..<5).map { _ in sc.mesh(Props.culm(radius: k.g.r(0.026, 0.036), length: 4.2, node: 0.30, sides: 16)) }
        for i in 0..<92 {
            let z = -4.5 - 5.5 * k.g.f(), x = -4.6 + 9.2 * (Float(i) + k.g.f()) / 70
            sc.place(
                k.g.pick(culms), M4(translation: F3(x, 0.0, z)) * M4(rot: Quat((F3(k.g.s(), 0, k.g.s())).norm, k.g.r(0, 0.06))),
                .bambooGreen, seed: k.g.f(), tint: F3(1, 1, 1) * k.g.r(0.8, 1.45))
        }
        for i in 0..<8 {
            k.shrub(
                F3(-5.0 + Float(i) * 1.45 + k.g.s() * 0.4, 0.15 + k.g.r(0, 0.20), -5.6 - k.g.r(0, 2.4)), F3(0.75, 0.42, 0.6),
                leaf: 0.035, density: 1500, tint: F3(1.2, 1.35, 0.8) * k.g.r(0.9, 1.6))
        }
        for i in 0..<9 {
            k.shrub(
                F3(-8 + Float(i) * 2.0 + k.g.s() * 0.4, 1.0 + k.g.r(0, 1.4), -12.6 + k.g.s() * 0.7), F3(1.6, 1.8, 0.9),
                leaf: 0.09, density: 300, tint: F3(1.2, 1.35, 0.8) * k.g.r(0.8, 1.6))
        }
        for i in 0..<14 {
            k.shrub(
                F3(-7.5 + Float(i) * 1.15 + k.g.s() * 0.3, 0.5 + k.g.r(0, 0.5), -11.2 + k.g.s() * 0.6), F3(1.1, 1.3, 0.8),
                leaf: 0.08, density: 420, tint: F3(1.0, 1.15, 0.7) * k.g.r(0.7, 1.4))
        }
        // green maple: one spray hanging into the picture and a canopy that dapples the light
        var Lt = LightDef()
        Lt.sunDir = F3(-0.74, 0.67, 0.05).norm
        Lt.sunE = F3(10.5, 9.6, 7.8)
        Lt.sky = 1.15
        Lt.cloud = 0.75
        let sd = Lt.sunDir
        func shadesPool(_ p: F3) -> Bool {
            let t = (p.y - top) / sd.y, q = F2(p.x - sd.x * t - 0.02, p.z - sd.z * t)
            return (q / F2(0.42, 0.27)).len < 1
        }
        k.maple(
            base: F3(-1.75, 0.02, -1.25), height: 2.7, radius: 0.075, spread: 1.15, lean: F3(0.12, 0, 0.22), leaf: 0.034,
            perTwig: 1, color: Kit.freshGreen, canopy: true
        ) { $0.y > 1.25 && pnoise($0 * 2.6 + F3(3, 7, 1)) > (shadesPool($0) ? 0.26 : 0.10) }
        do {  // a single branch of young leaves reaching in from the upper left
            func at(_ t: Float) -> F3 {
                mix(F3(-1.32, 0.675, -1.78), F3(-0.34, 0.485, -1.62), t) + F3(0, 0.05 * sin(t * PI) - 0.055 * t * t, 0)
            }
            let wood = MeshData()
            Props.tube(
                (0...24).map { at(Float($0) / 24) }, (0...24).map { mix(0.0085, 0.0018, Float($0) / 24) }, sides: 8, into: wood,
                caps: false)
            for i in 0..<40 {
                let t = 0.06 + 0.94 * (Float(i) + k.g.f()) / 40, a = at(t), sd: Float = i % 2 == 0 ? 1 : -1,
                    d = F3(0.75, -0.30 + 0.25 * k.g.s(), sd * k.g.r(0.4, 1.0)).norm, L = k.g.r(0.05, 0.13) * (1.15 - 0.5 * t),
                    b = a + d * L
                Props.tube(
                    [a, a + d * L * 0.5 + F3(0, 0.004, 0), b], [0.0020, 0.0015, 0.0010], sides: 5, into: wood, caps: false)
                sc.place(
                    k.g.pick(k.mapleSprays),
                    M4(translation: b) * M4(rot: k.up((F3(0.1, 1, 0.25) + k.g.dir() * 0.22).norm, yaw: k.g.f() * TAU))
                        * M4(scale: F3(1, 1, 1) * 0.0205 * k.g.r(0.85, 1.15)), .mapleLeaf, seed: k.g.f(),
                    tint: mix(F3(0.22, 0.42, 0.050), F3(0.48, 0.62, 0.095), k.g.f()), a: 0.2)
            }
            sc.single(wood, .bark, seed: 0.7)
        }
        k.shrub(F3(4.4, 0.4, 0.2), F3(1.1, 1.7, 2.4), leaf: 0.07, density: 160)
        k.shrub(F3(0.8, 0.0, 5.2), F3(3.2, 1.5, 1.0), leaf: 0.07, density: 120)
        // a few fallen maple leaves on the stone and moss
        for (x, z) in [(Float(0.33), Float(-0.16)), (-0.36, 0.05), (0.24, 0.17)] {
            let sz = k.g.r(0.018, 0.024)
            sc.place(
                k.g.pick(k.mapleFine),
                M4(translation: F3(x, top + 0.004 + sz * 0.14, z))
                    * M4(rot: k.up((F3(0, 1, 0) + k.g.dir() * 0.15).norm, yaw: k.g.f() * TAU)) * M4(scale: F3(1, 1, 1) * sz),
                .mapleLeaf, seed: k.g.f(), tint: Kit.freshGreen(&k.g), a: 0.5)
        }
        let cam = CameraDef(eye: F3(0.02, 0.425, 1.44), target: F3(0.0, 0.250, 0), fovY: 19.5)
        var shot = Shot(name: "water", cam: cam, light: Lt, ground: ground, scene: sc)
        shot.probe = F3(0, top + 0.09, 0)
        shot.focus = F3(0, top, 0)
        shot.area = (F2(-0.62, -0.50), F2(0.62, 0.42))
        shot.extra = [
            "exposure": [2.45], "haze": [0.0016], "leafTints": [0.17, 0.30, 0.05, 0.26, 0.38, 0.07, 0.34, 0.42, 0.08],
            "leafEvery": [12, 30], "leafSize": [0.022], "leafZone": [-1.0, 0.80, -2.6, 1.0, 1.0, -0.6], "floor": [top - 0.045],
            "spawn": [0.24, 0.06],
            "water": [bowl.x, waterY, bowl.y, Rb, 0.0125],
            "spout": [tip.x, tip.y - r * 0.8, tip.z, tip.x + dir.x * L, tip.y + dir.y * L, tip.z + dir.z * L, r],
        ]
        return shot
    }
}
