import Foundation
import simd

/// Everything the baker needs to know about one camera set-up.
struct Shot {
    var name: String
    var cam: CameraDef
    var light: LightDef
    var gobo: F4 = F4(3.2, 5.5, 0, 0)  // distance (xz) at which canopy shadows switch from live to baked
    var ground: (Float, Float) -> Float  // terrain height used for scattering
    var scene: SceneBuilder
    var probe = F3(0, 0.09, 0)  // where birds spend most of their time
    var focus = F3(0, 0.03, 0), goboExt: Float = 1.7
    var area: (lo: F2, hi: F2) = (F2(-0.95, -1.15), F2(0.95, 0.60))  // walkable rectangle (x, z)
    var extra: [String: [Float]] = [:]
    var farZ: Float = 2.4  // beyond this depth fewer samples are spent
}

/// Library of reusable prototypes, created once per scene.
final class Kit {
    let s: SceneBuilder
    var g: RNG
    init(_ s: SceneBuilder, seed: UInt64) {
        self.s = s
        g = RNG(seed)
    }
    lazy var sprigs: [Int] = (0..<24).map { _ in
        s.mesh(Props.mossSprig(&g, h: g.r(0.009, 0.016), leaf: g.r(0.0040, 0.0056), count: 30 + g.i(14)))
    }
    lazy var tallSprigs: [Int] = (0..<16).map { _ in
        s.mesh(Props.mossSprig(&g, h: g.r(0.020, 0.032), leaf: g.r(0.0062, 0.0085), count: 40 + g.i(16)))
    }
    lazy var fronds: [Int] = (0..<14).map { _ in s.mesh(Props.mossFrond(&g, len: g.r(0.016, 0.026))) }
    /// Square moss tiles that replace individual plants wherever the carpet is closed. Index = species mix * 8 + variant.
    static let tile: Float = 0.032
    lazy var mossTiles: [Int] = (0..<24).map { k in
        let mix3: Float = [0.92, 0.5, 0.08][k / 8], m = MeshData(), T = Kit.tile, n = 9
        var id: Float = 0
        for j in 0..<n {
            for i in 0..<n {
                let x = (Float(i) + g.f()) / Float(n) * T - T / 2, z = (Float(j) + g.f()) / Float(n) * T - T / 2, a = g.f() * TAU,
                    tl = Quat(F3(cos(a), 0, sin(a)), g.f() * 0.34)
                let q = tl * Quat(F3(0, 1, 0), g.f() * TAU), o = MeshData()
                if g.f() < mix3 {
                    o.append(
                        Props.mossSprig(&g, h: g.r(0.008, 0.016), leaf: g.r(0.0040, 0.0056), count: 28 + g.i(14)),
                        M4(translation: F3(x, 0, z)) * M4(rot: q))
                } else {
                    let L = g.r(0.013, 0.019)
                    o.append(
                        Props.mossFrond(&g, len: L),
                        M4(translation: F3(x, 0.0035, z)) * M4(rot: q) * M4(translation: F3(-L * 0.5, 0, 0))
                            * M4(scale: F3(1, 1.3, 1)))
                }
                for v in 0..<o.v.count { o.v[v].u = id + sat(o.v[v].u) * 0.98 }
                m.append(o)
                id += 1
            }
        }
        return s.mesh(m)
    }
    /// Disc of outward facing leaves for shrubs (unit leaf length).
    lazy var leafClusters: [Int] = (0..<8).map { _ in
        let m = MeshData()
        for k in 0..<26 {
            let d = g.disk() * 2.2, q = up((F3(0, 1, 0) + g.dir() * 0.62).norm, yaw: g.f() * TAU),
                o = Props.ovalLeaf(width: g.r(0.17, 0.24), fold: g.r(0.1, 0.5), droop: g.r(0, 0.35))
            for v in 0..<o.v.count { o.v[v].u = Float(k) + sat(o.v[v].u) * 0.98 }
            m.append(
                o,
                M4(translation: F3(d.x, -g.f() * 1.2 - 0.08 * simd_length_squared(d), d.y)) * M4(rot: q)
                    * M4(scale: F3(1, 1, 1) * g.r(0.75, 1.25)))
        }
        return s.mesh(m)
    }
    /// Layered maple sprays (unit leaf radius).
    lazy var mapleSprays: [Int] = (0..<12).map { _ in
        let m = MeshData()
        for k in 0..<13 {
            let o = Props.mapleLeaf(&g, segs: 5, curl: g.r(0.2, 0.8), stem: false), d = g.disk() * 4.2
            for v in 0..<o.v.count { o.v[v].u += Float(k + 1) * 4 }
            m.append(
                o,
                M4(translation: F3(d.x, g.s() * 0.8 - 0.035 * simd_length_squared(d), d.y))
                    * M4(rot: up((F3(0, 1, 0) + g.dir() * 0.42).norm, yaw: g.f() * TAU)) * M4(scale: F3(1, 1, 1) * g.r(0.7, 1.2)))
        }
        return s.mesh(m)
    }
    lazy var pebbles: [Int] = (0..<18).map { k in s.mesh(Props.pebble(seed: UInt64(100 + k))) }
    lazy var mapleFine: [Int] = (0..<16).map { k in s.mesh(Props.mapleLeaf(&g, segs: 40, curl: [0.25, 0.5, 0.9, 1.4][k % 4])) }
    lazy var mapleCoarse: [Int] = (0..<8).map { _ in s.mesh(Props.mapleLeaf(&g, segs: 5, curl: g.r(0.2, 0.7), stem: false)) }
    lazy var ovals: [Int] = (0..<6).map { _ in
        s.mesh(Props.ovalLeaf(width: g.r(0.17, 0.24), fold: g.r(0.1, 0.5), droop: g.r(0.0, 0.35)))
    }
    lazy var needles: [Int] = (0..<6).map { _ in
        let m = MeshData()
        var p = F3.zero, d = F3(1, 0, 0), pts = [p]
        for _ in 0..<4 {
            p += d * 0.25
            d = (d + F3(0, g.s() * 0.15, g.s() * 0.2)).norm
            pts.append(p)
        }
        Props.tube(pts, [0.02, 0.024, 0.022, 0.018, 0.008], sides: 4, into: m, caps: false)
        return s.mesh(m)
    }
    lazy var petals: [Int] = (0..<6).map { _ in s.mesh(Props.cherryPetal(cup: g.r(0.4, 1.6))) }

    // MARK: scatter helpers
    func up(_ n: F3, yaw: Float, tilt: Float = 0) -> Quat {
        let q = simd_quatf(from: F3(0, 1, 0), to: n)
        let a = g.f() * TAU
        return q * Quat(F3(cos(a), 0, sin(a)), tilt) * Quat(F3(0, 1, 0), yaw)
    }
    static func normal(_ h: (Float, Float) -> Float, _ x: Float, _ z: Float, _ e: Float = 0.004) -> F3 {
        F3(h(x - e, z) - h(x + e, z), 2 * e, h(x, z - e) - h(x, z + e)).norm
    }
    /// Jittered-grid scatter over a view-dependent area; `f` returns false to skip.
    func scatter(x: ClosedRange<Float>, z: ClosedRange<Float>, spacing: Float, _ f: (Float, Float) -> Void) {
        let nx = Int((x.upperBound - x.lowerBound) / spacing), nz = Int((z.upperBound - z.lowerBound) / spacing)
        for j in 0..<nz {
            for i in 0..<nx { f(x.lowerBound + (Float(i) + g.f()) * spacing, z.lowerBound + (Float(j) + g.f()) * spacing) }
        }
    }
    static func autumn(_ g: inout RNG) -> F3 {
        let k = g.f()
        if k < 0.42 { return mix(F3(0.62, 0.050, 0.025), F3(0.80, 0.115, 0.030), g.f()) }
        if k < 0.74 { return mix(F3(0.84, 0.20, 0.035), F3(0.90, 0.33, 0.050), g.f()) }
        if k < 0.90 { return mix(F3(0.86, 0.45, 0.070), F3(0.80, 0.56, 0.120), g.f()) }
        return mix(F3(0.36, 0.42, 0.07), F3(0.55, 0.46, 0.09), g.f())
    }
    static func freshGreen(_ g: inout RNG) -> F3 { mix(F3(0.17, 0.34, 0.045), F3(0.40, 0.52, 0.085), g.f()) }

    // MARK: composed elements
    func terrain(x: ClosedRange<Float>, z: ClosedRange<Float>, step: Float, _ h: (Float, Float) -> Float, drop: Float = 0) {
        let m = MeshData(), nx = Int((x.upperBound - x.lowerBound) / step), nz = Int((z.upperBound - z.lowerBound) / step)
        for j in 0...nz {
            for i in 0...nx {
                let px = x.lowerBound + Float(i) * step, pz = z.lowerBound + Float(j) * step
                m.add(F3(px, h(px, pz) - drop, pz), Kit.normal(h, px, pz, step))
            }
        }
        let r = UInt32(nx + 1)
        for j in 0..<UInt32(nz) {
            for i in 0..<UInt32(nx) {
                let a = j * r + i
                m.quad(a, a + 1, a + r + 1, a + r)
            }
        }
        s.single(m, .soil)
    }
    /// Dome shrub covered in small outward facing leaves.
    func shrub(_ c: F3, _ r: F3, leaf: Float, density: Float, tint: F3 = F3(1, 1, 1), mask: UInt32 = RayMask.solid) {
        let sd = g.r(0, 90)
        func rr(_ d: F3) -> Float { 1 + 0.10 * pnoise(d * 2.2 + F3(sd, 0, 0)) + 0.05 * pnoise(d * 6 + F3(sd, 3, 0)) }
        s.single(
            Props.cubeSphere(24) { d in c + d * r * (rr(d) - leaf * 3.2 / r.x) }, .shrubLeaf, seed: 0.1,
            tint: F3(0.10, 0.12, 0.08))
        // jittered spiral instead of pure chance, so no bald spots appear
        let n = Int(density * 2 * PI * r.x * r.z * 1.4 / 13)
        for k in 0..<n {
            let hy = 1 - (Float(k) + g.f()) / Float(n) * 1.22, an = Float(k) * 2.3999632 + g.s() * 0.5,
                hr = sqrt(max(0, 1 - hy * hy))
            let d = F3(cos(an) * hr, hy, sin(an) * hr)
            let p = c + d * r * rr(d), nn = (d / r).norm
            s.place(
                g.pick(leafClusters),
                M4(translation: p) * M4(rot: up((nn + g.dir() * 0.25).norm, yaw: g.f() * TAU))
                    * M4(scale: F3(1, 1, 1) * leaf * g.r(0.85, 1.15)), .shrubLeaf, seed: g.f(), tint: tint * g.r(0.75, 1.3),
                mask: mask)
        }
    }
    /// Maple tree with leaves in layered sprays.
    func maple(
        base: F3, height: Float, radius: Float, spread: Float = 1.0, levels: Int = 3, lean: F3 = .zero, leaf: Float = 0.030,
        perTwig: Int = 1, color: (inout RNG) -> F3, canopy: Bool, clip: ((F3) -> Bool)? = nil
    ) {
        let (wood, tw) = Props.tree(&g, base: base, height: height, radius: radius, spread: spread, levels: levels, lean: lean)
        s.single(wood, .bark)
        for t in tw {
            if let c = clip, !c(t.p) { continue }
            for _ in 0..<perTwig {
                let p = t.p + g.dir() * leaf * 1.2
                s.place(
                    g.pick(mapleSprays),
                    M4(translation: p) * M4(rot: up((F3(0, 1, 0) + g.dir() * 0.30).norm, yaw: g.f() * TAU))
                        * M4(scale: F3(1, 1, 1) * leaf * g.r(0.8, 1.15)), .mapleLeaf, seed: g.f(), tint: color(&g), a: g.f(),
                    mask: canopy ? RayMask.canopy(t.group) : RayMask.solid)
            }
        }
    }
    /// Split-bamboo screen (kenninji-gaki) along +x.
    func bambooFence(origin: F3, length: Float, height: Float, yaw: Float = 0, rails: [Float] = [0.13, 0.50, 0.87]) {
        let q = Quat(F3(0, 1, 0), yaw),
            slat = (0..<6).map { _ in s.mesh(Props.culm(radius: 0.021, length: height, half: true, sides: 14)) }
        var x: Float = 0
        while x < length {
            let w = g.r(0.92, 1.06)
            s.place(
                g.pick(slat),
                M4(translation: origin + q.act(F3(x, g.s() * 0.008, g.s() * 0.003)))
                    * M4(rot: q * Quat(F3(0, 0, 1), g.s() * 0.004)) * M4(scale: F3(w, 1, w)), .bambooDry, seed: g.f(),
                tint: F3(1, 1, 1) * g.r(0.82, 1.10) * (1 + 0.42 * pnoise(F3(x * 3.1, 7, yaw)))
                    * F3(1, 1 + 0.05 * pnoise(F3(x * 5, 1, 0)), 1))
            x += 0.041 * w
        }
        let rail = s.mesh(Props.culm(radius: 0.030, length: length, half: true, node: 0.33, sides: 18)), back = MeshData()
        _ = Props.box(F3(length, height, 0.02), into: back, at: F3(length / 2, height / 2, -0.03))
        s.single(back, .darkWood, xf: M4(translation: origin) * M4(rot: q))
        let knot = s.mesh(
            {
                let m = MeshData()
                for k in 0..<3 {
                    let r: Float = 0.036,
                        pts = (0...16).map { j -> F3 in
                            let a = Float(j) / 16 * TAU
                            return F3(Float(k) * 0.006 - 0.006, sin(a) * r, cos(a) * r * 0.75)
                        }
                    Props.tube(pts, [Float](repeating: 0.0033, count: 17), sides: 6, into: m, caps: false)
                }
                for sg in [Float(-1), 1] {
                    let pts = (0...8).map { j -> F3 in
                        let t = Float(j) / 8
                        return F3(sg * 0.02 * sin(t * 3), -0.03 - 0.055 * t, 0.034 + 0.01 * sin(t * 4))
                    }
                    Props.tube(pts, [Float](repeating: 0.0028, count: 9), sides: 5, into: m)
                }
                return m
            }())
        for (k, r) in rails.enumerated() {
            let y = height * r
            // culm runs along +y; lay it along +x with the round side facing the viewer (+z)
            s.place(
                rail, M4(translation: origin + q.act(F3(0, y, 0.018))) * M4(rot: q * Quat(F3(0, 0, 1), -.pi / 2)), .bambooDry,
                seed: g.f(), tint: F3(1.05, 1, 0.92))
            var kx: Float = 0.12 + (k % 2 == 0 ? 0 : 0.16)
            while kx < length {
                s.place(knot, M4(translation: origin + q.act(F3(kx, y, 0.022))) * M4(rot: q), .rope)
                kx += 0.33
            }
        }
        s.place(
            s.mesh(Props.culm(radius: 0.042, length: length, node: 0.36, sides: 20)),
            M4(translation: origin + q.act(F3(0, height + 0.012, 0))) * M4(rot: q * Quat(F3(0, 0, 1), -.pi / 2)), .bambooDry,
            seed: 0.3, tint: F3(1, 0.96, 0.88))
    }
    /// Moss carpet: merged tiles where the carpet is closed, individual plants along edges and bare spots.
    func moss(
        x xr: ClosedRange<Float>, z zr: ClosedRange<Float>, scale: Float, _ h: (Float, Float) -> Float,
        cover: (Float, Float) -> Float, sink: Float = 0.003
    ) {
        let T = Kit.tile * scale, nx = Int(((xr.upperBound - xr.lowerBound) / T).rounded(.up)),
            nz = Int(((zr.upperBound - zr.lowerBound) / T).rounded(.up)), sp = 0.0036 * scale
        func species(_ x: Float, _ z: Float) -> Float { pnoise(F3(x * 5.5, 40, z * 5.5)) + 0.35 * pnoise(F3(x * 19, 4, z * 19)) }
        func height(_ x: Float, _ z: Float) -> Float { 0.72 + 0.55 * (pnoise(F3(x * 14, 11, z * 14)) * 0.5 + 0.5) }
        for j in 0..<nz {
            for i in 0..<nx {
                let x0 = xr.lowerBound + Float(i) * T, z0 = zr.lowerBound + Float(j) * T, cx = x0 + T / 2, cz = z0 + T / 2
                var lo: Float = 1, hi: Float = 0
                for b in 0..<4 {
                    for a in 0..<4 {
                        let c = cover(x0 + T * Float(a) / 3, z0 + T * Float(b) / 3)
                        lo = min(lo, c)
                        hi = max(hi, c)
                    }
                }
                if hi <= 0.01 { continue }
                if lo > 0.96 {
                    let mixv = species(cx, cz) + g.s() * 0.16, cls = mixv > 0.10 ? 0 : (mixv > -0.14 ? 1 : 2),
                        n = Kit.normal(h, cx, cz, T * 0.4)
                    let q = simd_quatf(from: F3(0, 1, 0), to: n) * Quat(F3(0, 1, 0), Float(g.i(4)) * .pi / 2)
                    s.place(
                        mossTiles[cls * 8 + g.i(8)],
                        M4(translation: F3(cx, h(cx, cz) - sink * scale, cz)) * M4(rot: q)
                            * M4(scale: F3(g.chance(0.5) ? -scale : scale, scale * height(cx, cz), scale)), .moss, seed: g.f())
                } else {
                    let m = Int((T / sp).rounded())
                    for b in 0..<m {
                        for a in 0..<m {
                            let x = x0 + (Float(a) + g.f()) * sp, z = z0 + (Float(b) + g.f()) * sp, c = cover(x, z)
                            if g.f() > c { continue }
                            let n = Kit.normal(h, x, z, 0.006), y = h(x, z) - sink * scale,
                                hs = height(x, z) * scale * mix(0.65, 1, sat(c))
                            if species(x, z) + g.s() * 0.12 > 0.02 {
                                s.place(
                                    g.pick(sprigs),
                                    M4(translation: F3(x, y, z))
                                        * M4(rot: up(mix(n, F3(0, 1, 0), 0.5).norm, yaw: g.f() * TAU, tilt: g.f() * 0.34))
                                        * M4(scale: F3(1, 1, 1) * hs * g.r(0.8, 1.2)), .moss, seed: g.f())
                            } else {
                                s.place(
                                    g.pick(fronds),
                                    M4(translation: F3(x, y + 0.0035 * scale, z))
                                        * M4(rot: up(n, yaw: g.f() * TAU, tilt: g.f() * 0.5))
                                        * M4(scale: F3(1, 1.3, 1) * hs * g.r(0.8, 1.25)), .moss, seed: g.f(),
                                    tint: F3(1.12, 1.02, 0.9))
                            }
                        }
                    }
                }
            }
        }
    }
    /// Leaves, twigs and grit lying on a surface.
    func litter(
        x: ClosedRange<Float>, z: ClosedRange<Float>, leaves: Int, bits: Int, _ h: (Float, Float) -> Float,
        color: (inout RNG) -> F3, leafSize: Float = 0.027, lift: Float = 0.006
    ) {
        for _ in 0..<leaves {
            let px = g.r(x.lowerBound, x.upperBound), pz = g.r(z.lowerBound, z.upperBound),
                n = (Kit.normal(h, px, pz, 0.02) + g.dir() * 0.22).norm
            let flip: Float = g.chance(0.4) ? -1 : 1, sz = leafSize * g.r(0.72, 1.18)
            s.place(
                g.pick(mapleFine),
                M4(translation: F3(px, h(px, pz) + lift + sz * 0.16, pz)) * M4(rot: up(n * flip, yaw: g.f() * TAU))
                    * M4(scale: F3(1, 1, 1) * sz), .mapleLeaf, seed: g.f(), tint: color(&g), a: g.r(0.3, 1))
        }
        for _ in 0..<bits {
            let px = g.r(x.lowerBound, x.upperBound), pz = g.r(z.lowerBound, z.upperBound), L = g.r(0.004, 0.022),
                n = (Kit.normal(h, px, pz, 0.02) + g.dir() * 0.25).norm
            s.place(
                g.pick(needles),
                M4(translation: F3(px, h(px, pz) + lift * 0.8 + 0.001, pz)) * M4(rot: up(n, yaw: g.f() * TAU))
                    * M4(scale: F3(L, L * g.r(0.6, 1.6), L * g.r(0.6, 1.6))), .debris, seed: g.f())
        }
    }
}

enum Shots {
    static let names = ["moss", "sand", "water"]
    static func make(_ name: String) -> Shot {
        switch name {
        case "sand": return sandGarden()
        case "water": return waterBasin()
        default: return mossGarden()
        }
    }

    // MARK: shot 1 - moss garden with stepping stones in autumn
    static func mossGarden() -> Shot {
        let sc = SceneBuilder(), k = Kit(sc, seed: 7)
        // stepping stones: centre x/z, half sizes, yaw, height of the top above datum
        let stones: [(x: Float, z: Float, sx: Float, sz: Float, yaw: Float, top: Float, seed: Float)] = [
            (0.045, 0.02, 0.215, 0.165, 0.12, 0.022, 3.0), (-0.44, -0.40, 0.20, 0.17, 0.9, 0.020, 11.0),
            (0.30, -0.78, 0.24, 0.19, -0.35, 0.022, 21.0),
            (-0.16, -1.36, 0.25, 0.20, 0.4, 0.024, 31.0), (0.36, -1.98, 0.24, 0.21, 1.2, 0.026, 41.0),
            (-0.12, -2.65, 0.27, 0.22, 0.2, 0.028, 51.0), (0.30, -3.35, 0.27, 0.23, 0.7, 0.03, 61.0),
        ]
        func base(_ x: Float, _ z: Float) -> Float {
            let mound = 0.030 * fbm(F3(x * 1.9, 0.3, z * 1.9), 3) + 0.012 * pnoise(F3(x * 7.5, 2, z * 7.5))
            let back = 0.16 * sstep(1.0, 3.6, abs(x + 0.1 * z)) * sstep(0.2, -2.5, z) + 0.10 * sstep(-3.8, -7, z)
            return mound + back
        }
        func stoneDist(_ x: Float, _ z: Float) -> Float {  // <1 inside a stone footprint
            var d: Float = 9
            for st in stones {
                let dx = x - st.x, dz = z - st.z, c = cos(st.yaw), s = sin(st.yaw), u = (c * dx - s * dz) / st.sx,
                    v = (s * dx + c * dz) / st.sz
                d = min(d, sqrt(u * u + v * v))
            }
            return d
        }
        func ground(_ x: Float, _ z: Float) -> Float {
            let d = stoneDist(x, z)
            return base(x, z) - 0.030 * sstep(1.02, 0.80, d) + 0.006 * sstep(1.45, 1.10, d) * sstep(0.95, 1.08, d)
        }
        k.terrain(x: -2.2...2.2, z: -3.2...1.0, step: 0.008, ground)
        k.terrain(x: -10...10, z: -17 ... -3.15, step: 0.07, ground)
        for st in stones {
            sc.single(
                Props.steppingStone(
                    size: F3(st.sx, 0.075, st.sz), seed: st.seed, rings: st.z > -1 ? 420 : 200, segs: st.z > -1 ? 900 : 400),
                .stone, seed: st.seed * 0.17, tint: F3(1, 1, 1) * mix(0.86, 1.06, Props.fract01(st.seed * 0.37)),
                xf: M4(translation: F3(st.x, base(st.x, st.z) + st.top, st.z)) * M4(rot: Quat(F3(0, 1, 0), st.yaw)))
        }

        let cover: (Float, Float) -> Float = { x, z in
            let d = stoneDist(x, z)
            if d < 0.93 { return 0 }
            let bare = sstep(0.36, 0.62, fbm(F3(x * 3.1, 60, z * 3.1), 4) + 0.12)
            return (1 - 0.9 * bare) * sstep(0.93, 1.0, d)
        }
        k.moss(x: -0.95...0.95, z: -0.75...0.62, scale: 0.92, ground, cover: cover)
        k.moss(x: -1.6...1.6, z: -1.9 ... -0.75, scale: 1.25, ground, cover: cover)
        k.moss(x: -2.6...2.6, z: -4.6 ... -1.9, scale: 2.2, ground, cover: cover)
        k.moss(x: -5...5, z: -10 ... -4.6, scale: 4.6, ground, cover: cover)
        // top height including the stones, for loose leaves
        func top(_ x: Float, _ z: Float) -> Float {
            var y = ground(x, z) + 0.006
            for st in stones {
                let dx = x - st.x, dz = z - st.z, c = cos(st.yaw), s = sin(st.yaw), u = (c * dx - s * dz) / st.sx,
                    v = (s * dx + c * dz) / st.sz
                if u * u + v * v < 0.86 { y = max(y, base(st.x, st.z) + st.top) }
            }
            return y
        }
        k.litter(x: -0.9...0.9, z: -1.3...0.5, leaves: 46, bits: 900, top, color: Kit.autumn)
        k.litter(x: -2.2...2.2, z: -5 ... -1.3, leaves: 260, bits: 300, top, color: Kit.autumn)
        // rocks and lantern
        sc.single(
            Props.rock(size: F3(0.36, 0.30, 0.28), seed: 5, n: 110), .rock, seed: 0.3,
            xf: M4(translation: F3(-1.22, 0.12, -2.3)) * M4(rot: Quat(F3(0, 1, 0), 0.6)))
        sc.single(
            Props.rock(size: F3(0.22, 0.16, 0.2), seed: 9, n: 90), .rock, seed: 0.5,
            xf: M4(translation: F3(-0.86, 0.05, -1.95)) * M4(rot: Quat(F3(0, 1, 0), 1.6)))
        sc.single(
            Props.rock(size: F3(0.52, 0.42, 0.40), seed: 14, n: 110), .rock, seed: 0.8,
            xf: M4(translation: F3(1.65, 0.16, -3.5)) * M4(rot: Quat(F3(0, 1, 0), 2.2)))
        let lx: Float = -0.62, lz: Float = -4.3
        sc.single(
            Props.yukimiLantern(), .lantern, seed: 0.2,
            xf: M4(translation: F3(lx, ground(lx, lz) + 0.02, lz)) * M4(rot: Quat(F3(0, 1, 0), 0.25))
                * M4(scale: F3(1, 1, 1) * 1.02))
        // clipped azaleas
        k.shrub(F3(1.10, 0.02, -4.7), F3(0.62, 0.46, 0.55), leaf: 0.020, density: 5200)
        k.shrub(F3(2.15, 0.05, -5.4), F3(0.80, 0.66, 0.7), leaf: 0.022, density: 4200, tint: F3(1.15, 1.1, 0.9))
        k.shrub(F3(-1.95, 0.05, -5.0), F3(0.75, 0.52, 0.6), leaf: 0.020, density: 4600)
        k.shrub(F3(-3.2, 0.05, -5.8), F3(0.95, 0.8, 0.8), leaf: 0.024, density: 3200, tint: F3(0.9, 1, 0.9))
        // fence and trees behind
        k.bambooFence(origin: F3(-4.6, 0.08, -6.9), length: 9.2, height: 0.74)
        for t in [
            (Float(-2.35), Float(-7.9), Float(2.3)), (0.95, -8.6, 2.5), (2.9, -8.0, 2.2), (-0.6, -10.2, 2.8), (4.4, -10.0, 2.8),
            (-4.6, -9.8, 2.8),
        ] {
            k.maple(
                base: F3(t.0, 0.05, t.1), height: t.2, radius: 0.06, spread: 1.15, lean: F3(k.g.s() * 0.25, 0, 0.1), leaf: 0.040,
                color: Kit.autumn, canopy: false)
        }
        for i in 0..<8 {
            k.shrub(
                F3(-5.4 + Float(i) * 1.55 + k.g.s() * 0.4, 0.2 + k.g.r(0, 0.3), -9.4 + k.g.s() * 0.6), F3(0.95, 0.75, 0.7),
                leaf: 0.035, density: 1500, tint: F3(1.15, 1.15, 0.8) * k.g.r(0.9, 1.5))
        }
        for i in 0..<9 {
            k.shrub(
                F3(-8 + Float(i) * 2.0 + k.g.s() * 0.4, 1.0 + k.g.r(0, 1.2), -13.6 + k.g.s() * 0.7), F3(1.5, 1.7, 0.9),
                leaf: 0.085, density: 330, tint: F3(1.0, 1.1, 0.8) * k.g.r(0.9, 1.7))
        }
        // overhead canopy that dapples the light
        var L = LightDef()
        L.sunDir = F3(-0.80, 0.68, -0.36).norm
        let sd = L.sunDir
        /// True for foliage whose shadow would fall on the spot where the birds spend most of their time.
        func shadesPool(_ p: F3) -> Bool {
            let t = (p.y - 0.07) / sd.y, q = F2(p.x - sd.x * t - 0.02, p.z - sd.z * t - 0.01)
            return (q / F2(0.40, 0.24)).len < 1
        }
        k.maple(
            base: F3(-1.75, 0.02, -1.55), height: 2.6, radius: 0.075, spread: 1.15, lean: F3(0.10, 0, 0.32), leaf: 0.034,
            perTwig: 1, color: Kit.autumn, canopy: true
        ) { $0.y > 1.15 && pnoise($0 * 2.6 + F3(3, 7, 1)) > (shadesPool($0) ? 0.24 : -0.04) }
        // a maple reaching into the upper right corner
        k.maple(
            base: F3(1.62, 0.02, -4.15), height: 1.18, radius: 0.034, spread: 1.2, lean: F3(-0.22, 0, 0.12), leaf: 0.031,
            perTwig: 2, color: { mix(F3(0.70, 0.060, 0.026), F3(0.90, 0.25, 0.040), $0.f()) }, canopy: false)
        // the house and trees behind the camera keep the light directional
        let house = MeshData()
        _ = Props.box(F3(14, 3.4, 0.2), into: house, at: F3(0, 1.7, 3.6))
        _ = Props.box(F3(14, 0.10, 1.7), into: house, at: F3(0, 2.65, 2.9))
        _ = Props.box(F3(14, 0.06, 1.0), into: house, at: F3(0, 0.45, 3.1))
        sc.single(house, .darkWood, tint: F3(1.6, 1.5, 1.4))
        k.shrub(F3(4.2, 0.4, 0.2), F3(1.1, 1.9, 2.4), leaf: 0.07, density: 160)
        k.shrub(F3(-5.2, 0.2, 1.4), F3(1.2, 1.3, 1.6), leaf: 0.07, density: 160)
        let cam = CameraDef(eye: F3(0.02, 0.175, 1.28), target: F3(0.0, 0.112, 0), fovY: 19.5)
        return Shot(name: "moss", cam: cam, light: L, ground: ground, scene: sc)
    }
}
