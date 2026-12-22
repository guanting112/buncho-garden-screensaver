import Foundation

/// Share of the time the GPU is busy with this process. Frames of several displays overlap; the overlap counts once.
final class GPUMeter {
    static let shared = GPUMeter()
    private let lock = NSLock()
    private var from = 0.0, end = 0.0, busy = 0.0, value = 0.0

    /// Start and end of one finished command buffer, in seconds of host time.
    func add(_ start: Double, _ stop: Double) {
        if stop <= start { return }
        lock.lock()
        defer { lock.unlock() }
        if start - end > 1 {  // first frame, or playback has paused
            from = start
            busy = 0
        }
        busy += max(0, stop - max(start, end))
        end = max(end, stop)
        if end - from > 1 {
            value = busy / (end - from)
            from = end
            busy = 0
        }
    }
    /// Load over the last full second, 0 to 1.
    var load: Double {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}
