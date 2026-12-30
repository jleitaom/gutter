import AppKit
import GutterKit
import QuartzCore

/// A borderless floating panel with rounded corners and a Liquid Glass background
/// (frosted material before macOS 26). It hangs below an anchor rect, and its top edge
/// stays put while the content grows or shrinks.
///
/// It drops in from the icon, and its height follows the content. One display link drives all of
/// it, so a panel that is closing can turn around from wherever it is.
final class GlassPanel: NSPanel {
    static let cornerRadius: CGFloat = 26

    var onCancel: (() -> Void)?
    /// True from the moment the panel starts opening until it starts closing.
    private(set) var isOpen = false

    /// A value on its way somewhere.
    private struct Track {
        var from: CGFloat
        var to: CGFloat
        /// Set by the first frame drawn, so slow drawing doesn't eat into the movement.
        var start: TimeInterval?
        var duration: TimeInterval = 0

        init(at value: CGFloat) { (from, to) = (value, value) }

        func progress(at time: TimeInterval) -> Double {
            Motion.progress(elapsed: start.map { time - $0 } ?? 0, duration: duration)
        }
        func value(at time: TimeInterval) -> CGFloat { Motion.interpolate(from, to, Motion.easeOut(progress(at: time))) }
    }

    /// Where the panel hangs: its left edge, its top edge, and the middle of the icon above it.
    private var left: CGFloat = 0
    private var top: CGFloat = 0
    private var iconX: CGFloat = 0
    private var width: CGFloat = 0
    /// 0 is up by the icon, 1 is in place.
    private var place = Track(at: 0)
    private var opacity = Track(at: 0)
    private var height = Track(at: 0)
    private var link: CADisplayLink?
    /// Holds the glass, and scales it without the glass knowing.
    private let container = NSView()
    /// Scaling needs Liquid Glass; the frosted material is blurred by the window server, which
    /// doesn't follow it.
    private var canScale = false

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .popUpMenu
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        isMovable = false
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        container.wantsLayer = true
        contentView = container
    }

    override var canBecomeKey: Bool { true }

    /// Escape closes the panel.
    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }

    func setContent(_ view: NSView) {
        // The view is taller than the panel ever gets and never changes size, so SwiftUI has no
        // reason to shift the content while the panel's height catches up with it.
        let clip = NSView()
        clip.wantsLayer = true
        clip.layer?.cornerRadius = Self.cornerRadius
        clip.layer?.cornerCurve = .continuous
        clip.layer?.masksToBounds = true
        view.translatesAutoresizingMaskIntoConstraints = false
        clip.addSubview(view)
        NSLayoutConstraint.activate([view.topAnchor.constraint(equalTo: clip.topAnchor),
                                     view.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
                                     view.trailingAnchor.constraint(equalTo: clip.trailingAnchor),
                                     view.heightAnchor.constraint(equalToConstant: 2000)])

        let background = makeBackground(around: clip)
        background.translatesAutoresizingMaskIntoConstraints = false
        container.subviews = [background]
        NSLayoutConstraint.activate([background.topAnchor.constraint(equalTo: container.topAnchor),
                                     background.bottomAnchor.constraint(equalTo: container.bottomAnchor),
                                     background.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                                     background.trailingAnchor.constraint(equalTo: container.trailingAnchor)])
    }

    private func makeBackground(around clip: NSView) -> NSView {
        // NSGlassEffectView needs the macOS 26 SDK (Swift 6.2+); older toolchains build the frosted fallback.
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = Self.cornerRadius
            glass.contentView = clip
            canScale = true
            return glass
        }
        #endif
        let material = NSVisualEffectView()
        material.material = .popover
        material.blendingMode = .behindWindow
        material.state = .active
        material.wantsLayer = true
        material.layer?.cornerRadius = Self.cornerRadius
        material.layer?.cornerCurve = .continuous
        material.layer?.masksToBounds = true
        clip.frame = material.bounds
        clip.autoresizingMask = [.width, .height]
        material.addSubview(clip)
        return material
    }

    // MARK: - Opening and closing

    /// Follows the content's size, keeping the top edge pinned under the menu bar.
    func resize(to size: CGSize) {
        // Whole points, rounded up so nothing is cut off.
        let size = CGSize(width: size.width.rounded(.up), height: size.height.rounded(.up))
        guard size.width > 0, size.height > 0, size.width != width || size.height != height.to else { return }
        width = size.width
        if isOpen && isVisible && !reducesMotion {
            animate(&height, to: size.height, duration: Motion.panelHeightDuration)
            startMoving()
        } else {
            height = Track(at: size.height)
            apply(at: CACurrentMediaTime())
        }
    }

    /// Draws the panel once without showing it, since the first time is slow.
    func prepare(size: CGSize) {
        resize(to: size)
        alphaValue = 0
        ignoresMouseEvents = true
        orderFrontRegardless()
        displayIfNeeded()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            ignoresMouseEvents = false
            if !isOpen { orderOut(nil) }
        }
    }

    func show(below anchor: NSRect, on screen: NSScreen?, size: CGSize) {
        let bounds = screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? .zero
        left = min(max(anchor.midX - size.width / 2, bounds.minX + 8), bounds.maxX - size.width - 8)
        top = anchor.minY - 6
        iconX = anchor.midX

        if !isVisible {
            resize(to: size)
            place = Track(at: reducesMotion ? 1 : 0)
            opacity = Track(at: 0)
        }
        isOpen = true
        animate(&place, to: 1, duration: Motion.panelOpenDuration)
        // Solid a little before it lands, so the last of the movement is easy to see.
        animate(&opacity, to: 1, duration: Motion.panelOpenDuration / 1.4)
        apply(at: CACurrentMediaTime())
        makeKeyAndOrderFront(nil)
        startMoving()
    }

    func dismiss() {
        guard isOpen else { return }
        isOpen = false
        animate(&place, to: reducesMotion ? 1 : 0, duration: Motion.panelCloseDuration)
        animate(&opacity, to: 0, duration: Motion.panelCloseDuration)
        startMoving()
    }

    // MARK: - Motion

    private var reducesMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Sends a value somewhere new from wherever it is now.
    private func animate(_ track: inout Track, to target: CGFloat, duration: TimeInterval) {
        let now = CACurrentMediaTime()
        guard track.to != target else { return }
        track.from = track.value(at: now)
        track.to = target
        track.start = nil
        track.duration = duration
    }

    private func startMoving() {
        guard link == nil else { return }
        let link = container.displayLink(target: self, selector: #selector(step))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common) // also while the mouse button is held on the icon
        self.link = link
    }

    @objc private func step(_ link: CADisplayLink) {
        let time = link.targetTimestamp
        if place.start == nil { place.start = time }
        if opacity.start == nil { opacity.start = time }
        if height.start == nil { height.start = time }
        apply(at: time)
        guard [place, opacity, height].allSatisfy({ $0.progress(at: time) >= 1 }) else { return }
        link.invalidate()
        self.link = nil
        if !isOpen { orderOut(nil) }
    }

    private func apply(at time: TimeInterval) {
        let place = place.value(at: time), height = height.value(at: time).rounded()
        let raised = Motion.panelDrop * (1 - place)
        setFrame(NSRect(x: left, y: top + raised - height, width: width, height: height), display: true)
        alphaValue = opacity.value(at: time)
        scale(to: canScale ? Motion.interpolate(Motion.panelStartScale, 1, place) : 1)
        invalidateShadow()
    }

    /// Scales the glass around the point where the panel meets the icon.
    private func scale(to scale: CGFloat) {
        guard let layer = container.layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard scale != 1 else {
            layer.sublayerTransform = CATransform3DIdentity
            return
        }
        // Sublayer transforms are relative to the layer's anchor point.
        let x = iconX - left - layer.bounds.width * layer.anchorPoint.x
        let y = layer.bounds.height * (1 - layer.anchorPoint.y)
        var transform = CATransform3DMakeTranslation(x, y, 0)
        transform = CATransform3DScale(transform, scale, scale, 1)
        layer.sublayerTransform = CATransform3DTranslate(transform, -x, -y, 0)
    }
}
