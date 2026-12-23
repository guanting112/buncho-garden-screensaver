import Foundation
import simd

struct LeafU { var a: F4, q: F4, c: F4 }

/// Leaves drifting down behind the birds and staying where they land.
final class LeafSystem {
    private struct Leaf { var p: F3, v: F3, q: Quat, spin: F3, size: Float, tint: F3, ph: Float, landed: Float = -1 }
    private var a: [Leaf] = [], next: Float = 4
    var tints: [F3] = [F3(0.72, 0.075, 0.028), F3(0.86, 0.26, 0.045), F3(0.84, 0.48, 0.08)], every: ClosedRange<Float> = 5...14,
        size: Float = 0.027, kind: Float = 0  // kind 0 = maple leaf, 1 = cherry petal
    var zone: (lo: F3, hi: F3) = (F3(-1.3, 0.75, -4.0), F3(1.3, 0.95, -0.75)), ground: (F2) -> Float = { _ in 0.02 }
    var gpu: [LeafU] { a.map { LeafU(a: F4($0.p, $0.size), q: $0.q.vector, c: F4($0.tint, kind)) } }
    /// Newest leaf still in the air, something for the birds to notice.
    var airborne: F3? { a.last { $0.landed < 0 && $0.p.y < 0.6 }?.p }
    func step(_ dt: Float, _ g: inout RNG, wind: F2, t: Float) {
        next -= dt
        if next < 0 && a.count < 40 {
            next = g.r(every.lowerBound, every.upperBound)
            let p = F3(g.r(zone.lo.x, zone.hi.x), g.r(zone.lo.y, zone.hi.y), g.r(zone.lo.z, zone.hi.z))
            a.append(
                Leaf(
                    p: p, v: F3(0, -0.3, 0), q: Quat(g.dir(), g.f() * 6), spin: g.dir() * g.r(1.5, 4), size: size * g.r(0.8, 1.2),
                    tint: g.pick(tints) * g.r(0.8, 1.15), ph: g.f() * 6))
        }
        for i in a.indices where a[i].landed < 0 {
            var l = a[i], s = sin(t * 5.2 + l.ph)
            let c = cos(t * 5.2 + l.ph)
            l.v = mix(l.v, F3(wind.x * 0.25 + 0.20 * c, -0.42 - 0.16 * s * s, wind.y * 0.15 + 0.08 * s), min(1, dt * 5))
            l.p += l.v * dt
            let w = l.spin + F3(2.4 * s, 0, 2.0 * c)
            l.q = (Quat(angle: w.len * dt, axis: w.norm) * l.q).normalized
            let y = ground(F2(l.p.x, l.p.z)) + l.size * 0.18
            if l.p.y < y {
                l.p.y = y
                l.landed = t
                let up = l.q.act(F3(0, 1, 0)), fl: Float = up.y < 0 ? -1 : 1,
                    tilt = simd_quatf(from: up * fl, to: (F3(0, 1, 0) + g.dir() * 0.22).norm)
                l.q = tilt * l.q
            }
            s = 0
            a[i] = l
        }
    }
}

/// Something two birds do together: the leader walks over while the guest waits for it.
final class Duo {
    enum Kind { case preen, rest, dance }
    let kind: Kind, length: Float
    unowned let leader: Bird, guest: Bird
    var ready = false, together = false, served = false, over = false
    init(_ k: Kind, _ l: Bird, _ g: Bird, _ d: Float) {
        kind = k
        leader = l
        guest = g
        length = d
    }
}

/// Directs one view: light, wind, camera, focus and what the birds do together.
final class Stage {
    let shot: ShotAssets
    var birds: [Bird] = [], g: RNG, time: Float = 0
    var camera = F3(0, 0, 1.03), focus: Float = 1.3, aperture: Float = 0.0105, exposure: Float = 3.0, haze: Float = 0.0022,
        wind: Float = 0.6, gust: Float = 0, sunMul: Float = 1, skyMul: Float = 1, waterY: Float = 0, shafts: Float = 0.14,
        warm: Float = 0
    var sunLock: Float?  // fixes the cloud cover, for tests
    var closeUp: (bird: Int, zoom: Float)?  // follows one bird, for tests
    let leaves = LeafSystem()
    let water: WaterSystem?
    private let home: F2
    private var wide: Float = 0.0105, stop = Spring(1)  // full aperture and how far it is closed
    private var focusOn = 0, focusHold: Float = 6, fz = Spring(1.3), cx = Spring(), cy = Spring(), cz = Spring(1.03), seed: Float
    /// Test hook: behaviours to run before anything else, per bird.
    var forced: [Int: [String]] = [:]
    private var duoIn: Float, bathIn: Float = .infinity

    init(shot: ShotAssets, seed: UInt64) {
        self.shot = shot
        water = WaterSystem(shot.meta.extra)
        home = shot.meta.extra["spawn"].map { F2($0[0], $0[1]) } ?? F2(0.03, 0.0)
        g = RNG(seed)
        self.seed = Float(seed % 97)
        duoIn = 20
        duoIn = g.r(8, 18)
        if water != nil { bathIn = g.r(5, 12) }  // early enough to be seen every time this garden is on
        let e = shot.meta.extra
        if let v = e["exposure"] { exposure = v[0] }
        if let v = e["aperture"] { aperture = v[0] }
        wide = aperture
        if let v = e["haze"] { haze = v[0] }
        if let v = e["shafts"] { shafts = v[0] }
        if let v = e["warm"] { warm = v[0] }
        if let v = e["leafEvery"] { leaves.every = v[0]...v[1] }
        if let v = e["leafSize"] { leaves.size = v[0] }
        if let v = e["leafKind"] { leaves.kind = v[0] }
        if let v = e["leafTints"] { leaves.tints = stride(from: 0, to: v.count, by: 3).map { F3(v[$0], v[$0 + 1], v[$0 + 2]) } }
        if let v = e["leafZone"] { leaves.zone = (F3(v[0], v[1], v[2]), F3(v[3], v[4], v[5])) }
        let T = shot.terrain
        leaves.ground = { p in
            let h = T.height(p)
            return h < -0.5 || h == 0 ? 0.03 : h
        }
        // a loose group: everybody within reach of somebody else, nobody on top of anybody
        var spots: [F2] = []
        for (i, v) in Variety.allCases.enumerated() {
            var best = home + F2(Float(i) * 0.09 - 0.13, 0), score: Float = -1e9
            for _ in 0..<80 {
                guard let q = T.randomSpot(&g, near: home, radius: 0.30, tries: 8) else { continue }
                let d = spots.map { ($0 - q).len }.min() ?? 0.14, s = -abs(d - 0.14) + (d < 0.09 ? -1 : 0) + 0.05 * g.f()
                if s > score {
                    score = s
                    best = q
                }
            }
            let to = spots.last ?? best + F2(g.s(), g.s() * 0.6)
            spots.append(best)
            birds.append(
                Bird(
                    i, v, at: best, yaw: heading(to - best) + g.s() * 1.2, stage: self, seed: seed &* 31 &+ UInt64(i) &* 977 &+ 1)
            )
        }
        fz.x = depth(birds[0].head)
        focus = fz.x
        stop.x = closing()
        aperture = wide * stop.x
        let m = frame()
        cx.x = m.x
        cy.x = m.y
        cz.x = m.z
        camera = m
    }
    /// What the feet find: the terrain, or in the basin a place to stand below the surface.
    func ground(_ p: F2) -> Float {
        if let w = water, w.inside(p) { return w.level - WaterSystem.wade }
        return shot.terrain.height(p)
    }
    func depth(_ p: F3) -> Float { dot(p - shot.eye, shot.fwd) }
    func ndc(_ p: F3) -> F2 {
        let d = p - shot.eye, z = max(dot(d, shot.fwd), 0.05)
        return F2(dot(d, shot.right) / (z * shot.tanX), dot(d, shot.up) / (z * shot.tanY))
    }
    /// The more the group is spread in depth, the further the aperture closes, like a photographer would do it.
    private func closing() -> Float { 1 / (1 + 4 * (birds.map { abs(1 / depth($0.head) - 1 / focus) }.max() ?? 0)) }
    /// Slow reframing that keeps all birds in the picture.
    private func frame() -> F3 {
        let p = birds.map { ndc($0.head) }
        guard let f = p.first else { return F3(0, 0, 1.03) }
        var lo = f, hi = f
        for q in p {
            lo = simd_min(lo, q)
            hi = simd_max(hi, q)
        }
        let c = (lo + hi) / 2, spread = max(hi.x - lo.x, (hi.y - lo.y) * 1.4), z = clampf(1.36 - spread * 0.50, 1.03, 1.17)
        return F3(c.x * 0.62, c.y + 0.16 / z, z)
    }
    /// Whether a bird can stand at `p` without touching anybody; only `mate` may be close.
    func room(_ p: F2, for b: Bird, _ mate: Bird? = nil) -> Bool {
        birds.allSatisfy { o in
            let gap: Float = o === mate ? 0.040 : 0.078
            return o === b || ((o.pos - p).len >= gap && ((o.landing ?? o.pos) - p).len >= gap)
        }
    }
    /// Whether it can also hop there in a straight line without brushing against somebody.
    func free(_ p: F2, for b: Bird, _ mate: Bird? = nil) -> Bool {
        let d = p - b.pos, l = max(dot(d, d), 1e-8)
        return room(p, for: b, mate)
            && birds.allSatisfy { o in
                let gap: Float = o === mate ? 0.039 : 0.047, e = o.landing ?? o.pos
                return o === b
                    || [o.pos, (o.pos + e) / 2, e].allSatisfy { q in
                        let u = sat(dot(q - b.pos, d) / l)
                        return u < 0.02 || (b.pos + d * u - q).len >= gap
                    }
            }
    }
    func someone(but b: Bird) -> Bird? {
        let a = birds.filter { $0 !== b }
        return a.isEmpty ? nil : a[b.g.i(a.count)]
    }

    func step(_ dt: Float, time t: Float) {
        time = t
        let c = sat(0.62 + 0.75 * pnoise(F3(t * 0.021, seed, 3)) + 0.18 * pnoise(F3(t * 0.09, seed, 8)))
        sunMul = sunLock ?? mix(0.42, 1.0, sstep(0.12, 0.62, c))
        skyMul = mix(1.10, 1.0, sunMul)
        gust = sat(pnoise(F3(t * 0.13, seed, 20)) * 1.6)
        wind = 0.55 + 0.5 * gust
        leaves.step(dt, &g, wind: F2(0.6, 0.3) * (0.4 + gust), t: t)
        water?.step(dt)
        duoIn -= dt
        bathIn -= dt
        for b in birds { b.step(dt) }
        // focus follows whoever is doing something interesting
        focusHold -= dt
        if focusHold < 0 {
            let q = birds.map { b -> Float in
                switch b.act?.current.name ?? "" {
                case "idle", "await": return 0.3 + g.f() * 0.5
                case "rest": return 0.2 + g.f() * 0.4
                default: return 0.6 + g.f() * 0.6
                }
            }
            focusOn = q.indices.max { q[$0] < q[$1] } ?? 0
            focusHold = g.r(6, 12)
        }
        let dz = birds.map { depth($0.head) }
        var want = dz.isEmpty ? 1.3 : dz[min(focusOn, dz.count - 1)]
        let level = dz.filter { abs($0 - want) < 0.05 }  // whoever stands next to it should be sharp as well
        if !level.isEmpty { want = level.reduce(0, +) / Float(level.count) }
        fz.step(want, 2.6, dt)
        focus = fz.x
        stop.step(closing(), 0.8, dt)
        aperture = wide * stop.x
        let m = frame()
        cx.step(m.x, 0.42, dt)
        cy.step(m.y, 0.42, dt)
        cz.step(m.z, 0.30, dt)
        camera = F3(cx.x + 0.004 * wander(t * 0.08, 2), cy.x + 0.004 * wander(t * 0.07, 5), cz.x)
        if let c = closeUp {
            let b = birds[c.bird], q = ndc(F3(b.pos.x, b.y + 0.055, b.pos.y))
            camera = F3(q.x, q.y, c.zoom)
            focus = depth(b.head)
        }
    }

    // MARK: what to do next
    func act(named n: String, _ b: Bird) -> Act {
        switch n {
        case "hop": return Travel(shot.terrain.randomSpot(&b.g, near: b.pos, radius: 0.30) ?? b.pos, brisk: b.g.f())
        case "peck": return Acts.peck(b, bouts: 1 + b.g.i(3))
        case "preen": return Acts.preen(b, parts: 1 + b.g.i(3))
        case "preen0", "preen1", "preen2", "preen3": return Acts.preen(b, parts: 1, only: Int(String(n.last!))!)
        case "shake": return Acts.shakeOff(b)
        case "stretch": return Acts.stretch(b)
        case "rest":  // turned towards the viewer, so that a row of birds does not hide behind the first one
            let a = clampf(wrapPi(b.yaw + .pi / 2), -0.9, 0.9) - .pi / 2
            return Chain("rest", rest: 40, [{ b in Travel(b.pos, face: a) }, { b in Rest(b.g.r(9, 18)) }])
        case "chirp": return Acts.chirp(b)
        case "drink": return drink(b)
        case "bathe": return bathe(b) ?? Acts.idle(1)
        case "dance": return Acts.dance(b)
        case "duo-preen": return b.other.flatMap { start(.preen, b, with: $0) } ?? Acts.idle(1)
        case "duo-rest": return b.other.flatMap { start(.rest, b, with: $0) } ?? Acts.idle(1)
        case "duo-dance": return b.other.flatMap { start(.dance, b, with: $0) } ?? Acts.idle(1)
        case "snuggle": return napping(near: b).flatMap { snuggle(b, $0) } ?? Acts.idle(1)
        default: return Acts.idle(b.g.r(1.2, 3.8))
        }
    }
    /// Walks to the edge of the basin and drinks.
    private func drink(_ b: Bird) -> Act {
        guard let w = water else { return Acts.idle(1) }
        var best: (F2, Float, Float)?
        for _ in 0..<40 {
            let a = b.g.f() * TAU, d = F2(cos(a), sin(a)), p = w.c + d * (w.R + b.g.r(0.022, 0.030))
            if !shot.terrain.canStand(p) || !shot.terrain.inView(p) || !room(p, for: b) || taken(p, for: b) { continue }
            let s = (p - b.pos).len + b.g.f() * 0.12
            if s < (best?.2 ?? 1e9) { best = (p, heading(-d), s) }
        }
        guard let t = best else { return Acts.idle(1) }
        return Chain(
            "drink", rest: 16,
            [
                { b in Travel(t.0, face: t.1 + b.g.s() * 0.35, brisk: 0.6, near: 0.012) },
                { b in (b.pos - w.c).len < w.R + 0.045 ? Acts.drink(b, w) : nil },
            ])
    }
    /// Walks to the edge of the basin, hops in, bathes, and dries itself afterwards.
    private func bathe(_ b: Bird) -> Act? {
        guard let w = water else { return nil }
        let T = shot.terrain, spout = F2(w.s0.x, w.s0.z)
        var best: (F2, F2, Float)?
        for _ in 0..<80 {
            let a = b.g.f() * TAU, e = w.c + F2(cos(a), sin(a)) * (w.R + b.g.r(0.022, 0.030)),
                p = w.c + F2(b.g.r(-0.15, 0.55), b.g.r(-0.40, 0.20)) * w.R, d = p - e, tail = p - d.norm * 0.085
            if d.len > 0.15 || (p - spout).len < 0.075 || !w.inside(tail, margin: 0.008) { continue }
            if !T.canStand(e) || !T.inView(e) || !room(e, for: b) || taken(e, for: b) || !room(p, for: b) { continue }
            let s = (e - b.pos).len + b.g.f() * 0.10
            if s < (best?.2 ?? 1e9) { best = (e, p, s) }
        }
        guard let (e, p, _) = best else { return nil }
        let way = heading(p - e)
        func wet(_ b: Bird) -> Bool { w.inside(b.pos) }
        return Chain(
            "bath", rest: 90,
            [
                { _ in Travel(e, face: way, brisk: 0.7, near: 0.012) },
                { b in (b.pos - w.c).len < w.R + 0.045 ? Acts.consider(b) : nil },
                { b in
                    let s = b.stage
                    guard (b.pos - p).len < 0.17, s.free(p, for: b) else {  // the way was blocked
                        s.bathIn = 4
                        return nil
                    }
                    s.focusOn = b.index
                    s.focusHold = 14
                    return Hop(b, to: p, yaw: heading(p - b.pos))
                },
                { b in wet(b) ? Acts.bathe(b, w) : nil },
                { b in wet(b) ? GetOut() : nil },
                { b in b.wet > 0.2 ? Acts.shakeOff(b) : nil },
                { b in b.wet > 0.2 ? Acts.preen(b, parts: 2 + b.g.i(2)) : nil },
                { b in b.wet > 0.2 ? Acts.shakeOff(b) : nil },
            ])
    }
    /// Where a bird can get out of the water, and the direction to hop there.
    func shore(for b: Bird) -> (F2, Float)? {
        guard let w = water else { return nil }
        var best: (F2, Float)?, bs: Float = 1e9
        for _ in 0..<40 {
            let a = b.g.f() * TAU, p = w.c + F2(cos(a), sin(a)) * (w.R + b.g.r(0.024, 0.036)), d = p - b.pos
            if d.len > 0.18 || !shot.terrain.canStand(p) || !shot.terrain.inView(p) || !free(p, for: b) || taken(p, for: b) {
                continue
            }
            let s = d.len + 0.04 * abs(wrapPi(heading(d) - b.yaw))
            if s < bs {
                bs = s
                best = (p, heading(d))
            }
        }
        return best
    }
    /// Whether another bird is already on its way to this place.
    private func taken(_ p: F2, for b: Bird) -> Bool {
        birds.contains { o in o !== b && (((o.act?.current as? Travel)?.target ?? F2(9, 9)) - p).len < 0.07 }
    }
    /// Finds a free place next to another bird and the direction to face there.
    private func place(_ k: Duo.Kind, _ b: Bird, by o: Bird) -> (F2, Float)? {
        var best: (F2, Float)?, bs: Float = 1e9
        for q in [Float(1), -1] {
            for f in [Float(0), 0.010, -0.012] {
                let
                    ofs =
                        k == .dance
                        ? F2(0.062 + f, q * 0.078) : (k == .preen ? F2(-0.004 + f, q * 0.047) : F2(f * 0.6, q * 0.0445)),
                    p = o.pos + toWorld(ofs, o.yaw)
                if !shot.terrain.canStand(p) || !shot.terrain.inView(p) || !room(p, for: b, o) || taken(p, for: b) { continue }
                let s = (p - b.pos).len + abs(f) * 4
                if s < bs {
                    bs = s
                    best = (p, k == .rest ? o.yaw + g.s() * 0.12 : heading(o.pos + toWorld(F2(0.024, 0), o.yaw) - p))
                }
            }
        }
        return best
    }
    private func start(_ k: Duo.Kind, _ b: Bird, with o: Bird) -> Act? {
        guard let (p, face) = place(k, b, by: o) else { return nil }
        let d = Duo(k, b, o, k == .rest ? g.r(14, 24) : g.r(6, 11))
        b.duo = d
        o.duo = d
        duoIn = g.r(9, 22)
        return Chain(
            "pair",
            [
                { [weak o] _ in Travel(p, face: face, brisk: 0.7, beside: o, near: 0.010) },
                { _ in Await(7) { d.ready } },
                { b in
                    guard d.ready, (b.pos - p).len < 0.03 else { return nil }  // the way was blocked or the other one is busy
                    d.together = true
                    return k == .preen ? Allopreen(d.length) : (k == .rest ? Rest(d.length) : Acts.dance(b))
                },
                { b in
                    d.over = true
                    b.duo = nil
                    return Acts.idle(1.5)
                },
            ])
    }
    /// A bird that will doze for a while longer.
    private func napping(near b: Bird) -> Bird? {
        birds.filter { $0 !== b && ((($0.act?.current as? Rest)?.left ?? 0) > 5) && ($0.pos - b.pos).len < 0.6 }
            .min { ($0.pos - b.pos).len < ($1.pos - b.pos).len }
    }
    /// Sits down next to a dozing bird, shoulder to shoulder; this is how whole rows come about.
    private func snuggle(_ b: Bird, _ o: Bird) -> Act? {
        guard let (p, face) = place(.rest, b, by: o) else { return nil }
        return Chain(
            "snuggle", rest: 10,
            [
                { [weak o] _ in Travel(p, face: face, brisk: 0.7, beside: o, near: 0.010) },
                { [weak o] b in
                    guard let r = o?.act?.current as? Rest, r.left > 0.5, (b.pos - p).len < 0.03 else { return nil }
                    r.stay(b.g.r(8, 13))
                    return Rest(r.left + b.g.r(-2, 3))
                },
            ])
    }

    /// Somebody close by who has time.
    private func partner(for b: Bird) -> Bird? {
        let a = birds.filter {
            $0 !== b && $0.duo == nil && ($0.pos - b.pos).len < 0.5
                && ["idle", "peck", "preen", "chirp", ""].contains($0.act?.current.name ?? "")
        }
        return a.map { ($0, ($0.pos - b.pos).len + g.r(0, 0.25)) }.min { $0.1 < $1.1 }?.0
    }

    func choose(_ b: Bird) -> Act {
        if var f = forced[b.index], !f.isEmpty {
            let n = f.removeFirst()
            forced[b.index] = f
            return act(named: n, b)
        }
        if let d = b.duo {
            if d.over || d.served || d.leader === b {
                b.duo = nil
            } else if !d.together {
                d.ready = true
                return Await(16) { d.together || d.over }
            } else {
                d.served = true
                switch d.kind {
                case .preen: return Enjoy(d.length)
                case .rest: return Rest(d.length * 0.95)
                case .dance: return Await(8) { d.over }
                }
            }
        }
        if bathIn < 0, (b.cooldown["bath"] ?? 0) <= 0, g.chance(0.4 * (b.variety.taste["bathe"] ?? 1)), let a = bathe(b) {
            bathIn = g.r(28, 50)
            return a
        }
        if (b.cooldown["rest"] ?? 0) <= 0, g.chance(0.18), let o = napping(near: b), let a = snuggle(b, o) { return a }
        if duoIn < 0, birds.filter({ $0.duo?.leader === $0 }).count < birds.count / 2, let o = partner(for: b) {
            let k = g.f(), kind: Duo.Kind = b.variety.male && k < 0.30 ? .dance : (k < 0.66 ? .preen : .rest)
            // cuddling is best seen from the front, so wait until they face the viewer
            if kind == .rest && sin(o.yaw) > 0.25 && !g.chance(0.15) {
                duoIn = 1.5
            } else if let a = start(kind, b, with: o) {
                return a
            }
        }
        if let l = leaves.airborne, b.g.chance(0.35) {
            b.lookAt(l, slow: 1.1)
            return Acts.idle(1.4)
        }
        b.alert = clampf(b.alert + b.g.s() * 0.28, 0.1, 0.95)
        b.sleepy = 0
        // birds near the edge of the picture come back
        let n = ndc(b.head)
        if abs(n.x) > 0.62 || n.y < -0.72, let p = shot.terrain.randomSpot(&b.g, near: home, radius: 0.2) {
            return Travel(p, brisk: 0.6)
        }
        let taste = b.variety.taste, tight = !room(b.pos, for: b)  // no gymnastics next to somebody
        let opts: [(String, Float)] = [
            ("idle", 0.30), ("hop", 0.24), ("peck", 0.25), ("preen", 0.12), ("shake", 0.05), ("stretch", tight ? 0 : 0.05),
            ("rest", 0.04),
            ("chirp", 0.07), ("drink", water == nil ? 0 : 0.18),
        ].map {
            ($0.0, (b.cooldown[$0.0] ?? 0) > 0 || (b.last == $0.0 && $0.0 != "peck") ? 0 : $0.1 * (taste[$0.0] ?? 1))
        }
        var r = b.g.f() * opts.reduce(0) { $0 + $1.1 }
        for o in opts {
            r -= o.1
            if r <= 0 && o.1 > 0 { return act(named: o.0, b) }
        }
        return Acts.idle(1.5)
    }
}
