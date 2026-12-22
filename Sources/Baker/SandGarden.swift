import Foundation
import simd

// MARK: props that only the spring garden needs
extension Props {
    /// One cherry flower of unit petal length facing +y. Petals use uv relative to their base, stamens uv.x > 3, stalk and calyx uv.x < -3.
    static func cherryFlower(_ g: inout RNG, into m: MeshData, at c: F3, dir d: F3, open: Float, fine: Bool) {
        let q0 = simd_quatf(from: F3(0, 1, 0), to: d) * Quat(F3(0, 1, 0), g.f() * TAU),
            petal = cherryPetal(cup: g.r(0.5, 1.5), n: fine ? 6 : 3, k: fine ? 4 : 2)
        for i in 0..<5 {
            let el = mix(1.25, 0.32, open) + g.s() * 0.10,
                q = q0 * Quat(F3(0, 1, 0), Float(i) / 5 * TAU + g.s() * 0.10) * Quat(F3(0, 0, 1), el)
            m.append(
                petal,
                M4(translation: c) * M4(rot: q) * M4(translation: F3(0.03, 0, 0)) * M4(scale: F3(1, 1, 1.12) * g.r(0.93, 1.05)))
        }
        // stamens: thin blades that end in a small anther
        for _ in 0..<(fine ? 18 : 6) {
            let a = g.f() * TAU, t = g.r(0.08, 0.55), e = (q0.act(F3(cos(a) * t, 1, sin(a) * t))).norm, s = e.anyPerp,
                L = g.r(0.30, 0.52), w: Float = fine ? 0.010 : 0.018
            let a0 = m.add(c - s * w, s, F2(4, 0)), a1 = m.add(c + s * w, s, F2(4, 0)),
                b1 = m.add(c + e * L + s * w, s, F2(4, 0.7)), b0 = m.add(c + e * L - s * w, s, F2(4, 0.7))
            m.quad(a0, a1, b1, b0)
            let tp = c + e * (L + 0.02), r: Float = fine ? 0.030 : 0.045, u = cross(e, s)
            let x = [s * r, u * r, s * -r, u * -r].map { m.add(tp + $0, $0.norm, F2(4, 1)) }, top = m.add(tp + e * r, e, F2(4, 1))
            for k in 0..<4 { m.tri(x[k], x[(k + 1) % 4], top) }
        }
    }
    /// Umbel of flowers around a short spur, in units of the petal length.
    static func cherryCluster(_ g: inout RNG, flowers: Int, fine: Bool) -> MeshData {
        let m = MeshData()
        for k in 0..<flowers {
            let hy = 1 - (Float(k) + g.f()) / Float(flowers) * 1.75, an = Float(k) * 2.39996 + g.s() * 0.4,
                hr = sqrt(max(0, 1 - hy * hy)), d = (F3(cos(an) * hr, hy, sin(an) * hr) + g.dir() * 0.15).norm, L = g.r(1.0, 1.9),
                bend = F3(g.s(), -0.5, g.s()) * 0.20, p = d * L + bend
            tube(
                [.zero, d * L * 0.5 + bend * 0.2, p - d * 0.14, p], [0.030, 0.026, 0.050, 0.085], sides: 4, into: m, caps: false,
                uvY: 0)
            let n = 4 * 5
            for i in (m.v.count - n)..<m.v.count { m.v[i].u = -4 }
            cherryFlower(
                &g, into: m, at: p, dir: (d + g.dir() * 0.25).norm, open: g.chance(0.10) ? 0.1 : g.r(0.7, 1.05), fine: fine)
        }
        return m
    }
    /// Tiled cap of a garden wall running along +x, origin at the middle of the wall top. Returns tiles and rafters.
    static func tileCap(length: Float, half: Float, rise: Float, pitch: Float = 0.088) -> (MeshData, MeshData) {
        let t = MeshData(), w = MeshData(), cols = Int(length / pitch), courses = 4
        func slope(_ s: Float) -> (y: Float, z: Float) { (rise * (1 - s) * (1 - 0.22 * s), 0.02 + (half - 0.02) * s) }
        for sg in [Float(1), -1] {
            for c in 0..<cols {
                let x0 = Float(c) * pitch
                for k in 0..<courses {
                    let a = slope(Float(k) / Float(courses)), b = slope(Float(k + 1) / Float(courses)),
                        n = F3(0, half, rise * sg).norm
                    // concave pan tile with a small step at its lower edge
                    var prev: [UInt32]? = nil
                    for j in 0...6 {
                        let v = Float(j) / 6, sag = 0.010 * (4 * (v - 0.5) * (v - 0.5) - 1), x = x0 + v * pitch,
                            nn = (n + F3(-(v - 0.5) * 0.9, 0, 0)).norm
                        let r = [
                            m3(x, a.y + sag, a.z * sg, nn), m3(x, b.y + sag + 0.008, b.z * sg, nn),
                            m3(x, b.y + sag + 0.008, b.z * sg, F3(0, 0, sg)), m3(x, b.y + sag - 0.002, b.z * sg, F3(0, 0, sg)),
                        ].map { t.add($0.0, $0.1) }
                        if let p = prev {
                            t.quad(p[0], p[1], r[1], r[0])
                            t.quad(p[2], p[3], r[3], r[2])
                        }
                        prev = r
                    }
                    // half-round cover tile
                    var last: [UInt32]? = nil
                    for j in 0...8 {
                        let an = Float(j) / 8 * PI, ca = cos(an), sa = sin(an), r0: Float = 0.0205, r1: Float = 0.0235,
                            nn = (F3(ca, sa, 0) + n * 0.2).norm
                        let r = [
                            m3(x0 + ca * r0, a.y + 0.004 + sa * r0, a.z * sg, nn),
                            m3(x0 + ca * r1, b.y + 0.006 + sa * r1, b.z * sg, nn),
                            m3(x0 + ca * r1, b.y + 0.006 + sa * r1, b.z * sg, F3(0, 0, sg)),
                            m3(x0 + ca * 0.012, b.y + 0.006 + sa * 0.012, b.z * sg, F3(0, 0, sg)),
                        ].map { t.add($0.0, $0.1) }
                        if let p = last {
                            t.quad(p[0], p[1], r[1], r[0])
                            t.quad(p[2], p[3], r[3], r[2])
                        }
                        last = r
                    }
                }
                // round end tile and drip edge
                let e = slope(1), ec = F3(x0, e.y + 0.004, (half + 0.012) * sg), seg = 18
                for (r0, r1, dz) in [(Float(0), Float(0.012), Float(0.004)), (0.012, 0.019, 0.0), (0.019, 0.0265, 0.005)] {
                    var l: (UInt32, UInt32)? = nil
                    for j in 0...seg {
                        let an = Float(j) / Float(seg) * TAU, d = F3(cos(an), sin(an), 0),
                            i0 = t.add(ec + d * r0 + F3(0, 0, dz * sg), F3(0, 0, sg)),
                            i1 = t.add(ec + d * r1 + F3(0, 0, dz * sg), F3(0, 0, sg))
                        if let q = l { t.quad(q.0, q.1, i1, i0) }
                        l = (i0, i1)
                    }
                }
                var l: (UInt32, UInt32)? = nil
                for j in 0...seg {
                    let an = Float(j) / Float(seg) * TAU, d = F3(cos(an), sin(an), 0),
                        i0 = t.add(ec + d * 0.0265 + F3(0, 0, 0.005 * sg), d),
                        i1 = t.add(ec + d * 0.0265 - F3(0, 0, 0.05 * sg), d)
                    if let q = l { t.quad(q.0, q.1, i1, i0) }
                    l = (i0, i1)
                }
                _ = box(F3(pitch - 0.048, 0.024, 0.008), into: t, at: F3(x0 + pitch / 2, e.y - 0.014, half * sg))
            }
            var x: Float = 0.04
            while x < length {
                let a = slope(0.1), b = slope(1), d = F3(0, b.y - a.y, (b.z - a.z) * sg), L = d.len
                _ = box(
                    F3(0.022, 0.026, L), into: w, at: F3(x, (a.y + b.y) / 2 - 0.040, (a.z + b.z) / 2 * sg),
                    rot: simd_quatf(from: F3(0, 0, 1), to: d.norm))
                x += 0.105
            }
            _ = box(F3(length, 0.018, 0.020), into: w, at: F3(length / 2, -0.026, (half - 0.012) * sg))
        }
        for (k, wd) in [Float(0.115), 0.100, 0.086].enumerated() {
            _ = box(F3(length, 0.014, wd), bevel: 0.003, into: t, at: F3(length / 2, rise + 0.004 + Float(k) * 0.016, 0))
        }
        var x: Float = 0
        while x < length {
            tube(
                [
                    F3(x, rise + 0.052, 0), F3(x + 0.150, rise + 0.052, 0), F3(x + 0.152, rise + 0.052, 0),
                    F3(x + 0.170, rise + 0.052, 0),
                ], [0.031, 0.031, 0.027, 0.027], sides: 14, into: t)
            x += 0.170
        }
        return (t, w)
    }
    @inline(__always) private static func m3(_ x: Float, _ y: Float, _ z: Float, _ n: F3) -> (F3, F3) { (F3(x, y, z), n) }
}

extension Kit {
    /// Plastered earth wall with a tiled cap (tsuiji-bei), front facing +z.
    func earthWall(origin o: F3, length L: Float, height H: Float, tint: F3) {
        let foot = MeshData()
        var x: Float = 0
        while x < L {
            let w = g.r(0.24, 0.50)
            _ = Props.box(F3(w - 0.008, 0.13, 0.30), bevel: 0.010, into: foot, at: F3(x + w / 2, 0.035, g.s() * 0.004))
            x += w
        }
        s.single(foot, .stone, seed: 0.4, tint: F3(0.92, 0.92, 0.94), xf: M4(translation: o))
        s.single(
            Props.box(F3(L, H, 0.22), bevel: 0.004, at: F3(L / 2, 0.10 + H / 2, 0)), .plaster, tint: tint, xf: M4(translation: o))
        let lines = MeshData()
        for k in 0..<5 {
            _ = Props.box(
                F3(L, 0.0085, 0.006), bevel: 0.001, into: lines, at: F3(L / 2, 0.10 + H * (0.14 + 0.18 * Float(k)), 0.111))
        }
        s.single(lines, .tint, tint: F3(0.95, 0.93, 0.88), xf: M4(translation: o))
        let wood = MeshData()
        x = 0.35
        while x < L {
            _ = Props.box(F3(0.055, H, 0.02), into: wood, at: F3(x, 0.10 + H / 2, 0.112))
            x += 1.18
        }
        _ = Props.box(F3(L, 0.045, 0.27), into: wood, at: F3(L / 2, 0.10 + H + 0.022, 0))
        let (tiles, raft) = Props.tileCap(length: L, half: 0.235, rise: 0.135)
        s.single(wood, .darkWood, tint: F3(1.5, 1.4, 1.3), a: 0.5, xf: M4(translation: o))
        s.single(raft, .darkWood, tint: F3(1.6, 1.5, 1.4), a: 0.5, xf: M4(translation: o + F3(0, 0.10 + H + 0.085, 0)))
        s.single(tiles, .tile, seed: 0.3, xf: M4(translation: o + F3(0, 0.10 + H + 0.085, 0)))
    }
    /// Loose gravel following a height function, in jittered layers.
    func gravel(
        x: ClosedRange<Float>, z: ClosedRange<Float>, spacing: Float, size: ClosedRange<Float>, layers: Int = 2,
        _ h: (Float, Float) -> Float, tint: F3 = F3(1, 1, 1), keep: (Float, Float) -> Bool
    ) {
        for l in 0..<layers {
            let sink = Float(layers - 1 - l) * spacing * 0.42
            scatter(x: x, z: z, spacing: spacing) { px, pz in
                if !keep(px, pz) { return }
                let k = g.f(), r = mix(size.lowerBound, size.upperBound, k * k), v = g.r(0.90, 1.08)
                s.place(
                    g.pick(pebbles),
                    M4(translation: F3(px, h(px, pz) - sink + r * 0.25, pz)) * M4(rot: Quat(g.dir(), g.f() * TAU))
                        * M4(scale: F3(1, 1, 1) * r), .gravel, seed: g.f(), tint: tint * v)
            }
        }
    }
    func cherryClusters(fine: Bool, count: Int, flowers: ClosedRange<Int>) -> [Int] {
        (0..<count).map { _ in s.mesh(Props.cherryCluster(&g, flowers: flowers.lowerBound + g.i(flowers.count), fine: fine)) }
    }
    /// Tree in full bloom; `petal` is the petal length in metres.
    func cherryTree(
        base: F3, height: Float, radius: Float, lean: F3 = .zero, petal: Float, perTwig: Int, clusters: [Int],
        canopy: Bool = false, clip: ((F3) -> Bool)? = nil
    ) {
        let (wood, tw) = Props.tree(&g, base: base, height: height, radius: radius, spread: 1.15, levels: 3, lean: lean)
        s.single(wood, .bark, tint: F3(0.9, 0.9, 0.95))
        for t in tw {
            if let c = clip, !c(t.p) { continue }
            for _ in 0..<perTwig {
                let p = t.p + g.dir() * petal * 3.2
                s.place(
                    g.pick(clusters),
                    M4(translation: p) * M4(rot: Quat(g.dir(), g.f() * TAU)) * M4(scale: F3(1, 1, 1) * petal * g.r(0.85, 1.15)),
                    .petal, seed: g.f(), tint: mix(F3(1, 0.97, 0.98), F3(0.98, 0.88, 0.92), g.f()),
                    mask: canopy ? RayMask.canopy(t.group) : RayMask.solid)
            }
        }
    }
    /// Long drooping twigs set with flowers.
    func weepingStrand(from p0: F3, dir: F3, length: Float, petal: Float, clusters: [Int], flat: Float = 0.10) {
        var p = p0, d = dir.norm, pts = [p], n = 0
        let step: Float = 0.02, total = Int(length / step)
        for _ in 0..<total {
            d = (d + F3(g.s() * 0.05, -flat, g.s() * 0.05)).norm
            p += d * step
            pts.append(p)
        }
        let wood = MeshData()
        Props.tube(pts, pts.indices.map { mix(0.0036, 0.0010, Float($0) / Float(pts.count)) }, sides: 6, into: wood, caps: false)
        s.single(wood, .bark, seed: g.f(), tint: F3(0.75, 0.62, 0.55))
        while n < pts.count {
            let k = Float(n) / Float(pts.count), q = pts[n] + g.dir() * petal * 0.5
            s.place(
                g.pick(clusters),
                M4(translation: q) * M4(rot: Quat(g.dir(), g.f() * TAU))
                    * M4(scale: F3(1, 1, 1) * petal * mix(1.05, 0.75, k) * g.r(0.9, 1.1)), .petal, seed: g.f(),
                tint: mix(F3(1, 0.93, 0.95), F3(0.97, 0.80, 0.86), g.f()))
            n += 1 + g.i(k > 0.7 ? 3 : 2)
        }
    }
}

extension Shots {
    // MARK: shot 2 - raked sand in spring
    static func sandGarden() -> Shot {
        let sc = SceneBuilder(), k = Kit(sc, seed: 23), pitch: Float = 0.064, amp: Float = 0.0185
        let isles: [(c: F2, r: F2, yaw: Float, rings: Int)] = [
            (F2(0.46, -1.62), F2(0.40, 0.25), 0.12, 5), (F2(-1.32, -3.45), F2(0.62, 0.34), -0.15, 4),
        ]
        /// Distance to the edge of an island in metres, negative inside.
        func edge(_ i: Int, _ x: Float, _ z: Float) -> Float {
            let s = isles[i], d = F2(x, z) - s.c, c = cos(s.yaw), n = sin(s.yaw), p = F2(c * d.x - n * d.y, n * d.x + c * d.y),
                q = p / s.r, f = max(q.len, 1e-3), gr = (q / s.r).len / f
            return (f - 1) / max(gr, 1e-3)
        }
        func ridge(_ t: Float) -> Float {
            let u = t - floor(t)
            return 0.62 * (0.5 - 0.5 * cos(u * TAU)) + 0.38 * (1 - abs(2 * u - 1))
        }
        func sand(_ x: Float, _ z: Float) -> Float {
            let wob = 0.0035 * pnoise(F3(x * 3.1, 5, z * 3.1)), var1 = 0.86 + 0.22 * pnoise(F3(x * 5, 9, z * 5))
            var h: Float = 0, w: Float = 0
            for i in isles.indices {
                let d = edge(i, x, z) + wob, W = Float(isles[i].rings) * pitch
                if d < W + 0.004 {
                    let q = ridge(d / pitch) * sstep(-0.01, 0.02, d)
                    return amp * q * var1 + 0.004 * pnoise(F3(x * 2, 1, z * 2))
                }
                w = max(w, sstep(W + 0.03, W, d))
            }
            let ph: Float = 0.26, u = (x * cos(ph) + z * sin(ph) + wob) / pitch
            h = ridge(u) * (1 - 0.6 * w)
            return amp * h * var1 + 0.004 * pnoise(F3(x * 2, 1, z * 2))
        }
        func inIsle(_ x: Float, _ z: Float) -> Float { min(edge(0, x, z), edge(1, x, z)) + 0.018 * pnoise(F3(x * 13, 2, z * 13)) }
        let wallZ: Float = -6.35
        func ground(_ x: Float, _ z: Float) -> Float {
            let d = inIsle(x, z), b = sstep(wallZ + 0.75, wallZ + 0.35, z + 0.10 * pnoise(F3(x * 1.7, 3, 0)))
            return max(sand(x, z) - 0.004, 0) * (1 - b) + 0.055 * sstep(0.01, -0.16, d) + 0.05 * b + 0.010
                * pnoise(F3(x * 6, 7, z * 6)) * max(b, sstep(0, -0.05, d))
        }
        k.terrain(x: -2.4...2.4, z: -3.2...1.0, step: 0.006, ground, drop: 0.002)
        k.terrain(x: -9...9, z: -16 ... -3.15, step: 0.05, ground, drop: 0.002)
        let bare: (Float, Float) -> Bool = { x, z in
            abs(x) < (1.30 - z) * 0.345 + 0.06 && inIsle(x, z) > -0.012 && z > wallZ + 0.36
        }  // only what the camera can see
        k.gravel(x: -0.85...0.85, z: -0.85...0.74, spacing: 0.0036, size: 0.0013...0.0033, ground, keep: bare)
        k.gravel(x: -1.25...1.25, z: -2.0 ... -0.85, spacing: 0.0050, size: 0.0019...0.0045, ground, keep: bare)
        k.gravel(x: -2.0...2.0, z: -4.0 ... -2.0, spacing: 0.0090, size: 0.0038...0.0075, ground, keep: bare)
        k.gravel(x: -2.8...2.8, z: -6.1 ... -4.0, spacing: 0.016, size: 0.0070...0.0125, ground, keep: bare)
        // moss islands with rock groups
        let cover: (Float, Float) -> Float = { x, z in sstep(0.004, -0.020, inIsle(x, z)) }
        k.moss(x: -0.1...1.0, z: -2.0 ... -1.25, scale: 1.2, ground, cover: cover)
        k.moss(x: -2.2 ... -0.5, z: -4.0 ... -2.9, scale: 2.2, ground, cover: cover)
        k.moss(
            x: -4.2...4.2, z: wallZ + 0.12...wallZ + 0.72, scale: 3.2, ground,
            cover: { x, z in sstep(0.30, 0.55, sstep(wallZ + 0.75, wallZ + 0.35, z + 0.10 * pnoise(F3(x * 1.7, 3, 0)))) })
        func stone(_ x: Float, _ y: Float, _ z: Float, _ sz: F3, _ seed: UInt64, _ yaw: Float, _ tint: F3 = F3(0.70, 0.76, 0.79))
        {
            sc.single(
                Props.rock(size: sz, seed: seed, n: 130, cuts: 16, rough: 0.8), .rock, seed: Float(seed) * 0.137, tint: tint,
                xf: M4(translation: F3(x, y, z)) * M4(rot: Quat(F3(0, 1, 0), yaw)))
        }
        stone(0.43, 0.155, -1.66, F3(0.140, 0.225, 0.120), 76, 0.5)
        stone(0.63, 0.060, -1.58, F3(0.120, 0.110, 0.115), 104, 0.4)
        stone(0.255, 0.035, -1.53, F3(0.105, 0.062, 0.085), 97, 2.7)
        stone(-1.42, 0.15, -3.52, F3(0.25, 0.30, 0.20), 90, 0.5)
        stone(-1.02, 0.07, -3.38, F3(0.20, 0.13, 0.17), 97, 1.2)
        // wall, trees and hedges
        k.earthWall(origin: F3(-5.2, 0.03, wallZ), length: 10.4, height: 0.31, tint: F3(1.06, 0.82, 0.60))
        let far = k.cherryClusters(fine: false, count: 10, flowers: 9...12),
            near = k.cherryClusters(fine: true, count: 10, flowers: 4...6)
        for t in [
            (Float(-1.55), Float(-7.25), Float(0.86)), (0.55, -7.6, 0.98), (2.25, -7.3, 0.84), (-3.2, -7.7, 1.0),
            (3.9, -7.9, 1.05),
        ] {
            k.cherryTree(
                base: F3(t.0, 0.05, t.1), height: t.2, radius: 0.055, lean: F3(k.g.s() * 0.3, 0, 0.14), petal: 0.021, perTwig: 5,
                clusters: far)
        }
        for i in 0..<9 {
            k.shrub(
                F3(-6.4 + Float(i) * 1.6 + k.g.s() * 0.3, 0.7 + k.g.r(0, 0.5), -9.6 + k.g.s() * 0.5), F3(1.25, 1.35, 0.9),
                leaf: 0.055, density: 700, tint: F3(0.62, 0.80, 0.66) * k.g.r(0.8, 1.25))
        }
        for i in 0..<9 {
            k.shrub(
                F3(-8 + Float(i) * 2.0 + k.g.s() * 0.4, 1.9 + k.g.r(0, 1.0), -13 + k.g.s() * 0.7), F3(1.7, 1.9, 1.0), leaf: 0.10,
                density: 260, tint: F3(0.60, 0.78, 0.70) * k.g.r(0.8, 1.3))
        }
        k.shrub(F3(2.35, 0.03, -5.35), F3(0.55, 0.36, 0.42), leaf: 0.020, density: 4800)
        k.shrub(F3(-2.75, 0.03, -5.55), F3(0.45, 0.28, 0.36), leaf: 0.020, density: 4800)
        // weeping branch reaching in from the upper left
        for i in 0..<9 {
            let x = -0.98 + Float(i) * 0.085 + k.g.s() * 0.03
            k.weepingStrand(
                from: F3(x, 0.625 + k.g.r(0, 0.05), -2.35 + k.g.s() * 0.16), dir: F3(0.34 + k.g.s() * 0.2, -0.25, k.g.s() * 0.3),
                length: k.g.r(0.30, 0.50) * mix(1.10, 0.50, Float(i) / 8), petal: 0.0145, clusters: near)
        }
        // petals on the ground
        func top(_ x: Float, _ z: Float) -> Float { ground(x, z) }
        func petals(_ x: ClosedRange<Float>, _ z: ClosedRange<Float>, _ n: Int, _ lift: Float) {
            for _ in 0..<n {
                let px = k.g.r(x.lowerBound, x.upperBound), pz = k.g.r(z.lowerBound, z.upperBound)
                if pnoise(F3(px * 2.3, 31, pz * 2.3)) + k.g.s() * 0.35 < -0.08 { continue }
                let sz = k.g.r(0.0105, 0.0150),
                    nn = (Kit.normal(top, px, pz, 0.008) + k.g.dir() * 0.30).norm * (k.g.chance(0.45) ? -1 : 1)
                sc.place(
                    k.g.pick(k.petals),
                    M4(translation: F3(px, top(px, pz) + lift + sz * 0.10, pz)) * M4(rot: k.up(nn, yaw: k.g.f() * TAU))
                        * M4(scale: F3(1, 1, 1) * sz), .petal, seed: k.g.f(),
                    tint: mix(F3(1, 0.96, 0.97), F3(0.98, 0.84, 0.89), k.g.f()))
            }
        }
        petals(-0.95...0.95, -0.95...0.7, 780, 0.0024)
        petals(-1.7...1.7, -2.6 ... -0.95, 1500, 0.004)
        petals(-3...3, -6.0 ... -2.6, 2600, 0.008)
        // soft shade of a tree beside the garden, kept away from the middle
        var L = LightDef()
        L.sunDir = F3(-0.80, 0.56, 0.26).norm
        L.sunE = F3(10, 9.0, 7.4)
        let sd = L.sunDir
        func shadesPool(_ p: F3) -> Bool {
            let t = (p.y - 0.05) / sd.y, q = F2(p.x - sd.x * t - 0.02, p.z - sd.z * t - 0.0)
            let rk = (p.y - 0.18) / sd.y, r = F2(p.x - sd.x * rk - 0.44, p.z - sd.z * rk + 1.62)
            return (q / F2(0.42, 0.26)).len < 1 || r.len < 0.30
        }
        k.cherryTree(
            base: F3(-2.15, 0.02, 0.55), height: 2.5, radius: 0.08, lean: F3(0.15, 0, 0.05), petal: 0.024, perTwig: 2,
            clusters: far, canopy: true
        ) { $0.y > 1.0 && pnoise($0 * 2.4 + F3(5, 1, 9)) > (shadesPool($0) ? 0.50 : 0.20) }
        let house = MeshData()
        _ = Props.box(F3(12, 3.2, 0.2), into: house, at: F3(1.5, 1.6, 4.4))
        _ = Props.box(F3(12, 0.10, 1.7), into: house, at: F3(1.5, 2.55, 3.7))
        sc.single(house, .darkWood, tint: F3(1.8, 1.7, 1.6))
        k.shrub(F3(4.6, 0.4, 0.0), F3(1.1, 1.7, 2.4), leaf: 0.07, density: 160)
        let cam = CameraDef(eye: F3(0.0, 0.205, 1.30), target: F3(0.0, 0.118, 0), fovY: 19.5)
        var shot = Shot(name: "sand", cam: cam, light: L, ground: ground, scene: sc)
        shot.extra = [
            "exposure": [2.25], "haze": [0.0015], "leafKind": [1],
            "leafTints": [0.96, 0.86, 0.89, 0.97, 0.92, 0.93, 0.95, 0.79, 0.84], "leafEvery": [0.7, 2.6], "leafSize": [0.0085],
            "leafZone": [-1.3, 0.70, -3.2, 1.0, 0.95, 0.35],
        ]
        return shot
    }
}
