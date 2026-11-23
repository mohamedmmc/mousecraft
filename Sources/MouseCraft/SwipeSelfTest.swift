import AppKit
import MouseCraftCore

/// Diagnostic: simulates a middle-button drag through the same DockSwipe code the app uses and
/// reports what macOS did.
///   left / right : ~70 % of the screen width, reports which Space we landed on.
///   up / down    : ~60 % of the screen height, reports the Dock's state (Mission Control or
///                  App Exposé open?), then presses Escape to close it.
enum SwipeSelfTest {
    static func run(direction: String, output: String?) {
        var lines: [String] = []
        let display = Spaces.displayUnderCursor()
        let bounds = CGDisplayBounds(display)
        lines.append("trusted=\(AXIsProcessTrusted()) hidSupported=\(HIDGesture.isSupported)")
        lines.append("spaces=\(Spaces.count(on: display)) size=\(Int(bounds.width))x\(Int(bounds.height))")

        let vertical = direction == "up" || direction == "down"
        let before = Spaces.currentIndex(on: display)
        if vertical {
            lines.append("dockBefore: \(dockState())")
        } else {
            lines.append("before=\(before.map(String.init) ?? "?")")
        }

        let swipe = DockSwipe(scheduler: RunLoopScheduler())
        swipe.begin(axis: vertical ? .vertical : .horizontal, followsMouse: true)
        let total = vertical ? Double(bounds.height) * 0.6 : (Double(bounds.width) + 63) * 0.7
        let negative = direction == "left" || direction == "up"
        let steps = 40
        let step = (negative ? -1.0 : 1.0) * total / Double(steps)
        for _ in 0..<steps {
            swipe.move(step)
            RunLoop.current.run(until: Date().addingTimeInterval(0.008))
        }
        swipe.end()
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))

        if vertical {
            lines.append("dockAfter: \(dockState())")
            SystemActions.shared.postKey(53, flags: []) // Escape closes Mission Control / App Exposé
            RunLoop.current.run(until: Date().addingTimeInterval(1.0))
            lines.append("dockAfterEscape: \(dockState())")
        } else {
            let after = Spaces.currentIndex(on: display)
            lines.append("after=\(after.map(String.init) ?? "?")")
            if let b = before, let a = after {
                lines.append("moved=\(a - b) (mouse \(direction), followSign=\(DockSwipe.followSign))")
            }
        }
        let text = lines.joined(separator: "\n") + "\n"
        if let output { try? text.write(toFile: output, atomically: true, encoding: .utf8) }
        print(text, terminator: "")
    }

    /// Top-level accessibility elements of the Dock process, e.g. "AXList | AXGroup#mc(…)".
    private static func dockState() -> String {
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else {
            return "no Dock"
        }
        let app = AXUIElementCreateApplication(dock.processIdentifier)
        func string(_ element: AXUIElement, _ attribute: String) -> String {
            var value: CFTypeRef?
            AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
            return (value as? String) ?? ""
        }
        func children(_ element: AXUIElement) -> [AXUIElement] {
            var value: CFTypeRef?
            AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value)
            return (value as? [AXUIElement]) ?? []
        }
        let parts = children(app).map { child -> String in
            let role = string(child, kAXRoleAttribute)
            let id = string(child, "AXIdentifier")
            var text = role + (id.isEmpty ? "" : "#\(id)")
            if role != "AXList" {
                let inner = children(child).prefix(6).map { c -> String in
                    let cid = string(c, "AXIdentifier")
                    return string(c, kAXRoleAttribute) + (cid.isEmpty ? "" : "#\(cid)")
                }
                if !inner.isEmpty { text += "(" + inner.joined(separator: ",") + ")" }
            }
            return text
        }
        let windows = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? [])
            .filter { ($0[kCGWindowOwnerName as String] as? String) == "Dock" }
            .map { w -> String in
                let name = w[kCGWindowName as String] as? String ?? ""
                let layer = w[kCGWindowLayer as String] as? Int ?? 0
                let b = w[kCGWindowBounds as String] as? [String: Any] ?? [:]
                return "\"\(name)\"@L\(layer) \(b["Width"] ?? 0)x\(b["Height"] ?? 0)"
            }
        return parts.joined(separator: " | ") + " — dockWindows=[\(windows.joined(separator: "; "))]"
    }
}
