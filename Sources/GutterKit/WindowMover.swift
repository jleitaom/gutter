import CoreGraphics
import Foundation
import os

/// A window that can be moved, in Accessibility coordinates. Each call may wait for its app.
public protocol MovableWindow: Equatable, Sendable {
    var frame: CGRect? { get }
    func setPosition(_ point: CGPoint)
    func setSize(_ size: CGSize)
}

extension MovableWindow {
    /// Position, size, position: avoids the window being clamped when it grows past the screen edge.
    public func setFrame(_ frame: CGRect) {
        setPosition(frame.origin)
        setSize(frame.size)
        setPosition(frame.origin)
    }
}

/// The left mouse button, and where the pointer is in Accessibility coordinates.
public struct Pointer: Sendable {
    public var pressed: Bool
    public var location: CGPoint

    public init(pressed: Bool, location: CGPoint = .zero) {
        self.pressed = pressed
        self.location = location
    }
}

/// Moves one app's windows to their fitted frames, gliding there or jumping.
///
/// Every step waits for the app to redraw its window, so this runs on its own queue, one per app:
/// a slow app never holds up Gutter's panel or the windows of other apps. Steps are timed by the
/// clock, so an app that redraws slowly shows fewer of them but arrives on time.
public final class WindowMover<Window: MovableWindow>: Sendable {
    private struct Move: Sendable {
        let id: UInt64
        let window: Window
        let target: CGRect
        let duration: TimeInterval
        let frameInterval: TimeInterval
    }

    /// What the queue keeps about a move between steps.
    private struct Run {
        let from: CGRect
        let start: TimeInterval
        var last: CGRect
        var budget = FrameBudget()
    }

    private struct State {
        var moves: [Move] = []
        var running = false
        var nextID: UInt64 = 0
    }

    private let pointer: @Sendable () -> Pointer
    private let whileMoving: @Sendable (() -> Void) -> Void
    private let queue: DispatchQueue
    private let state = OSAllocatedUnfairLock(initialState: State())

    /// `whileMoving` wraps every run of moves, to prepare the app and put it back afterwards.
    public init(pointer: @escaping @Sendable () -> Pointer, whileMoving: @escaping @Sendable (() -> Void) -> Void = { $0() }) {
        self.pointer = pointer
        self.whileMoving = whileMoving
        queue = DispatchQueue(label: "Gutter.WindowMover", qos: .userInteractive)
    }

    /// Sends the window to `target`. If it's already moving, it turns towards the new target from
    /// wherever it is. A `duration` of 0 jumps.
    public func move(_ window: Window, to target: CGRect, duration: TimeInterval, framesPerSecond: Int) {
        let start = state.withLock { state in
            // The second fit of a new window: let the first one finish.
            if duration > 0, state.moves.contains(where: { $0.window == window && $0.target == target }) { return false }
            state.moves.removeAll { $0.window == window }
            state.nextID += 1
            state.moves.append(Move(id: state.nextID, window: window, target: target, duration: duration,
                                    frameInterval: 1 / Double(min(max(framesPerSecond, 30), 120))))
            defer { state.running = true }
            return !state.running
        }
        if start { queue.async { self.run() } }
    }

    private func run() {
        whileMoving { takeSteps() }
        // A move that arrived since the last look needs another round.
        let again = state.withLock { state in
            state.running = !state.moves.isEmpty
            return state.running
        }
        if again { queue.async { self.run() } }
    }

    private func takeSteps() {
        var runs: [UInt64: Run] = [:]
        var wasPressed = pointer().pressed
        while true {
            let moves = state.withLock { $0.moves }
            if moves.isEmpty { break }

            let stepStart = Self.now
            let pointer = pointer()
            let pressedAt = pointer.pressed && !wasPressed ? pointer.location : nil
            for move in moves where step(move, &runs[move.id], pressed: pointer.pressed, pressedAt: pressedAt) {
                state.withLock { $0.moves.removeAll { $0.id == move.id } }
                runs[move.id] = nil
            }
            wasPressed = pointer.pressed

            let interval = moves.map(\.frameInterval).min() ?? 0
            let spare = interval - (Self.now - stepStart)
            if spare > 0, state.withLock({ !$0.moves.isEmpty }) { Thread.sleep(forTimeInterval: spare) }
        }
    }

    /// Takes the window one step further. Returns true when the move is over.
    private func step(_ move: Move, _ run: inout Run?, pressed: Bool, pressedAt: CGPoint?) -> Bool {
        guard var current = run else {
            // Nothing to glide from, or the window is being dragged already.
            guard move.duration > 0, !pressed, let from = move.window.frame else {
                move.window.setFrame(move.target)
                return true
            }
            if from == move.target { return true }
            run = Run(from: from, start: Self.now, last: from)
            return false
        }

        // Taking hold of the window mid-move wins.
        if let pressedAt, Motion.grabs(current.last, at: pressedAt) { return true }

        let stepStart = Self.now
        let progress = Motion.progress(elapsed: stepStart - current.start, duration: move.duration)
        if progress >= 1 {
            move.window.setFrame(move.target)
            return true
        }
        let frame = Motion.interpolate(current.from, move.target, Motion.easeOut(progress))
        if frame.origin != current.last.origin { move.window.setPosition(frame.origin) }
        if frame.size != current.last.size { move.window.setSize(frame.size) }
        current.last = frame
        guard current.budget.keepsUp(afterStepTaking: Self.now - stepStart) else {
            move.window.setFrame(move.target)
            return true
        }
        run = current
        return false
    }

    private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
}
