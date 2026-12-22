import AppKit

/// Plays the screen saver in an ordinary window: space = next view, r = 30 or 60 fps, f = full screen, i = timing, q = quit.
///   --resources <dir>   shaders and plates from another folder
///   --tour <seconds>    changes the view regularly and prints the timing
final class PreviewView: NSView {
    var host: GardenHost!
    private let label = NSTextField(labelWithString: "")
    init(frame: NSRect, res: String) {
        super.init(frame: frame)
        host = GardenHost(view: self, resources: res)
        host.player?.frameRate = .stored(in: .standard)
        label.textColor = .white
        label.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        label.isHidden = true
        label.frame = NSRect(x: 12, y: 8, width: 600, height: 18)
        addSubview(label)
        Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let s = self, !s.label.isHidden else { return }
            s.label.stringValue = s.host.player?.status ?? "no GPU"
        }
    }
    required init?(coder: NSCoder) { nil }
    override var acceptsFirstResponder: Bool { true }
    override func setFrameSize(_ s: NSSize) {
        super.setFrameSize(s)
        host?.layout()
    }
    override func viewDidMoveToWindow() {
        host.layout()
        host.start()
        window?.makeFirstResponder(self)
    }
    override func keyDown(with e: NSEvent) {
        switch e.charactersIgnoringModifiers {
        case " ": host.player?.next()
        case "r":
            guard let p = host.player else { return }
            p.frameRate = p.frameRate == .full ? .half : .full
            p.frameRate.store(in: .standard)
        case "f": window?.toggleFullScreen(nil)
        case "i": label.isHidden.toggle()
        case "q", "\u{1b}": NSApp.terminate(nil)
        default: super.keyDown(with: e)
        }
    }
}
@main final class PreviewApp: NSObject, NSApplicationDelegate {
    static func main() {
        let a = NSApplication.shared, d = PreviewApp()
        a.delegate = d
        a.setActivationPolicy(.regular)
        withExtendedLifetime(d) { a.run() }
    }
    var window: NSWindow!
    func applicationDidFinishLaunching(_ n: Notification) {
        let args = CommandLine.arguments
        func opt(_ n: String) -> String? {
            if let i = args.firstIndex(of: n), i + 1 < args.count { return args[i + 1] }
            return nil
        }
        let res = opt("--resources") ?? Bundle.main.resourcePath!
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1440, height: 810),
            styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "Buncho Garden"
        window.collectionBehavior = [.fullScreenPrimary]
        window.contentView = PreviewView(frame: NSRect(x: 0, y: 0, width: 1440, height: 810), res: res)
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        if let t = opt("--tour").flatMap(Double.init) {
            setvbuf(stdout, nil, _IOLBF, 0)
            print("window \(window.windowNumber)")
            let player = (window.contentView as? PreviewView)?.host.player
            Timer.scheduledTimer(withTimeInterval: t, repeats: true) { _ in player?.next() }
            Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in print(player?.status ?? "no GPU") }
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ a: NSApplication) -> Bool { true }
}
