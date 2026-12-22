import Foundation
import simd

/// 32-byte vertex shared with PathTracer.metal.
struct Vtx {
    var px: Float, py: Float, pz: Float
    var nx: Float, ny: Float, nz: Float
    var u: Float, v: Float
    init(_ p: F3, _ n: F3, _ uv: F2 = .zero) {
        px = p.x
        py = p.y
        pz = p.z
        nx = n.x
        ny = n.y
        nz = n.z
        u = uv.x
        v = uv.y
    }
    var p: F3 {
        get { F3(px, py, pz) }
        set {
            px = newValue.x
            py = newValue.y
            pz = newValue.z
        }
    }
    var n: F3 {
        get { F3(nx, ny, nz) }
        set {
            nx = newValue.x
            ny = newValue.y
            nz = newValue.z
        }
    }
    var uv: F2 {
        get { F2(u, v) }
        set {
            u = newValue.x
            v = newValue.y
        }
    }
}

final class MeshData {
    var v: [Vtx] = []
    var i: [UInt32] = []
    @discardableResult func add(_ p: F3, _ n: F3, _ uv: F2 = .zero) -> UInt32 {
        v.append(Vtx(p, n, uv))
        return UInt32(v.count - 1)
    }
    func tri(_ a: UInt32, _ b: UInt32, _ c: UInt32) {
        i.append(a)
        i.append(b)
        i.append(c)
    }
    func quad(_ a: UInt32, _ b: UInt32, _ c: UInt32, _ d: UInt32) {
        tri(a, b, c)
        tri(a, c, d)
    }
    func append(_ o: MeshData, _ m: M4 = .identity) {
        let base = UInt32(v.count), r = m.upper3
        v.reserveCapacity(v.count + o.v.count)
        i.reserveCapacity(i.count + o.i.count)
        for x in o.v { v.append(Vtx(m.point(x.p), (r * x.n).norm, x.uv)) }
        for x in o.i { i.append(base + x) }
    }
    /// Smooth area-weighted normals from the triangle list.
    func recomputeNormals() {
        var acc = [F3](repeating: .zero, count: v.count)
        var t = 0
        while t < i.count {
            let a = Int(i[t]), b = Int(i[t + 1]), c = Int(i[t + 2])
            let n = cross(v[b].p - v[a].p, v[c].p - v[a].p)
            acc[a] += n
            acc[b] += n
            acc[c] += n
            t += 3
        }
        for k in 0..<v.count { v[k].n = acc[k].norm }
    }
    /// Give every triangle its own vertices and a flat normal.
    func flatShaded() -> MeshData {
        let m = MeshData()
        var t = 0
        while t < i.count {
            let a = v[Int(i[t])], b = v[Int(i[t + 1])], c = v[Int(i[t + 2])]
            let n = cross(b.p - a.p, c.p - a.p).norm
            let x = m.add(a.p, n, a.uv), y = m.add(b.p, n, b.uv), z = m.add(c.p, n, c.uv)
            m.tri(x, y, z)
            t += 3
        }
        return m
    }
}

/// Material identifiers; keep in sync with PathTracer.metal.
enum Mat: UInt32 {
    case soil = 0, moss, stone, rock, lantern, bambooDry, bambooGreen, rope, mapleLeaf, bark
    case shrubLeaf, gravel, wood, plaster, tile, paper, water, grass, debris, darkWood
    case petal, fern, wetStone, tint
}

/// Visibility classes for ray masks.
enum RayMask {
    static let solid: UInt32 = 0x01
    /// Overhead foliage, split in four groups that sway independently at runtime.
    static func canopy(_ group: Int) -> UInt32 { 0x02 << UInt32(group & 3) }
    static let canopyAll: UInt32 = 0x1e
    /// Water surfaces: seen by camera and bounce rays, ignored by shadow rays.
    static let water: UInt32 = 0x20
}

struct InstRec {
    var xf: M4
    var mesh: UInt32
    var mat: UInt32
    var seed: Float
    var tint: UInt32
    var mask: UInt32
}

func packTint(_ c: F3, _ a: Float = 1) -> UInt32 {
    func q(_ x: Float) -> UInt32 { UInt32(clampf(x, 0, 1) * 255 + 0.5) }
    return q(c.x) | q(c.y) << 8 | q(c.z) << 16 | q(a) << 24
}

final class SceneBuilder {
    var meshes: [MeshData] = []
    var inst: [InstRec] = []
    func mesh(_ m: MeshData) -> Int {
        meshes.append(m)
        return meshes.count - 1
    }
    func place(
        _ mesh: Int, _ xf: M4, _ mat: Mat, seed: Float = 0, tint: F3 = F3(1, 1, 1), a: Float = 1, mask: UInt32 = RayMask.solid
    ) {
        inst.append(InstRec(xf: xf, mesh: UInt32(mesh), mat: mat.rawValue, seed: seed, tint: packTint(tint, a), mask: mask))
    }
    /// Add a one-off mesh at the origin.
    func single(
        _ m: MeshData, _ mat: Mat, seed: Float = 0, tint: F3 = F3(1, 1, 1), a: Float = 1, mask: UInt32 = RayMask.solid,
        xf: M4 = .identity
    ) {
        place(mesh(m), xf, mat, seed: seed, tint: tint, a: a, mask: mask)
    }
    var stats: String {
        var tris = 0, unique = 0
        for m in meshes { unique += m.i.count / 3 }
        for x in inst { tris += meshes[Int(x.mesh)].i.count / 3 }
        return "\(meshes.count) meshes, \(unique) unique tris, \(inst.count) instances, \(tris / 1_000_000)M instanced tris"
    }
}
