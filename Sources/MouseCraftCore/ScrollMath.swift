import Foundation

/// Turns discrete wheel notches into a smooth, exponentially decelerating stream of whole pixels.
///
/// Each notch adds a distance to travel. Every frame, a fraction `1 - e^(-dt/τ)` of what is left
/// is emitted, so motion starts fast and eases out. Fractions of pixels are carried over so the
/// total emitted always equals the total requested.
public struct SmoothScroller: Sendable {
    public private(set) var remainingX = 0.0
    public private(set) var remainingY = 0.0
    private var carryX = 0.0
    private var carryY = 0.0

    public init() {}

    public var isIdle: Bool {
        abs(remainingX) < 0.01 && abs(remainingY) < 0.01 && abs(carryX) < 0.5 && abs(carryY) < 0.5
    }

    /// Adds distance to scroll. Reversing direction cancels what was left on that axis,
    /// so the page reacts instantly instead of first finishing the old motion.
    public mutating func add(dx: Double, dy: Double) {
        if dx != 0 {
            if remainingX * dx < 0 { remainingX = 0; carryX = 0 }
            remainingX += dx
        }
        if dy != 0 {
            if remainingY * dy < 0 { remainingY = 0; carryY = 0 }
            remainingY += dy
        }
    }

    public mutating func stop() {
        remainingX = 0; remainingY = 0; carryX = 0; carryY = 0
    }

    /// Advances the animation by `dt` seconds. `duration` is the time a notch takes to (almost) finish.
    /// Returns whole pixels to post for this frame.
    public mutating func step(dt: Double, duration: Double) -> (dx: Int, dy: Int) {
        let tau = max(duration, 0.01) / 3.0 // ~95 % of the distance is covered after `duration`
        let fraction = 1.0 - exp(-max(dt, 0) / tau)
        let x = Self.advance(remaining: &remainingX, carry: &carryX, fraction: fraction)
        let y = Self.advance(remaining: &remainingY, carry: &carryY, fraction: fraction)
        return (x, y)
    }

    private static func advance(remaining: inout Double, carry: inout Double, fraction: Double) -> Int {
        var move = remaining * fraction
        if abs(remaining) < 1.0 || abs(remaining - move) < 0.25 {
            move = remaining // finish the tail instead of creeping forever
        }
        remaining -= move
        let total = move + carry
        var whole = total.rounded(.towardZero)
        // Once the motion is over, flush a leftover half pixel or more.
        if remaining == 0, abs(total - whole) >= 0.5 {
            whole += total > 0 ? 1 : -1
        }
        carry = remaining == 0 ? 0 : total - whole
        return Int(whole)
    }
}

/// Speeds scrolling up when the wheel is spun quickly and continuously in one direction.
public struct ScrollAccelerator: Sendable {
    private var lastTick: Double?
    private var lastDirection = 0
    public private(set) var streak = 0

    /// Notches further apart than this start a new streak.
    public static let maxInterval = 0.12

    public init() {}

    public mutating func reset() {
        lastTick = nil
        lastDirection = 0
        streak = 0
    }

    /// Registers a notch at time `t` (seconds) and returns the distance multiplier for it.
    public mutating func multiplier(at t: Double, direction: Int, strength: Double) -> Double {
        defer {
            lastTick = t
            lastDirection = direction
        }
        guard let last = lastTick, direction == lastDirection, t - last < Self.maxInterval else {
            streak = 0
            return 1.0
        }
        streak += 1
        // Faster spinning (shorter interval) boosts a bit more.
        let interval = max(t - last, 0.005)
        let tempo = min(max(0.05 / interval, 0.6), 2.0)
        let boost = 0.12 * Double(max(streak - 1, 0)) * tempo
        let cap = 1.0 + 4.0 * max(strength, 0)
        return min(1.0 + strength * boost, cap)
    }
}

/// State of a simulated three-finger "dock swipe" (sliding between Spaces).
///
/// macOS animates the transition from a running `progress` value; when the gesture ends it either
/// commits to the neighbouring Space or snaps back, depending on the direction of the last movement.
public struct DockSwipeTracker: Sendable {
    /// IOHIDEventPhaseBits values.
    public enum Phase: Int, Sendable {
        case began = 1, changed = 2, ended = 4, cancelled = 8
    }

    public struct Output: Equatable, Sendable {
        public var progress: Double
        public var phase: Phase
        /// Only meaningful on ended/cancelled.
        public var exitSpeed: Double
    }

    public private(set) var originOffset = 0.0
    public private(set) var lastDelta = 0.0
    public private(set) var isActive = false

    public init() {}

    /// Progress needed to move by exactly one Space. macOS uses 1 + 1/(n−1) for n Spaces
    /// (2.0 for 2 Spaces, 1.5 for 3, 1.25 for 5…), as observed on macOS.
    public static func progressPerSpace(spaceCount: Int) -> Double {
        spaceCount <= 1 ? 2.0 : 1.0 + 1.0 / Double(spaceCount - 1)
    }

    /// Converts mouse pixels to progress so that the Space follows the pointer.
    /// 63 px is the gap macOS draws between two Spaces.
    public static func scale(screenWidth: Double, spaceCount: Int) -> Double {
        progressPerSpace(spaceCount: spaceCount) / (max(screenWidth, 100) + 63)
    }

    /// Feeds a movement (already scaled). Returns the event to post, or nil when nothing changes.
    public mutating func move(_ delta: Double) -> Output? {
        if !isActive {
            isActive = true
            originOffset = delta
            lastDelta = delta
            return Output(progress: originOffset, phase: .began, exitSpeed: 0)
        }
        guard delta != 0 else { return nil }
        originOffset += delta
        lastDelta = delta
        return Output(progress: originOffset, phase: .changed, exitSpeed: 0)
    }

    /// Ends the gesture: commits if the last movement went in the direction of the swipe,
    /// otherwise cancels (the screen snaps back). Can be called again to re-send the same end event.
    public mutating func end() -> Output? {
        guard isActive || originOffset != 0 else { return nil }
        isActive = false
        let commits = (lastDelta >= 0) == (originOffset >= 0)
        return Output(progress: originOffset, phase: commits ? .ended : .cancelled, exitSpeed: lastDelta * 100)
    }

    public mutating func reset() {
        originOffset = 0
        lastDelta = 0
        isActive = false
    }
}

public enum DragDirection: Equatable, Sendable {
    case up, down, left, right

    /// Dominant direction of a mouse movement (screen coordinates: +y is down).
    public static func of(dx: Double, dy: Double) -> DragDirection {
        if abs(dx) >= abs(dy) {
            return dx < 0 ? .left : .right
        }
        return dy < 0 ? .up : .down
    }
}
