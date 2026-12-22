import Foundation
import Metal
import simd

struct InstInfoGPU {
    var vofs: UInt32, iofs: UInt32, mat: UInt32, tint: UInt32
    var seed: Float
    var mask: UInt32
    var pad: (UInt32, UInt32) = (0, 0)
    var r0: F4, r1: F4, r2: F4
}

struct CamGPU {
    var eye = F4.zero, right = F4.zero, up = F4.zero, fwd = F4.zero
    var sun = F4.zero, sunE = F4.zero, gobo = F4.zero
    var size = SIMD2<UInt32>.zero, tileOfs = SIMD2<UInt32>.zero
    var sample: UInt32 = 0, maxDepth: UInt32 = 6, mode: UInt32 = 0, seed: UInt32 = 1
    var skyZen = F4.zero, skyHor = F4.zero, ground = F4.zero
    var fog = F4.zero
}

struct CameraDef {
    var eye: F3, target: F3, fovY: Float  // fovY in degrees
    func fill(_ c: inout CamGPU, _ w: Int, _ h: Int) {
        let f = (target - eye).norm, r = cross(f, F3(0, 1, 0)).norm, u = cross(r, f)
        let t = tan(rad(fovY) * 0.5), a = Float(w) / Float(h)
        c.eye = F4(eye, 0)
        c.fwd = F4(f, 0)
        c.right = F4(r * t * a, 0)
        c.up = F4(u * t, 0)
        c.size = SIMD2(UInt32(w), UInt32(h))
    }
}

struct LightDef {
    var sunDir: F3 = F3(-0.4, 0.7, -0.6).norm, sunAngle: Float = 0.007
    var sunE: F3 = F3(10, 9.1, 7.7), sky: Float = 0.8
    var zenith = F3(0.32, 0.48, 0.82), horizon = F3(0.86, 0.91, 0.98), ground = F3(0.09, 0.11, 0.05), cloud: Float = 0.5
    func fill(_ c: inout CamGPU) {
        c.sun = F4(sunDir, sunAngle)
        c.sunE = F4(sunE, sky)
        c.skyZen = F4(zenith, cloud)
        c.skyHor = F4(horizon, 0)
        c.ground = F4(ground, 0)
    }
}

final class Tracer {
    let dev: MTLDevice, q: MTLCommandQueue, lib: MTLLibrary
    var vb: MTLBuffer!, ib: MTLBuffer!, infoBuf: MTLBuffer!, tlas: MTLAccelerationStructure!,
        blas: [MTLAccelerationStructure] = []
    var pipes: [String: MTLComputePipelineState] = [:]
    static var usage: MTLAccelerationStructureUsage = []
    var gpuTime = 0.0

    init(shaderDir: String) {
        dev = MTLCreateSystemDefaultDevice()!
        q = dev.makeCommandQueue()!
        do {
            let src = try String(contentsOfFile: shaderDir + "/PathTracer.metal", encoding: .utf8)
            lib = try dev.makeLibrary(source: src, options: MTLCompileOptions())
        } catch {
            logLine("\(error)")
            exit(1)
        }
    }
    func pipe(_ n: String) -> MTLComputePipelineState {
        if let p = pipes[n] { return p }
        do {
            let p = try dev.makeComputePipelineState(function: lib.makeFunction(name: n)!)
            pipes[n] = p
            return p
        } catch {
            logLine("\(n): \(error)")
            exit(1)
        }
    }

    func build(_ s: SceneBuilder) {
        let t0 = Date()
        var vofs: [UInt32] = [], iofs: [UInt32] = [], nv = 0, ni = 0
        for m in s.meshes {
            vofs.append(UInt32(nv))
            iofs.append(UInt32(ni))
            nv += m.v.count
            ni += m.i.count
        }
        vb = dev.makeBuffer(length: max(nv, 1) * 32, options: .storageModeShared)!
        ib = dev.makeBuffer(length: max(ni, 1) * 4, options: .storageModeShared)!
        for (k, m) in s.meshes.enumerated() {
            _ = m.v.withUnsafeBytes { memcpy(vb.contents() + Int(vofs[k]) * 32, $0.baseAddress!, $0.count) }
            _ = m.i.withUnsafeBytes { memcpy(ib.contents() + Int(iofs[k]) * 4, $0.baseAddress!, $0.count) }
        }
        // Bottom level structures, compacted.
        blas = []
        var pending: [MTLAccelerationStructure] = []
        let sizeBuf = dev.makeBuffer(length: s.meshes.count * 8, options: .storageModeShared)!
        for (k, m) in s.meshes.enumerated() {
            let g = MTLAccelerationStructureTriangleGeometryDescriptor()
            g.vertexBuffer = vb
            g.vertexBufferOffset = Int(vofs[k]) * 32
            g.vertexStride = 32
            g.vertexFormat = .float3
            g.indexBuffer = ib
            g.indexBufferOffset = Int(iofs[k]) * 4
            g.indexType = .uint32
            g.triangleCount = m.i.count / 3
            g.opaque = true
            let d = MTLPrimitiveAccelerationStructureDescriptor()
            d.geometryDescriptors = [g]
            d.usage = Tracer.usage
            let sz = dev.accelerationStructureSizes(descriptor: d)
            let a = dev.makeAccelerationStructure(size: sz.accelerationStructureSize)!
            let scratch = dev.makeBuffer(length: max(sz.buildScratchBufferSize, 256), options: .storageModePrivate)!
            let cb = q.makeCommandBuffer()!, e = cb.makeAccelerationStructureCommandEncoder()!
            e.build(accelerationStructure: a, descriptor: d, scratchBuffer: scratch, scratchBufferOffset: 0)
            e.writeCompactedSize(accelerationStructure: a, buffer: sizeBuf, offset: k * 8, sizeDataType: .ulong)
            e.endEncoding()
            cb.commit()
            cb.waitUntilCompleted()
            if let er = cb.error {
                logLine("BLAS error \(er)")
                exit(1)
            }
            pending.append(a)
        }
        let sizes = sizeBuf.contents().bindMemory(to: UInt64.self, capacity: s.meshes.count)
        let cb2 = q.makeCommandBuffer()!, e2 = cb2.makeAccelerationStructureCommandEncoder()!
        for (k, a) in pending.enumerated() {
            let c = dev.makeAccelerationStructure(size: Int(sizes[k]))!
            e2.copyAndCompact(sourceAccelerationStructure: a, destinationAccelerationStructure: c)
            blas.append(c)
        }
        e2.endEncoding()
        cb2.commit()
        cb2.waitUntilCompleted()
        pending = []
        // Top level structure.
        let n = s.inst.count
        let ibuf = dev.makeBuffer(
            length: n * MemoryLayout<MTLAccelerationStructureInstanceDescriptor>.stride, options: .storageModeShared)!
        infoBuf = dev.makeBuffer(length: n * MemoryLayout<InstInfoGPU>.stride, options: .storageModeShared)!
        let dp = ibuf.contents().bindMemory(to: MTLAccelerationStructureInstanceDescriptor.self, capacity: n)
        let ip = infoBuf.contents().bindMemory(to: InstInfoGPU.self, capacity: n)
        for k in 0..<n {
            let x = s.inst[k], c = x.xf.columns
            var d = MTLAccelerationStructureInstanceDescriptor()
            d.transformationMatrix = MTLPackedFloat4x3(
                columns: (
                    MTLPackedFloat3Make(c.0.x, c.0.y, c.0.z), MTLPackedFloat3Make(c.1.x, c.1.y, c.1.z),
                    MTLPackedFloat3Make(c.2.x, c.2.y, c.2.z), MTLPackedFloat3Make(c.3.x, c.3.y, c.3.z)
                ))
            d.options = .opaque
            d.mask = x.mask
            d.intersectionFunctionTableOffset = 0
            d.accelerationStructureIndex = x.mesh
            dp[k] = d
            ip[k] = InstInfoGPU(
                vofs: vofs[Int(x.mesh)], iofs: iofs[Int(x.mesh)], mat: x.mat, tint: x.tint, seed: x.seed, mask: x.mask,
                r0: F4(c.0.x, c.1.x, c.2.x, c.3.x), r1: F4(c.0.y, c.1.y, c.2.y, c.3.y), r2: F4(c.0.z, c.1.z, c.2.z, c.3.z))
        }
        let td = MTLInstanceAccelerationStructureDescriptor()
        td.usage = Tracer.usage
        td.instancedAccelerationStructures = blas
        td.instanceCount = n
        td.instanceDescriptorBuffer = ibuf
        if n > 1 << 24 {
            logLine("too many instances")
            exit(1)
        }
        let sz = dev.accelerationStructureSizes(descriptor: td)
        tlas = dev.makeAccelerationStructure(size: sz.accelerationStructureSize)!
        let scratch = dev.makeBuffer(length: sz.buildScratchBufferSize, options: .storageModePrivate)!
        let cb = q.makeCommandBuffer()!, e = cb.makeAccelerationStructureCommandEncoder()!
        e.build(accelerationStructure: tlas, descriptor: td, scratchBuffer: scratch, scratchBufferOffset: 0)
        e.endEncoding()
        cb.commit()
        cb.waitUntilCompleted()
        if let er = cb.error {
            logLine("TLAS error \(er)")
            exit(1)
        }
        logLine("accel built in \(String(format: "%.2f", Date().timeIntervalSince(t0)))s: \(s.stats)")
    }

    func tex(_ w: Int, _ h: Int, _ f: MTLPixelFormat = .rgba32Float) -> MTLTexture {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: w, height: h, mipmapped: false)
        d.usage = [.shaderRead, .shaderWrite]
        d.storageMode = .shared
        return dev.makeTexture(descriptor: d)!
    }
    func bind(_ e: MTLComputeCommandEncoder) {
        e.setAccelerationStructure(tlas, bufferIndex: 1)
        e.setBuffer(infoBuf, offset: 0, index: 2)
        e.setBuffer(vb, offset: 0, index: 3)
        e.setBuffer(ib, offset: 0, index: 4)
        e.useResources(blas, usage: .read)
    }

    struct Plate {
        var w: Int, h: Int
        var amb: [F4], sun: [F4], g: [F4]
    }

    /// Progressive render; returns averaged radiance layers.
    func render(
        cam: CameraDef, light: LightDef, w: Int, h: Int, spp: Int, depth: Int = 7, gobo: F4 = F4(3, 5, 0, 0), seed: UInt32 = 1,
        farSpp: Int = 0, far: Float = 2.4
    ) -> Plate {
        let a = tex(w, h), s = tex(w, h), g = tex(w, h), p = pipe("renderPlate")
        var c = CamGPU()
        cam.fill(&c, w, h)
        light.fill(&c)
        c.gobo = F4(gobo.x, gobo.y, gobo.z, far)
        c.mode = UInt32(farSpp)
        c.maxDepth = UInt32(depth)
        c.seed = seed
        // Strip heights follow the measured cost, so no command buffer holds the GPU long enough for the system to interrupt it.
        let bands = (h + 7) / 8, budget = 0.045, t0 = Date(), lock = NSLock(), sem = DispatchSemaphore(value: 2)
        var cost = [Double](repeating: 0.05 * Double(w) / 3840, count: bands), redo: [(Int, Int)] = [], retries = 0
        func submit(_ k: Int, _ b0: Int, _ n: Int) {
            c.sample = UInt32(k)
            c.tileOfs = SIMD2(0, UInt32(b0 * 8))
            sem.wait()
            let cb = q.makeCommandBuffer()!, e = cb.makeComputeCommandEncoder()!
            e.setComputePipelineState(p)
            e.setBytes(&c, length: MemoryLayout<CamGPU>.stride, index: 0)
            bind(e)
            e.setTexture(a, index: 0)
            e.setTexture(s, index: 1)
            e.setTexture(g, index: 2)
            e.dispatchThreads(
                MTLSize(width: w, height: min(n * 8, h - b0 * 8), depth: 1),
                threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
            e.endEncoding()
            cb.addCompletedHandler { d in
                let dt = d.gpuEndTime - d.gpuStartTime
                lock.lock()
                self.gpuTime += dt
                if d.error != nil {
                    redo.append((b0, n))
                    for i in b0..<b0 + n { cost[i] *= 2 }
                } else {
                    var old = 0.0
                    for i in b0..<b0 + n { old += cost[i] }
                    let f = pow(max(dt, 1e-5) / max(old, 1e-7), 0.6)
                    for i in b0..<b0 + n { cost[i] *= f }
                }
                lock.unlock()
                sem.signal()
            }
            cb.commit()
        }
        func drain() {
            sem.wait()
            sem.wait()
            sem.signal()
            sem.signal()
        }
        for k in 0..<spp {
            var b0 = 0
            while b0 < bands {
                lock.lock()
                var n = 1, t = cost[b0]
                while b0 + n < bands && n < 64 && t + cost[b0 + n] < budget {
                    t += cost[b0 + n]
                    n += 1
                }
                lock.unlock()
                submit(k, b0, n)
                b0 += n
            }
            drain()
            // interrupted strips are repeated in smaller pieces before the next pass starts
            while !redo.isEmpty {
                let r = redo
                redo = []
                retries += r.count
                if retries > 400 {
                    logLine("render failed: the system keeps interrupting it")
                    exit(1)
                }
                usleep(150_000)
                for (b, n) in r {
                    let m = max(1, n / 2)
                    var i = 0
                    while i < n {
                        submit(k, b + i, min(m, n - i))
                        i += m
                    }
                }
                drain()
            }
            if k == 0 || (k + 1) % 16 == 0 {
                logLine(
                    "  spp \(k + 1)/\(spp)  \(String(format: "%.1f", Date().timeIntervalSince(t0)))s\(retries > 0 ? "  (\(retries) strips repeated)" : "")"
                )
            }
        }
        logLine(
            "rendered \(w)x\(h) @\(spp) in \(String(format: "%.1f", Date().timeIntervalSince(t0)))s, gpu \(String(format: "%.2f", gpuTime))s, \(String(format: "%.2f", Double(w * h * spp) / max(gpuTime, 1e-6) / 1e6)) Mpaths/s"
        )
        gpuTime = 0
        func read(_ t: MTLTexture, _ div: Bool) -> [F4] {
            var o = [F4](repeating: .zero, count: w * h)
            o.withUnsafeMutableBytes {
                t.getBytes($0.baseAddress!, bytesPerRow: w * 16, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
            }
            if div {
                for k in 0..<o.count {
                    let n = max(o[k].w, 1)
                    o[k] = F4(o[k].x / n, o[k].y / n, o[k].z / n, 1)
                }
            }
            return o
        }
        return Plate(w: w, h: h, amb: read(a, true), sun: read(s, true), g: read(g, false))
    }
}

/// Filmic curve used for quick previews (the runtime has its own grading).
func tonemapPreview(_ c: F3, exposure: Float) -> (UInt8, UInt8, UInt8) {
    func f(_ x: Float) -> Float {
        let v = max(x * exposure, 0)
        return (v * (2.51 * v + 0.03)) / (v * (2.43 * v + 0.59) + 0.14)
    }
    return (toSRGB8(f(c.x)), toSRGB8(f(c.y)), toSRGB8(f(c.z)))
}
func savePreview(_ p: Tracer.Plate, _ path: String, exposure: Float = 0.7, sunK: Float = 1) {
    var px = [UInt8](repeating: 255, count: p.w * p.h * 4)
    for k in 0..<p.w * p.h {
        let c = F3(p.amb[k].x, p.amb[k].y, p.amb[k].z) + F3(p.sun[k].x, p.sun[k].y, p.sun[k].z) * sunK
        let t = tonemapPreview(c, exposure: exposure)
        px[k * 4] = t.0
        px[k * 4 + 1] = t.1
        px[k * 4 + 2] = t.2
    }
    writePNG(px, p.w, p.h, path)
}
