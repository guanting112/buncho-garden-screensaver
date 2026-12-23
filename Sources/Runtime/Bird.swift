import Foundation
import simd

/// What the current behaviour asks of the body. Reset to a relaxed stance before every step. Lengths in cm.
struct Stance {
    var lift: Float = -0.30, shift = F2.zero, pitch: Float = 0, roll: Float = 0, twist: Float = 0
    var head = F3.zero, fluff: Float = 0.10, headFluff: Float = 0.06, lids: Float = 0, jaw: Float = 0
    var wR = WingPose(), wL = WingPose(), tailPitch: Float = 0, tailYaw: Float = 0, tailRoll: Float = 0, tailSpread: Float = 0.04
    var speed: Float = 1, headSpeed: Float = 1, shake: Float = 0, flap: Float = 0, look = true
}

final class Bird {
    let variety: Variety, index: Int
    var g: RNG
    unowned let stage: Stage
    // where the bird is
    var pos: F2, y: Float, yaw: Float, feet: [F3], footYaw: [Float], footPitch: [Float] = [0, 0], curl: [Float] = [0, 0],
        airborne = false
    // smoothed body channels
    var T = Stance()
    private var lift = Spring(-0.3), sx = Spring(), sz = Spring(), pitch = Spring(), roll = Spring(), twist = Spring(),
        hx = Spring(), hy = Spring(), hz = Spring()
    private var fluff = Spring(0.1), hfluff = Spring(0.06), tp = Spring(), ty = Spring(), tr = Spring(), ts = Spring(0.04),
        w: [[Spring]] = [[Spring]](repeating: [Spring](repeating: Spring(), count: 5), count: 2)
    private var heldHead: F3?, headVel = F3.zero
    // gaze: world yaw, pitch and roll of the head; `local` makes the yaw follow the body
    var gy = Tween(), gp = Tween(), gr = Tween(), gazeLocal = false
    private var hold: Float = 0.5
    // eyelids
    private var blink: Float = 1, nextBlink: Float = 2
    var act: Act?, alert: Float = 0.5, sleepy: Float = 0, cooldown: [String: Float] = [:], last = ""
    var rigidLift: Float?  // hops drive the body height directly while pushing off
    /// How wet the plumage is, 0...1. Shaking throws water off, the rest dries slowly.
    var wet: Float = 0
    private var beat = 0
    static let beats: Float = 11  // strokes per second when the wings beat the water
    private var t: Float = 0

    init(_ i: Int, _ v: Variety, at p: F2, yaw: Float, stage: Stage, seed: UInt64) {
        index = i
        variety = v
        g = RNG(seed)
        self.stage = stage
        pos = p
        self.yaw = yaw
        y = stage.shot.terrain.height(p)
        feet = []
        footYaw = [yaw, yaw]
        gy = Tween(yaw)
        t = g.f() * 50
        nextBlink = g.r(0.5, 3)
        let f = footing(p, yaw)
        feet = f.0
        footYaw = f.1
        y = min(f.0[0].y, f.0[1].y) - 0.00155
    }
    /// Foot joint positions for a stance at p, following the ground.
    func footing(_ p: F2, _ yaw: Float) -> ([F3], [Float]) {
        var f: [F3] = [], a: [Float] = []
        for s in [Float(1), -1] {
            let o = p + toWorld(F2(0.0030 + g.s() * 0.0016, s * (0.0098 + g.s() * 0.0010)), yaw), h = stage.ground(o)
            f.append(F3(o.x, h + 0.00155, o.y))
            a.append(yaw + g.s() * 0.10 - s * 0.05)
        }
        return (f, a)
    }
    var head: F3 { F3(pos.x, y, pos.y) + F3(cos(yaw) * 0.025, 0.085, -sin(yaw) * 0.025) }
    /// Whoever this bird is doing something with, or else the closest one.
    var other: Bird? {
        if let d = duo { return d.leader === self ? d.guest : d.leader }
        return stage.birds.filter { $0 !== self }.min { ($0.pos - pos).len < ($1.pos - pos).len }
    }
    var duo: Duo?
    /// Where the current hop ends, so that two birds never aim at the same spot.
    var landing: F2?

    /// Which side has room for a turned head or an open wing: 1 right, -1 left, nil between two neighbours.
    func roomySide() -> Float? {
        var right = true, left = true
        for o in stage.birds where o !== self && (o.pos - pos).len < 0.08 {
            let d = o.pos - pos, z = dot(d, toWorld(F2(0, 1), yaw))
            if z > 0.012 { right = false } else if z < -0.012 { left = false }
        }
        if right && left { return g.chance(0.5) ? 1 : -1 }
        return right ? 1 : (left ? -1 : nil)
    }

    // MARK: gaze
    /// Quick head movement; duration grows with amplitude.
    func saccade(yaw wanted: Float, pitch p: Float, roll r: Float = 0, slow: Float = 1, local: Bool = false) {
        var a = wanted
        let close = stage.birds.filter { $0 !== self && ($0.pos - pos).len < 0.115 }
        if !close.isEmpty && act?.name != "allopreen" {
            let rel = local ? a : wrapPi(a - yaw)
            a += clearOf(close, yaw: rel, pitch: p, roll: r) - rel
        }
        if local != gazeLocal {
            gy = Tween(local ? wrapPi(gy.x - yaw) : gy.x + yaw)
            gazeLocal = local
        }
        let cur = gy.x, to = cur + wrapPi(a - cur), amp = max(abs(to - cur), abs(p - gp.x), abs(r - gr.x)),
            d = (0.050 + 0.055 * amp) * slow
        gy.go(to, d)
        gp.go(p, d)
        gr.go(r, d)
    }
    /// Finds the direction closest to the wanted one that keeps the bills of close birds out of each other.
    private func clearOf(_ close: [Bird], yaw rel: Float, pitch: Float, roll: Float) -> Float {
        let near = close.map { BirdRig.solve($0.output()) }
        var p = output(), best = rel, least: Float = 1e9
        for ofs: Float in [0, 0.25, -0.25, 0.5, -0.5, 0.8, -0.8, 1.15, -1.15, 1.6, -1.6] where ofs == 0 || abs(rel + ofs) < 2.6 {
            p.headYaw = rel + ofs
            p.headPitch = pitch
            p.headRoll = roll
            let s = BirdRig.solve(p)
            var depth: Float = 0
            func inside(_ x: F3, _ c: F4) { depth = max(depth, c.w + 0.002 - (x - F3(c.x, c.y, c.z)).len) }
            for q in near {
                for c in q.occ {
                    inside(s.beakTip, c)
                    inside(mix(s.headPos, s.beakTip, 0.6), c)
                }
                for c in s.occ { inside(q.beakTip, c) }
            }
            if depth < least - 0.0003 {
                least = depth
                best = rel + ofs
            }
            if depth <= 0 { break }
        }
        return best
    }
    /// Turns towards a world point, optionally viewing it with one eye like birds do.
    func lookAt(_ q: F3, eye: Float = 0, slow: Float = 1) {
        let d = q - head, a = heading(F2(d.x, d.z)), e = atan2(d.y, sqrt(d.x * d.x + d.z * d.z))
        saccade(
            yaw: a + eye * 1.0, pitch: clampf(e, -1.1, 0.8) * (1 - 0.6 * abs(eye)),
            roll: -eye * clampf(-e * 0.7 + 0.10, -0.45, 0.6), slow: slow)
    }
    private func scan() {
        let k = g.f(), rel = wrapPi((gazeLocal ? gy.x + yaw : gy.x) - yaw)
        if k < 0.16, let o = g.chance(0.5) ? other : stage.someone(but: self) {
            lookAt(o.head, eye: g.chance(0.5) ? 0 : (g.chance(0.5) ? 1 : -1))
        } else if k < 0.26 {
            lookAt(stage.shot.eye, eye: g.chance(0.45) ? 0 : (g.chance(0.5) ? 1 : -1))
        }  // curious about the viewer
        else if k < 0.42 {
            let s: Float = g.chance(0.5) ? 1 : -1
            saccade(yaw: yaw + s * g.r(0.3, 1.2), pitch: g.r(-0.5, -0.15), roll: -s * g.r(0.1, 0.45))
        }  // one eye on the ground
        else if k < 0.52 {
            let s: Float = g.chance(0.5) ? 1 : -1
            saccade(yaw: yaw + s * g.r(0.2, 0.9), pitch: g.r(0.05, 0.25), roll: s * g.r(0.25, 0.55))
        }  // one eye on the sky
        else {
            var a = rel + g.gauss() * 0.55
            if abs(a) > 1.25 { a = g.s() * 0.7 }
            saccade(yaw: yaw + a, pitch: g.r(-0.16, 0.12), roll: g.gauss() * 0.10)
        }
        hold = g.chance(0.3) ? g.r(0.12, 0.35) : g.r(0.35, 1.5) * mix(1.5, 0.75, alert) * (1 + 2 * sleepy)
    }
    func blinkNow() { if blink > 0.3 { blink = 0 } }

    // MARK: simulation
    func step(_ dt: Float) {
        t += dt
        for k in cooldown.keys { cooldown[k]! -= dt }
        T = Stance()
        T.head.y = mix(-0.35, 0.65, alert)
        T.head.x = mix(-0.1, 0.1, alert)
        T.fluff = mix(0.20, 0.04, alert) + 0.35 * sleepy
        T.headFluff = 0.05 + 0.3 * sleepy
        T.lift = mix(-0.55, -0.10, alert) - 0.6 * sleepy
        T.lids = sleepy * 0.45
        rigidLift = nil
        airborne = false
        if let a = act {
            if a.tick(self, dt) {
                last = a.name
                cooldown[a.name] = a.rest
                act = nil
            }
        }
        if act == nil { act = stage.choose(self) }
        if let w = stage.water { splash(w, dt) }
        if T.look {
            hold -= dt
            if hold <= 0 { scan() }
        }
        gy.step(dt)
        gp.step(dt)
        gr.step(dt)

        let s = T.speed
        if let r = rigidLift {
            lift.v = (r - lift.x) / dt
            lift.x = r
        } else {
            lift.step(T.lift, 17 * s, dt, z: 0.72)
        }
        sx.step(T.shift.x, 13 * s, dt, z: 0.85)
        sz.step(T.shift.y, 13 * s, dt, z: 0.9)
        pitch.step(T.pitch, 15 * s, dt, z: 0.72)
        roll.step(T.roll, 14 * s, dt, z: 0.85)
        twist.step(T.twist, 12 * s, dt)
        let hs = T.headSpeed
        hx.step(T.head.x, 24 * hs, dt)
        hy.step(T.head.y, 24 * hs, dt)
        hz.step(T.head.z, 24 * hs, dt)
        fluff.step(T.fluff, 5.5 * s, dt)
        hfluff.step(T.headFluff, 5.5 * s, dt)
        tp.step(T.tailPitch, 26, dt, z: 0.42)
        ty.step(T.tailYaw, 18, dt, z: 0.6)
        tr.step(T.tailRoll, 14, dt, z: 0.8)
        ts.step(T.tailSpread, 14, dt)
        for (i, q) in [T.wR, T.wL].enumerated() {
            let v = [q.open, q.elev, q.sweep, q.twist, q.bend]
            for k in 0..<5 { w[i][k].step(v[k], 17 * s, dt, z: 0.85) }
        }
        // eyelids
        nextBlink -= dt
        if nextBlink < 0 {
            blinkNow()
            nextBlink = g.chance(0.18) ? 0.22 : g.r(1.2, 6.5)
        }
        blink += dt

        // the head resists sudden body movement and then catches up
        let c = carriedHead()
        if var h = heldHead {
            let k: Float = airborne ? 95 : 42
            headVel += (c - h) * (k * k * dt) - headVel * (2 * k * dt)
            h += headVel * dt
            let o = h - c, l = o.len
            if l > 0.0085 {
                h = c + o * (0.0085 / l)
                headVel *= 0.8
            }
            heldHead = h
        } else {
            heldHead = c
        }
    }
    /// Water the bird stirs up, picks up and loses again.
    private func splash(_ w: WaterSystem, _ dt: Float) {
        if T.flap > 0.15 && Int(t * Self.beats) != beat {  // both wings hit the water
            beat = Int(t * Self.beats)
            for s in [Float(1), -1] {
                let out = toWorld(F2(g.r(-0.35, 0.25), s), yaw), p = pos + toWorld(F2(g.r(-0.020, 0.012), s * 0.042), yaw)
                w.disturb(p, g.r(0.00010, 0.00020) * T.flap, radius: g.r(0.006, 0.010), freq: 9)
                w.fling(
                    F3(p.x, w.level + 0.004, p.y), Int(g.r(12, 46) * T.flap), F3(out.x * 0.42, g.r(0.65, 1.25), out.y * 0.42),
                    loose: 0.50, size: 0.018)
            }
            wet = min(1, wet + 0.03)
        }
        if wet <= 0 { return }
        if T.shake > 0.2 {
            for _ in 0..<Int(190 * wet * T.shake * dt + g.f()) {
                let a = g.f() * TAU, d = toWorld(F2(0, cos(a)), yaw), v = F3(d.x, sin(a), d.y), l = along(yaw) * (0.030 * g.s())
                w.fling(
                    F3(pos.x + l.x, y + 0.050, pos.y + l.y) + v * 0.024, 1, v * g.r(0.4, 1.0) + F3(0, 0.25, 0), loose: 0.25)
            }
            wet -= dt * 0.20 * T.shake
        } else if wet > 0.4 && g.chance(dt * 2 * wet) {  // drips from the belly
            w.fling(F3(pos.x, y + 0.024, pos.y), 1, .zero, loose: 0.03, size: 0.02)
        }
        wet = max(0, wet - dt * (0.004 + 0.008 * wet))
    }
    private func carriedHead() -> F3 {
        let p = basePose(), B = BirdRig.bodyLocal(p)
        return BirdRig.headingMatrix(p).point(B.point(BirdShape.headPivot))
    }
    func kick(lift l: Float = 0, pitch p: Float = 0, tail q: Float = 0) {
        lift.v += l
        pitch.v += p
        tp.v += q
    }

    private func basePose() -> BirdPose {
        var p = BirdPose()
        p.pos = F3(pos.x, y, pos.y)
        p.yaw = yaw
        let br = sin(t * TAU * 1.55), idle = 1 - T.shake
        p.lift = lift.x + br * 0.018 + 0.03 * wander(t * 0.6, 3)
        p.shift = F2(sx.x + 0.05 * wander(t * 0.35, 5), sz.x + 0.06 * wander(t * 0.30, 9)) * F2(1, 1) * idle
        p.pitch = pitch.x + 0.012 * wander(t * 0.5, 11)
        p.roll = roll.x + 0.012 * wander(t * 0.4, 17)
        p.twist = twist.x
        return p
    }
    /// Final pose for rendering.
    func output() -> BirdPose {
        var p = basePose()
        let br = sin(t * TAU * 1.55), c = carriedHead(), o = (heldHead ?? c) - c, inv = Quat(F3(0, 1, 0), -yaw).act(o) * 100
        p.headOfs = F3(hx.x, hy.x, hz.x) + inv
        p.headYaw = (gazeLocal ? gy.x : wrapPi(gy.x - yaw)) + 0.010 * wander(t * 1.1, 21)
        p.headPitch = gp.x + 0.010 * wander(t * 1.3, 27)
        p.headRoll = gr.x + 0.008 * wander(t * 0.9, 33)
        p.fluff = max(fluff.x + br * 0.012, 0)
        p.headFluff = max(hfluff.x, 0)
        p.jaw = max(T.jaw, 0)
        p.shake = T.shake
        p.wet = wet
        let b = blink < 0.045 ? blink / 0.045 : max(0, 1 - (blink - 0.045 - 0.03) / 0.075), lid = max(b, T.lids)
        p.blinkR = sat(lid)
        p.blinkL = sat(lid)
        func wing(_ i: Int) -> WingPose {
            WingPose(open: max(w[i][0].x, 0), elev: w[i][1].x, sweep: w[i][2].x, twist: w[i][3].x, bend: w[i][4].x)
        }
        p.wingR = wing(0)
        p.wingL = wing(1)
        p.tailPitch = tp.x
        p.tailYaw = ty.x
        do {  // keep the tail tip off the ground
            let B = BirdRig.headingMatrix(p) * BirdRig.bodyLocal(p), root = B.point(BirdShape.tailPivot),
                tip = B.point(BirdShape.tailPivot + Quat(F3(0, 0, 1), -p.tailPitch).act(F3(-4.6, -2.1, 0))),
                h = stage.ground(F2(tip.x, tip.z)) + 0.0035, gap = h - tip.y
            if gap > -0.004 && root.y > h - 0.02 { p.tailPitch += asin(clampf((gap + 0.004) / 0.050, 0, 0.8)) }
        }
        p.tailRoll = tr.x
        p.tailSpread = max(ts.x, 0)
        if T.shake > 0 {
            let a = T.shake, ph = t * TAU * 17
            p.roll += a * 0.21 * sin(ph)
            p.headRoll += a * 0.42 * sin(ph - 1.1)
            p.headYaw += a * 0.10 * sin(ph - 0.6)
            p.tailRoll += a * 0.35 * sin(ph - 1.9)
            p.twist += a * 0.05 * sin(ph + 0.8)
        }
        if T.flap > 0 {
            let a = T.flap, ph = t * TAU * Self.beats
            for k in [\BirdPose.wingR, \BirdPose.wingL] {
                p[keyPath: k].open += a * (0.34 + 0.10 * cos(ph))
                p[keyPath: k].elev += a * (0.25 + 0.62 * sin(ph))
            }
            p.lift += a * 0.10 * sin(ph)
            p.roll += a * 0.13 * sin(ph * 0.5)
            p.headRoll -= a * 0.08 * sin(ph * 0.5)
            p.tailYaw += a * 0.28 * sin(ph * 0.5 + 0.9)
        }
        p.footR = feet[0]
        p.footL = feet[1]
        p.footYawR = wrapPi(footYaw[0] - yaw)
        p.footYawL = wrapPi(footYaw[1] - yaw)
        p.footPitchR = footPitch[0]
        p.footPitchL = footPitch[1]
        p.curlR = curl[0]
        p.curlL = curl[1]
        p.ground = min(feet[0].y, feet[1].y, y)
        if airborne { p.ground = stage.ground(pos) }
        return p
    }
}
