import ApplicationServices
import GutterKit

/// A window of another app, as seen through the Accessibility API. `AXUIElement` is an immutable
/// reference and its calls can be made from any thread, so this can be too.
nonisolated struct WindowElement: MovableWindow, @unchecked Sendable {
    let element: AXUIElement

    static func == (a: WindowElement, b: WindowElement) -> Bool { CFEqual(a.element, b.element) }

    /// In Accessibility coordinates (top-left origin of the primary screen).
    var frame: CGRect? {
        var position: CFTypeRef?, size: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &position) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &size) == .success,
              let position, let size,
              CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero, extent = CGSize.zero
        AXValueGetValue(position as! AXValue, .cgPoint, &origin)
        AXValueGetValue(size as! AXValue, .cgSize, &extent)
        return CGRect(origin: origin, size: extent)
    }

    func setPosition(_ point: CGPoint) {
        var point = point
        if let value = AXValueCreate(.cgPoint, &point) {
            AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, value)
        }
    }

    func setSize(_ size: CGSize) {
        var size = size
        if let value = AXValueCreate(.cgSize, &size) {
            AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, value)
        }
    }
}

extension WindowMover where Window == WindowElement {
    /// Moves the windows of the app with this process ID.
    nonisolated convenience init(pid: pid_t) {
        self.init(pointer: {
            Pointer(pressed: CGEventSource.buttonState(.combinedSessionState, button: .left),
                    location: CGEvent(source: nil)?.location ?? .zero)
        }, whileMoving: { move in
            // Set by assistive apps such as VoiceOver. While it's on, some apps (Chrome, Electron)
            // animate the resize slowly; pause it meanwhile.
            let attribute = "AXEnhancedUserInterface" as CFString
            let app = AXUIElementCreateApplication(pid)
            var value: CFTypeRef?
            let enhanced = AXUIElementCopyAttributeValue(app, attribute, &value) == .success && value as? Bool == true
            if enhanced { AXUIElementSetAttributeValue(app, attribute, kCFBooleanFalse) }
            move()
            if enhanced { AXUIElementSetAttributeValue(app, attribute, kCFBooleanTrue) }
        })
    }
}
