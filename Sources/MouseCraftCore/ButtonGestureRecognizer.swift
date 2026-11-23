import Foundation

public enum SwipeAxis: Sendable, Equatable {
    case horizontal, vertical
}

/// Abstract timer source so the recognizer can be driven by a run loop in the app
/// and by a fake clock in tests.
public protocol Scheduler: AnyObject {
    /// Runs `block` after `delay` seconds. Returns a token that cancels it.
    func schedule(after delay: Double, _ block: @escaping () -> Void) -> Cancellable
}

public protocol Cancellable: AnyObject {
    func cancel()
}

/// Classifies presses of one or more mouse buttons into click / double click / hold / drag,
/// according to each button's `ButtonMapping`, and reports what to do.
///
/// All methods return `true` when the original event must be swallowed.
/// Not thread-safe: call it from a single thread (the event-tap thread).
public final class ButtonGestureRecognizer {

    public struct Timing: Sendable {
        public var holdDelay = 0.30
        public var doubleClickInterval = 0.25
        /// Movement (px) before a drag gesture fires.
        public var gestureThreshold = 40.0
        /// Movement (px) before drag-scrolling starts (below that it's still a click).
        public var scrollThreshold = 5.0
        /// Movement (px) before a smooth Space swipe starts.
        public var swipeThreshold = 8.0
        public init() {}
    }

    /// Fires an action for a button.
    public var onAction: (MouseAction, _ button: Int) -> Void = { _, _ in }
    /// Drag-to-scroll movement (mouse delta in screen pixels).
    public var onDragScroll: (_ dx: Double, _ dy: Double) -> Void = { _, _ in }
    public var onDragScrollEnded: () -> Void = {}
    /// Continuous trackpad-like swipe: horizontal = between Spaces, vertical = Mission Control / App Exposé.
    /// `delta` is the mouse movement along the swipe axis, in pixels (screen coordinates: +y is down).
    public var onSwipeBegan: (_ axis: SwipeAxis, _ followsMouse: Bool) -> Void = { _, _ in }
    public var onSwipeMoved: (_ delta: Double) -> Void = { _ in }
    public var onSwipeEnded: () -> Void = {}

    public var timing: Timing

    private enum State {
        /// Not ours: the button events go through untouched.
        case passthrough
        /// Ours, and nothing more must happen until release.
        case consumed
        /// Down, waiting to know if it's a click, hold or drag.
        case pressed(mapping: ButtonMapping, dx: Double, dy: Double)
        case dragScrolling
        case swiping(SwipeAxis)
    }

    private let scheduler: Scheduler
    private var states: [Int: State] = [:]
    private var holdTimers: [Int: Cancellable] = [:]
    /// First click of a potential double click, waiting for the interval to expire.
    private var pendingClicks: [Int: (mapping: ButtonMapping, timer: Cancellable)] = [:]

    public init(scheduler: Scheduler, timing: Timing = Timing()) {
        self.scheduler = scheduler
        self.timing = timing
    }

    public var isDragScrolling: Bool {
        states.values.contains { if case .dragScrolling = $0 { return true } else { return false } }
    }

    // MARK: Input

    public func buttonDown(_ button: Int, mapping: ButtonMapping?) -> Bool {
        guard let mapping, !mapping.isPassthrough else {
            states[button] = .passthrough
            return false
        }
        if mapping.isClickOnly {
            states[button] = .consumed
            onAction(mapping.click, button)
            return true
        }
        states[button] = .pressed(mapping: mapping, dx: 0, dy: 0)
        if !mapping.hold.isUnset {
            holdTimers[button] = scheduler.schedule(after: timing.holdDelay) { [weak self] in
                self?.holdFired(button)
            }
        }
        return true
    }

    public func buttonDragged(_ button: Int, dx: Double, dy: Double) -> Bool {
        switch states[button] {
        case .none, .passthrough?:
            return false
        case .consumed?:
            return true
        case .dragScrolling?:
            onDragScroll(dx, dy)
            return true
        case let .swiping(axis)?:
            onSwipeMoved(axis == .horizontal ? dx : dy)
            return true
        case let .pressed(mapping, ax, ay)?:
            let x = ax + dx, y = ay + dy
            let distance = (x * x + y * y).squareRoot()
            switch mapping.dragMode {
            case .none:
                states[button] = .pressed(mapping: mapping, dx: x, dy: y)
                return false // let the cursor move normally
            case .gestures:
                // Smooth swipes start early, as soon as the drag direction is clear.
                if distance >= timing.swipeThreshold {
                    let horizontal = abs(x) > abs(y)
                    if horizontal ? mapping.smoothSpaces : mapping.smoothMissionControl {
                        let axis: SwipeAxis = horizontal ? .horizontal : .vertical
                        cancelHold(button)
                        states[button] = .swiping(axis)
                        onSwipeBegan(axis, horizontal ? mapping.spacesFollowMouse : true)
                        onSwipeMoved(horizontal ? x : y)
                        return true
                    }
                }
                guard distance >= timing.gestureThreshold else {
                    states[button] = .pressed(mapping: mapping, dx: x, dy: y)
                    return false
                }
                cancelHold(button)
                states[button] = .consumed
                let action: MouseAction
                switch DragDirection.of(dx: x, dy: y) {
                case .up: action = mapping.dragUp
                case .down: action = mapping.dragDown
                case .left: action = mapping.dragLeft
                case .right: action = mapping.dragRight
                }
                if !action.isUnset { onAction(action, button) }
                return true
            case .scroll:
                guard distance >= timing.scrollThreshold else {
                    states[button] = .pressed(mapping: mapping, dx: x, dy: y)
                    return true // keep the cursor still while deciding
                }
                cancelHold(button)
                states[button] = .dragScrolling
                onDragScroll(x, y)
                return true
            }
        }
    }

    public func buttonUp(_ button: Int) -> Bool {
        let state = states.removeValue(forKey: button)
        cancelHold(button)
        switch state {
        case .none, .passthrough?:
            return false
        case .consumed?:
            return true
        case .dragScrolling?:
            onDragScrollEnded()
            return true
        case .swiping?:
            onSwipeEnded()
            return true
        case let .pressed(mapping, _, _)?:
            click(button, mapping: mapping)
            return true
        }
    }

    /// Drops all in-flight state (e.g. when the app is disabled).
    public func reset() {
        holdTimers.values.forEach { $0.cancel() }
        pendingClicks.values.forEach { $0.timer.cancel() }
        holdTimers.removeAll()
        pendingClicks.removeAll()
        if isDragScrolling { onDragScrollEnded() }
        if states.values.contains(where: { if case .swiping = $0 { return true } else { return false } }) {
            onSwipeEnded()
        }
        states.removeAll()
    }

    // MARK: Private

    private func click(_ button: Int, mapping: ButtonMapping) {
        guard !mapping.doubleClick.isUnset else {
            onAction(mapping.click, button)
            return
        }
        if let pending = pendingClicks.removeValue(forKey: button) {
            pending.timer.cancel()
            onAction(mapping.doubleClick, button)
            return
        }
        let timer = scheduler.schedule(after: timing.doubleClickInterval) { [weak self] in
            guard let self, let pending = self.pendingClicks.removeValue(forKey: button) else { return }
            self.onAction(pending.mapping.click, button)
        }
        pendingClicks[button] = (mapping, timer)
    }

    private func holdFired(_ button: Int) {
        holdTimers[button] = nil
        guard case let .pressed(mapping, _, _)? = states[button] else { return }
        states[button] = .consumed
        // A hold cancels a waiting first click (the gesture is "click + hold", not two clicks).
        if let pending = pendingClicks.removeValue(forKey: button) {
            pending.timer.cancel()
            onAction(pending.mapping.click, button)
        }
        onAction(mapping.hold, button)
    }

    private func cancelHold(_ button: Int) {
        holdTimers.removeValue(forKey: button)?.cancel()
    }
}
