import Foundation
import Metal
import QuartzCore
import simd

/// Resources shared by every display in the process.
final class Shared {
    let dev: MTLDevice, queue: MTLCommandQueue, lib: MTLLibrary, birds: BirdRenderer, dir: String
    private var shots: [String: ShotAssets] = [:]
    private let lock = NSLock()
    let names: [String]
    init(dir: String, dev: MTLDevice) throws {
        self.dir = dir
        self.dev = dev
        queue = dev.makeCommandQueue()!
        let src = try ["Common", "Bird", "Water", "Garden", "Fx"].map {
            try String(contentsOfFile: "\(dir)/Shaders/\($0).metal", encoding: .utf8)
        }.joined(separator: "\n")
        lib = try dev.makeLibrary(source: src, options: nil)
        birds = try BirdRenderer(dev: dev, lib: lib, queue: queue, color: .rgba16Float, samples: 4)
        names = ((try? FileManager.default.contentsOfDirectory(atPath: dir + "/Plates")) ?? []).filter { $0.hasSuffix(".plate") }
            .map { String($0.dropLast(6)) }.sorted()
        if names.isEmpty {
            throw NSError(domain: "Buncho", code: 1, userInfo: [NSLocalizedDescriptionKey: "no plates in \(dir)/Plates"])
        }
    }
    func shot(_ n: String) throws -> ShotAssets {
        lock.lock()
        defer { lock.unlock() }
        if let s = shots[n] { return s }
        let s = try ShotAssets(dev: dev, queue: queue, lib: lib, path: "\(dir)/Plates/\(n).plate")
        shots[n] = s
        return s
    }
    /// Frees views that are no longer on any display. Engines keep their own reference while they still show one.
    func trim(keeping n: String) {
        lock.lock()
        shots = shots.filter { $0.key == n }
        lock.unlock()
    }
}

/// Per-display bird buffers (bones and uniforms) so several displays never overwrite each other.
final class Engine {
    let S: Shared, dev: MTLDevice, birds: BirdRenderer
    private(set) var shot: ShotAssets, stage: Stage
    private let pPlate, pShaft, pDown, pDof, pComp, pBD, pBU, pLeaf, pMote, pDrop: MTLRenderPipelineState
    private let ripples: Ripples, dropBuf: MTLBuffer
    private var pFinal: MTLRenderPipelineState
    let outFormat: MTLPixelFormat
    private let shadow: MTLTexture
    static let shadowRes = 2560
    private var W = 0, H = 0
    private var plateT, half0, dofA, dofB, birdMS, birdZMS, birdDepth, birdT, birdZ, shaftT, compT: MTLTexture!,
        bloom: [MTLTexture] = []
    private var slot = 0, frameIdx = 0, histValid = false
    /// Redraws the garden only every other frame; the birds still move in every frame. Nothing in the garden is fast enough to tell.
    var interleave = false
    private var gardenIdx = 0, heldCamera = F3.zero
    let gate = DispatchSemaphore(value: BirdRenderer.inFlight)
    private(set) var gpuMS = 0.0
    private var tileOnly = true
    private var acc: Double = 0
    var time: Double = 0, fade: Float = 1
    /// Requested internal height; adapts to the measured GPU time.
    var maxHeight = 1800
    var fx = true, debugLayer = 0, profiler: Profiler?

    init(shared: Shared, shot name: String, seed: UInt64, outFormat: MTLPixelFormat) throws {
        S = shared
        dev = S.dev
        birds = BirdRenderer(sharing: S.birds)
        shot = try S.shot(name)
        stage = Stage(shot: shot, seed: seed)
        self.outFormat = outFormat
        let lib = S.lib, dev = S.dev
        func p(_ f: String, _ fmt: MTLPixelFormat, vs: String = "fullVS", add: Bool = false) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = lib.makeFunction(name: vs)!
            d.fragmentFunction = lib.makeFunction(name: f)!
            d.colorAttachments[0].pixelFormat = fmt
            if add {
                let c = d.colorAttachments[0]!
                c.isBlendingEnabled = true
                c.sourceRGBBlendFactor = .one
                c.destinationRGBBlendFactor = .one
                c.sourceAlphaBlendFactor = .zero
                c.destinationAlphaBlendFactor = .one
            }
            return try dev.makeRenderPipelineState(descriptor: d)
        }
        pPlate = try p("plateFS", .rgba16Float)
        pShaft = try p("shaftFS", .rg11b10Float)
        pDown = try p("downFS", .rgba16Float)
        pDof = try p("dofFS", .rgba16Float)
        pComp = try p("compFS", .rg11b10Float)
        pBD = try p("bloomDownFS", .rg11b10Float)
        pBU = try p("bloomUpFS", .rg11b10Float, add: true)
        pFinal = try p("finalFS", outFormat)
        pLeaf = try p("leafFS", .rgba16Float, vs: "leafVS")
        pMote = try p("moteFS", .rg11b10Float, vs: "moteVS", add: true)
        pDrop = try p("dropFS", .rg11b10Float, vs: "dropVS")
        ripples = try Ripples(dev: dev, lib: lib)
        dropBuf = dev.makeBuffer(
            length: BirdRenderer.inFlight * (WaterSystem.maxDrops + 8) * MemoryLayout<DropU>.stride, options: .storageModeShared)!
        let sd = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .depth32Float, width: Self.shadowRes, height: Self.shadowRes, mipmapped: false)
        sd.usage = [.renderTarget, .shaderRead]
        sd.storageMode = .private
        shadow = dev.makeTexture(descriptor: sd)!
    }
    func change(to name: String, seed: UInt64) throws {
        shot = try S.shot(name)
        stage = Stage(shot: shot, seed: seed)
        histValid = false
    }

    private func resize(_ w: Int, _ h: Int) {
        if w == W && h == H { return }
        W = w
        H = h
        histValid = false
        func t(_ f: MTLPixelFormat, _ w: Int, _ h: Int, ms: Bool = false, mips: Bool = false) -> MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: max(w, 1), height: max(h, 1), mipmapped: mips)
            if mips { d.mipmapLevelCount = min(6, d.mipmapLevelCount) }
            d.usage = ms ? .renderTarget : [.renderTarget, .shaderRead]
            d.storageMode = ms && tileOnly ? .memoryless : .private
            if ms {
                d.textureType = .type2DMultisample
                d.sampleCount = 4
            }
            return dev.makeTexture(descriptor: d)!
        }
        plateT = t(.rgba16Float, w, h)
        half0 = t(.rgba16Float, w / 2, h / 2)
        dofA = t(.rgba16Float, w / 2, h / 2)
        dofB = t(.rgba16Float, w / 2, h / 2)
        birdMS = t(.rgba16Float, w, h, ms: true)
        birdZMS = t(.rg16Float, w, h, ms: true)
        birdDepth = t(.depth32Float, w, h, ms: true)
        birdT = t(.rgba16Float, w, h)
        birdZ = t(.rg16Float, w, h, mips: true)
        shaftT = t(.rg11b10Float, w / 4, h / 4)
        compT = t(.rg11b10Float, w, h)
        bloom = (2...6).map { t(.rg11b10Float, w >> $0, h >> $0) }
    }

    /// Advances the simulation in fixed steps so motion does not depend on the display rate.
    func advance(_ dt: Double) {
        let h = 1.0 / 120
        acc = min(acc + dt, 0.1)
        while acc >= h - 1e-9 {
            time += h
            stage.step(Float(h), time: Float(time))
            acc -= h
        }
    }

    private func frameUniforms(_ f: inout FrameU, _ poses: [(BirdPose, SolvedBird)], camera c: F3) {
        let m = shot.meta, a = Float(W) / Float(H), pa: Float = 16 / 9
        let sc = (a > pa ? F2(1, a / pa) : F2(pa / a, 1)) * c.z, mx = sc - F2(1, 1),
            off = F2(clampf(-c.x * sc.x, -mx.x, mx.x), clampf(-c.y * sc.y, -mx.y, mx.y))
        f.plate = F4(sc.x, sc.y, off.x, off.y)
        var A = M4.identity
        A.columns.0.x = sc.x
        A.columns.1.y = sc.y
        A.columns.3 = F4(0, 0, 0, 1)
        var K = shot.proj
        for i in 0..<4 {
            var q = A * K[i]
            q.x += off.x * K[i].w
            q.y += off.y * K[i].w
            K[i] = q
        }
        f.view = shot.view
        f.viewProj = K * shot.view
        f.eye = F4(shot.eye, Float(time))
        f.right = F4(shot.right, shot.tanX)
        f.up = F4(shot.up, shot.tanY)
        f.fwd = F4(shot.fwd, 0)
        let sd = F3(m.sunDir[0], m.sunDir[1], m.sunDir[2])
        var ctr = F3.zero
        for p in poses { ctr += p.1.center }
        ctr /= Float(max(poses.count, 1))
        var r: Float = 0.12
        for p in poses { r = max(r, (p.1.center - ctr).len + 0.13) }
        r = (r / 0.04).rounded(.up) * 0.04
        let L0 = M4.lookAt(eye: sd * 0.5, target: .zero, up: abs(sd.y) > 0.98 ? F3(0, 0, 1) : F3(0, 1, 0)),
            texel = 2 * r / Float(Self.shadowRes)
        var cl = L0.point(ctr)
        cl.x = (cl.x / texel).rounded() * texel
        cl.y = (cl.y / texel).rounded() * texel
        f.shadowVP = .ortho(l: cl.x - r, r: cl.x + r, b: cl.y - r, t: cl.y + r, near: -cl.z - 0.7, far: -cl.z + 0.7) * L0
        f.sunDir = F4(sd, texel)
        f.sunCol = F4(m.sunE[0], m.sunE[1], m.sunE[2], Float(Self.shadowRes))
        f.view2 = F4(Float(W), Float(H), stage.exposure, stage.aperture)
        f.focus = F4(stage.focus, 0.021 * Float(H), histValid ? Float(gardenIdx % 4096) + 2 : 0, stage.haze)
        f.wind = F4(0.8, 0.6, stage.wind, stage.gust)
        let X = F3(m.goboX[0], m.goboX[1], m.goboX[2]), Y = F3(m.goboY[0], m.goboY[1], m.goboY[2]),
            o = F3(m.goboOrg[0], m.goboOrg[1], m.goboOrg[2]), gs = 0.5 / m.goboExt
        f.goboA = F4(0.5 - dot(o, X) * gs, 0.5 - dot(o, Y) * gs, gs, 0)
        f.goboB = F4(m.goboRange[0], m.goboRange[1], Float(poses.count), 0)
        f.misc = F4(stage.sunMul, stage.skyMul, stage.waterY, 1)
        func s(_ k: Int, _ w: Float) -> F4 { F4(m.sh[k][0], m.sh[k][1], m.sh[k][2], w) }
        f.sh = (s(0, m.zn), s(1, stage.shafts), s(2, 1), s(3, 0), s(4, 0), s(5, 0), s(6, 0), s(7, 0), s(8, 0))
    }

    /// Encodes one frame into `target`. Blocks only when three frames are already queued.
    func render(_ cb: MTLCommandBuffer, to target: MTLTexture) {
        let ratio = min(1, Double(maxHeight) / Double(target.height))
        resize(Int(Double(target.width) * ratio) & ~3, Int(Double(target.height) * ratio) & ~3)
        gate.wait()
        slot = (slot + 1) % BirdRenderer.inFlight
        frameIdx += 1
        let gate = self.gate
        cb.addCompletedHandler { [weak self] b in
            gate.signal()
            let ms = (b.gpuEndTime - b.gpuStartTime) * 1000
            DispatchQueue.main.async {
                guard let s = self else { return }
                s.gpuMS = s.gpuMS == 0 ? ms : s.gpuMS * 0.95 + ms * 0.05
            }
            GPUMeter.shared.add(b.gpuStartTime, b.gpuEndTime)
            if let e = b.error as NSError? {
                logLine("frame error: \(e)")
                // too much geometry for tile memory alone: keep the multisampled targets in ordinary memory from now on
                if e.code == Int(MTLCommandBufferError.memoryless.rawValue) {
                    DispatchQueue.main.async {
                        self?.tileOnly = false
                        self?.W = 0
                    }
                }
            }
        }
        let poses = stage.birds.map { b -> (BirdPose, SolvedBird) in
            let p = b.output()
            return (p, BirdRig.solve(p))
        }
        for (i, p) in poses.enumerated() { birds.upload(i, slot: slot, pose: p.0, solved: p.1, variety: stage.birds[i].variety) }
        var f = FrameU()
        let garden = !interleave || !histValid || frameIdx % 2 == 0
        if garden {
            heldCamera = stage.camera
            gardenIdx += 1
        }
        frameUniforms(&f, poses, camera: heldCamera)
        let n = poses.count, fl = MemoryLayout<FrameU>.stride
        var occ: [F4] = []
        for p in poses {
            occ += p.1.occ
            occ.append(F4(p.1.center, 0))
        }
        if occ.isEmpty { occ = [F4](repeating: .zero, count: 9) }

        let sp = MTLRenderPassDescriptor()
        sp.depthAttachment.texture = shadow
        sp.depthAttachment.loadAction = .clear
        sp.depthAttachment.clearDepth = 1
        sp.depthAttachment.storeAction = .store
        profiler?.begin()
        profiler?.attach(sp, "shadow")
        let se = cb.makeRenderCommandEncoder(descriptor: sp)!
        se.label = "shadow"
        birds.drawShadow(se, frame: &f, count: n, slot: slot)
        se.endEncoding()
        let cd = MTLComputePassDescriptor()
        profiler?.attach(cd, "cull")
        let ce = cb.makeComputeCommandEncoder(descriptor: cd)!
        ce.label = "cull"
        birds.cull(ce, frame: &f, count: n, slot: slot, shadow: shadow, gobo: shot.gobo)
        if garden, let w = stage.water { ripples.encode(ce, w) }
        ce.endEncoding()
        var wu = stage.water?.uniforms(birds: stage.birds) ?? WaterU()
        func pass(
            _ n: String, _ t: MTLTexture, _ p: MTLRenderPipelineState, _ tex: [MTLTexture?], load: MTLLoadAction = .dontCare,
            _ body: ((MTLRenderCommandEncoder) -> Void)? = nil
        ) {
            let d = MTLRenderPassDescriptor()
            d.colorAttachments[0].texture = t
            d.colorAttachments[0].loadAction = load
            d.colorAttachments[0].storeAction = .store
            self.profiler?.attach(d, n)
            let e = cb.makeRenderCommandEncoder(descriptor: d)!
            e.setRenderPipelineState(p)
            e.setFragmentBytes(&f, length: fl, index: 3)
            for (i, x) in tex.enumerated() { e.setFragmentTexture(x, index: i) }
            body?(e)
            e.endEncoding()
        }
        let tri: (MTLRenderCommandEncoder) -> Void = { $0.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3) }
        if garden {
            pass("shaft", shaftT, pShaft, [nil, nil, shot.gobo, nil, shot.depth], tri)
            pass(
                "plate", plateT, pPlate,
                [shot.amb, shadow, shot.gobo, shot.sun, shot.depth, shot.sway, shaftT, shot.env, ripples.slope]
            ) { e in
                e.setFragmentBytes(&wu, length: MemoryLayout<WaterU>.stride, index: 6)
                occ.withUnsafeBytes { e.setFragmentBytes($0.baseAddress!, length: $0.count, index: 4) }
                e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                var lv = self.stage.leaves.gpu
                if self.fx && !lv.isEmpty {
                    let c = lv.count
                    e.setRenderPipelineState(self.pLeaf)
                    e.setVertexBytes(&f, length: fl, index: 3)
                    e.setVertexBytes(&lv, length: c * MemoryLayout<LeafU>.stride, index: 0)
                    e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6 * 36, instanceCount: c)
                }
            }
            pass("down", half0, pDown, [plateT], tri)
            swap(&dofA, &dofB)
            pass("dof", dofA, pDof, [half0, dofB], tri)
        }

        // birds
        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = birdMS
        rp.colorAttachments[0].resolveTexture = birdT
        rp.colorAttachments[0].loadAction = .clear
        rp.colorAttachments[0].storeAction = .multisampleResolve
        rp.colorAttachments[1].texture = birdZMS
        rp.colorAttachments[1].resolveTexture = birdZ
        rp.colorAttachments[1].loadAction = .clear
        rp.colorAttachments[1].storeAction = .multisampleResolve
        rp.colorAttachments[1].clearColor = MTLClearColorMake(0, 0, 0, 0)
        rp.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
        rp.depthAttachment.texture = birdDepth
        rp.depthAttachment.loadAction = .clear
        rp.depthAttachment.clearDepth = 0
        rp.depthAttachment.storeAction = .dontCare
        profiler?.attach(rp, "birds")
        let be = cb.makeRenderCommandEncoder(descriptor: rp)!
        be.label = "birds"
        be.setFragmentTexture(shot.depth, index: 4)
        birds.draw(be, frame: &f, count: n, slot: slot, shadow: shadow, gobo: shot.gobo, env: shot.env)
        be.endEncoding()

        // screen rectangles that contain birds; the last entry holds their blur radii
        var rect = [F4](repeating: .zero, count: 5)
        let pxr = Float(H) / (2 * shot.tanY) * f.plate.y
        for (i, p) in poses.enumerated() {
            var lo = F2(1e9, 1e9), hi = F2(-1e9, -1e9), R: Float = 0
            let w = max(p.0.wingR.open, p.0.wingL.open)
            for (k, o)
                in (p.1.occ + [
                    F4(p.1.beakTip, 0.004), F4(p.1.footR, 0.022), F4(p.1.footL, 0.022),
                    F4(p.1.bones[Bone.tail].point(F3(-8.3, 1.2, 0)), 0.02),
                ]).enumerated()
            {
                let q = f.viewProj * F4(o.x, o.y, o.z, 1)
                if q.w < 0.05 { continue }
                let c = F2((q.x / q.w * 0.5 + 0.5) * Float(W), (0.5 - q.y / q.w * 0.5) * Float(H)),
                    r = (o.w * 1.25 + 0.012 + 0.006 * p.0.fluff + (k < 2 ? 0.10 * w : 0)) * pxr / q.w
                lo = simd_min(lo, c - F2(r, r))
                hi = simd_max(hi, c + F2(r, r))
                R = max(R, min(abs(stage.aperture * (1 / stage.focus - 1 / q.w)) * pxr * 0.5, f.focus.y))
            }
            rect[i] = F4(lo.x - R - 2, lo.y - R - 2, hi.x + R + 2, hi.y + R + 2)
            rect[4][i] = R
        }
        if rect[4].max() >= 0.7 {
            let mb = cb.makeBlitCommandEncoder()!
            mb.generateMipmaps(for: birdZ)
            mb.endEncoding()
        }
        pass("comp", compT, pComp, [plateT, dofA, birdT, birdZ]) { e in
            rect.withUnsafeBytes { e.setFragmentBytes($0.baseAddress!, length: $0.count, index: 5) }
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            if let dv = self.stage.water?.dropsGPU, !dv.isEmpty {
                let st = MemoryLayout<DropU>.stride, room = WaterSystem.maxDrops + 8, c = min(dv.count, room),
                    at = self.slot * room * st
                dv.withUnsafeBytes { (self.dropBuf.contents() + at).copyMemory(from: $0.baseAddress!, byteCount: c * st) }
                e.setRenderPipelineState(self.pDrop)
                e.setVertexBytes(&f, length: fl, index: 3)
                e.setVertexBuffer(self.dropBuf, offset: at, index: 0)
                e.setFragmentTexture(self.shot.depth, index: 4)
                e.setFragmentTexture(self.shot.env, index: 7)
                e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: c)
            }
            if self.fx {
                e.setRenderPipelineState(self.pMote)
                e.setVertexBytes(&f, length: fl, index: 3)
                e.setVertexTexture(self.shot.gobo, index: 2)
                e.setFragmentTexture(self.shot.depth, index: 4)
                e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: 90)
            }
        }
        var src = compT!
        for b in bloom {
            pass("bloom", b, pBD, [src], tri)
            src = b
        }
        for k in stride(from: bloom.count - 2, through: 0, by: -1) {
            pass("bloom", bloom[k], pBU, [bloom[k + 1]], load: .load, tri)
        }
        var fd = F4(fade, stage.warm, 0, 0)
        let dbg: [MTLTexture] = [compT, plateT, dofA, shaftT, birdT, bloom[0]]
        pass("final", target, pFinal, [dbg[debugLayer], debugLayer == 0 ? bloom[0] : dbg[debugLayer]]) { e in
            e.setFragmentBytes(&fd, length: 16, index: 5)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }
        histValid = true
    }
}
