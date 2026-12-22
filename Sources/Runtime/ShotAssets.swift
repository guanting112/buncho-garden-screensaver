import Foundation
import Metal
import simd

/// GPU resources and terrain of one baked garden view.
final class ShotAssets {
    let meta: PlateFile.Meta, amb: MTLTexture, sun: MTLTexture, depth: MTLTexture, sway: MTLTexture, gobo: MTLTexture,
        env: MTLTexture, terrain: Terrain
    let eye: F3, right: F3, up: F3, fwd: F3, tanX: Float, tanY: Float, view: M4, proj: M4

    init(dev: MTLDevice, queue: MTLCommandQueue, lib: MTLLibrary, path: String) throws {
        let f = try PlateFile(path: path)
        meta = f.meta
        func tex(_ name: String, _ fmt: MTLPixelFormat, block: Bool, bpp: Int) throws -> MTLTexture {
            guard let (b, d) = f.blob(name) else {
                throw NSError(domain: "Shot", code: 2, userInfo: [NSLocalizedDescriptionKey: "missing \(name)"])
            }
            let t = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: fmt, width: b.w, height: b.h, mipmapped: false)
            t.usage = .shaderRead
            t.storageMode = .shared
            let x = dev.makeTexture(descriptor: t)!
            d.withUnsafeBytes {
                x.replace(
                    region: MTLRegionMake2D(0, 0, b.w, b.h), mipmapLevel: 0, withBytes: $0.baseAddress!,
                    bytesPerRow: block ? (b.w + 3) / 4 * 16 : b.w * bpp)
            }
            return x
        }
        amb = try tex("amb", .bc6H_rgbuFloat, block: true, bpp: 0)
        sun = try tex("sun", .bc6H_rgbuFloat, block: true, bpp: 0)
        depth = try tex("depth", .r16Unorm, block: false, bpp: 2)
        sway = try tex("sway", .r8Unorm, block: false, bpp: 1)
        gobo = try tex("gobo", .rgba8Unorm, block: false, bpp: 4)
        // the reflection probe gets a full mip chain so rough surfaces can use blurred levels
        let e0 = try tex("env", .bc6H_rgbuFloat, block: true, bpp: 0),
            ed = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .rgba16Float, width: e0.width, height: e0.height, mipmapped: true)
        ed.usage = [.shaderRead, .shaderWrite]
        ed.storageMode = .private
        env = dev.makeTexture(descriptor: ed)!
        let cb = queue.makeCommandBuffer()!, ce = cb.makeComputeCommandEncoder()!
        ce.setComputePipelineState(try dev.makeComputePipelineState(function: lib.makeFunction(name: "copyEnv")!))
        ce.setTexture(e0, index: 0)
        ce.setTexture(env, index: 1)
        ce.dispatchThreads(
            MTLSize(width: e0.width, height: e0.height, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
        ce.endEncoding()
        let be = cb.makeBlitCommandEncoder()!
        be.generateMipmaps(for: env)
        be.endEncoding()
        cb.commit()
        cb.waitUntilCompleted()

        let ey = F3(meta.eye[0], meta.eye[1], meta.eye[2]), tg = F3(meta.target[0], meta.target[1], meta.target[2]),
            fw = (tg - ey).norm, rt = cross(fw, F3(0, 1, 0)).norm, u = cross(rt, fw)
        eye = ey
        fwd = fw
        right = rt
        up = u
        let ty = tan(rad(meta.fovY) * 0.5), tx = ty * 16 / 9
        tanY = ty
        tanX = tx
        view = .lookAt(eye: ey, target: tg)
        proj = .perspectiveRevZ(fovY: rad(meta.fovY), aspect: 16.0 / 9.0, near: 0.05, far: 60)
        // a spot is usable when the ground is on screen and a standing bird is not hidden by foreground plants
        let (db, dd) = f.blob("depth")!, zn = meta.zn
        terrain = dd.withUnsafeBytes { raw -> Terrain in
            let q = raw.bindMemory(to: UInt16.self)
            func project(_ p: F3) -> (F2, Float, Float) {
                let d = p - ey, z = dot(d, fw), n = F2(dot(d, rt) / (z * tx), dot(d, u) / (z * ty))
                let x = Int((n.x * 0.5 + 0.5) * Float(db.w)), y = Int((0.5 - n.y * 0.5) * Float(db.h))
                let zp = x < 0 || y < 0 || x >= db.w || y >= db.h || z < 0.1 ? -1 : zn / max(Float(q[y * db.w + x]) / 65535, 1e-4)
                return (n, z, zp)
            }
            return Terrain(f) { p in
                if p.y < -0.5 { return false }
                let a = project(p), b = project(p + F3(0, 0.055, 0)), c = project(p + F3(0, 0.10, 0)),
                    g = project(p + F3(0, 0.022, 0))
                return abs(a.0.x) < 0.80 && a.0.y > -0.90 && c.0.y < 0.90 && a.2 > a.1 - 0.05 && g.2 > g.1 - 0.02 && b.2 > b.1
                    && c.2 > c.1
            }
        }
    }
}
