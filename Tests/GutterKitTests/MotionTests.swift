import CoreGraphics
import GutterKit
import Testing

@Suite("Animation timing")
struct MotionTests {
    @Test("Progress stays between 0 and 1", arguments: [
        (-1.0, 0.2, 0.0), (0.0, 0.2, 0.0), (0.1, 0.2, 0.5), (0.2, 0.2, 1.0), (5.0, 0.2, 1.0), (0.0, 0.0, 1.0),
    ])
    func progress(elapsed: Double, duration: Double, expected: Double) {
        #expect(Motion.progress(elapsed: elapsed, duration: duration) == expected)
    }

    @Test("Ease out starts and ends exactly, is past halfway early, and never goes back")
    func easeOut() {
        #expect(Motion.easeOut(0) == 0)
        #expect(Motion.easeOut(1) == 1)
        #expect(Motion.easeOut(0.5) == 0.875)
        let values = stride(from: 0.0, through: 1, by: 0.05).map(Motion.easeOut)
        #expect(values == values.sorted())
    }

    @Test("Frames start and end exactly where asked")
    func frameEnds() {
        let from = CGRect(x: 235, y: 95, width: 560, height: 390)
        let to = CGRect(x: 200, y: 38, width: 1312, height: 944)
        #expect(Motion.interpolate(from, to, 0) == from)
        #expect(Motion.interpolate(from, to, 1) == to)
    }

    @Test("An edge that doesn't move stays put, and every frame is on whole points")
    func anchoredEdge() {
        let from = CGRect(x: 160, y: 38, width: 1352, height: 944)
        let to = CGRect(x: 280, y: 38, width: 1232, height: 944)
        for step in 0...20 {
            let frame = Motion.interpolate(from, to, CGFloat(step) / 20)
            #expect(frame.maxX == 1512)
            #expect(frame.minX == frame.minX.rounded())
            #expect(frame.height == 944)
        }
    }

    @Test("Only the title bar and the edges take hold of a window", arguments: [
        (CGPoint(x: 500, y: 110), true),   // title bar
        (CGPoint(x: 101, y: 400), true),   // left edge
        (CGPoint(x: 97, y: 400), true),    // just outside the left edge
        (CGPoint(x: 500, y: 698), true),   // bottom edge
        (CGPoint(x: 500, y: 400), false),  // content
        (CGPoint(x: 50, y: 400), false),   // another window
    ])
    func grabs(point: CGPoint, expected: Bool) {
        #expect(Motion.grabs(CGRect(x: 100, y: 100, width: 800, height: 600), at: point) == expected)
    }

    @Test("Slow apps give up on the animation", arguments: [
        ([0.01, 0.018, 0.012], true),       // Chrome
        ([0.05, 0.045, 0.05], true),        // System Settings
        ([0.07, 0.01, 0.07, 0.01], true),   // a hiccup now and then
        ([0.01, 0.07, 0.07], false),
        ([0.2], false),
    ])
    func budget(steps: [Double], expected: Bool) {
        var budget = FrameBudget()
        var keepsUp = true
        for step in steps { keepsUp = budget.keepsUp(afterStepTaking: step) && keepsUp }
        #expect(keepsUp == expected)
    }
}
