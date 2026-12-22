import Foundation
import Metal
import simd

/// Studio renderer used while modelling: one or two birds on a plain backdrop.
@main struct BirdLab {
    static func main() throws {
        let args = Array(CommandLine.arguments.dropFirst())
        func opt(_ n: String, _ d: String) -> String {
            if let i = args.firstIndex(of: "--" + n), i + 1 < args.count { return args[i + 1] }
            return d
        }
        let root = opt("root", FileManager.default.currentDirectoryPath), dev = MTLCreateSystemDefaultDevice()!,
            q = dev.makeCommandQueue()!
        let src =
            try ["Common", "Bird"].map { try String(contentsOfFile: "\(root)/Shaders/\($0).metal", encoding: .utf8) }.joined(
                separator: "\n") + "\n" + labShader
        let lib: MTLLibrary
        do { lib = try dev.makeLibrary(source: src, options: nil) } catch {
            logLine("\(error)")
            exit(1)
        }
        let t0 = Date(), R = try BirdRenderer(dev: dev, lib: lib, queue: q, color: .rgba16Float, samples: 4)
        logLine("built in \(Date().timeIntervalSince(t0))s")
        let W = Int(opt("w", "1100"))!, H = Int(opt("h", "900"))!, cols = Int(opt("cols", "1"))!
        let views = opt("views", "0").split(separator: ",").map { Float($0)! }, elev = Float(opt("elev", "4"))!,
            zoom = Float(opt("zoom", "1"))!, morphs = opt("morph", "0").split(separator: ",").map { Int($0)! }
        let tgt = opt("target", "0,0.056,0").split(separator: ",").map { Float($0)! }, poseName = opt("pose", "rest")
        var out = [UInt8](repeating: 255, count: W * cols * H * ((views.count * morphs.count + cols - 1) / cols) * 4)
        let rows = (views.count * morphs.count + cols - 1) / cols
        func tex(_ f: MTLPixelFormat, _ w: Int, _ h: Int, _ s: Int, _ u: MTLTextureUsage, _ st: MTLStorageMode) -> MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: w, height: h, mipmapped: false)
            d.usage = u
            d.storageMode = st
            if s > 1 {
                d.textureType = .type2DMultisample
                d.sampleCount = s
            }
            return dev.makeTexture(descriptor: d)!
        }
        let ms = tex(.rgba16Float, W, H, 4, .renderTarget, .private),
            res = tex(.rgba16Float, W, H, 1, [.renderTarget, .shaderRead], .shared),
            dp = tex(.depth32Float, W, H, 4, .renderTarget, .private), mz = tex(.rg16Float, W, H, 4, .renderTarget, .private),
            sm = tex(.depth32Float, 2048, 2048, 1, [.renderTarget, .shaderRead], .private)
        let gobo = tex(.rgba8Unorm, 1, 1, 1, .shaderRead, .shared)
        var one: [UInt8] = [255, 255, 255, 255]
        gobo.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &one, bytesPerRow: 4)
        let ed = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: 256, height: 128, mipmapped: true)
        ed.usage = [.shaderRead, .shaderWrite]
        let env = dev.makeTexture(descriptor: ed)!
        do {
            let cb = q.makeCommandBuffer()!, e = cb.makeComputeCommandEncoder()!
            e.setComputePipelineState(try dev.makeComputePipelineState(function: lib.makeFunction(name: "labEnv")!))
            e.setTexture(env, index: 0)
            e.dispatchThreads(
                MTLSize(width: 256, height: 128, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
            e.endEncoding()
            let b = cb.makeBlitCommandEncoder()!
            b.generateMipmaps(for: env)
            b.endEncoding()
            cb.commit()
            cb.waitUntilCompleted()
        }
        let bd = MTLRenderPipelineDescriptor()
        bd.vertexFunction = lib.makeFunction(name: "labBgVS")
        bd.fragmentFunction = lib.makeFunction(name: "labBgFS")
        bd.colorAttachments[0].pixelFormat = .rgba16Float
        bd.colorAttachments[1].pixelFormat = .rg16Float
        bd.depthAttachmentPixelFormat = .depth32Float
        bd.rasterSampleCount = 4
        let bg = try dev.makeRenderPipelineState(descriptor: bd)
        let nd = dev.makeDepthStencilState(descriptor: MTLDepthStencilDescriptor())!
        var cell = 0
        for mo in morphs {
            for v in views {
                let pose = LabPoses.make(poseName), sb = BirdRig.solve(pose)
                R.upload(0, slot: 0, pose: pose, solved: sb, variety: Variety(rawValue: mo)!)
                var f = FrameU()
                let a = rad(v), el = rad(elev), T = F3(tgt[0], tgt[1], tgt[2]), dist: Float = 1.2,
                    eye = T + F3(sin(a) * cos(el), sin(el), cos(a) * cos(el)) * dist, fov = 2 * atan(0.075 / zoom / dist)
                f.view = .lookAt(eye: eye, target: T)
                f.viewProj = .perspectiveRevZ(fovY: fov, aspect: Float(W) / Float(H), near: 0.05, far: 50) * f.view
                f.eye = F4(eye, 0)
                f.view2 = F4(Float(W), Float(H), 1, 0)
                let fw = (T - eye).norm, rt = cross(fw, F3(0, 1, 0)).norm
                f.fwd = F4(fw, 0)
                f.right = F4(rt, tan(fov / 2) * Float(W) / Float(H))
                f.up = F4(cross(rt, fw), tan(fov / 2))
                let la = a + rad(Float(opt("light", "-55"))!), sd = F3(sin(la) * 0.75, 0.80, cos(la) * 0.75).norm,
                    half: Float = 0.13, L = M4.lookAt(eye: T + sd * 0.5, target: T, up: F3(0, 0, 1))
                f.shadowVP = .ortho(l: -half, r: half, b: -half, t: half, near: 0.1, far: 1.0) * L
                f.sunDir = F4(sd, half * 2 / 2048)
                f.sunCol = F4(F3(9.0, 8.3, 7.2) * 0.75, 2048)
                f.misc = F4(1, 1, 0, 0)
                // simple sky/ground ambient
                f.sh.0 = F4(F3(0.50, 0.54, 0.56) / 0.282095 * 0.9, 0)
                f.sh.1 = F4(F3(0.32, 0.36, 0.44) / 0.488603, 0)
                let cb = q.makeCommandBuffer()!
                let sp = MTLRenderPassDescriptor()
                sp.depthAttachment.texture = sm
                sp.depthAttachment.loadAction = .clear
                sp.depthAttachment.storeAction = .store
                sp.depthAttachment.clearDepth = 1
                let se = cb.makeRenderCommandEncoder(descriptor: sp)!
                R.drawShadow(se, frame: &f, count: 1, slot: 0)
                se.endEncoding()
                let ce = cb.makeComputeCommandEncoder()!
                R.cull(ce, frame: &f, count: 1, slot: 0, shadow: sm, gobo: gobo)
                ce.endEncoding()
                let rp = MTLRenderPassDescriptor()
                rp.colorAttachments[0].texture = ms
                rp.colorAttachments[0].resolveTexture = res
                rp.colorAttachments[0].loadAction = .clear
                rp.colorAttachments[0].storeAction = .multisampleResolve
                rp.colorAttachments[1].texture = mz
                rp.colorAttachments[1].loadAction = .clear
                rp.colorAttachments[1].storeAction = .dontCare
                rp.depthAttachment.texture = dp
                rp.depthAttachment.loadAction = .clear
                rp.depthAttachment.clearDepth = 0
                rp.depthAttachment.storeAction = .dontCare
                let e = cb.makeRenderCommandEncoder(descriptor: rp)!
                e.setRenderPipelineState(bg)
                e.setDepthStencilState(nd)
                e.setFragmentBytes(&f, length: MemoryLayout<FrameU>.stride, index: 3)
                e.setFragmentBuffer(R.uniBuf, offset: 0, index: 1)
                e.setFragmentTexture(sm, index: 1)
                e.setFragmentTexture(gobo, index: 2)
                e.setFragmentTexture(gobo, index: 4)
                e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                R.draw(e, frame: &f, count: 1, slot: 0, shadow: sm, gobo: gobo, env: env)
                e.endEncoding()
                cb.commit()
                cb.waitUntilCompleted()
                if let er = cb.error { logLine("\(er)") }
                var px = [UInt16](repeating: 0, count: W * H * 4)
                res.getBytes(&px, bytesPerRow: W * 8, from: MTLRegionMake2D(0, 0, W, H), mipmapLevel: 0)
                let ox = (cell % cols) * W, oy = (cell / cols) * H
                for y in 0..<H {
                    for x in 0..<W {
                        let i = (y * W + x) * 4, o = ((oy + y) * W * cols + ox + x) * 4
                        func c(_ k: Int) -> UInt8 {
                            let v = Float(Float16(bitPattern: px[i + k])) * 0.62
                            return toSRGB8((v * (2.51 * v + 0.03)) / (v * (2.43 * v + 0.59) + 0.14))
                        }
                        out[o] = c(0)
                        out[o + 1] = c(1)
                        out[o + 2] = c(2)
                    }
                }
                cell += 1
            }
        }
        writePNG(out, W * cols, H * rows, opt("out", "bird.png"))
        logLine("done")
    }
}
enum LabPoses {
    static func make(_ n: String) -> BirdPose {
        var p = BirdPose()
        p.footR = F3(0.003, 0.00155, 0.0098)
        p.footL = F3(0.003, 0.00155, -0.0098)
        p.lift = -0.3
        switch n {
        case "open":
            p.wingR = WingPose(open: 1, elev: 0.35)
            p.wingL = WingPose(open: 1, elev: 0.35)
            p.tailSpread = 0.8
        case "peck":
            p.pitch = rad(-52)
            p.lift = -0.5
            p.headOfs = F3(1.0, -2.2, 0)
            p.headPitch = rad(-62)
            p.tailPitch = 0.2
        case "fluff":
            p.fluff = 1
            p.headFluff = 0.8
            p.lift = -0.9
            p.blinkR = 0.6
            p.blinkL = 0.6
        case "preen":
            p.headOfs = F3(-1.7, -0.2, 1.0)
            p.headYaw = rad(-140)
            p.headPitch = rad(-25)
            p.headRoll = rad(20)
            p.fluff = 0.3
            p.jaw = 0.1
        case "tilt":
            p.headYaw = rad(35)
            p.headRoll = rad(24)
            p.headPitch = rad(6)
        case "blink":
            p.blinkR = 1
            p.blinkL = 1
            p.jaw = 0.35
        default: break
        }
        return p
    }
}
let labShader = """
    struct LabV { float4 pos [[position]]; float2 uv; };
    vertex LabV labBgVS(uint v [[vertex_id]]) { LabV o; o.uv = float2((v << 1) & 2, v & 2); o.pos = float4(o.uv * 2 - 1, 0, 1); return o; }
    fragment float4 labBgFS(LabV i [[stage_in]], constant Bird& B [[buffer(1)]], constant Frame& f [[buffer(3)]], depth2d<float> sm [[texture(1)]], texture2d<float> gobo [[texture(2)]]) {
        float2 n = i.uv * 2 - 1; float3 d = normalize(f.fwd.xyz + f.right.xyz * n.x * f.right.w + f.up.xyz * n.y * f.up.w); float3 bg = mix(float3(0.20,0.24,0.17), float3(0.34,0.40,0.32), i.uv.y);
        if (d.y < -0.001) { float t = -f.eye.y / d.y; float3 p = f.eye.xyz + d * t; float s = sunShadow(p, float3(0,1,0), f, sm, i.pos.xy, 0.0004, 0.0012), o = sphereOcc(B.occ, 8, p, float3(0,1,0)); float3 g = float3(0.21,0.20,0.18) * (f.sunCol.rgb * f.sunDir.y * s / M_PI_F + shIrr(f.sh, float3(0,1,0)) * o); bg = mix(g, bg, smoothstep(0.9, 3.0, t)); }
        return float4(bg, 1); }
    kernel void labEnv(uint2 id [[thread_position_in_grid]], texture2d<float, access::write> o [[texture(0)]]) { float2 uv = (float2(id) + 0.5) / float2(256, 128); float th = uv.y * M_PI_F, ph = (uv.x - 0.5) * 2 * M_PI_F; float3 d = float3(sin(th) * sin(ph), cos(th), -sin(th) * cos(ph));
        float3 c = d.y > 0 ? mix(float3(0.9,0.95,1.0), float3(0.35,0.5,0.85), sqrt(d.y)) : float3(0.12,0.13,0.08); float tr = smoothstep(0.05, 0.0, abs(d.y - 0.25 - 0.2 * vnoise2(uv * float2(24, 3)))); c = mix(c, float3(0.07,0.10,0.04), tr * 0.9); c = d.y > 0 && d.y < 0.35 + 0.25 * vnoise2(uv * float2(16, 2)) ? mix(c, float3(0.10,0.14,0.05), 0.85) : c; o.write(float4(c, 1), id); }
    """
