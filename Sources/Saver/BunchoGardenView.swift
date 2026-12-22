import AppKit
import ScreenSaver

@objc(BunchoGardenView) public final class BunchoGardenView: ScreenSaverView {
    /// Views created so far in this process, and how many there were when this one ended.
    private static var made = 0
    private var madeAtEnd: Int?
    private var host: GardenHost?, wanted = false, startedAt: CFTimeInterval = 0
    /// Shared by the options sheet and the running screen saver, which may live in different processes.
    private static let settings: UserDefaults =
        Bundle(for: BunchoGardenView.self).bundleIdentifier.flatMap { ScreenSaverDefaults(forModuleWithName: $0) } ?? .standard
    private static let options = OptionsSheet(settings)
    private static let willStop = Notification.Name("com.apple.screensaver.willstop")

    public override init?(frame: NSRect, isPreview: Bool) {
        super.init(frame: frame, isPreview: isPreview)
        setUp()
    }
    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        setUp()
    }
    private func setUp() {
        Self.made += 1
        animationTimeInterval = 1 / 60.0
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        // recent systems do not call stopAnimation when the saver ends
        for n in [
            Self.willStop, Notification.Name("com.apple.screensaver.didstop"), Notification.Name("com.apple.screenIsUnlocked"),
        ] {
            DistributedNotificationCenter.default().addObserver(self, selector: #selector(ended(_:)), name: n, object: nil)
        }
    }
    deinit {
        DistributedNotificationCenter.default().removeObserver(self)
        host?.stop()
        host?.player?.shutdown()
    }
    /// The thumbnail in System Settings; the isPreview flag is unreliable, the size is not.
    private var small: Bool { bounds.width < Player.smallWidth }

    public override func startAnimation() {
        if wanted { return }
        wanted = true
        guard let m = madeAtEnd, !small else {
            play()
            return
        }
        // The system keeps the views of earlier sessions and starts them again next to the new ones: go on only without a successor.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let s = self, s.wanted, s.host == nil else { return }
            if Self.made == m { s.play() } else { s.wanted = false }
        }
    }
    private func play() {
        super.startAnimation()
        startedAt = CACurrentMediaTime()
        if host == nil, let r = Bundle(for: BunchoGardenView.self).resourcePath {
            host = GardenHost(view: self, resources: r)
            Self.settings.synchronize()
            host?.player?.frameRate = .stored(in: Self.settings)
        }
        host?.layout()
        host?.start()
    }
    public override func stopAnimation() {
        super.stopAnimation()
        wanted = false
        guard let h = host else { return }
        madeAtEnd = Self.made
        h.stop()
        h.player?.shutdown()
        host = nil
        // the host process keeps old views around: let go of the full-size drawables once the last picture is no longer needed
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let s = self, s.host == nil else { return }
            let l = CALayer()
            l.backgroundColor = NSColor.black.cgColor
            s.layer = l
        }
    }
    @objc private func ended(_ n: Notification) {
        // a late message about the previous session must not end the next one
        if small || (n.name != Self.willStop && CACurrentMediaTime() - startedAt < 1) { return }
        stopAnimation()
    }
    /// Takes over if the hosting process delivers no display link, but not while there is nobody to see it.
    public override func animateOneFrame() {
        guard let h = host, CACurrentMediaTime() - h.lastLink > 0.25 else { return }
        let id = window?.screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        if CGDisplayIsAsleep(id ?? CGMainDisplayID()) != 0 { return }
        let hidden = small && !(window?.occlusionState.contains(.visible) ?? false)
        if !hidden || CACurrentMediaTime() - h.lastTick > 0.5 { h.tick() }
    }
    public override func setFrameSize(_ s: NSSize) {
        super.setFrameSize(s)
        host?.layout()
    }
    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        host?.layout()
    }
    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        host?.layout()
    }
    /// Timing summary, read by the host test tool.
    @objc public var statusText: String { host?.player?.status ?? "idle" }
    public override var isOpaque: Bool { true }
    public override var hasConfigureSheet: Bool { true }
    public override var configureSheet: NSWindow? { Self.options.open() }
}
