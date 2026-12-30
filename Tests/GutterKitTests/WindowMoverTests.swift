import CoreGraphics
import Foundation
import GutterKit
import os
import Testing

/// Stands in for another app's window. Every call that changes it takes `delay`, like waiting for
/// an app to redraw.
private final class FakeWindow: MovableWindow {
    private struct State { var frame: CGRect; var sizes: [CGSize] = [] }
    private let state: OSAllocatedUnfairLock<State>
    let delay: TimeInterval

    init(_ frame: CGRect, delay: TimeInterval = 0) {
        state = OSAllocatedUnfairLock(initialState: State(frame: frame))
        self.delay = delay
    }

    static func == (a: FakeWindow, b: FakeWindow) -> Bool { a === b }

    var frame: CGRect? { state.withLock { $0.frame } }
    var current: CGRect { state.withLock { $0.frame } }
    var sizes: [CGSize] { state.withLock { $0.sizes } }

    func setPosition(_ point: CGPoint) { state.withLock { $0.frame.origin = point } }
    func setSize(_ size: CGSize) {
        if delay > 0 { Thread.sleep(forTimeInterval: delay) }
        state.withLock { $0.frame.size = size; $0.sizes.append(size) }
    }
}

@Suite("Moving windows", .serialized)
struct WindowMoverTests {
    private let near = CGRect(x: 300, y: 200, width: 500, height: 350)
    private let far = CGRect(x: 200, y: 38, width: 1312, height: 944)

    private func mover(pointer: @escaping @Sendable () -> Pointer = { Pointer(pressed: false) }) -> WindowMover<FakeWindow> {
        WindowMover(pointer: pointer)
    }

    /// Waits until the window has stopped changing.
    private func settle(_ windows: FakeWindow...) async throws {
        var last: [Int] = []
        for _ in 0..<40 {
            try await Task.sleep(for: .milliseconds(150))
            let counts = windows.map(\.sizes.count)
            if counts == last { return }
            last = counts
        }
    }

    @Test("A window glides through steps that only grow, and lands exactly")
    func glides() async throws {
        let window = FakeWindow(near)
        mover().move(window, to: far, duration: 0.2, framesPerSecond: 60)
        try await settle(window)
        #expect(window.current == far)
        #expect(window.sizes.count > 4)
        #expect(window.sizes.map(\.width) == window.sizes.map(\.width).sorted())
    }

    @Test("Without a duration it jumps")
    func jumps() async throws {
        let window = FakeWindow(near)
        mover().move(window, to: far, duration: 0, framesPerSecond: 60)
        try await settle(window)
        #expect(window.current == far)
        #expect(window.sizes == [far.size])
    }

    @Test("A window already in place is left alone")
    func inPlace() async throws {
        let window = FakeWindow(far)
        mover().move(window, to: far, duration: 0.2, framesPerSecond: 60)
        try await settle(window)
        #expect(window.sizes.isEmpty)
    }

    @Test("A new target mid-move wins, and the old one is never reached")
    func redirects() async throws {
        let window = FakeWindow(near), mover = mover()
        mover.move(window, to: far, duration: 0.4, framesPerSecond: 60)
        try await Task.sleep(for: .milliseconds(60))
        mover.move(window, to: near, duration: 0.2, framesPerSecond: 60)
        try await settle(window)
        #expect(window.current == near)
        #expect(!window.sizes.contains(far.size))
    }

    @Test("A stuck app jumps after one slow step")
    func stuck() async throws {
        let window = FakeWindow(near, delay: 0.13)
        mover().move(window, to: far, duration: 0.4, framesPerSecond: 60)
        try await settle(window)
        #expect(window.current == far)
        #expect(window.sizes.count == 2)
    }

    @Test("Several windows of an app all arrive")
    func several() async throws {
        let a = FakeWindow(near), b = FakeWindow(near.offsetBy(dx: 40, dy: 40)), mover = mover()
        mover.move(a, to: far, duration: 0.2, framesPerSecond: 60)
        mover.move(b, to: far, duration: 0.2, framesPerSecond: 60)
        try await settle(a, b)
        #expect(a.current == far)
        #expect(b.current == far)
    }

    @Test("Taking hold of the title bar stops the move; clicking the content doesn't", arguments: [true, false])
    func grabbed(titleBar: Bool) async throws {
        let window = FakeWindow(near)
        let start = Date()
        let mover = mover { [window] in
            let frame = window.current
            return Pointer(pressed: Date().timeIntervalSince(start) > 0.08,
                           location: CGPoint(x: frame.midX, y: titleBar ? frame.minY + 10 : frame.midY))
        }
        mover.move(window, to: far, duration: 0.5, framesPerSecond: 60)
        try await settle(window)
        #expect((window.current == far) == !titleBar)
    }

    @Test("While the mouse is already down, it jumps")
    func dragging() async throws {
        let window = FakeWindow(near)
        mover { Pointer(pressed: true) }.move(window, to: far, duration: 0.2, framesPerSecond: 60)
        try await settle(window)
        #expect(window.sizes == [far.size])
    }
}
