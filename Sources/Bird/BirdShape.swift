import Foundation
import simd

/// Rest-pose anatomy of a Java sparrow. Centimetres; +X forward, +Y up, +Z the bird's right.
enum BirdShape {
    // Joints
    static let neckBase = F3(0.90, 6.75, 0), headPivot = F3(2.15, 8.50, 0), jawPivot = F3(3.42, 8.36, 0),
        tailPivot = F3(-3.6, 3.30, 0)
    static let knee = F3(0.95, 3.85, 1.08), ankle = F3(-0.46, 1.93, 0.98), foot = F3(0.30, 0.155, 0.98)
    static let eye = F3(2.95, 9.00, 1.08), eyeR: Float = 0.335
    static let bodyPitch: Float = rad(37)
    static let beakBase = F3(3.62, 8.78, 0)
    // Wing plane: origin at the shoulder, x' forward along the body
    static let wingPitch: Float = rad(35), shoulder = F3(1.15, 6.95, 1.35)
    static var wingX: F3 { F3(cos(wingPitch), sin(wingPitch), 0) }

    @inline(__always) static func ell(_ p: F3, _ c: F3, _ r: F3, _ pitch: Float) -> Float {
        let d = p - c, cs = cos(pitch), sn = sin(pitch), q = F3(cs * d.x + sn * d.y, -sn * d.x + cs * d.y, d.z)
        let k0 = (q / r).len, k1 = (q / (r * r)).len
        return k1 < 1e-6 ? -min(r.x, min(r.y, r.z)) : k0 * (k0 - 1) / k1
    }
    /// Round cone between two points.
    @inline(__always) static func cone(_ p: F3, _ a: F3, _ b: F3, _ ra: Float, _ rb: Float) -> Float {
        let ba = b - a, l2 = dot(ba, ba), rr = ra - rb, a2 = l2 - rr * rr, il2 = 1 / l2, pa = p - a, y = dot(pa, ba), z = y - l2
        let xv = pa * l2 - ba * y, x2 = dot(xv, xv), y2 = y * y * l2, z2 = z * z * l2, k = (rr < 0 ? -1 : 1) * rr * rr * x2
        if (z < 0 ? -1 : 1) * a2 * z2 > k { return sqrt(x2 + z2) * il2 - rb }
        if (y < 0 ? -1 : 1) * a2 * y2 < k { return sqrt(x2 + y2) * il2 - ra }
        return (sqrt(x2 * a2 * il2) + y * rr) * il2 - ra
    }
    /// Outer plumage surface without the thighs.
    static func torso(_ p: F3) -> Float {
        // shallow socket so the orbital ring sits proud of the plumage
        smax(plain(p), 0.33 - (F3(p.x, p.y, abs(p.z)) - F3(eye.x, eye.y, 1.42)).len, 0.10)
    }
    static func plain(_ p: F3) -> Float {
        let q = F3(p.x, p.y, abs(p.z))
        var d = ell(q, F3(-0.60, 5.12, 0), F3(3.30, 2.44, 2.36), rad(35))
        d = smin(d, ell(q, F3(1.02, 5.92, 0), F3(2.22, 2.28, 2.20), rad(25)), 1.3)
        d = smin(d, ell(q, F3(-2.35, 4.02, 0), F3(2.10, 1.30, 1.38), rad(30)), 1.2)
        d = smin(d, ell(q, F3(-0.15, 4.15, 0), F3(2.30, 1.75, 1.95), rad(22)), 1.1)
        d = smin(d, ell(q, F3(1.62, 7.42, 0), F3(1.90, 1.80, 1.70), rad(55)), 1.2)
        d = smin(d, ell(q, F3(2.38, 7.25, 0), F3(0.98, 1.10, 1.10), rad(60)), 1.0)
        // head: skull, cheeks, forehead, chin
        d = smin(d, ell(q, F3(2.44, 8.82, 0), F3(1.52, 1.34, 1.33), 0), 0.80)
        d = smin(d, ell(q, F3(2.62, 8.32, 0.60), F3(0.95, 0.78, 0.70), rad(8)), 0.55)
        d = smin(d, ell(q, F3(3.22, 9.02, 0), F3(0.88, 0.71, 0.66), rad(-20)), 0.60)
        d = smin(d, ell(q, F3(3.10, 8.18, 0), F3(0.78, 0.52, 0.60), rad(4)), 0.55)
        // tail coverts
        d = smin(d, cone(F3(q.x, q.y, q.z * 0.80), F3(-2.55, 3.98, 0), F3(-5.75, 2.42, 0), 1.02, 0.13), 0.90)
        d = smin(d, cone(F3(q.x, q.y, q.z * 0.80), F3(-2.35, 3.20, 0), F3(-5.45, 2.14, 0), 0.92, 0.10), 0.90)
        return d
    }
    static func thigh(_ p: F3) -> Float { ell(F3(p.x, p.y, abs(p.z)), F3(0.10, 3.30, 1.10), F3(0.70, 1.08, 0.66), rad(-36)) }
    static func sdf(_ p: F3) -> Float { smin(torso(p), thigh(p), 0.65) }
    /// Smoother envelope the folded wings rest on; continues past the rump.
    static func wingBed(_ p: F3) -> Float {
        var d = plain(p)
        d = smin(d, ell(p, F3(-2.9, 3.98, 0), F3(4.4, 1.26, 1.60), rad(35)), 0.9)
        return d
    }
    static func grad(_ p: F3, _ f: (F3) -> Float) -> F3 {
        let e: Float = 0.02
        return F3(
            f(p + F3(e, 0, 0)) - f(p - F3(e, 0, 0)), f(p + F3(0, e, 0)) - f(p - F3(0, e, 0)),
            f(p + F3(0, 0, e)) - f(p - F3(0, 0, e))
        ).norm
    }
    /// 0 on the body, 1 on the head, along the neck.
    static func neckT(_ p: F3) -> Float {
        let a = headPivot - neckBase
        return dot(p - neckBase, a) / dot(a, a)
    }
    static func headness(_ p: F3) -> Float { sstep(0.55, 1.15, neckT(p)) }

    /// Direction feathers point (towards the tip), tangent to the surface.
    static func flow(_ p: F3, _ n: F3) -> F3 {
        let away = (p - F3(4.15, 8.75, 0)).norm
        var body = F3(-cos(rad(35)), -sin(rad(35)), 0)
        body += F3(0, -0.22, 0.10 * (p.z > 0 ? 1 : -1)) * sstep(0.3, 1.8, abs(p.z))
        body += F3(0, -0.55, 0) * sstep(-0.5, 2.2, p.x) * sstep(7.6, 5.2, p.y)  // breast falls downwards
        let hd = away + F3(-0.15, -0.35 * sstep(0.2, 1.2, abs(p.z)), 0)
        var f = mix(body.norm, hd.norm, headness(p))
        let th = sstep(0.25, -0.15, thigh(p)) * sstep(4.4, 3.2, p.y)
        f = mix(f, F3(-0.45, -0.85, 0), th)
        f = mix(f, F3(-cos(rad(23)), -sin(rad(23)), 0), sstep(-2.9, -4.0, p.x))
        return (f - n * dot(f, n)).norm
    }
    /// Contour feather length at a surface point.
    static func featherLen(_ p: F3) -> Float {
        let eyeD = min((p - eye).len, (p - F3(eye.x, eye.y, -eye.z)).len), beakD = (p - beakBase).len
        let face = min(sstep(0.36, 1.4, eyeD), sstep(0.62, 1.9, beakD))
        var L = mix(0.15, 0.36, face)
        L = mix(L, 0.62, sstep(1.0, 0.35, neckT(p)))
        L = mix(L, 0.92, sstep(0.35, -0.7, neckT(p)))
        L = mix(L, 1.20, sstep(-2.2, -3.6, p.x))
        let th = sstep(0.2, -0.1, thigh(p)) * sstep(4.2, 3.0, p.y)
        L = mix(L, 0.52, th)
        L = mix(L, 1.05, sstep(-3.5, -4.8, p.x))
        return L
    }
}

/// Vertex of the rigid and skinned solid parts.
struct BirdVertex {
    var px: Float, py: Float, pz: Float, nx: Float, ny: Float, nz: Float, u: Float, v: Float
    var mat: UInt32, bones: UInt32, weights: UInt32, extra: Float
    var p: F3 { F3(px, py, pz) }
}
/// One contour feather in the rest pose.
struct ContourFeather {
    var px: Float, py: Float, pz: Float, len: Float
    var nx: Float, ny: Float, nz: Float, wid: Float
    var tx: Float, ty: Float, tz: Float, curv: Float
    var bones: UInt32, weights: UInt32, seed: Float, lift: Float
    var ao: Float, under: Float, region: Float, soft: Float
    var p: F3 { F3(px, py, pz) }
}
/// Flight feathers and wing coverts, laid out in the wing plane.
struct Quill {
    enum Kind: Int { case primary = 0, secondary, tertial, priCovert, greater, median, lesser, alula, under, tail }
    var kind: Kind, len: Float, wid: Float, height: Float, asym: Float
    var foldRoot: F2, foldAng: Float  // angle from straight back, positive towards the leading edge
    var openRoot: F2, openAng: Float
    var order: Float  // 0 innermost ... 1 outermost within its row
}

enum BirdMat {
    static let plume: UInt32 = 0, beak: UInt32 = 1, leg: UInt32 = 2, claw: UInt32 = 3, ring: UInt32 = 4, eye: UInt32 = 5,
        lid: UInt32 = 6, mouth: UInt32 = 7, wingArm: UInt32 = 8
}

enum Bone {
    static let body = 0, neck0 = 1, neckCount = 5, head = 6, jaw = 7, tail = 8
    static func leg(_ side: Int) -> Int { side > 0 ? 9 : 19 }  // tibia, tarsus, then 4 toes x 2
    static let count = 29
    static let rows = count
}
@inline(__always) func packBones(_ b: [(Int, Float)]) -> (UInt32, UInt32) {
    var top = b.sorted { $0.1 > $1.1 }.prefix(4).map { $0 }
    while top.count < 4 { top.append((0, 0)) }
    let s = max(top.reduce(0) { $0 + $1.1 }, 1e-6)
    var ids: UInt32 = 0, ws: UInt32 = 0, used: Int = 0
    for k in (0..<4).reversed() {
        var w = Int((top[k].1 / s * 255).rounded())
        if k == 0 { w = 255 - used } else { used += w }
        ids |= UInt32(top[k].0) << UInt32(8 * k)
        ws |= UInt32(max(0, min(255, w))) << UInt32(8 * k)
    }
    return (ids, ws)
}

final class BirdModel {
    var verts: [BirdVertex] = [], idx: [UInt32] = []
    var feathers: [ContourFeather] = []
    var quills: [Quill] = [], tail: [Quill] = []
    /// Folded wing bed: body-space position and normal sampled over the wing plane.
    static let bedW = 72, bedH = 40, bedX0: Float = -8.4, bedX1: Float = 2.4, bedB0: Float = -0.6, bedB1: Float = 5.4
    var bedPos: [F4] = [], bedNrm: [F4] = []

    static func skin(_ p: F3, thighs: Bool = true) -> [(Int, Float)] {
        var out: [(Int, Float)] = []
        let t = clampf(BirdShape.neckT(p), 0, 1), s = t * Float(Bone.neckCount + 1), k = min(Int(s), Bone.neckCount),
            f = s - Float(k)
        func bone(_ i: Int) -> Int { i == 0 ? Bone.body : (i > Bone.neckCount ? Bone.head : Bone.neck0 + i - 1) }
        out.append((bone(k), 1 - f))
        out.append((bone(k + 1), f))
        let tl = sstep(-2.9, -4.4, p.x)
        if tl > 0 {
            out = out.map { ($0.0, $0.1 * (1 - tl)) }
            out.append((Bone.tail, tl))
        }
        if thighs {
            let a = BirdShape.knee, b = BirdShape.ankle, q = F3(p.x, p.y, abs(p.z)), ab = b - a,
                h = clampf(dot(q - a, ab) / dot(ab, ab), 0, 1.2), d = (q - a - ab * h).len
            let w = sstep(1.35, 0.55, d) * sstep(0.10, 0.75, h) * sstep(3.9, 2.7, p.y)
            if w > 0 {
                out = out.map { ($0.0, $0.1 * (1 - w)) }
                out.append((Bone.leg(p.z > 0 ? 1 : -1), w))
            }
        }
        return out.filter { $0.1 > 0.002 }
    }
    @discardableResult func add(_ p: F3, _ n: F3, _ uv: F2, _ mat: UInt32, _ b: [(Int, Float)], extra: Float = 0) -> UInt32 {
        let (bi, bw) = packBones(b)
        verts.append(
            BirdVertex(
                px: p.x, py: p.y, pz: p.z, nx: n.x, ny: n.y, nz: n.z, u: uv.x, v: uv.y, mat: mat, bones: bi, weights: bw,
                extra: extra))
        return UInt32(verts.count - 1)
    }
    func quad(_ a: UInt32, _ b: UInt32, _ c: UInt32, _ d: UInt32) { idx += [a, b, c, a, c, d] }
}
