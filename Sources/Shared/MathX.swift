import Foundation
import simd

typealias F2 = SIMD2<Float>
typealias F3 = SIMD3<Float>
typealias F4 = SIMD4<Float>
typealias Quat = simd_quatf
typealias M4 = simd_float4x4
typealias M3 = simd_float3x3

let PI: Float = .pi
let TAU: Float = .pi * 2

@inline(__always) func rad(_ d: Float) -> Float { d * .pi / 180 }
@inline(__always) func deg(_ r: Float) -> Float { r * 180 / .pi }
@inline(__always) func clampf(_ x: Float, _ a: Float, _ b: Float) -> Float { min(max(x, a), b) }
@inline(__always) func sat(_ x: Float) -> Float { min(max(x, 0), 1) }
@inline(__always) func mix(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }
@inline(__always) func mix(_ a: F3, _ b: F3, _ t: Float) -> F3 { a + (b - a) * t }
@inline(__always) func mix(_ a: F2, _ b: F2, _ t: Float) -> F2 { a + (b - a) * t }
@inline(__always) func sstep(_ a: Float, _ b: Float, _ x: Float) -> Float {
    let t = sat((x - a) / (b - a))
    return t * t * (3 - 2 * t)
}
@inline(__always) func linstep(_ a: Float, _ b: Float, _ x: Float) -> Float { sat((x - a) / (b - a)) }
/// Smooth minimum (polynomial); k is the blend radius.
@inline(__always) func smin(_ a: Float, _ b: Float, _ k: Float) -> Float {
    let h = max(k - abs(a - b), 0) / k
    return min(a, b) - h * h * k * 0.25
}
@inline(__always) func smax(_ a: Float, _ b: Float, _ k: Float) -> Float { -smin(-a, -b, k) }

extension F3 {
    @inline(__always) var len: Float { simd_length(self) }
    @inline(__always) var norm: F3 {
        let l = simd_length(self)
        return l > 1e-12 ? self / l : F3(0, 1, 0)
    }
    /// Any unit vector perpendicular to self (self must be unit length).
    var anyPerp: F3 { (abs(y) < 0.95 ? simd_cross(self, F3(0, 1, 0)) : simd_cross(self, F3(1, 0, 0))).norm }
}
@inline(__always) func dot(_ a: F3, _ b: F3) -> Float { simd_dot(a, b) }
@inline(__always) func cross(_ a: F3, _ b: F3) -> F3 { simd_cross(a, b) }

extension M4 {
    static let identity = matrix_identity_float4x4
    init(translation t: F3) {
        self = matrix_identity_float4x4
        columns.3 = F4(t, 1)
    }
    init(scale s: F3) { self.init(diagonal: F4(s, 1)) }
    init(rot q: Quat) { self = simd_matrix4x4(q) }
    init(basis x: F3, _ y: F3, _ z: F3, origin o: F3) { self.init(F4(x, 0), F4(y, 0), F4(z, 0), F4(o, 1)) }
    init(rot q: Quat, pos p: F3) {
        self = simd_matrix4x4(q)
        columns.3 = F4(p, 1)
    }
    @inline(__always) func point(_ p: F3) -> F3 {
        let r = self * F4(p, 1)
        return F3(r.x, r.y, r.z)
    }
    @inline(__always) func vector(_ p: F3) -> F3 {
        let r = self * F4(p, 0)
        return F3(r.x, r.y, r.z)
    }
    var pos: F3 { F3(columns.3.x, columns.3.y, columns.3.z) }
    var upper3: M3 {
        M3(
            F3(columns.0.x, columns.0.y, columns.0.z), F3(columns.1.x, columns.1.y, columns.1.z),
            F3(columns.2.x, columns.2.y, columns.2.z))
    }

    /// Right-handed view matrix looking from eye to target (camera looks down -Z).
    static func lookAt(eye: F3, target: F3, up: F3 = F3(0, 1, 0)) -> M4 {
        let z = (eye - target).norm, x = cross(up, z).norm, y = cross(z, x)
        return M4(
            F4(x.x, y.x, z.x, 0), F4(x.y, y.y, z.y, 0), F4(x.z, y.z, z.z, 0), F4(-dot(x, eye), -dot(y, eye), -dot(z, eye), 1))
    }
    /// Perspective with reversed depth: near plane -> 1, far plane -> 0.
    static func perspectiveRevZ(fovY: Float, aspect: Float, near n: Float, far f: Float) -> M4 {
        let s = 1 / tan(fovY * 0.5)
        return M4(F4(s / aspect, 0, 0, 0), F4(0, s, 0, 0), F4(0, 0, n / (f - n), -1), F4(0, 0, f * n / (f - n), 0))
    }
    /// Orthographic, depth 0 at near and 1 at far.
    static func ortho(l: Float, r: Float, b: Float, t: Float, near n: Float, far f: Float) -> M4 {
        M4(
            F4(2 / (r - l), 0, 0, 0), F4(0, 2 / (t - b), 0, 0), F4(0, 0, -1 / (f - n), 0),
            F4(-(r + l) / (r - l), -(t + b) / (t - b), -n / (f - n), 1))
    }
}

extension Quat {
    static let id = Quat(ix: 0, iy: 0, iz: 0, r: 1)
    init(_ axis: F3, _ angle: Float) { self.init(angle: angle, axis: axis) }
    /// Rotation whose columns are the given orthonormal basis.
    init(basis x: F3, _ y: F3, _ z: F3) { self.init(M3(x, y, z)) }
    /// Yaw about +Y, pitch about +Z (nose up positive for an X-forward body), roll about +X.
    static func ypr(yaw: Float, pitch: Float, roll: Float) -> Quat {
        Quat(F3(0, 1, 0), yaw) * Quat(F3(0, 0, 1), pitch) * Quat(F3(1, 0, 0), roll)
    }
    /// Shortest-path interpolation.
    static func sl(_ a: Quat, _ b: Quat, _ t: Float) -> Quat { simd_slerp(a, b, t) }
}

/// Small, fast, deterministic random generator (PCG32).
struct RNG {
    private var state: UInt64, inc: UInt64
    init(_ seed: UInt64, stream: UInt64 = 54) {
        state = 0
        inc = (stream << 1) | 1
        _ = next()
        state = state &+ seed
        _ = next()
    }
    @inline(__always) mutating func next() -> UInt32 {
        let old = state
        state = old &* 6364136223846793005 &+ inc
        let xs = UInt32(truncatingIfNeeded: ((old >> 18) ^ old) >> 27), rot = UInt32(old >> 59)
        return (xs >> rot) | (xs << ((~rot &+ 1) & 31))
    }
    @inline(__always) mutating func f() -> Float { Float(next() >> 8) * (1.0 / 16777216.0) }
    @inline(__always) mutating func r(_ a: Float, _ b: Float) -> Float { a + (b - a) * f() }
    @inline(__always) mutating func s() -> Float { f() * 2 - 1 }
    @inline(__always) mutating func i(_ n: Int) -> Int { Int(next() % UInt32(max(n, 1))) }
    @inline(__always) mutating func chance(_ p: Float) -> Bool { f() < p }
    mutating func gauss() -> Float { sqrt(-2 * log(max(f(), 1e-7))) * cos(TAU * f()) }
    mutating func dir() -> F3 {
        let z = s(), a = f() * TAU, q = sqrt(max(0, 1 - z * z))
        return F3(q * cos(a), z, q * sin(a))
    }
    mutating func disk() -> F2 {
        let a = f() * TAU, q = sqrt(f())
        return F2(cos(a), sin(a)) * q
    }
    mutating func pick<T>(_ a: [T]) -> T { a[i(a.count)] }
}

@inline(__always) func hash1(_ x: UInt32) -> UInt32 {
    var v = x &* 747796405 &+ 2891336453
    v = ((v >> ((v >> 28) &+ 4)) ^ v) &* 277803737
    return (v >> 22) ^ v
}
@inline(__always) func hashf(_ x: Int, _ y: Int, _ z: Int = 0) -> Float {
    let h = hash1(UInt32(truncatingIfNeeded: x) &+ hash1(UInt32(truncatingIfNeeded: y) &+ hash1(UInt32(truncatingIfNeeded: z))))
    return Float(h >> 8) * (1.0 / 16777216.0)
}

/// Gradient noise, roughly in -1...1.
func pnoise(_ p: F3) -> Float {
    let i = F3(floor(p.x), floor(p.y), floor(p.z)), f = p - i
    let u = f * f * f * (f * (f * 6 - 15) + 10)
    let ix = Int(i.x), iy = Int(i.y), iz = Int(i.z)
    @inline(__always) func g(_ dx: Int, _ dy: Int, _ dz: Int) -> Float {
        let h =
            hash1(
                UInt32(truncatingIfNeeded: ix + dx)
                    &+ hash1(UInt32(truncatingIfNeeded: iy + dy) &+ hash1(UInt32(truncatingIfNeeded: iz + dz)))) & 15
        let x = f.x - Float(dx), y = f.y - Float(dy), z = f.z - Float(dz)
        let a = h < 8 ? x : y, b = h < 4 ? y : ((h == 12 || h == 14) ? x : z)
        return ((h & 1) == 0 ? a : -a) + ((h & 2) == 0 ? b : -b)
    }
    let x00 = mix(g(0, 0, 0), g(1, 0, 0), u.x), x10 = mix(g(0, 1, 0), g(1, 1, 0), u.x)
    let x01 = mix(g(0, 0, 1), g(1, 0, 1), u.x), x11 = mix(g(0, 1, 1), g(1, 1, 1), u.x)
    return mix(mix(x00, x10, u.y), mix(x01, x11, u.y), u.z)
}
func fbm(_ p: F3, _ oct: Int, gain: Float = 0.5, lac: Float = 2.03) -> Float {
    var a: Float = 0.5, s: Float = 0, q = p
    for _ in 0..<oct {
        s += a * pnoise(q)
        q = q * lac + F3(17.3, 9.1, 5.7)
        a *= gain
    }
    return s
}
func ridged(_ p: F3, _ oct: Int) -> Float {
    var a: Float = 0.5, s: Float = 0, q = p
    for _ in 0..<oct {
        let n = 1 - abs(pnoise(q))
        s += a * n * n
        q = q * 2.07 + F3(3.1, 7.7, 1.9)
        a *= 0.5
    }
    return s
}

/// Half-float conversion for texture uploads.
@inline(__always) func half(_ f: Float) -> UInt16 { Float16(f).bitPattern }

extension SIMD2 where Scalar == Float {
    @inline(__always) var len: Float { simd_length(self) }
    @inline(__always) var norm: SIMD2<Float> { simd_normalize(self) }
}
