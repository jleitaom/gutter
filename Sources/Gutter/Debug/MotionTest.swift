#if DEBUG
import AppKit
import GutterKit

/// `swift run Gutter --motion-test` moves a test window through the Accessibility API (when this
/// build has access), then opens, turns around and closes the real panel, checking where they end up.
enum MotionTest {
    private static var controller: StatusItemController?
    private static var failures = 0

    private static func check(_ passed: Bool, _ what: String) {
        print((passed ? "ok    " : "FAIL  ") + what)
        if !passed { failures += 1 }
    }

    static func run() {
        Task {
            await resize()
            await panel()
            print(failures == 0 ? "passed" : "\(failures) failed")
            exit(failures == 0 ? 0 : 1)
        }
    }

    private static func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }

    // MARK: - Resizing

    /// `--motion-window <delay>`: another app for the test to resize, taking `delay` seconds to
    /// redraw. It has to be a separate process: Accessibility calls to your own skip the main thread.
    static func showWindow(delay: TimeInterval) {
        let window = NSWindow(contentRect: NSRect(x: 300, y: 300, width: 500, height: 350),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "Gutter motion test"
        window.orderFrontRegardless()
        if delay > 0 {
            NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: nil) { _ in
                Thread.sleep(forTimeInterval: delay)
            }
        }
        helperWindow = window
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { exit(0) }
    }
    private static var helperWindow: NSWindow?

    private static func resize() async {
        guard AXIsProcessTrusted() else {
            print("skip  resizing: this build has no Accessibility access")
            return
        }
        await resize(delay: 0, name: "fast app")
        await resize(delay: 0.04, name: "app taking 40 ms a frame")
        await resize(delay: 0.15, name: "app taking 150 ms a frame")
    }

    private static func resize(delay: TimeInterval, name: String) async {
        let helper = Process()
        helper.executableURL = Bundle.main.executableURL
        helper.arguments = ["--motion-window", "\(delay)"]
        guard (try? helper.run()) != nil else { return check(false, "start the test window") }
        defer { helper.terminate() }
        await pause(1.2)

        let pid = helper.processIdentifier
        var value: CFTypeRef?
        AXUIElementCopyAttributeValue(AXUIElementCreateApplication(pid), kAXWindowsAttribute as CFString, &value)
        guard let window = (value as? [AXUIElement])?.first.map(WindowElement.init), let near = window.frame else {
            return check(false, "\(name): find the test window")
        }
        let far = CGRect(x: near.minX - 100, y: near.minY - 80, width: 800, height: 500)
        let mover = WindowMover<WindowElement>(pid: pid)

        /// Watches the window server's idea of the frame, which costs the app nothing.
        func go(_ target: CGRect, _ what: String, duration: TimeInterval = Motion.resizeDuration) async {
            let start = CACurrentMediaTime()
            mover.move(window, to: target, duration: duration, framesPerSecond: NSScreen.main?.maximumFramesPerSecond ?? 60)
            var frames: [CGRect] = [], arrived: Double?
            while CACurrentMediaTime() - start < 0.9 {
                if let frame = bounds(of: pid), frame != frames.last {
                    frames.append(frame)
                    arrived = CACurrentMediaTime() - start
                }
                await pause(0.002)
            }
            check(window.frame == target, "\(name), \(what): \(frames.count) frames seen, settled after \(Int((arrived ?? 0) * 1000)) ms")
        }
        await go(far, "glide")
        await go(near, "jump", duration: 0)
        mover.move(window, to: far, duration: Motion.resizeDuration, framesPerSecond: 60)
        await pause(0.08)
        await go(near, "sent back mid-move")
        await go(near, "already in place")
    }

    private static func bounds(of pid: pid_t) -> CGRect? {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.first { $0[kCGWindowOwnerPID as String] as? pid_t == pid && $0[kCGWindowLayer as String] as? Int == 0 }
            .flatMap { $0[kCGWindowBounds as String] as? NSDictionary }
            .flatMap { CGRect(dictionaryRepresentation: $0) }
    }

    // MARK: - The panel

    private static func panel() async {
        let controller = StatusItemController()
        self.controller = controller
        await pause(0.8)
        let panel = controller.debugPanel
        func sample(_ name: String, for seconds: Double) async -> [NSRect] {
            var frames: [NSRect] = [], line = ""
            let start = CACurrentMediaTime()
            var next = 0.0
            while CACurrentMediaTime() - start < seconds {
                frames.append(panel.frame)
                let time = CACurrentMediaTime() - start
                if time >= next {
                    line += String(format: " %d:(top %.1f, height %.0f, alpha %.2f)", Int(time * 1000), panel.frame.maxY, panel.frame.height, panel.alphaValue)
                    next += 0.04
                }
                await pause(0.004)
            }
            print("      \(name):\(line)")
            return frames
        }

        let began = CACurrentMediaTime()
        _ = controller.debugOpenPanel()
        print(String(format: "      first open blocked for %.1f ms", (CACurrentMediaTime() - began) * 1000))
        // The clock starts with the first frame drawn, so none of the movement is lost.
        let opening = await sample("open", for: 0.35)
        let home = panel.frame
        check(panel.alphaValue == 1 && panel.isOpen, "opens")
        check(abs(opening[0].maxY - home.maxY - Motion.panelDrop) < 3, "drops \(opening[0].maxY - home.maxY) pt")
        check(Set(opening.map(\.maxY)).count >= 4, "shows \(Set(opening.map(\.maxY)).count) positions on the way")
        check(home.width > 100 && home.height > 100, "is \(home.size)")

        controller.debugClosePanel()
        await pause(0.05)
        let turning = panel.alphaValue
        _ = controller.debugOpenPanel()
        await pause(0.35)
        check(turning < 1 && panel.isVisible && panel.alphaValue == 1 && panel.frame == home, "reopens while closing (from alpha \(turning))")

        panel.resize(to: CGSize(width: home.width, height: home.height + 108))
        let growing = await sample("grow", for: 0.4)
        check(Set(growing.map(\.height)).count > 5 && panel.frame.height == home.height + 108, "height follows in \(Set(growing.map(\.height)).count) steps")
        check(growing.allSatisfy { $0.maxY == home.maxY }, "top edge stays put")

        controller.debugClosePanel()
        await pause(0.3)
        check(!panel.isVisible && !panel.isOpen, "closes")
    }
}
#endif
