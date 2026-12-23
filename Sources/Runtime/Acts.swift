import Foundation
import simd

/// One behaviour. `tick` returns true when it has finished.
class Act {
    var t: Float = 0
    let name: String
    var rest: Float = 0
    init(_ n: String, rest: Float = 0) {
        name = n
        self.rest = rest
    }
    /// The step in progress if this behaviour is made of several.
    var current: Act { self }
    func tick(_ b: Bird, _ dt: Float) -> Bool {
        t += dt
        return true
    }
}

/// Timeline of short steps; each closure gets progress 0...1 and the time inside the step.
final class Script: Act {
    typealias Fn = (Bird, Float, Float) -> Void
    private var steps: [(Float, Fn, Fn?)], i = 0, u: Float = 0, entered = false
    init(_ n: String, rest: Float = 0, _ s: [(Float, Fn, Fn?)]) {
        steps = s
        super.init(n, rest: rest)
    }
    override func tick(_ b: Bird, _ dt: Float) -> Bool {
        while i < steps.count {
            let s = steps[i]
            if !entered {
                entered = true
                s.2?(b, 0, 0)
            }
            u += dt
            if u < s.0 {
                s.1(b, u / s.0, u)
                return false
            }
            s.1(b, 1, s.0)
            i += 1
            u = 0
            entered = false
            if i < steps.count { return false }
        }
        return true
    }
}

/// Two-footed hop: crouch, push, ballistic flight, soft landing.
final class Hop: Act {
    private let p0: F2, p1: F2, y0: Float, y1: Float, a0: Float, da: Float, h: Float, tc: Float, tp: Float, ta: Float, tl: Float,
        L: Float
    private let f0: [F3], f1: [F3], fy0: [Float], fy1: [Float]
    private var landed = false, looked = false, pushed = false
    let flutter: Bool
    init(_ b: Bird, to p: F2, yaw a: Float, eager: Float = 1) {
        p0 = b.pos
        p1 = p
        a0 = b.yaw
        da = wrapPi(a - b.yaw)
        let n = b.footing(p, b.yaw + da)
        f0 = b.feet
        fy0 = b.footYaw
        f1 = n.0
        fy1 = n.1
        y0 = b.y
        y1 = min(n.0[0].y, n.0[1].y) - 0.00155
        L = (p1 - p0).len
        b.landing = p
        h = 0.010 + 0.13 * L + max(y1 - y0, 0) * 0.9 + 0.004 * b.g.f()
        let up = h + max(y1 - y0, 0) * 0.5
        ta = max(0.105, sqrt(8 * up / 9.81))
        tc = b.g.r(0.060, 0.095) / eager
        tp = 0.042
        tl = 0.13
        flutter = L > 0.11
        super.init("hop")
    }
    override func tick(_ b: Bird, _ dt: Float) -> Bool {
        t += dt
        b.T.speed = 1.6
        if !looked {
            looked = true
            b.saccade(yaw: a0 + da, pitch: -0.10, slow: 0.9)
        }
        b.T.look = false
        let v = L / (ta + tp * 0.5), dir = L > 1e-4 ? (p1 - p0) / L : F2.zero, low: Float = -0.95 - 3.5 * L
        if t < tc {
            let u = sstep(0, tc, t)
            b.rigidLift = mix(-0.30, low, u)
            b.T.pitch = -0.13 * u
            b.T.shift.x = 0.35 * u
            b.T.head.x = 0.25
            return false
        }
        if t < tc + tp {
            let s = (t - tc) / tp
            if !pushed {
                pushed = true
                b.stage.water?.plunge(p0, L > 0.05 ? 0.6 : 0.3)  // only does something in the water
            }
            b.pos = p0 + dir * (0.5 * v * tp * s * s)
            b.yaw = a0 + da * 0.10 * s
            b.rigidLift = mix(low, 0.55, s * s * (3 - 2 * s))
            b.T.pitch = 0.10
            b.T.shift.x = 0.35
            b.T.tailPitch = 0.10
            return false
        }
        let q = t - tc - tp
        if q < ta {
            let s = q / ta, arc = 4 * h * s * (1 - s)
            b.airborne = true
            b.pos = p0 + dir * (0.5 * v * tp + v * q)
            b.yaw = a0 + da * mix(0.10, 1, sstep(0, 0.95, s))
            b.y = mix(y0, y1, s) + arc
            b.rigidLift = mix(0.55, -0.05, sstep(0.1, 1, s))
            b.T.pitch = mix(0.10, -0.03, s)
            b.T.shift.x = mix(0.35, -0.15, s)
            b.T.tailPitch = 0.12 * (1 - s)
            let m = sstep(0.06, 0.90, s), tuck = 0.012 * sin(.pi * pow(s, 0.8))
            for i in 0..<2 {
                var f = mix(f0[i], f1[i], m)
                f.y = mix(f0[i].y, f1[i].y, s) + arc + tuck
                b.feet[i] = f
                b.footYaw[i] = fy0[i] + wrapPi(fy1[i] - fy0[i]) * m
                b.footPitch[i] = mix(-0.75, 0.22, sstep(0.05, 0.85, s)) * sin(.pi * min(s * 1.02 + 0.02, 1))
                b.curl[i] = 0.7 * sin(.pi * s) - 0.12 * sstep(0.6, 1, s)
            }
            if flutter {
                let k = sin(.pi * s)
                b.T.wR = WingPose(open: 0.42 * k, elev: 0.25 * k)
                b.T.wL = b.T.wR
                b.T.speed = 3
            }
            return false
        }
        if !landed {
            landed = true
            b.landing = nil
            b.pos = p1
            b.y = y1
            b.yaw = a0 + da
            for i in 0..<2 {
                b.feet[i] = f1[i]
                b.footYaw[i] = fy1[i]
                b.footPitch[i] = 0
                b.curl[i] = 0
            }
            b.kick(lift: -26 - 260 * h, pitch: -1.2, tail: 3.2)
            if let w = b.stage.water, w.inside(p1) {
                w.plunge(p1, L > 0.05 ? 1 : 0.5)
                b.wet = max(b.wet, 0.15)
            }
        }
        b.T.lift = -0.42
        b.T.shift.x = 0.12
        return q > ta + tl
    }
}

/// Reaches a place with as many hops as needed.
final class Travel: Act {
    let target: F2
    private let face: Float?, near: Float
    private weak var mate: Bird?
    private var hop: Hop?, wait: Float = 0, hops = 0
    let brisk: Float
    /// `beside` is the bird next to which it may stand shoulder to shoulder.
    init(_ p: F2, face: Float? = nil, brisk: Float = 0.5, beside: Bird? = nil, near: Float = 0.016) {
        target = p
        self.face = face
        self.brisk = brisk
        mate = beside
        self.near = near
        super.init("travel")
    }
    private func plan(_ b: Bird) -> Hop? {
        let T = b.stage.shot.terrain, D = target - b.pos, dist = D.len
        if hops > 26 { return nil }
        if dist < near {
            if let f = face, abs(wrapPi(f - b.yaw)) > 0.22 {
                let a = b.yaw + clampf(wrapPi(f - b.yaw), -1.5, 1.5), p = b.pos + along(a) * 0.004
                return T.canStand(p) ? Hop(b, to: p, yaw: a) : Hop(b, to: b.pos, yaw: a)
            }
            return nil
        }
        let want = heading(D), dA = wrapPi(want - b.yaw)
        if mate != nil && dist < 0.05 {  // sidle into place
            return b.stage.free(target, for: b, mate) ? Hop(b, to: target, yaw: face ?? b.yaw) : nil
        }
        if abs(dA) > 1.05 {
            let a = b.yaw + clampf(dA, -1.7, 1.7)
            for l in [Float(0.022), 0.010, 0] {
                let p = b.pos + along(a) * l
                if l == 0 || (T.canStand(p) && T.inView(p) && b.stage.free(p, for: b, mate)) { return Hop(b, to: p, yaw: a) }
            }
        }
        var len = b.g.r(0.038, 0.088)
        if dist - len < 0.025 { len = min(dist, 0.10) }
        for da in [Float(0), 0.4, -0.4, 0.85, -0.85, 1.35, -1.35] {
            for k in [Float(1), 0.62, 1.35] {
                let p = b.pos + along(want + da) * (len * k)
                if T.canStand(p) && T.inView(p) && b.stage.free(p, for: b, mate) {
                    return Hop(b, to: p, yaw: want + da * 0.9 + b.g.s() * 0.08, eager: 0.8 + brisk * 0.5)
                }
            }
        }
        return nil
    }
    override func tick(_ b: Bird, _ dt: Float) -> Bool {
        t += dt
        if let h = hop {
            if h.tick(b, dt) {
                hop = nil
                hops += 1
                wait = b.g.chance(0.22 * (1.4 - brisk)) ? b.g.r(0.25, 0.9) : b.g.r(0.02, 0.14)
            }
            return false
        }
        if wait > 0 {
            wait -= dt
            b.T.look = wait > 0.2
            return false
        }
        hop = plan(b)
        return hop == nil && t > 0.05
    }
}

enum Acts {
    // MARK: solo behaviours
    static func idle(_ d: Float) -> Act { Script("idle", [(d, { _, _, _ in }, nil)]) }

    /// Bends down until the bill touches the ground; k = 1 is contact. Returns the stance for a given height above it.
    private static func bent(_ b: Bird, reach: Float, side: Float, drop: Float, k: Float) {
        b.T.pitch = rad(-50) * k
        b.T.lift = mix(-0.3, -0.55, k)
        b.T.head = F3(0.95 + reach, -2.15 + drop, side) * k
        b.T.tailPitch = 0.22 * k
        b.T.shift.x = -0.25 * k
        b.T.fluff = 0.06
    }
    static func contact(_ b: Bird, reach: Float, side: Float) -> Float {  // vertical correction so the bill meets the real ground
        var p = BirdPose()
        p.pos = F3(b.pos.x, b.y, b.pos.y)
        p.yaw = b.yaw
        p.footR = b.feet[0]
        p.footL = b.feet[1]
        p.pitch = rad(-50)
        p.lift = -0.55
        p.shift.x = -0.25
        p.headYaw = -side * 0.22
        p.headPitch = rad(-64)
        var d: Float = 0
        for _ in 0..<4 {
            p.headOfs = F3(0.95 + reach, -2.15 + d, side)
            let s = BirdRig.solve(p), e = b.stage.shot.terrain.surface(F2(s.beakTip.x, s.beakTip.z)) - s.beakTip.y
            d += clampf(e * 100, -1.2, 1.2)
        }
        return clampf(d, -1.6, 2.2)
    }
    static func peck(_ b: Bird, bouts: Int) -> Act {
        let g0 = b.g.chance(0.5) ? Float(1) : -1
        var s: [(Float, Script.Fn, Script.Fn?)] = []
        var reach = b.g.r(-0.9, 0.4), side = b.g.s() * 0.9, d: Float = 0
        s.append(
            (
                b.g.r(0.25, 0.7),
                { b, _, _ in
                    b.T.look = false
                    b.T.head = F3(0.35, -0.25, 0)
                }, { b, _, _ in b.saccade(yaw: g0 * 0.75, pitch: -0.55, roll: -g0 * 0.45, local: true) }
            ))
        s.append(
            (
                0.20,
                { b, u, _ in
                    b.T.look = false
                    b.T.headSpeed = 1.1
                    bent(b, reach: reach, side: side, drop: d + 1.5, k: sstep(0, 0.8, u))
                },
                { b, _, _ in
                    d = contact(b, reach: reach, side: side)
                    b.saccade(yaw: -side * 0.22, pitch: rad(-58), slow: 2.0, local: true)
                }
            ))
        for i in 0..<bouts {
            for _ in 0..<(1 + b.g.i(3)) {
                s.append(
                    (
                        0.062,
                        { b, _, _ in
                            b.T.look = false
                            b.T.headSpeed = 3.4
                            b.T.jaw = 0.13
                            bent(b, reach: reach, side: side, drop: d - 0.15, k: 1)
                        }, { b, _, _ in b.gp.go(rad(-64), 0.05) }
                    ))
                s.append(
                    (
                        b.g.r(0.07, 0.13),
                        { b, u, _ in
                            b.T.look = false
                            b.T.headSpeed = 2.4
                            b.T.jaw = 0.05 * (1 - u)
                            bent(b, reach: reach, side: side, drop: d + 1.15, k: 1)
                        }, { b, _, _ in b.gp.go(rad(-56), 0.08) }
                    ))
            }
            if i < bouts - 1 {
                let w = b.g.r(0.18, 0.6), nr = b.g.r(-0.9, 0.5), ns = clampf(side + b.g.s() * 1.2, -1.2, 1.2)
                s.append(
                    (
                        w,
                        { b, _, q in
                            b.T.look = false
                            b.T.jaw = 0.045 * abs(sin(q * 30))
                            bent(b, reach: reach, side: side, drop: d + 1.5, k: 0.97)
                        },
                        { b, _, _ in
                            reach = nr
                            side = ns
                            d = contact(b, reach: nr, side: ns)
                            b.saccade(yaw: -ns * 0.22, pitch: rad(-57), roll: b.g.s() * 0.15, slow: 1.6, local: true)
                        }
                    ))
            }
        }
        s.append(
            (
                b.g.r(0.7, 1.7),
                { b, u, q in
                    b.T.jaw = (0.035 + 0.06 * abs(sin(q * 26))) * (1 - u * u)
                    b.T.head.y += 0.2
                }, { b, _, _ in b.saccade(yaw: b.yaw + b.g.s() * 0.5, pitch: 0.02, slow: 2.0) }
            ))
        if b.g.chance(0.3) { s += wipe(b) }
        return Script("peck", rest: 1, s)
    }

    /// Scoops up water and tips the head back to swallow.
    static func drink(_ b: Bird, _ w: WaterSystem) -> Act {
        var s: [(Float, Script.Fn, Script.Fn?)] = []
        let n = 2 + b.g.i(3), reach = b.g.r(-0.3, 0.7), side = b.g.s() * 0.5
        var d: Float = 0
        func tip(_ b: Bird) -> F3 { BirdRig.solve(b.output()).beakTip }
        s.append(
            (
                b.g.r(0.3, 0.8),
                { b, _, _ in
                    b.T.look = false
                    b.T.head = F3(0.45, -0.45, 0)
                }, { b, _, _ in b.saccade(yaw: 0, pitch: -0.75, roll: b.g.s() * 0.25, slow: 1.4, local: true) }
            ))
        for i in 0..<n {
            s.append(
                (
                    0.30,
                    { b, u, _ in
                        b.T.look = false
                        b.T.headSpeed = 0.9
                        bent(b, reach: reach, side: side, drop: d + 0.9 * (1 - sstep(0.4, 1, u)), k: sstep(0, 0.85, u))
                    },
                    { b, _, _ in
                        d = contact(b, reach: reach, side: side) - 0.10
                        b.saccade(yaw: -side * 0.22, pitch: rad(-60), slow: 2.2, local: true)
                    }
                ))
            var next: Float = 0
            s.append(
                (
                    b.g.r(0.30, 0.65),
                    { b, _, q in
                        b.T.look = false
                        b.T.jaw = 0.03 + 0.05 * abs(sin(q * 21))
                        bent(b, reach: reach, side: side, drop: d - 0.10 + 0.10 * sin(q * 21), k: 1)
                        if q >= next {
                            next = q + 0.15
                            let p = tip(b)
                            if p.y < w.level + 0.004 { w.disturb(F2(p.x, p.z), 0.000045, radius: 0.0035, freq: 8) }
                        }
                    }, nil
                ))
            s.append(
                (
                    0.24,
                    { b, u, _ in
                        b.T.look = false
                        b.T.headSpeed = 0.8
                        let k = 1 - sstep(0, 1, u)
                        bent(b, reach: reach, side: side, drop: d + 0.5, k: k)
                        b.T.head += F3(0.25, 0.75, 0) * (1 - k)
                    },
                    { b, _, _ in
                        let p = tip(b)
                        if p.y < w.level + 0.006 {
                            w.disturb(F2(p.x, p.z), -0.000080, radius: 0.004, freq: 9)
                            w.spray(F3(p.x, w.level + 0.003, p.z), 1 + b.g.i(3))
                        }
                        b.gp.go(0.52, 0.30)
                        b.gr.go(b.g.s() * 0.08, 0.2)
                    }
                ))
            s.append(
                (
                    b.g.r(0.7, 1.2),
                    { b, _, q in
                        b.T.look = false
                        b.T.head = F3(0.20, 0.85, 0)
                        b.T.lift = -0.05
                        b.T.jaw = 0.030 + 0.055 * abs(sin(q * 15))
                        b.T.headFluff = 0.10
                    }, { b, _, _ in b.gp.go(0.46, 0.25) }
                ))
            if i < n - 1 && b.g.chance(0.4) {
                s.append(
                    (
                        b.g.r(0.4, 1.0), { _, _, _ in },
                        { b, _, _ in b.saccade(yaw: b.yaw + b.g.s() * 0.8, pitch: 0.02, slow: 1.4) }
                    ))
            }
        }
        s.append((0.3, { b, _, _ in b.T.jaw = 0.02 }, { b, _, _ in b.saccade(yaw: b.yaw + b.g.s() * 0.5, pitch: 0, slow: 1.8) }))
        if b.g.chance(0.4) { s += wipe(b) }
        return Script("drink", rest: 16, s)
    }

    /// Stands at the edge and has a good look at the water with either eye.
    static func consider(_ b: Bird) -> Act {
        let q: Float = b.g.chance(0.5) ? 1 : -1
        func look(_ s: Float, _ d: Float) -> (Float, Script.Fn, Script.Fn?) {
            (
                d,
                { b, _, _ in
                    b.T.look = false
                    b.T.pitch = rad(-9)
                    b.T.head = F3(0.6, 0.1, 0)
                }, { b, _, _ in b.saccade(yaw: s * 0.55, pitch: -0.50, roll: -s * 0.40, slow: 1.2, local: true) }
            )
        }
        return Script("consider", [look(q, b.g.r(0.4, 0.9)), look(-q, b.g.r(0.3, 0.7))])
    }

    /// Takes a bath: ducks the head, throws the water over its back and beats it up with the wings, again and again.
    static func bathe(_ b: Bird, _ w: WaterSystem) -> Act {
        /// Stands in the water, or lies in it up to the wings with k = 1.
        func soak(_ b: Bird, _ k: Float) {
            b.T.look = false
            b.T.speed = 1.3
            b.T.lift = mix(-0.2, -1.85, k)
            b.T.pitch = -0.20 * k
            b.T.fluff = mix(0.15, 0.50, k)
            b.T.headFluff = 0.25 * k
            b.T.tailSpread = 0.45 * k
            b.T.tailPitch = 0.16 * k
        }
        func duck(_ b: Bird, _ k: Float) {
            soak(b, 0.75 * k)
            b.T.pitch = rad(-30) * k
            b.T.head = F3(1.0, -2.3, 0) * k
            b.T.lids = k
        }
        var s: [(Float, Script.Fn, Script.Fn?)] = [
            (
                b.g.r(0.6, 1.3),
                { b, _, _ in
                    b.T.lift = 0
                    b.T.head.y = 0.6
                }, nil
            )
        ]
        for _ in 0..<(4 + b.g.i(2)) {
            for _ in 0..<(1 + b.g.i(3)) {
                s.append(
                    (
                        0.19,
                        { b, u, _ in
                            b.T.headSpeed = 1.3
                            duck(b, sstep(0, 0.9, u))
                        }, { b, _, _ in b.saccade(yaw: b.g.s() * 0.2, pitch: rad(-54), slow: 1.7, local: true) }
                    ))
                var next: Float = 0
                s.append(
                    (
                        b.g.r(0.20, 0.42),
                        { b, _, q in
                            duck(b, 1)
                            b.T.headSpeed = 2.4
                            b.T.head.z = 1.1 * sin(q * 38)
                            if q >= next {
                                next = q + 0.09
                                let p = BirdRig.solve(b.output()).beakTip
                                w.disturb(F2(p.x, p.z), 0.00013, radius: 0.006, freq: 9)
                                w.fling(F3(p.x, w.level + 0.002, p.z), 3, F3(0, 0.45, 0), loose: 0.35)
                            }
                        }, nil
                    ))
                s.append(  // up again, and the water runs over the back
                    (
                        0.20,
                        { b, u, _ in
                            soak(b, 0.9)
                            b.T.headSpeed = 2.2
                            b.T.pitch = mix(-0.25, 0.14, u)
                            b.T.head = F3(-0.35, 0.35, 0)
                            b.T.lids = 0.6
                        },
                        { b, _, _ in
                            b.gp.go(0.40, 0.13)
                            let p = BirdRig.solve(b.output()).headPos, d = along(b.yaw)
                            w.fling(
                                F3(p.x, max(p.y, w.level + 0.004), p.z), 34, F3(-d.x * 0.35, 0.90, -d.y * 0.35), loose: 0.45,
                                size: 0.012)
                            b.wet = min(1, b.wet + 0.07)
                        }
                    ))
            }
            s.append(
                (
                    b.g.r(0.7, 1.5),
                    { b, u, _ in
                        soak(b, 1)
                        b.T.flap = sstep(0, 0.12, u) * sstep(1, 0.85, u)
                        b.T.head = F3(-0.10, 0.25, 0)
                        b.T.lids = 0.25
                    }, { b, _, _ in b.saccade(yaw: b.g.s() * 0.3, pitch: 0.04, slow: 1.5, local: true) }
                ))
            s.append(  // gets its breath back
                (
                    b.g.r(0.5, 1.6),
                    { b, _, _ in
                        b.T.lift = -0.55
                        b.T.fluff = 0.30
                        b.T.head.y = 0.5
                    }, nil
                ))
        }
        return Script("bathe", s)
    }

    /// Wipes the bill clean on the stone, left and right.
    static func wipe(_ b: Bird) -> [(Float, Script.Fn, Script.Fn?)] {
        var s: [(Float, Script.Fn, Script.Fn?)] = []
        let n = 2 + b.g.i(3)
        for i in 0..<n {
            let q: Float = i % 2 == 0 ? 1 : -1
            s.append(
                (
                    0.13,
                    { b, u, _ in
                        b.T.look = false
                        b.T.headSpeed = 1.8
                        b.T.pitch = rad(-34)
                        b.T.lift = -0.7
                        b.T.head = F3(0.9, -2.0 + 0.5 * abs(2 * u - 1), q * (0.9 - 1.6 * u))
                        b.T.tailPitch = 0.15
                    }, { b, _, _ in b.saccade(yaw: q * 0.55, pitch: rad(-48), roll: q * 0.75, slow: 1.1, local: true) }
                ))
        }
        s.append((0.25, { _, _, _ in }, { b, _, _ in b.saccade(yaw: b.yaw, pitch: 0, slow: 1.8) }))
        return s
    }

    /// Given for the right side and mirrored for the left one.
    struct Groom { var ofs: F3, yaw: Float, pitch: Float, roll: Float, lean: F3, wing: WingPose, stroke: F3 }
    static let grooms: [Groom] = [
        Groom(
            ofs: F3(-1.7, -0.2, 1.0), yaw: -140, pitch: -25, roll: 20, lean: F3(0, 0.02, 0), wing: WingPose(),
            stroke: F3(-0.35, -0.10, 0.10)),  // wing coverts
        Groom(
            ofs: F3(0.2, -1.2, 0.35), yaw: -28, pitch: -88, roll: 0, lean: F3(0.05, 0.04, 0), wing: WingPose(),
            stroke: F3(0.05, -0.45, 0.05)),  // breast
        Groom(
            ofs: F3(-0.9, -1.0, 1.3), yaw: -112, pitch: -55, roll: 5, lean: F3(0, -0.05, 0.03),
            wing: WingPose(open: 0.10, elev: 0.28), stroke: F3(-0.20, -0.35, 0.05)),  // under the wing
        Groom(
            ofs: F3(-2.0, 0.3, 0.7), yaw: -158, pitch: -12, roll: 12, lean: F3(0.06, 0.05, 0), wing: WingPose(),
            stroke: F3(-0.45, -0.18, 0.0)),
    ]  // back and tertials
    static func preen(_ b: Bird, parts: Int, only: Int? = nil) -> Act {
        var s: [(Float, Script.Fn, Script.Fn?)] = []
        for _ in 0..<parts {
            let room = b.roomySide(), G = grooms[only ?? (room == nil ? 1 : b.g.i(grooms.count))], q = room ?? 1, ph = b.g.f() * 6
            func hold(_ b: Bird, _ k: Float) {
                b.T.look = false
                b.T.fluff = 0.42
                b.T.headFluff = 0.15
                b.T.lift = -0.65
                b.T.head = (G.ofs * F3(1, 1, q)) * k
                b.T.twist = -q * G.lean.x
                b.T.pitch = G.lean.y
                b.T.roll = q * G.lean.z
                b.T.lids = 0.28
                if q > 0 { b.T.wR = G.wing } else { b.T.wL = G.wing }
            }
            s.append(
                (
                    0.26,
                    { b, u, _ in
                        b.T.headSpeed = 0.75
                        hold(b, sstep(0, 0.9, u))
                    },
                    { b, _, _ in
                        b.saccade(yaw: q * rad(G.yaw), pitch: rad(G.pitch), roll: q * rad(G.roll), slow: 1.5, local: true)
                        if b.g.chance(0.5) { b.blinkNow() }
                    }
                ))
            for _ in 0..<(2 + b.g.i(3)) {
                // nibble along a feather, then grab the next one
                let d = b.g.r(0.45, 1.0), j = F3(b.g.s(), b.g.s(), b.g.s()) * 0.28, r = b.g.r(8, 11)
                s.append(
                    (
                        d,
                        { b, u, w in
                            b.T.headSpeed = 1.6
                            hold(b, 1)
                            let k = F3(1, 1, q), pull = sstep(0, 1, u)
                            b.T.head += (j + G.stroke * (pull - 0.4)) * k + G.stroke * k * (0.14 * sin(w * r * 2.1 + ph))
                            b.T.jaw = 0.035 + 0.055 * abs(sin(w * r * .pi))
                        },
                        { b, _, _ in
                            b.gy.go(q * rad(G.yaw + b.g.s() * 9), 0.12)
                            b.gp.go(rad(G.pitch + b.g.s() * 8), 0.12)
                        }
                    ))
            }
        }
        s.append(
            (
                0.32, { b, _, _ in b.T.headSpeed = 0.8 },
                { b, _, _ in b.saccade(yaw: b.yaw + b.g.s() * 0.4, pitch: 0.02, slow: 1.7) }
            ))
        if b.g.chance(0.35) { s += shake(b, 0.8) }
        return Script("preen", rest: 14, s)
    }

    /// Puffs up, then shakes from head to tail.
    static func shake(_ b: Bird, _ amp: Float) -> [(Float, Script.Fn, Script.Fn?)] {
        let d = b.g.r(0.55, 0.85)
        return [
            (
                0.55,
                { b, u, _ in
                    b.T.look = false
                    b.T.fluff = 1.05 * amp
                    b.T.headFluff = 0.9 * amp
                    b.T.lift = -0.75
                    b.T.speed = 1.5
                    b.T.head = F3(-0.3, -0.5, 0)
                    b.T.lids = 0.35 * u
                }, { b, _, _ in b.saccade(yaw: b.yaw, pitch: -0.05, slow: 2) }
            ),
            (
                d,
                { b, u, _ in
                    b.T.look = false
                    b.T.fluff = 0.95 * amp
                    b.T.headFluff = 0.8 * amp
                    b.T.lift = -0.55
                    b.T.pitch = -0.10
                    b.T.shake = amp * sin(.pi * min(1, u * 1.05))
                    b.T.lids = 0.9
                    b.T.wR = WingPose(open: 0.07, elev: 0.10)
                    b.T.wL = b.T.wR
                    b.T.tailSpread = 0.35
                }, nil
            ),
            (
                0.5,
                { b, u, _ in
                    b.T.fluff = mix(0.75, 0.15, u) * amp
                    b.T.headFluff = mix(0.6, 0.1, u)
                    b.T.tailSpread = 0.2 * (1 - u)
                }, { b, _, _ in b.kick(tail: 2.5) }
            ),
        ]
    }
    static func shakeOff(_ b: Bird) -> Act { Script("shake", rest: 22, shake(b, b.g.r(0.85, 1.05))) }

    /// Stretches one wing and the leg on the same side, then lifts both wings.
    static func stretch(_ b: Bird) -> Act {
        let q = b.roomySide() ?? 1, i = q > 0 ? 0 : 1, d = b.g.r(1.0, 1.5)
        var home = F3.zero, hy: Float = 0
        func pose(_ b: Bird, _ k: Float) {
            b.T.look = false
            b.T.speed = 0.55
            b.T.shift = F2(0.25, -q * 0.75) * k
            b.T.roll = -q * 0.10 * k
            b.T.pitch = -0.10 * k
            b.T.lift = -0.35
            b.T.tailSpread = 0.85 * k
            b.T.tailYaw = q * 0.22 * k
            b.T.tailRoll = q * 0.25 * k
            b.T.head = F3(0.35, 0.05, -q * 0.15) * k
            let w = WingPose(open: 0.92 * k, elev: -0.42 * k, sweep: -0.42 * k)
            if q > 0 { b.T.wR = w } else { b.T.wL = w }
            let back = toWorld(F2(-0.030, q * 0.012), b.yaw)
            b.feet[i] = home + F3(back.x, 0.014 * sin(.pi * min(k, 0.5)) + 0.002 * k, back.y) * k
            b.footPitch[i] = -1.15 * k
            b.curl[i] = 0.85 * k
            b.footYaw[i] = hy
        }
        return Script(
            "stretch", rest: 40,
            [
                (
                    0.75, { b, u, _ in pose(b, sstep(0, 1, u)) },
                    { b, _, _ in
                        home = b.feet[i]
                        hy = b.footYaw[i]
                        b.saccade(yaw: b.yaw - q * 0.15, pitch: 0.06, slow: 3)
                    }
                ), (d, { b, _, _ in pose(b, 1) }, nil), (0.45, { b, u, _ in pose(b, 1 - sstep(0, 1, u)) }, nil),
                (
                    0.35,
                    { b, _, _ in
                        b.feet[i] = home
                        b.footPitch[i] = 0
                        b.curl[i] = 0
                    }, nil
                ),
                (
                    0.55,
                    { b, u, _ in
                        b.T.look = false
                        b.T.speed = 0.8
                        let k = sstep(0, 1, u)
                        b.T.wR = WingPose(open: 0.26 * k, elev: 0.95 * k)
                        b.T.wL = b.T.wR
                        b.T.pitch = -0.24 * k
                        b.T.lift = -0.75 * k - 0.2
                        b.T.head = F3(0.8, -0.1, 0) * k
                        b.T.tailPitch = -0.12 * k
                        b.T.tailSpread = 0.3 * k
                    }, nil
                ),
                (
                    b.g.r(0.5, 0.9),
                    { b, _, _ in
                        b.T.look = false
                        b.T.speed = 0.8
                        b.T.wR = WingPose(open: 0.26, elev: 0.95)
                        b.T.wL = b.T.wR
                        b.T.pitch = -0.24
                        b.T.lift = -0.95
                        b.T.head = F3(0.8, -0.1, 0)
                        b.T.tailPitch = -0.12
                        b.T.tailSpread = 0.3
                    }, nil
                ), (0.5, { _, _, _ in }, { b, _, _ in b.kick(tail: 2) }),
            ])
    }

    static func sit(_ b: Bird, _ k: Float, _ lids: Float) {
        b.T.speed = 0.45
        b.T.lift = mix(-0.3, -2.05, k)
        b.T.fluff = mix(0.15, 0.55, k)
        b.T.headFluff = 0.34 * k
        b.T.head = F3(-0.30, -0.62, 0) * k
        b.T.pitch = -0.03 * k
        b.T.lids = lids * k
        b.T.tailPitch = 0.10 * k
    }

    /// A few calls with the whole body taking part.
    static func chirp(_ b: Bird) -> Act {
        var s: [(Float, Script.Fn, Script.Fn?)] = [
            (
                0.25,
                { b, u, _ in
                    b.T.look = false
                    b.T.head.y = 0.8 * u
                    b.T.lift = 0
                }, { b, _, _ in b.saccade(yaw: b.yaw + b.g.s() * 0.6, pitch: 0.12, slow: 1.3) }
            )
        ]
        for _ in 0..<(2 + b.g.i(4)) {
            s.append(
                (
                    0.10,
                    { b, u, _ in
                        b.T.look = false
                        b.T.headSpeed = 2
                        b.T.jaw = 0.34 * sin(.pi * u)
                        b.T.head = F3(0.25, 0.95, 0)
                        b.T.lift = 0.05
                        b.T.tailPitch = -0.10
                        b.T.headFluff = 0.18
                    }, { b, _, _ in b.gp.go(0.20, 0.06) }
                ))
            s.append(
                (
                    b.g.r(0.16, 0.5),
                    { b, _, _ in
                        b.T.look = false
                        b.T.head.y = 0.7
                        b.T.lift = -0.1
                    }, { b, _, _ in b.gp.go(0.08, 0.1) }
                ))
        }
        return Script("chirp", rest: 9, s)
    }

    /// The male's bouncing song dance in front of the partner.
    static func dance(_ b: Bird) -> Act {
        let n = 9 + b.g.i(7)
        var s: [(Float, Script.Fn, Script.Fn?)] = [
            (
                0.4,
                { b, u, _ in
                    b.T.look = false
                    b.T.lift = 0.1 * u
                    b.T.headFluff = 0.35
                    b.T.fluff = 0.3
                    b.T.head = F3(0, 0.6, 0)
                }, { b, _, _ in if let o = b.other { b.lookAt(o.head, slow: 1.4) } }
            )
        ]
        let per: Float = 0.40, home = [F3](repeating: .zero, count: 2)
        var f = home, y0: Float = 0
        for i in 0..<n {
            s.append(
                (
                    per,
                    { b, u, q in
                        b.T.look = false
                        b.T.headFluff = 0.38
                        b.T.fluff = 0.32
                        b.T.tailYaw = 0.25
                        b.T.head = F3(0.35 * cos(u * TAU), 0.75, 0)
                        b.T.jaw = 0.05 + 0.16 * abs(sin(q * 34)) * sstep(0.05, 0.3, u) * sstep(1, 0.7, u)
                        let a = sat((u - 0.28) / 0.42), air = a > 0 && a < 1
                        b.rigidLift =
                            u < 0.28
                            ? mix(-0.15, -1.05, sstep(0, 0.28, u))
                            : (air ? mix(0.55, 0.0, a) : mix(-0.6, -0.15, sstep(0.7, 1, u)))
                        b.y = y0 + (air ? 0.055 * a * (1 - a) : 0)
                        b.airborne = air
                        for k in 0..<2 {
                            b.feet[k] = f[k] + F3(0, air ? 0.062 * a * (1 - a) : 0, 0)
                            b.curl[k] = air ? 0.3 * sin(.pi * a) : 0
                        }
                    },
                    { b, _, _ in
                        if i == 0 {
                            f = b.feet
                            y0 = b.y
                        }
                        if let o = b.other {
                            b.lookAt(o.head, eye: b.g.s() * 0.3, slow: 1.5)
                            b.gp.go(i % 2 == 0 ? -0.22 : 0.10, 0.2)
                        }
                    }
                ))
        }
        s.append(
            (
                0.4, { _, _, _ in },
                { b, _, _ in
                    b.y = y0
                    b.feet = f
                }
            ))
        return Script("dance", rest: 70, s)
    }
}

/// Runs a few behaviours one after another.
final class Chain: Act {
    private var a: [(Bird) -> Act?], cur: Act?
    override var current: Act { cur?.current ?? self }
    init(_ n: String, rest: Float = 0, _ a: [(Bird) -> Act?]) {
        self.a = a
        super.init(n, rest: rest)
    }
    override func tick(_ b: Bird, _ dt: Float) -> Bool {
        while true {
            if let c = cur {
                if !c.tick(b, dt) { return false }
                cur = nil
                return a.isEmpty
            }
            if a.isEmpty { return true }
            cur = a.removeFirst()(b)
        }
    }
}

/// Leaves the water with one hop as soon as there is a free place on the rim.
final class GetOut: Act {
    private var hop: Hop?, last = false
    init() { super.init("get out") }
    override func tick(_ b: Bird, _ dt: Float) -> Bool {
        t += dt
        if let h = hop {
            if h.tick(b, dt) { hop = nil }
            return hop == nil && last
        }
        guard t > 0.3, let (p, a) = b.stage.shore(for: b) else { return false }
        let turn = wrapPi(a - b.yaw)
        last = abs(turn) < 1.3
        hop = last ? Hop(b, to: p, yaw: a) : Hop(b, to: b.pos, yaw: b.yaw + clampf(turn, -1.5, 1.5))
        return false
    }
}

/// Nibbles the partner's nape while it sits with puffed cheeks and closed eyes.
final class Allopreen: Act {
    private let d: Float
    private var k: Float = 0, next: Float = 0, aim = F3.zero, ofs = F3.zero
    init(_ d: Float) {
        self.d = d
        super.init("allopreen", rest: 60)
    }
    override func tick(_ b: Bird, _ dt: Float) -> Bool {
        guard let o = b.other else { return true }
        t += dt
        next -= dt
        let end = t > d
        k = clampf(k + (end ? -dt : dt) / 0.35, 0, 1)
        b.T.look = false
        b.T.fluff = 0.25
        b.T.lift = -0.35
        b.T.headSpeed = 1.5
        let q = BirdRig.solve(o.output())
        if next <= 0 {
            next = b.g.r(0.5, 1.2)
            aim = F3(b.g.r(0.2, 2.4), b.g.r(8.2, 9.3), 0)
        }
        let local = F3(aim.x, aim.y, (wrapPi(heading(b.pos - o.pos) - o.yaw) > 0 ? -1 : 1) * 1.15),
            goal = q.bones[Bone.head].point(local), h = b.head, dd = goal - h, yawW = heading(F2(dd.x, dd.z)),
            pit = clampf(atan2(dd.y, sqrt(dd.x * dd.x + dd.z * dd.z)) - 0.15, -0.9, 0.6)
        if b.gy.done { b.saccade(yaw: yawW, pitch: pit, roll: 0.12 * wander(t, 3), slow: 2.2) }
        var p = b.output()
        p.headOfs -= ofs
        let s = BirdRig.solve(b.output()), err = Quat(F3(0, 1, 0), -b.yaw).act(goal - s.beakTip) * 100
        ofs += err * min(1, dt * 7)
        let l = ofs.len
        if l > 2.6 { ofs *= 2.6 / l }
        b.T.head = ofs * k + F3(0.12 * sin(t * 21), 0.10 * sin(t * 17), 0) * k
        b.T.jaw = (0.03 + 0.06 * abs(sin(t * 28))) * k
        return end && k <= 0
    }
}
/// The other half of the pair during allopreening.
final class Enjoy: Act {
    private let d: Float
    init(_ d: Float) {
        self.d = d
        super.init("enjoy", rest: 30)
    }
    override func tick(_ b: Bird, _ dt: Float) -> Bool {
        t += dt
        let k = sstep(0, 0.8, t) * sstep(d, d - 0.6, t)
        b.T.look = false
        b.T.headFluff = 0.95 * k
        b.T.fluff = 0.4
        b.T.lift = -0.8
        b.T.lids = k * (0.72 + 0.28 * sstep(-0.2, 0.3, wander(t * 0.5, 5)))
        if b.gy.done, let o = b.other, t < d - 0.6 {
            let s: Float = wrapPi(heading(o.pos - b.pos) - b.yaw) > 0 ? 1 : -1
            b.saccade(
                yaw: s * (0.15 + 0.25 * wander(t * 0.4, 9)), pitch: -0.12 + 0.18 * wander(t * 0.35, 4),
                roll: s * (0.32 + 0.2 * wander(t * 0.3, 7)), slow: 6, local: true)
        }
        return t > d
    }
}
/// Sits down on its feet like a rice cake and dozes, longer if somebody snuggles up.
final class Rest: Act {
    private var until: Float
    init(_ d: Float) {
        until = 1.2 + d
        super.init("rest", rest: 40)
    }
    /// Seconds until it gets up again.
    var left: Float { until - t }
    func stay(_ d: Float) { if left > 0 { until = max(until, min(t + d, 30)) } }
    override func tick(_ b: Bird, _ dt: Float) -> Bool {
        t += dt
        let k = sstep(0, 1.2, t) * (1 - sstep(until, until + 0.8, t)),
            z = 0.35 + 0.65 * sstep(-0.1, 0.5, wander(t * 0.22, Float(b.index) * 7 + 2))
        b.T.look = z < 0.55
        Acts.sit(b, k, z * sstep(0.5, 3.0, t) * sstep(until, until - 1.2, t))
        if t > until + 0.8 { b.cooldown["rest"] = 40 }
        return t > until + 0.8
    }
}
/// Holds still next to the partner.
final class Await: Act {
    private let done: () -> Bool
    private let limit: Float
    init(_ limit: Float = 12, _ d: @escaping () -> Bool) {
        done = d
        self.limit = limit
        super.init("await")
    }
    override func tick(_ b: Bird, _ dt: Float) -> Bool {
        t += dt
        if let o = b.other, b.gy.done, b.g.chance(dt * 0.9) { b.lookAt(o.head, slow: 1.4) }
        return done() || t > limit
    }
}
