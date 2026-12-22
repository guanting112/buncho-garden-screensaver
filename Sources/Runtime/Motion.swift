import Foundation
import simd

@inline(__always) func wrapPi(_ a: Float) -> Float {
    var x = a.truncatingRemainder(dividingBy: TAU)
    if x > .pi { x -= TAU }
    if x < -.pi { x += TAU }
    return x
}
/// Heading of a ground direction (x, z).
@inline(__always) func heading(_ d: F2) -> Float { atan2(-d.y, d.x) }
@inline(__always) func along(_ yaw: Float) -> F2 { F2(cos(yaw), -sin(yaw)) }
/// Rotates a local ground offset (forward, right) into world x/z.
@inline(__always) func toWorld(_ o: F2, _ yaw: Float) -> F2 { F2(cos(yaw), -sin(yaw)) * o.x + F2(sin(yaw), cos(yaw)) * o.y }

/// Damped spring; w is the angular frequency, z the damping ratio.
struct Spring {
    var x: Float, v: Float = 0
    init(_ x: Float = 0) { self.x = x }
    mutating func step(_ target: Float, _ w: Float, _ dt: Float, z: Float = 1) {
        v += (w * w * (target - x) - 2 * z * w * v) * dt
        x += v * dt
    }
}
/// Minimum-jerk movement, the way animals move eyes and heads between fixations.
struct Tween {
    var a: Float, b: Float, t: Float = 1, d: Float = 1
    init(_ x: Float = 0) {
        a = x
        b = x
    }
    var x: Float {
        let s = sat(t / d)
        return a + (b - a) * (s * s * s * (10 + s * (6 * s - 15)))
    }
    mutating func go(_ to: Float, _ dur: Float) {
        a = x
        b = to
        t = 0
        d = max(dur, 0.02)
    }
    mutating func step(_ dt: Float) { t += dt }
    var done: Bool { t >= d }
}
/// Smooth 1D value noise for tiny involuntary movements.
func wander(_ t: Float, _ seed: Float) -> Float { pnoise(F3(t, seed * 13.7, seed * 3.1)) }
