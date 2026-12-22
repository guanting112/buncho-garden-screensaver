import Foundation
import simd

struct WingPose { var open: Float = 0, elev: Float = 0, sweep: Float = 0, twist: Float = 0, bend: Float = 0 }

/// Everything the animator controls. Offsets are in centimetres in the heading frame (x forward, y up, z right).
struct BirdPose {
    var pos = F3.zero  // world position of the point between the feet (m)
    var yaw: Float = 0  // heading about +Y
    var lift: Float = 0  // body height offset
    var shift = F2.zero  // body offset forward / sideways
    var pitch: Float = 0, roll: Float = 0, twist: Float = 0  // body rotation relative to the rest stance
    var headOfs = F3.zero  // head displacement relative to where the body carries it
    var headYaw: Float = 0, headPitch: Float = 0, headRoll: Float = 0
    var jaw: Float = 0
    var blinkR: Float = 0, blinkL: Float = 0
    var fluff: Float = 0, headFluff: Float = 0, shake: Float = 0, wet: Float = 0
    var wingR = WingPose(), wingL = WingPose()
    var tailPitch: Float = 0, tailYaw: Float = 0, tailRoll: Float = 0, tailSpread: Float = 0
    var footR = F3(0, 0, 0.0098), footL = F3(0, 0, -0.0098)  // world positions of the foot joints (m)
    var footYawR: Float = 0, footYawL: Float = 0, footPitchR: Float = 0, footPitchL: Float = 0
    var curlR: Float = 0, curlL: Float = 0  // 0 flat, >0 gripping, <0 spread upwards
    var ground: Float = 0  // local ground height (m) for ambient shading
}

struct SolvedBird {
    var bones: [M4]  // rest cm -> world m
    var occ: [F4]  // occluder spheres in world space
    var center: F3
    var beakTip: F3, headPos: F3, footR: F3, footL: F3
}

enum BirdRig {
    /// Average foot joint height above the ground in rest pose (cm).
    static let footH = BirdShape.foot.y
    static let pivot = F3(0.15, 4.4, 0)

    static func headingMatrix(_ p: BirdPose) -> M4 {
        M4(rot: Quat(F3(0, 1, 0), p.yaw), pos: p.pos) * M4(scale: F3(0.01, 0.01, 0.01))
    }

    static func bodyLocal(_ p: BirdPose) -> M4 {
        let q = Quat(F3(0, 1, 0), p.twist) * Quat(F3(0, 0, 1), p.pitch) * Quat(F3(1, 0, 0), p.roll)
        return M4(translation: F3(p.shift.x, p.lift, p.shift.y) + pivot) * M4(rot: q) * M4(translation: -pivot)
    }
    static func frame(_ x: F3, side: F3) -> M3 {
        let z = (side - x * dot(side, x)).norm
        return M3(x, cross(z, x), z)
    }

    static func solve(_ p: BirdPose) -> SolvedBird {
        var b = [M4](repeating: .identity, count: Bone.count)
        let H = headingMatrix(p), B = bodyLocal(p),
            qB = Quat(F3(0, 1, 0), p.twist) * Quat(F3(0, 0, 1), p.pitch) * Quat(F3(1, 0, 0), p.roll)
        b[Bone.body] = B
        // head and neck
        let qH = Quat.ypr(yaw: p.headYaw, pitch: p.headPitch, roll: p.headRoll), rest = BirdShape.headPivot,
            base = BirdShape.neckBase
        var hp = B.point(rest) + p.headOfs
        let p0 = B.point(base)
        let reach = (hp - p0).len
        if reach > 5.4 { hp = p0 + (hp - p0) * (5.4 / reach) }
        let hM = M4(translation: hp) * M4(rot: qH) * M4(translation: -rest)
        b[Bone.head] = hM
        let ax = (rest - base).norm, d = (hp - p0).len, m0 = qB.act(ax) * d, m1 = qH.act(ax) * d * 0.9
        for k in 0..<Bone.neckCount {
            let t = Float(k + 1) / Float(Bone.neckCount + 1), t2 = t * t, t3 = t2 * t
            let q = p0 * (2 * t3 - 3 * t2 + 1) + m0 * (t3 - 2 * t2 + t) + hp * (-2 * t3 + 3 * t2) + m1 * (t3 - t2),
                r = Quat.sl(qB, qH, sstep(0, 1, t))
            b[Bone.neck0 + k] = M4(translation: q) * M4(rot: r) * M4(translation: -mix(base, rest, t))
        }
        b[Bone.jaw] =
            hM * M4(translation: BirdShape.jawPivot) * M4(rot: Quat(F3(0, 0, 1), -p.jaw)) * M4(translation: -BirdShape.jawPivot)
        let tq = Quat(F3(0, 1, 0), p.tailYaw) * Quat(F3(0, 0, 1), -p.tailPitch) * Quat(F3(1, 0, 0), p.tailRoll)
        b[Bone.tail] = B * M4(translation: BirdShape.tailPivot) * M4(rot: tq) * M4(translation: -BirdShape.tailPivot)
        // legs
        let Hi = H.inverse
        for sd in [1, -1] {
            let s = Float(sd), L = Bone.leg(sd), K0 = BirdShape.knee * F3(1, 1, s), A0 = BirdShape.ankle * F3(1, 1, s),
                F0 = BirdShape.foot * F3(1, 1, s)
            // the femur counter-rotates, so the knee follows the body only partly
            let K = mix(B.point(K0), K0 + F3(p.shift.x * 0.8, p.lift, p.shift.y * 0.8), 0.68)
            var F = Hi.point(sd > 0 ? p.footR : p.footL)
            let la = (A0 - K0).len, lb = (F0 - A0).len
            var v = F - K
            var dist = v.len
            let mx = la + lb - 0.02
            if dist > mx {
                F = K + v * (mx / dist)
                v = F - K
                dist = mx
            }
            let u = v / dist, x = clampf((la * la - lb * lb + dist * dist) / (2 * dist), -la, la),
                h = sqrt(max(la * la - x * x, 0))
            var pole = F3(-1, 0.1, 0.10 * s)
            pole = (pole - u * dot(pole, u)).norm
            let A = K + u * x + pole * h, zAx = F3(0, 0, 1)
            func seg(_ r0: F3, _ r1: F3, _ q0: F3, _ q1: F3) -> M4 {
                let R = frame((q1 - q0).norm, side: zAx) * frame((r1 - r0).norm, side: zAx).transpose
                return M4(translation: q0) * M4(rot: Quat(R)) * M4(translation: -r0)
            }
            b[L] = seg(K0, A0, K, A)
            b[L + 1] = seg(A0, F0, A, F)
            let fy = sd > 0 ? p.footYawR : p.footYawL, fp = sd > 0 ? p.footPitchR : p.footPitchL, c = sd > 0 ? p.curlR : p.curlL
            let Q = Quat(F3(0, 1, 0), fy) * Quat(F3(0, 0, 1), fp)
            for k in 0..<4 {
                let td = BirdModel.toeDir(k, s), a = cross(td, F3(0, 1, 0)).norm, J = F0 + td * BirdModel.toes[k].len * 0.52
                let M = M4(translation: F) * M4(rot: Q * Quat(a, -c * (k == 3 ? 0.75 : 0.55))) * M4(translation: -F0)
                b[L + 2 + k * 2] = M
                b[L + 3 + k * 2] = M * M4(translation: J) * M4(rot: Quat(a, -c * 0.95)) * M4(translation: -J)
            }
        }
        for k in 0..<b.count { b[k] = H * b[k] }
        func w(_ i: Int, _ q: F3, _ r: Float) -> F4 { F4(b[i].point(q), r * 0.01) }
        let f = 1 + p.fluff * 0.08
        let occ = [
            w(0, F3(-0.75, 5.1, 0), 2.15 * f), w(0, F3(0.9, 5.95, 0), 2.0 * f), w(0, F3(-2.9, 3.75, 0), 1.2),
            w(Bone.head, F3(2.5, 8.8, 0), 1.28), w(Bone.tail, F3(-6.2, 2.0, 0), 0.62),
            w(Bone.leg(1) + 1, F3(0.35, 0.3, 0.98), 0.42), w(Bone.leg(-1) + 1, F3(0.35, 0.3, -0.98), 0.42),
            w(Bone.head, F3(4.4, 8.6, 0), 0.5),
        ]
        return SolvedBird(
            bones: b, occ: occ, center: b[0].point(F3(-0.6, 5.2, 0)), beakTip: b[Bone.head].point(F3(5.25, 8.18, 0)),
            headPos: b[Bone.head].point(F3(2.5, 8.8, 0)), footR: H.point(Hi.point(p.footR)), footL: H.point(Hi.point(p.footL)))
    }

    /// Wing frame in rest-body space for the vertex shader.
    static func wingUniform(_ w: WingPose, side: Float) -> [F4] {
        var X = BirdShape.wingX
        let U = cross(F3(0, 0, 1), X), Z = F3(0, 0, side)
        var B = Z * cos(w.elev) + U * sin(w.elev), N = U * cos(w.elev) - Z * sin(w.elev)
        if w.sweep != 0 {
            let q = Quat(N, w.sweep * side)
            X = q.act(X)
            B = q.act(B)
        }
        if w.twist != 0 {
            let q = Quat(B, w.twist * side)
            X = q.act(X)
            N = q.act(N)
        }
        let o = BirdShape.shoulder * F3(1, 1, side)
        return [F4(o, w.open), F4(X, w.bend), F4(B, 1), F4(N, 0)]
    }
}
