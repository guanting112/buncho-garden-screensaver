import Foundation
import Metal
import simd

/// Renders stills, contact sheets, videos and timings without a window.
@main struct Snapshot {
    static func main() throws {
        setvbuf(stdout, nil, _IOLBF, 0)
        let args = Array(CommandLine.arguments.dropFirst())
        func opt(_ n: String, _ d: String) -> String {
            if let i = args.firstIndex(of: "--" + n), i + 1 < args.count { return args[i + 1] }
            return d
        }
        let dev = MTLCreateSystemDefaultDevice()!, S = try Shared(dir: opt("res", "build/res"), dev: dev),
            W = Int(opt("w", "1920"))!, H = Int(opt("h", "1080"))!, seed = UInt64(opt("seed", "3"))!
        let t0 = Date(), E = try Engine(shared: S, shot: opt("shot", S.names[0]), seed: seed, outFormat: .bgra8Unorm)
        E.maxHeight = Int(opt("maxh", String(H)))!
        logLine("engine ready in \(String(format: "%.2f", Date().timeIntervalSince(t0)))s, shots \(S.names)")
        for i in 0..<Variety.allCases.count {
            let f = opt("act\(i)", "")
            if !f.isEmpty { E.stage.forced[i] = f.split(separator: ",").map(String.init) }
        }
        E.debugLayer = Int(opt("layer", "0"))!
        E.fx = opt("fx", "1") == "1"
        E.interleave = args.contains("--interleave")
        if let z = Float(opt("zoom", "")) { E.stage.camera.z = z }
        if let v = Float(opt("leaves", "")) { E.stage.leaves.every = v...v * 2 }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: W, height: H, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = .shared
        let tgt = dev.makeTexture(descriptor: d)!
        func frame() -> Double {
            let cb = S.queue.makeCommandBuffer()!
            E.render(cb, to: tgt)
            cb.commit()
            cb.waitUntilCompleted()
            return (cb.gpuEndTime - cb.gpuStartTime) * 1000
        }
        func skip(_ s: Double) {
            var r = s
            while r > 1e-6 {
                let k = min(r, 0.05)
                E.advance(k)
                r -= k
            }
        }
        if let z = Float(opt("close", "")) { E.stage.closeUp = (Int(opt("bird", "0"))!, z) }
        skip(Double(opt("t", "2"))! - (opt("seq", "1") == "1" ? 0.75 : 0.13))
        if let v = Float(opt("wet", "")) { for b in E.stage.birds { b.wet = v } }
        if args.contains("--log") {
            var l = [String](repeating: "", count: E.stage.birds.count)
            for k in 0..<Int(opt("log", "60"))! * 20 {
                skip(0.05)
                for b in E.stage.birds {
                    let n = [b.act?.name, b.act?.current.name].compactMap { $0 }.joined(separator: "/")
                    if n == l[b.index] { continue }
                    l[b.index] = n
                    logLine(
                        String(
                            format: "%6.2f %@ %@ (%.3f %.3f)", Double(k) * 0.05, "\(b.variety)", l[b.index],
                            b.pos.x, b.pos.y))
                }
            }
            return
        }
        if args.contains("--stats") {  // what the birds do, and how often they get into each other
            var acts: [String: Int] = [:], hits: [String: Int] = [:], total = 0, bodies = 0,
                still = [Int](repeating: 0, count: 9),
                longest = 0, rows = [Int](repeating: 0, count: 5), off = 0, frames = 0
            let n = Int(opt("stats", "120"))! * 20
            var old = E.stage.birds.map { $0.pos }
            for _ in 0..<n {
                skip(0.05)
                frames += 1
                let b = E.stage.birds, s = b.map { BirdRig.solve($0.output()) }
                rows[b.filter { $0.act?.current is Rest }.count] += 1
                for i in b.indices {
                    total += 1
                    acts[b[i].act?.current.name ?? "-", default: 0] += 1
                    let q = E.stage.ndc(b[i].head)
                    if abs(q.x) > 0.92 || q.y < -0.95 { off += 1 }
                    if (b[i].pos - old[i]).len < 0.002 { still[i] += 1 } else { still[i] = 0 }
                    longest = max(longest, still[i])
                    for j in b.indices where j != i {
                        if (b[i].pos - b[j].pos).len < 0.036 {
                            bodies += 1
                            if i < j && (old[i] - old[j]).len >= 0.036 && args.contains("--verbose") {
                                logLine(
                                    String(format: "%6.1f ", Double(frames) * 0.05)
                                        + "\(b[i].variety) \(b[i].act?.name ?? "-")/\(b[i].act?.current.name ?? "-") - \(b[j].variety) \(b[j].act?.name ?? "-")/\(b[j].act?.current.name ?? "-")"
                                        + String(
                                            format: " %.3f moved %.3f %.3f", (b[i].pos - b[j].pos).len, (b[i].pos - old[i]).len,
                                            (b[j].pos - old[j]).len))
                            }
                        }
                        let d = s[j].occ.map { $0.w - (F3($0.x, $0.y, $0.z) - s[i].beakTip).len }.max()!
                        if d > 0.003 {
                            hits["\(b[i].act?.current.name ?? "-") at \(b[j].act?.current.name ?? "-")", default: 0] += 1
                        }
                    }
                }
                old = b.map { $0.pos }
            }
            func pct(_ a: Int, _ b: Int) -> String { String(format: "%.1f%%", Double(a) / Double(b) * 100) }
            logLine(
                "acts  " + acts.sorted { $0.value > $1.value }.map { "\($0.key) \(pct($0.value, total))" }.joined(separator: "  ")
            )
            logLine("resting together 0-4: " + rows.map { pct($0, frames) }.joined(separator: " "))
            logLine(
                "bodies too close \(pct(bodies, total))  outside the picture \(pct(off, total))  longest standstill \(longest / 20) s"
            )
            logLine(
                "bill inside another bird \(pct(hits.values.reduce(0, +), total)): "
                    + hits.sorted { $0.value > $1.value }.prefix(5).map { "\($0.key) \(pct($0.value, total))" }.joined(
                        separator: ", "))
            return
        }
        if args.contains("--bench") {
            var a: [Double] = []
            if args.contains("--profile") { E.profiler = Profiler(dev) }
            defer {
                if let p = E.profiler {
                    for n in p.order {
                        let v = p.sum[n]!
                        logLine(String(format: "  %-8@ vertex %6.2f  fragment %6.2f", n as NSString, v.0 / 90, v.1 / 90))
                    }
                }
            }
            for _ in 0..<90 {
                skip(1 / 60.0)
                a.append(frame())
                E.profiler?.collect()
            }
            let s = a.dropFirst(20).sorted()
            logLine(
                String(
                    format: "%dx%d gpu ms: median %.2f, p95 %.2f, max %.2f", W, H, s[s.count / 2], s[s.count * 95 / 100], s.last!)
            )
            return
        }
        func read() -> [UInt8] {
            var p = [UInt8](repeating: 255, count: W * H * 4)
            tgt.getBytes(&p, bytesPerRow: W * 4, from: MTLRegionMake2D(0, 0, W, H), mipmapLevel: 0)
            for i in stride(from: 0, to: p.count, by: 4) {
                p.swapAt(i, i + 2)
                p[i + 3] = 255
            }
            return p
        }
        let n = Int(opt("seq", "1"))!, dt = Double(opt("dt", "0.0333"))!,
            crop = opt("crop", "0,0,1,1").split(separator: ",").map { Double($0)! }, cw = Int(Double(W) * crop[2]),
            ch = Int(Double(H) * crop[3]), cx = Int(Double(W) * crop[0]), cy = Int(Double(H) * crop[1])
        if let dir = args.firstIndex(of: "--frames").map({ args[$0 + 1] }) {
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            for k in 0..<n {
                _ = frame()
                writePNG(read(), W, H, String(format: "%@/f%05d.png", dir, k))
                skip(dt)
            }
            return
        }
        let cols = Int(opt("cols", String(min(n, 5))))!, rows = (n + cols - 1) / cols
        var sheet = [UInt8](repeating: 255, count: cw * cols * ch * rows * 4)
        if let v = Float(opt("ev", "")) { E.stage.exposure = v }
        if let v = Float(opt("sun", "")) { E.stage.sunLock = v }
        for _ in 0..<(n == 1 ? 45 : 8) {
            skip(1 / 60.0)
            _ = frame()
        }
        for k in 0..<n {
            let ms = frame(), p = read()
            if n == 1 { logLine(String(format: "gpu %.2f ms", ms)) }
            let ox = (k % cols) * cw, oy = (k / cols) * ch
            for y in 0..<ch {
                let s = ((y + cy) * W + cx) * 4, o = ((oy + y) * cw * cols + ox) * 4
                sheet.replaceSubrange(o..<o + cw * 4, with: p[s..<s + cw * 4])
            }
            skip(dt)
        }
        writePNG(sheet, cw * cols, ch * rows, opt("out", "snap.png"))
    }
}
