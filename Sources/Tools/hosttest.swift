import AppKit
import ScreenSaver

/// Loads a finished .saver bundle the way the system does and reports what it is doing.
///   hosttest <path.saver> [--seconds 12] [--screens all|main] [--size 1280x720 [--views 1]] [--cycles 1] [--settle 2.8] [--pile] [--choose 30]
/// With --choose 30 or 60 it first picks that frame rate in the options sheet, by pressing the buttons.
/// With --pile every cycle is a session like on recent systems: new views are made, the old ones are kept and started as well,
/// and the end is only announced by a notification.
@main final class HostTest: NSObject, NSApplicationDelegate {
    static func main() {
        let a = NSApplication.shared, d = HostTest()
        a.delegate = d
        a.setActivationPolicy(.accessory)
        withExtendedLifetime(d) { a.run() }
    }
    let args = Array(CommandLine.arguments.dropFirst())
    var windows: [NSWindow] = [], views: [ScreenSaverView] = [], cycle = 0, kind: ScreenSaverView.Type!
    var pile: Bool { args.contains("--pile") }
    func opt(_ n: String, _ d: String) -> String {
        if let i = args.firstIndex(of: "--" + n), i + 1 < args.count { return args[i + 1] }
        return d
    }
    func applicationDidFinishLaunching(_ n: Notification) {
        setvbuf(stdout, nil, _IOLBF, 0)
        guard let p = args.first, let b = Bundle(path: p) else {
            print("cannot open bundle")
            exit(1)
        }
        do { try b.loadAndReturnError() } catch {
            print("load failed: \(error)")
            exit(1)
        }
        guard let c = b.principalClass as? ScreenSaverView.Type else {
            print("principal class is \(String(describing: b.principalClass))")
            exit(1)
        }
        print("loaded \(NSStringFromClass(c)) from \(b.bundleIdentifier ?? "?")")
        kind = c
        make()
        if args.contains("--choose") { choose(opt("choose", "60")) } else { begin() }
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [self] _ in
            for (i, v) in views.enumerated() {
                print(
                    String(
                        format: "%5.1f  view %d  %@  memory %.0f MB", CACurrentMediaTime() - t0, i,
                        (v.value(forKey: "statusText") as? String) ?? "-", footprint()))
            }
        }
    }
    func choose(_ rate: String) {
        guard views[0].hasConfigureSheet, let s = views[0].configureSheet else {
            print("no options")
            exit(1)
        }
        func buttons(_ v: NSView) -> [NSButton] { v.subviews.flatMap { ($0 as? NSButton).map { [$0] } ?? buttons($0) } }
        let all = buttons(s.contentView!)
        windows[0].beginSheet(s) { [self] _ in
            print("options closed")
            begin()
        }
        print("options in window \(s.windowNumber): " + all.map { "\($0.title) [\($0.state.rawValue)]" }.joined(separator: ", "))
        DispatchQueue.main.asyncAfter(deadline: .now() + Double(opt("look", "1"))!) {
            all.first { $0.title.hasPrefix(rate) }?.performClick(nil)
            print("chosen: " + all.filter { $0.state == .on }.map { $0.title }.joined(separator: ", "))
            all.first { $0.title == "OK" }?.performClick(nil)
        }
    }
    func make() {
        for w in windows { w.orderOut(nil) }
        var frames: [(NSRect, NSScreen?)] = []
        let size = opt("size", "")
        if !size.isEmpty {
            let q = size.split(separator: "x").map { Double($0)! }
            frames = (0..<Int(opt("views", "1"))!).map {
                (NSRect(x: 80 + 60 * Double($0), y: 80 + 60 * Double($0), width: q[0], height: q[1]), nil)
            }
        } else {
            for s in (opt("screens", "main") == "all" ? NSScreen.screens : Array(NSScreen.screens.prefix(1))) {
                frames.append((s.frame, s))
            }
        }
        for (f, _) in frames {
            let w = NSWindow(contentRect: f, styleMask: .borderless, backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.level = size.isEmpty ? .screenSaver : .floating
            w.backgroundColor = .black
            w.setFrame(f, display: false)
            guard let v = kind.init(frame: NSRect(origin: .zero, size: f.size), isPreview: false) else {
                print("no view")
                exit(1)
            }
            w.contentView = v
            w.orderFrontRegardless()
            windows.append(w)
            views.append(v)
            print("window \(w.windowNumber) \(Int(f.width))x\(Int(f.height)) scale \(w.backingScaleFactor)")
        }
    }
    var t0 = CACurrentMediaTime()
    func begin() {
        t0 = CACurrentMediaTime()
        for v in views { v.startAnimation() }
        DispatchQueue.main.asyncAfter(deadline: .now() + Double(opt("seconds", "12"))!) { [self] in
            let over = Notification(name: Notification.Name("com.apple.screensaver.willstop"))
            for v in views { if pile { v.perform(Selector(("ended:")), with: over) } else { v.stopAnimation() } }
            cycle += 1
            print("stopped, cycle \(cycle)")
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(opt("settle", "2.8"))!) { [self] in
                print(String(format: "memory after stop %.0f MB", footprint()))
                if cycle >= Int(opt("cycles", "1"))! { exit(0) }
                if pile { make() }
                begin()
            }
        }
    }
    /// Physical footprint, which includes memory shared with the GPU.
    func footprint() -> Double {
        var i = task_vm_info_data_t(),
            c = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let r = withUnsafeMutablePointer(to: &i) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(c)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &c)
            }
        }
        return r == KERN_SUCCESS ? Double(i.phys_footprint) / 1_048_576 : -1
    }
}
