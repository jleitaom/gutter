import CoreGraphics
import Foundation

/// The timing behind Gutter's animations, kept free of windows and clocks so it can be unit tested.
public enum Motion {
    /// How long a window takes to reach its fitted frame.
    public static let resizeDuration: TimeInterval = 0.2
    /// How long the menu bar panel takes to open, close and change height.
    public static let panelOpenDuration: TimeInterval = 0.2
    public static let panelCloseDuration: TimeInterval = 0.12
    public static let panelHeightDuration: TimeInterval = 0.25
    /// How far above its place the panel starts, and how small.
    public static let panelDrop: CGFloat = 8
    public static let panelStartScale: CGFloat = 0.96

    /// How far along an animation is, from 0 to 1.
    public static func progress(elapsed: TimeInterval, duration: TimeInterval) -> Double {
        guard duration > 0 else { return 1 }
        return min(max(elapsed / duration, 0), 1)
    }

    /// Starts fast and slows into place.
    public static func easeOut(_ progress: Double) -> CGFloat {
        CGFloat(1 - pow(1 - min(max(progress, 0), 1), 3))
    }

    public static func interpolate(_ from: CGFloat, _ to: CGFloat, _ amount: CGFloat) -> CGFloat {
        from + (to - from) * amount
    }

    /// The frame between two others, on whole points. The edges are rounded rather than the size,
    /// so an edge that doesn't move stays exactly where it is.
    public static func interpolate(_ from: CGRect, _ to: CGRect, _ amount: CGFloat) -> CGRect {
        let minX = interpolate(from.minX, to.minX, amount).rounded()
        let minY = interpolate(from.minY, to.minY, amount).rounded()
        let maxX = interpolate(from.maxX, to.maxX, amount).rounded()
        let maxY = interpolate(from.maxY, to.maxY, amount).rounded()
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// Whether a press at `point` takes hold of the window (its title bar or an edge) rather than
    /// its content. Both use Accessibility coordinates.
    public static func grabs(_ window: CGRect, at point: CGPoint) -> Bool {
        let edge: CGFloat = 6, titleBar: CGFloat = 52
        guard window.insetBy(dx: -edge, dy: -edge).contains(point) else { return false }
        return point.y < window.minY + titleBar || !window.insetBy(dx: edge, dy: edge).contains(point)
    }
}

/// Notices when an app redraws too slowly for its window to be animated, so the animation can
/// skip to the end instead of stuttering.
public struct FrameBudget: Sendable {
    /// One step this slow ends the animation at once.
    public static let hopeless: TimeInterval = 0.1
    /// Two steps in a row this slow (under about 16 per second) end it too.
    public static let slow: TimeInterval = 0.06

    private var slowSteps = 0

    public init() {}

    /// Records how long the app took to apply a step. Returns false when it can't keep up.
    public mutating func keepsUp(afterStepTaking cost: TimeInterval) -> Bool {
        slowSteps = cost > Self.slow ? slowSteps + 1 : 0
        return cost <= Self.hopeless && slowSteps < 2
    }
}
