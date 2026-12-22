import Foundation
import Metal
import simd

struct GoboPGPU {
    var X = F4.zero, Y = F4.zero, org = F4.zero
    var n: UInt32 = 0, spp: UInt32 = 0, p0: UInt32 = 0, p1: UInt32 = 0
    var ext: Float = 1, a: Float = 0, b: Float = 0, c: Float = 0
}
struct HgtPGPU {
    var lo = F4.zero, step = F4.zero
    var n = SIMD2<UInt32>.zero, pad = SIMD2<UInt32>.zero
}

extension Tracer {
    /// Dispatches in thin strips so the desktop stays responsive; a strip the system interrupts is split and retried.
    private func run(
        _ name: String, _ t: MTLTexture, _ c: inout CamGPU, extra: ((MTLComputeCommandEncoder) -> Void)? = nil, rows: Int = 64
    ) {
        let p = pipe(name)
        func strip(_ y: Int, _ n: Int, _ level: Int) {
            c.tileOfs = SIMD2(0, UInt32(y))
            let cb = q.makeCommandBuffer()!, e = cb.makeComputeCommandEncoder()!
            e.setComputePipelineState(p)
            bind(e)
            e.setBytes(&c, length: MemoryLayout<CamGPU>.stride, index: 0)
            extra?(e)
            e.setTexture(t, index: 0)
            e.dispatchThreads(
                MTLSize(width: t.width, height: n, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
            e.endEncoding()
            cb.commit()
            cb.waitUntilCompleted()
            guard let er = cb.error else { return }
            if n == 1 || level > 6 {
                logLine("\(name) failed: \(er)")
                exit(1)
            }
            usleep(80_000)
            strip(y, n / 2, level + 1)
            strip(y + n / 2, n - n / 2, level + 1)
        }
        var y = 0
        while y < t.height {
            let n = min(rows, t.height - y)
            strip(y, n, 0)
            y += n
        }
    }
    func readF4(_ t: MTLTexture) -> [F4] {
        var o = [F4](repeating: .zero, count: t.width * t.height)
        o.withUnsafeMutableBytes {
            t.getBytes($0.baseAddress!, bytesPerRow: t.width * 16, from: MTLRegionMake2D(0, 0, t.width, t.height), mipmapLevel: 0)
        }
        return o
    }

    func env(at p: F3, light: LightDef, w: Int = 512, h: Int = 256, spp: Int) -> [F4] {
        let t = tex(w, h)
        var c = CamGPU()
        light.fill(&c)
        c.eye = F4(p, 0)
        c.size = SIMD2(UInt32(w), UInt32(h))
        c.maxDepth = 6
        c.gobo = F4(0, 1, 1, 0)
        for k in 0..<spp {
            c.sample = UInt32(k)
            run("renderEnv", t, &c, rows: 128)
        }
        return readF4(t).map { F4($0.x, $0.y, $0.z, 0) / max($0.w, 1) }
    }
    func gobo(light: LightDef, center: F3, ext: Float, n: Int = 768, spp: Int = 40) -> ([F4], F3, F3) {
        let t = tex(n, n)
        var c = CamGPU()
        light.fill(&c)
        let s = light.sunDir, X = cross(F3(0, 1, 0), s).norm, Y = cross(s, X)
        var g = GoboPGPU()
        g.X = F4(X, 0)
        g.Y = F4(Y, 0)
        g.org = F4(center, 0)
        g.n = UInt32(n)
        g.spp = UInt32(spp)
        g.ext = ext
        run("bakeGobo", t, &c, extra: { $0.setBytes(&g, length: MemoryLayout<GoboPGPU>.stride, index: 5) }, rows: 4)
        return (readF4(t), X, Y)
    }
    func heights(lo: F3, step: Float, nx: Int, nz: Int) -> [F4] {
        let t = tex(nx, nz)
        var c = CamGPU(), g = HgtPGPU()
        g.lo = F4(lo, 0)
        g.step = F4(step, 0, 0, 0)
        g.n = SIMD2(UInt32(nx), UInt32(nz))
        run("heightMap", t, &c, extra: { $0.setBytes(&g, length: MemoryLayout<HgtPGPU>.stride, index: 5) }, rows: 64)
        return readF4(t)
    }
}

func projectSH(_ env: [F4], _ w: Int, _ h: Int) -> [[Float]] {
    var s = [F3](repeating: .zero, count: 9)
    for y in 0..<h {
        for x in 0..<w {
            let th = (Float(y) + 0.5) / Float(h) * PI, ph = ((Float(x) + 0.5) / Float(w) - 0.5) * TAU,
                d = F3(sin(th) * sin(ph), cos(th), -sin(th) * cos(ph)), dw = TAU / Float(w) * PI / Float(h) * sin(th),
                e = env[y * w + x], L = F3(e.x, e.y, e.z) * dw
            s[0] += L * 0.282095
            s[1] += L * 0.488603 * d.y
            s[2] += L * 0.488603 * d.z
            s[3] += L * 0.488603 * d.x
            s[4] += L * 1.092548 * d.x * d.y
            s[5] += L * 1.092548 * d.y * d.z
            s[6] += L * 0.315392 * (3 * d.z * d.z - 1)
            s[7] += L * 1.092548 * d.x * d.z
            s[8] += L * 0.546274 * (d.x * d.x - d.y * d.y)
        }
    }
    return s.map { [$0.x, $0.y, $0.z] }
}

func bakeShot(_ shot: Shot, _ tr: Tracer, w: Int, h: Int, spp: Int, out: String) throws {
    var f = PlateFile()
    let L = shot.light
    f.meta.name = shot.name
    f.meta.eye = [shot.cam.eye.x, shot.cam.eye.y, shot.cam.eye.z]
    f.meta.target = [shot.cam.target.x, shot.cam.target.y, shot.cam.target.z]
    f.meta.fovY = shot.cam.fovY
    f.meta.sunDir = [L.sunDir.x, L.sunDir.y, L.sunDir.z]
    f.meta.sunE = [L.sunE.x, L.sunE.y, L.sunE.z]
    f.meta.sunAngle = L.sunAngle
    f.meta.goboRange = [shot.gobo.x, shot.gobo.y]
    f.meta.extra = shot.extra
    // probe, canopy pattern and terrain first: they are quick
    let env = tr.env(at: shot.probe, light: L, spp: 96)
    f.meta.sh = projectSH(env, 512, 256)
    f.add("env", 512, 256, "bc6h", BC6H.encode(env, 512, 256))
    let (g, X, Y) = tr.gobo(light: L, center: shot.focus, ext: shot.goboExt)
    f.meta.goboX = [X.x, X.y, X.z]
    f.meta.goboY = [Y.x, Y.y, Y.z]
    f.meta.goboOrg = [shot.focus.x, shot.focus.y, shot.focus.z]
    f.meta.goboExt = shot.goboExt
    f.add("gobo", 768, 768, "rgba8", Data(g.flatMap { v in (0..<4).map { UInt8(clampf(v[$0], 0, 1) * 255 + 0.5) } }))
    let st: Float = 0.0025, a = shot.area, nx = Int((a.hi.x - a.lo.x) / st), nz = Int((a.hi.y - a.lo.y) / st),
        hm = tr.heights(lo: F3(a.lo.x, 1.2, a.lo.y), step: st, nx: nx, nz: nz)
    f.meta.heightLo = [a.lo.x, a.lo.y]
    f.meta.heightStep = st
    var hd = Data(capacity: nx * nz * 8)
    for v in hm {
        var p = F2(v.x, v.y)
        hd.append(Data(bytes: &p, count: 8))
    }
    f.add("height", nx, nz, "rg32f", hd)
    logLine("probe, canopy and terrain done")
    let p = tr.render(cam: shot.cam, light: L, w: w, h: h, spp: spp, gobo: shot.gobo, farSpp: max(8, spp * 2 / 5), far: shot.farZ)
    f.add("amb", w, h, "bc6h", BC6H.encode(p.amb, w, h))
    f.add("sun", w, h, "bc6h", BC6H.encode(p.sun, w, h))
    let zn = f.meta.zn
    var dz = [UInt16](repeating: 0, count: w * h)
    for k in 0..<w * h { dz[k] = UInt16(clampf(zn / max(p.g[k].x, zn), 0, 1) * 65535 + 0.5) }
    f.add("depth", w, h, "r16", dz.withUnsafeBytes { Data($0) })
    // how strongly each region sways in the wind: distant foliage only
    let mw = w / 4, mh = h / 4
    var m = [Float](repeating: 0, count: mw * mh)
    for y in 0..<mh {
        for x in 0..<mw {
            var s: Float = 0
            for b in 0..<4 {
                for c in 0..<4 {
                    let v = p.g[(y * 4 + b) * w + x * 4 + c]
                    let id = UInt32(v.y)
                    s +=
                        (id == Mat.mapleLeaf.rawValue || id == Mat.shrubLeaf.rawValue || id == Mat.petal.rawValue
                            || id == Mat.bambooGreen.rawValue) && v.x > 2.2 ? 1 : 0
                }
            }
            m[y * mw + x] = s / 16
        }
    }
    for _ in 0..<3 {
        var t = m
        for y in 0..<mh {
            for x in 0..<mw {
                var s: Float = 0, n: Float = 0
                for k in -3...3 {
                    let q = x + k
                    if q >= 0 && q < mw {
                        s += m[y * mw + q]
                        n += 1
                    }
                }
                t[y * mw + x] = s / n
            }
        }
        m = t
        for y in 0..<mh {
            for x in 0..<mw {
                var s: Float = 0, n: Float = 0
                for k in -3...3 {
                    let q = y + k
                    if q >= 0 && q < mh {
                        s += t[q * mw + x]
                        n += 1
                    }
                }
                m[y * mw + x] = s / n
            }
        }
    }
    f.add("sway", mw, mh, "r8", Data(m.map { UInt8(clampf($0, 0, 1) * 255) }))
    try f.write(out)
    savePreview(p, out + ".png", exposure: 0.9)
    logLine("wrote \(out): " + f.meta.blobs.map { "\($0.name) \($0.size / 1024)K" }.joined(separator: ", "))
}
