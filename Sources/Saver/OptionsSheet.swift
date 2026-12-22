import AppKit

/// The sheet behind the Options button in System Settings.
final class OptionsSheet: NSObject {
    private let store: UserDefaults
    private var window: NSWindow?
    private let full = NSButton(radioButtonWithTitle: "60 fps (smoothest)", target: nil, action: nil)
    private let half = NSButton(radioButtonWithTitle: "30 fps (about half the GPU load)", target: nil, action: nil)

    init(_ d: UserDefaults) {
        store = d
        super.init()
    }
    /// The window with the current setting selected.
    func open() -> NSWindow {
        let w = window ?? make()
        window = w
        store.synchronize()
        select(.stored(in: store))
        return w
    }
    private func select(_ r: FrameRate) {
        full.state = r == .full ? .on : .off
        half.state = r == .half ? .on : .off
    }
    private func make() -> NSWindow {
        for b in [full, half] {
            b.target = self
            b.action = #selector(pick(_:))
        }
        let title = NSTextField(labelWithString: "Frame rate"),
            note = NSTextField(
                wrappingLabelWithString:
                    "In Low Power Mode, or when the Mac is hot or busy, the screen saver uses 30 fps on its own."),
            cancel = NSButton(title: "Cancel", target: self, action: #selector(close)),
            ok = NSButton(title: "OK", target: self, action: #selector(save))
        title.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        note.textColor = .secondaryLabelColor
        note.preferredMaxLayoutWidth = 320
        cancel.keyEquivalent = "\u{1b}"
        ok.keyEquivalent = "\r"
        let buttons = NSStackView(views: [NSView(), cancel, ok]), all = NSStackView(views: [title, full, half, note, buttons])
        all.orientation = .vertical
        all.alignment = .leading
        all.spacing = 10
        all.setCustomSpacing(18, after: note)
        for v in [note, buttons] { v.widthAnchor.constraint(equalToConstant: 320).isActive = true }
        let w = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        w.isReleasedWhenClosed = false
        w.title = "Buncho Garden"
        let box = NSView()
        box.addSubview(all)
        all.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            all.topAnchor.constraint(equalTo: box.topAnchor, constant: 20),
            all.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 20),
            box.trailingAnchor.constraint(equalTo: all.trailingAnchor, constant: 20),
            box.bottomAnchor.constraint(equalTo: all.bottomAnchor, constant: 20),
        ])
        w.contentView = box
        w.setContentSize(box.fittingSize)
        return w
    }
    @objc private func pick(_ b: NSButton) { select(b === half ? .half : .full) }
    @objc private func save() {
        (half.state == .on ? FrameRate.half : .full).store(in: store)
        store.synchronize()
        close()
    }
    @objc private func close() {
        guard let w = window else { return }
        if let p = w.sheetParent { p.endSheet(w) } else { w.orderOut(nil) }
    }
}
