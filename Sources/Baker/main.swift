import Foundation
import simd

setvbuf(stdout, nil, _IOLBF, 0)
let args = Array(CommandLine.arguments.dropFirst())
func opt(_ n: String, _ d: String) -> String {
    if let i = args.firstIndex(of: "--" + n), i + 1 < args.count { return args[i + 1] }
    return d
}
let cmd = args.first ?? "help"
let root = opt("root", FileManager.default.currentDirectoryPath)

switch cmd {
case "preview":
    let t0 = Date(), shot = Shots.make(opt("shot", "moss"))
    logLine("scene \(shot.name) generated in \(String(format: "%.1f", Date().timeIntervalSince(t0)))s")
    if opt("fast", "1") == "1", #available(macOS 26.0, *) { Tracer.usage = .preferFastIntersection }
    if !opt("drop", "").isEmpty {
        let ids = Set(opt("drop", "").split(separator: ",").map { UInt32($0)! })
        shot.scene.inst.removeAll { ids.contains($0.mat) }
    }
    let tr = Tracer(shaderDir: root + "/Shaders")
    tr.build(shot.scene)
    let w = Int(opt("w", "960"))!, h = Int(opt("h", String(w * 9 / 16)))!
    var cam = shot.cam
    if let f = Float(opt("zoom", "")) { cam.fovY /= f }
    var gobo = shot.gobo
    if opt("canopy", "1") == "1" { gobo.z = 1 }
    let p = tr.render(
        cam: cam, light: shot.light, w: w, h: h, spp: Int(opt("spp", "32"))!, depth: Int(opt("depth", "7"))!, gobo: gobo)
    savePreview(p, opt("out", "preview.png"), exposure: Float(opt("ev", "0.8"))!)
case "bake":
    let shot = Shots.make(opt("shot", "moss"))
    if #available(macOS 26.0, *) { Tracer.usage = .preferFastIntersection }
    let tr = Tracer(shaderDir: root + "/Shaders")
    tr.build(shot.scene)
    let w = Int(opt("w", "3840"))!, h = w * 9 / 16
    try bakeShot(shot, tr, w: w, h: h, spp: Int(opt("spp", "128"))!, out: opt("out", root + "/Assets/\(shot.name).plate"))
default:
    print("usage: baker preview --shot moss --w 960 --spp 32 --out file.png")
}
