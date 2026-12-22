import Foundation
import simd

struct FrameU {
    var viewProj = M4.identity, view = M4.identity, shadowVP = M4.identity
    var eye = F4.zero, right = F4.zero, up = F4.zero, fwd = F4.zero
    var sunDir = F4.zero, sunCol = F4.zero, view2 = F4.zero, focus = F4.zero
    var wind = F4.zero, goboA = F4.zero, goboB = F4.zero, misc = F4(1, 1, 0, 0)
    var sh: (F4, F4, F4, F4, F4, F4, F4, F4, F4) = (.zero, .zero, .zero, .zero, .zero, .zero, .zero, .zero, .zero)
    var plate = F4(1, 1, 0, 0)
}
struct BirdU {
    var params = F4.zero, lids = F4.zero
    var wingR: (F4, F4, F4, F4) = (.zero, .zero, .zero, .zero), wingL: (F4, F4, F4, F4) = (.zero, .zero, .zero, .zero)
    var tailP = F4.zero, center = F4.zero
    var occ: (F4, F4, F4, F4, F4, F4, F4, F4) = (.zero, .zero, .zero, .zero, .zero, .zero, .zero, .zero)
    var shOff = F4(1, 1, 1, 0)
}
struct BoneU {
    var r0: F4, r1: F4, r2: F4
    init(_ m: M4) {
        let c = m.columns
        r0 = F4(c.0.x, c.1.x, c.2.x, c.3.x)
        r1 = F4(c.0.y, c.1.y, c.2.y, c.3.y)
        r2 = F4(c.0.z, c.1.z, c.2.z, c.3.z)
    }
}
struct QuillU { var a: F4, b: F4, c: F4, d: F4 }
