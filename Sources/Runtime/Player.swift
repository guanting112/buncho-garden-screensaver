import AppKit
import Metal
import QuartzCore

/// The frame rate that the user chose. The player may go below it, never above.
enum FrameRate: Int {
    case half = 30
    case full = 60
    private static let key = "BunchoGarden.frameRate"
    static func stored(in d: UserDefaults) -> FrameRate { FrameRate(rawValue: d.integer(forKey: key)) ?? .full }
    func store(in d: UserDefaults) { d.set(rawValue, forKey: Self.key) }
}

/// Drives one display: loads resources, paces frames, rotates views and keeps the GPU cost in check.
final class Player {
    let layer = CAMetalLayer()
    // displays of one process share GPU resources and one frame budget
    private static var cache: Shared?, count = 0, live = 0
    private static let lock = NSLock()
    private let dir: String, seed: UInt64, dev: MTLDevice
    /// The thumbnail in System Settings: few pixels at half the rate, outside the common frame budget.
    private var small = false
    static let smallWidth: CGFloat = 500
    private var engine: Engine?, order: [String] = [], at = 0, last: CFTimeInterval = 0, clock = 0.0, length = 90.0,
        fadeOut = -1.0, swapping = false, dead = false, counted = false
    private var half = false, skip = false, tuneAt = 0.0, up = 0.0, rate = 0.0
    private(set) var error: String?
    var frameRate = FrameRate.full {
        didSet {
            guard frameRate != oldValue, let e = engine else { return }
            remember(e)
            recall(e)
            rate = 0
            tuneAt = up
        }
    }
    static let fadeTime = 1.6, topHeight = 1800

    init?(resources: String) {
        guard let d = MTLCreateSystemDefaultDevice() else { return nil }
        dev = d
        dir = resources
        Self.lock.lock()
        let n = Self.count
        Self.count += 1
        Self.lock.unlock()
        seed = UInt64(Date().timeIntervalSince1970) &* 7919 &+ UInt64(n) &* 104729
        layer.device = d
        layer.pixelFormat = .bgr10a2Unorm
        layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        layer.framebufferOnly = true
        layer.isOpaque = true
        layer.maximumDrawableCount = 3
        layer.backgroundColor = CGColor(gray: 0, alpha: 1)
        layer.contentsGravity = .resizeAspectFill
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let s = self else { return }
            do {
                Self.lock.lock()
                defer { Self.lock.unlock() }
                if s.dead { return }
                let sh = try Self.cache ?? Shared(dir: s.dir, dev: d)
                Self.cache = sh
                // the same order on all displays, each starting at another view
                var g = RNG(UInt64(Date().timeIntervalSince1970 / 60))
                var o = sh.names
                for i in stride(from: o.count - 1, to: 0, by: -1) { o.swapAt(i, g.i(i + 1)) }
                o = Array(o[(n % o.count)...] + o[..<(n % o.count)])
                g = RNG(s.seed)
                let e = try Engine(shared: sh, shot: o[0], seed: s.seed, outFormat: .bgr10a2Unorm)
                e.fade = 0
                let len = Double(g.r(75, 105))
                DispatchQueue.main.async {
                    if s.dead { return }
                    s.order = o
                    s.engine = e
                    s.last = 0
                    s.length = len
                    s.enlist()
                    s.recall(e)
                }
            } catch {
                let m = "\(error)"
                NSLog("BunchoGarden: %@", m)
                DispatchQueue.main.async { s.error = m }
            }
        }
    }
    /// Full-size views share the frame budget.
    private func enlist() {
        let c = engine != nil && !small
        if c != counted { Self.live += c ? 1 : -1 }
        counted = c
    }
    func resize(_ size: CGSize, scale: CGFloat) {
        small = size.width < Self.smallWidth
        enlist()
        let w = max(size.width * scale, 16), h = max(size.height * scale, 16)
        layer.contentsScale = scale
        if layer.drawableSize != CGSize(width: w, height: h) {
            layer.drawableSize = CGSize(width: w, height: h)
            if let e = engine { recall(e) }
        }
    }
    func next() { if fadeOut < 0 { fadeOut = 0 } }
    /// Releases the engine; the view may outlive the screen saver session.
    func shutdown() {
        if dead { return }
        if let e = engine { remember(e) }
        dead = true
        engine = nil
        enlist()
        if Self.live <= 0 {
            DispatchQueue.global().async {
                Self.lock.lock()
                if Self.live <= 0 { Self.cache = nil }
                Self.lock.unlock()
            }
        }
    }

    func tick(_ now: CFTimeInterval) {
        guard let e = engine, !dead else { return }
        let dt = last == 0 ? 1 / 60.0 : min(now - last, 0.1)
        // half rate on request, in the thumbnail and when the machine is hot, saving power, or cannot keep up
        let p = ProcessInfo.processInfo,
            slow =
                small || half || frameRate == .half || p.isLowPowerModeEnabled
                || p.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
        if slow && last != 0 {
            skip.toggle()
            if skip { return }
        }
        last = now
        clock += dt
        up += dt
        rate = rate == 0 ? dt : rate * 0.97 + dt * 0.03
        if fadeOut >= 0 {
            fadeOut += dt
            e.fade = Float(max(0, 1 - fadeOut / Self.fadeTime))
            if fadeOut >= Self.fadeTime + 0.15 && !swapping { swap(e) }
        } else {
            e.fade = Float(min(1, clock / Self.fadeTime))
            if clock > length && order.count > 1 { fadeOut = 0 }
        }
        if fadeOut < 0 && clock > length - 12 && !swapping { preload() }
        e.interleave = !slow
        tune(e, slow: slow)
        e.advance(dt)
        guard let d = layer.nextDrawable(), let cb = e.S.queue.makeCommandBuffer() else { return }
        e.render(cb, to: d.texture)
        cb.present(d)
        cb.commit()
    }

    // MARK: changing views
    private var ready: String?
    private func preload() {
        let n = order[(at + 1) % order.count]
        if ready == n { return }
        ready = n
        guard let s = engine?.S else { return }
        DispatchQueue.global(qos: .utility).async { _ = try? s.shot(n) }
    }
    private func swap(_ e: Engine) {
        swapping = true
        at = (at + 1) % order.count
        let n = order[at], s = e.S, sd = seed &+ UInt64(clock * 1000) &+ UInt64(at) &* 31
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            _ = try? s.shot(n)
            DispatchQueue.main.async {
                guard let p = self, !p.dead else { return }
                try? e.change(to: n, seed: sd)
                s.trim(keeping: n)
                p.clock = 0
                p.fadeOut = -1
                p.swapping = false
                p.ready = nil
                p.length = 75 + Double(sd % 30)
            }
        }
    }

    // MARK: frame budget
    private var cap: Int { min(Self.topHeight, max(Int(layer.drawableSize.height), 240)) }
    private var key = "", retry = 40.0, fullAgain = 0.0, strain = 0
    /// Starts with the settings that worked last time, so nothing has to change while somebody is watching.
    private func recall(_ e: Engine) {
        if small {
            e.maxHeight = min(480, cap)
            return
        }
        key =
            "BunchoGarden.budget.\(Int(layer.drawableSize.height)).\(NSScreen.screens.count)" + (frameRate == .half ? ".30" : "")
        let v = UserDefaults.standard.integer(forKey: key)
        half = v < 0
        e.maxHeight = min(cap, v == 0 ? 1440 : max(abs(v), 900))
    }
    private func remember(_ e: Engine) {
        if small || up < 20 { return }
        UserDefaults.standard.set(half ? -e.maxHeight : e.maxHeight, forKey: key)
    }
    /// Keeps the GPU load of all displays together at a level that leaves the machine quiet.
    /// Resolution is lowered first; below a certain sharpness it is better to draw every other frame in full quality.
    private func tune(_ e: Engine, slow: Bool) {
        if small || up < 3 || up - tuneAt < 2 { return }
        tuneAt = up
        let load = GPUMeter.shared.load, full = Self.live > 1 ? 0.80 : 0.70, sharp = min(1240, cap)
        let limit = frameRate == .half ? full / 2 : full  // half the frames should mean half the load, not more pixels
        let late = !slow && rate > 1 / 50.0  // something else keeps the GPU busy
        strain = load > 0.90 || late ? strain + 1 : 0
        if load > limit || late {
            if e.maxHeight > sharp {
                e.maxHeight = max(sharp, Int(Double(e.maxHeight) * 0.92))
            } else if !half && frameRate == .full {
                if strain < 4 { return }  // a passing disturbance is no reason to change the frame rate
                half = true
                fullAgain = up + retry
                retry *= 2
            } else if load > full && e.maxHeight > 900 && !late {
                e.maxHeight = max(900, Int(Double(e.maxHeight) * 0.92))
            }
        } else if half && up > fullAgain && load * 2 * (0.35 + 0.65 * pow(Double(sharp) / Double(e.maxHeight), 2)) < limit * 0.9 {
            half = false
            e.maxHeight = sharp
        } else if load < limit * 0.72 && e.maxHeight < cap {
            e.maxHeight = min(cap, Int(Double(e.maxHeight) * 1.06))
        }
    }
    var status: String {
        guard let e = engine else { return error ?? "loading" }
        return String(
            format: "%@  %.1f ms  gpu load %.0f%%  height %d  %.0f fps  displays %d", order[at], e.gpuMS,
            GPUMeter.shared.load * 100,
            e.maxHeight, rate > 0 ? 1 / rate : 0, Self.live)
    }
}

/// Layer-backed view shared by the screen saver and the preview app.
final class GardenHost: NSObject {
    let player: Player?
    private weak var view: NSView?
    private var link: AnyObject?
    private(set) var lastTick: CFTimeInterval = 0, lastLink: CFTimeInterval = 0
    init(view: NSView, resources: String) {
        self.view = view
        player = Player(resources: resources)
        super.init()
        if let p = player {
            view.layer = p.layer
            view.wantsLayer = true
        }
        layout()
    }
    func layout() {
        guard let v = view, let p = player else { return }
        p.resize(
            v.bounds.size,
            scale: v.window?.backingScaleFactor ?? v.window?.screen?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2)
    }
    func start() {
        guard link == nil, let v = view else { return }
        if #available(macOS 14.0, *) {
            let l = v.displayLink(target: self, selector: #selector(step(_:)))
            l.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
            l.add(to: .main, forMode: .common)
            link = l
            lastLink = CACurrentMediaTime()
        }
    }
    func stop() {
        if #available(macOS 14.0, *) { (link as? CADisplayLink)?.invalidate() }
        link = nil
    }
    @objc private func step(_ l: AnyObject) {
        lastLink = CACurrentMediaTime()
        tick()
    }
    func tick() {
        let now = CACurrentMediaTime()
        if now - lastTick < 0.012 { return }
        lastTick = now
        player?.tick(now)
    }
}
