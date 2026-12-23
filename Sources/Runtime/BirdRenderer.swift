import Foundation
import Metal
import simd

/// Owns bird geometry and draws birds into a shadow map and a multisampled colour target.
final class BirdRenderer {
    let dev: MTLDevice
    var solid: MTLBuffer, solidIdx: MTLBuffer, solidCount: Int
    var contour: MTLBuffer, contourCount: Int, quill: MTLBuffer, quillCount: Int
    var cIdx: MTLBuffer, cIdxCount: Int, qIdx: MTLBuffer, qIdxCount: Int
    var bedP: MTLTexture, bedN: MTLTexture, feather: MTLTexture
    let pSolid, pContour, pQuill, pContourWet, pQuillWet, pSolidShadow, pQuillShadow: MTLRenderPipelineState
    private var wet = [Bool](repeating: false, count: maxBirds * inFlight)
    let dsMain, dsShadow: MTLDepthStencilState
    static let maxBirds = 4, inFlight = 3
    var boneBuf: MTLBuffer, uniBuf: MTLBuffer, visBuf: MTLBuffer, argBuf: MTLBuffer
    let kCull: MTLComputePipelineState
    static let visStride = 32
    private static func argBuffer(_ dev: MTLDevice) -> MTLBuffer {
        dev.makeBuffer(length: 32 * maxBirds * inFlight, options: .storageModeShared)!
    }
    /// Visible feathers are rebuilt on the GPU every frame, so one private copy per bird is enough.
    private static func visBuffer(_ dev: MTLDevice, _ n: Int) -> MTLBuffer {
        dev.makeBuffer(length: n * visStride * maxBirds, options: .storageModePrivate)!
    }
    let boneStride = Bone.count * MemoryLayout<BoneU>.stride, uniStride = (MemoryLayout<BirdU>.stride + 255) / 256 * 256

    init(dev: MTLDevice, lib: MTLLibrary, queue: MTLCommandQueue, color: MTLPixelFormat, samples: Int) throws {
        self.dev = dev
        let m = BirdModel.build()
        func buf<T>(_ a: [T]) -> MTLBuffer {
            a.withUnsafeBytes { dev.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared)! }
        }
        solid = buf(m.verts)
        solidIdx = buf(m.idx)
        solidCount = m.idx.count
        contour = buf(m.feathers)
        contourCount = m.feathers.count
        var q: [QuillU] = []
        var g = RNG(5)
        for side in [Float(1), -1] {
            for x in m.quills {
                let cv: Float = x.kind == .primary ? 0.16 : (x.kind == .secondary ? 0.09 : 0.03)
                q.append(
                    QuillU(
                        a: F4(x.len, x.wid, x.height, x.asym),
                        b: F4(x.foldRoot.x, x.foldRoot.y, x.foldAng, Float(x.kind.rawValue)),
                        c: F4(x.openRoot.x, x.openRoot.y, x.openAng, x.order), d: F4(g.f(), side, cv, 0)))
            }
        }
        for x in m.tail {
            q.append(
                QuillU(
                    a: F4(x.len, x.wid, x.height, x.asym), b: F4(x.foldRoot.x, x.foldRoot.y, x.foldAng, 9),
                    c: F4(x.openRoot.x, x.openRoot.y, x.openAng, x.order), d: F4(g.f(), x.foldAng >= 0 ? 1 : -1, 0, 1)))
        }
        quill = buf(q)
        quillCount = q.count
        func grid(_ rows: Int, _ cols: Int) -> [UInt16] {
            var a: [UInt16] = []
            for r in 0..<rows - 1 {
                for c in 0..<cols - 1 {
                    let i = UInt16(r * cols + c), k = UInt16(cols)
                    a += [i, i + 1, i + k + 1, i, i + k + 1, i + k]
                }
            }
            return a
        }
        /// Fewer triangles from the same vertices: a contour feather is only some twenty pixels long, its curvature comes from the normals.
        func strip(_ rows: [Int], _ cols: Int) -> [UInt16] {
            zip(rows, rows.dropFirst()).flatMap { a, b -> [UInt16] in
                let l = a * cols, k = b * cols, w = cols - 1
                return [l, l + w, k + w, l, k + w, k].map { UInt16($0) }
            }
        }
        let ci = strip([0, 2, 4, 5], 3), qi = grid(8, 5)
        cIdx = buf(ci)
        cIdxCount = ci.count
        qIdx = buf(qi)
        qIdxCount = qi.count
        func tex2(_ a: [F4]) -> MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .rgba16Float, width: BirdModel.bedW, height: BirdModel.bedH, mipmapped: false)
            d.usage = .shaderRead
            let t = dev.makeTexture(descriptor: d)!
            var h = [UInt16]()
            h.reserveCapacity(a.count * 4)
            for v in a { for k in 0..<4 { h.append(half(v[k])) } }
            t.replace(
                region: MTLRegionMake2D(0, 0, BirdModel.bedW, BirdModel.bedH), mipmapLevel: 0, withBytes: h,
                bytesPerRow: BirdModel.bedW * 8)
            return t
        }
        bedP = tex2(m.bedPos)
        bedN = tex2(m.bedNrm)
        // feather textures
        let fd = MTLTextureDescriptor()
        fd.textureType = .type2DArray
        fd.pixelFormat = .rgba8Unorm
        fd.width = 192
        fd.height = 256
        fd.arrayLength = 8
        fd.mipmapLevelCount = 6
        fd.usage = [.shaderRead, .shaderWrite]
        fd.storageMode = .private
        feather = dev.makeTexture(descriptor: fd)!
        let kp = try dev.makeComputePipelineState(function: lib.makeFunction(name: "makeFeather")!),
            cb = queue.makeCommandBuffer()!, ce = cb.makeComputeCommandEncoder()!
        ce.setComputePipelineState(kp)
        ce.setTexture(feather, index: 0)
        ce.dispatchThreads(
            MTLSize(width: 192, height: 256, depth: 8), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
        ce.endEncoding()
        let be = cb.makeBlitCommandEncoder()!
        be.generateMipmaps(for: feather)
        be.endEncoding()
        cb.commit()
        func pso(_ v: String, _ f: String?, a2c: Bool, shadow: Bool) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = lib.makeFunction(name: v)!
            if let f { d.fragmentFunction = lib.makeFunction(name: f)! }
            d.depthAttachmentPixelFormat = .depth32Float
            if !shadow {
                d.colorAttachments[0].pixelFormat = color
                d.colorAttachments[1].pixelFormat = .rg16Float
                d.rasterSampleCount = samples
                d.isAlphaToCoverageEnabled = a2c
                d.isAlphaToOneEnabled = a2c
            }
            return try dev.makeRenderPipelineState(descriptor: d)
        }
        pSolid = try pso("solidVS", "solidFS", a2c: false, shadow: false)
        pContour = try pso("contourVS", "contourFS", a2c: true, shadow: false)
        pQuill = try pso("quillVS", "quillFS", a2c: true, shadow: false)
        pContourWet = try pso("contourWetVS", "contourWetFS", a2c: true, shadow: false)
        pQuillWet = try pso("quillVS", "quillWetFS", a2c: true, shadow: false)
        pSolidShadow = try pso("solidShadowVS", nil, a2c: false, shadow: true)
        pQuillShadow = try pso("quillShadowVS", "quillShadowFS", a2c: false, shadow: true)
        let a = MTLDepthStencilDescriptor()
        a.depthCompareFunction = .greater
        a.isDepthWriteEnabled = true
        dsMain = dev.makeDepthStencilState(descriptor: a)!
        let b = MTLDepthStencilDescriptor()
        b.depthCompareFunction = .less
        b.isDepthWriteEnabled = true
        dsShadow = dev.makeDepthStencilState(descriptor: b)!
        kCull = try dev.makeComputePipelineState(function: lib.makeFunction(name: "cullFeathers")!)
        visBuf = Self.visBuffer(dev, m.feathers.count)
        argBuf = Self.argBuffer(dev)
        boneBuf = dev.makeBuffer(length: boneStride * Self.maxBirds * Self.inFlight, options: .storageModeShared)!
        uniBuf = dev.makeBuffer(length: uniStride * Self.maxBirds * Self.inFlight, options: .storageModeShared)!
        logLine("bird: \(m.verts.count) verts, \(m.idx.count / 3) tris, \(m.feathers.count) contour feathers, \(q.count) quills")
    }

    /// Shares geometry, textures and pipelines; only the per-frame buffers are new.
    init(sharing o: BirdRenderer) {
        dev = o.dev
        solid = o.solid
        solidIdx = o.solidIdx
        solidCount = o.solidCount
        contour = o.contour
        contourCount = o.contourCount
        quill = o.quill
        quillCount = o.quillCount
        cIdx = o.cIdx
        cIdxCount = o.cIdxCount
        qIdx = o.qIdx
        qIdxCount = o.qIdxCount
        bedP = o.bedP
        bedN = o.bedN
        feather = o.feather
        pSolid = o.pSolid
        pContour = o.pContour
        pQuill = o.pQuill
        pContourWet = o.pContourWet
        pQuillWet = o.pQuillWet
        pSolidShadow = o.pSolidShadow
        pQuillShadow = o.pQuillShadow
        kCull = o.kCull
        visBuf = Self.visBuffer(o.dev, o.contourCount)
        argBuf = Self.argBuffer(o.dev)
        dsMain = o.dsMain
        dsShadow = o.dsShadow
        boneBuf = dev.makeBuffer(length: boneStride * Self.maxBirds * Self.inFlight, options: .storageModeShared)!
        uniBuf = dev.makeBuffer(length: uniStride * Self.maxBirds * Self.inFlight, options: .storageModeShared)!
    }
    /// Copies one bird's state into the ring buffers for this frame.
    func upload(_ i: Int, slot: Int, pose: BirdPose, solved: SolvedBird, variety: Variety) {
        let k = slot * Self.maxBirds + i,
            bp = (boneBuf.contents() + k * boneStride).bindMemory(to: BoneU.self, capacity: Bone.count)
        for j in 0..<Bone.count { bp[j] = BoneU(solved.bones[j]) }
        wet[k] = pose.wet > 0
        var u = BirdU()
        u.params = F4(pose.fluff, pose.wet, pose.shake, Float(variety.rawValue))
        u.lids = F4(pose.blinkR, pose.blinkL, 0, pose.ground)
        let r = BirdRig.wingUniform(pose.wingR, side: 1), l = BirdRig.wingUniform(pose.wingL, side: -1)
        u.wingR = (r[0], r[1], r[2], r[3])
        u.wingL = (l[0], l[1], l[2], l[3])
        u.tailP = F4(pose.tailSpread, 0, 0, pose.headFluff)
        u.center = F4(solved.center, 0.09)
        let o = solved.occ
        u.occ = (o[0], o[1], o[2], o[3], o[4], o[5], o[6], o[7])
        (uniBuf.contents() + k * uniStride).copyMemory(from: &u, byteCount: MemoryLayout<BirdU>.stride)
    }
    func drawShadow(_ e: MTLRenderCommandEncoder, frame: inout FrameU, count: Int, slot: Int) {
        e.setDepthStencilState(dsShadow)
        e.setVertexBytes(&frame, length: MemoryLayout<FrameU>.stride, index: 3)
        e.setVertexTexture(bedP, index: 0)
        e.setVertexTexture(bedN, index: 1)
        for i in 0..<count {
            let k = slot * Self.maxBirds + i
            e.setVertexBuffer(uniBuf, offset: k * uniStride, index: 1)
            e.setVertexBuffer(boneBuf, offset: k * boneStride, index: 2)
            e.setRenderPipelineState(pSolidShadow)
            e.setVertexBuffer(solid, offset: 0, index: 0)
            e.drawIndexedPrimitives(
                type: .triangle, indexCount: solidCount, indexType: .uint32, indexBuffer: solidIdx, indexBufferOffset: 0)
            e.setRenderPipelineState(pQuillShadow)
            e.setVertexBuffer(quill, offset: 0, index: 0)
            e.drawIndexedPrimitives(
                type: .triangle, indexCount: qIdxCount, indexType: .uint16, indexBuffer: qIdx, indexBufferOffset: 0,
                instanceCount: quillCount)
        }
    }
    /// Selects visible feathers and evaluates their light; run after the shadow map and before `draw`.
    func cull(_ e: MTLComputeCommandEncoder, frame: inout FrameU, count: Int, slot: Int, shadow: MTLTexture, gobo: MTLTexture) {
        e.setComputePipelineState(kCull)
        e.setBuffer(contour, offset: 0, index: 0)
        e.setBytes(&frame, length: MemoryLayout<FrameU>.stride, index: 3)
        e.setTexture(shadow, index: 1)
        e.setTexture(gobo, index: 2)
        for i in 0..<count {
            let k = slot * Self.maxBirds + i
            (argBuf.contents() + k * 32).bindMemory(to: UInt32.self, capacity: 5).update(
                from: [UInt32(cIdxCount), 0, 0, 0, 0], count: 5)
            e.setBuffer(uniBuf, offset: k * uniStride, index: 1)
            e.setBuffer(boneBuf, offset: k * boneStride, index: 2)
            e.setBuffer(visBuf, offset: i * contourCount * Self.visStride, index: 4)
            e.setBuffer(argBuf, offset: k * 32, index: 5)
            e.dispatchThreads(
                MTLSize(width: contourCount, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 64, height: 1, depth: 1))
        }
    }
    func draw(
        _ e: MTLRenderCommandEncoder, frame: inout FrameU, count: Int, slot: Int, shadow: MTLTexture, gobo: MTLTexture,
        env: MTLTexture
    ) {
        e.setDepthStencilState(dsMain)
        e.setVertexBytes(&frame, length: MemoryLayout<FrameU>.stride, index: 3)
        e.setFragmentBytes(&frame, length: MemoryLayout<FrameU>.stride, index: 3)
        e.setVertexTexture(bedP, index: 0)
        e.setVertexTexture(bedN, index: 1)
        e.setFragmentTexture(feather, index: 0)
        e.setFragmentTexture(shadow, index: 1)
        e.setFragmentTexture(gobo, index: 2)
        e.setFragmentTexture(env, index: 3)
        e.setVertexTexture(shadow, index: 2)
        e.setVertexTexture(gobo, index: 3)
        for i in 0..<count {
            let k = slot * Self.maxBirds + i
            e.setVertexBuffer(uniBuf, offset: k * uniStride, index: 1)
            e.setFragmentBuffer(uniBuf, offset: k * uniStride, index: 1)
            e.setVertexBuffer(boneBuf, offset: k * boneStride, index: 2)
            // outermost layers first so covered fragments are rejected early
            e.setRenderPipelineState(wet[k] ? pQuillWet : pQuill)
            e.setVertexBuffer(quill, offset: 0, index: 0)
            e.drawIndexedPrimitives(
                type: .triangle, indexCount: qIdxCount, indexType: .uint16, indexBuffer: qIdx, indexBufferOffset: 0,
                instanceCount: quillCount)
            e.setRenderPipelineState(wet[k] ? pContourWet : pContour)
            e.setVertexBuffer(contour, offset: 0, index: 0)
            e.setVertexBuffer(visBuf, offset: i * contourCount * Self.visStride, index: 4)
            e.drawIndexedPrimitives(
                type: .triangle, indexType: .uint16, indexBuffer: cIdx, indexBufferOffset: 0, indirectBuffer: argBuf,
                indirectBufferOffset: k * 32)
            e.setRenderPipelineState(pSolid)
            e.setVertexBuffer(solid, offset: 0, index: 0)
            e.drawIndexedPrimitives(
                type: .triangle, indexCount: solidCount, indexType: .uint32, indexBuffer: solidIdx, indexBufferOffset: 0)
        }
    }
}
