import AppKit
import MouseCraftCore

/// Owns the event tap and everything that reacts to mouse input.
///
/// All input handling runs on one dedicated thread with its own run loop (`MouseCraft.input`),
/// so a busy main thread (settings UI) can never make the system disable the tap.
final class InputEngine {
    static let shared = InputEngine()

    /// Called on the main thread with the `CGMouseButton` number of every extra button pressed.
    var onButtonDetected: ((Int) -> Void)?

    // MARK: Cross-thread state (lock protected)

    private let lock = NSLock()
    private var _config = AppConfig()
    private var _frontmostBundleID: String?

    private var config: AppConfig {
        lock.lock(); defer { lock.unlock() }
        return _config
    }

    private var frontmostBundleID: String? {
        lock.lock(); defer { lock.unlock() }
        return _frontmostBundleID
    }

    func update(config: AppConfig) {
        lock.lock()
        _config = config
        lock.unlock()
        onInputThread { [weak self] in
            guard let self, !config.enabled else { return }
            self.recognizer.reset()
            self.scroller.stop()
        }
    }

    func setFrontmostApp(_ bundleID: String?) {
        lock.lock()
        _frontmostBundleID = bundleID
        lock.unlock()
    }

    // MARK: Input-thread state

    private var thread: Thread?
    private var runLoop: CFRunLoop?
    private var tap: CFMachPort?
    private let scheduler = RunLoopScheduler()
    private lazy var recognizer: ButtonGestureRecognizer = makeRecognizer()
    private lazy var dockSwipe = DockSwipe(scheduler: scheduler)
    private var scroller = SmoothScroller()
    private var accelerator = ScrollAccelerator()
    private var frameTimer: Timer?
    private var lastFrameTime = 0.0
    private var animationFlags: CGEventFlags = []
    private var animationDuration = 0.22
    private var lastZoomTime = 0.0
    private var dragCarry = (x: 0.0, y: 0.0)

    var isRunning: Bool { tap != nil }

    // MARK: Lifecycle

    /// Creates the event tap. Returns false while the Accessibility permission is missing.
    @discardableResult
    func start() -> Bool {
        startThreadIfNeeded()
        if tap != nil { return true }
        var ok = false
        let done = DispatchSemaphore(value: 0)
        onInputThread { [weak self] in
            ok = self?.createTap() ?? false
            done.signal()
        }
        done.wait()
        return ok
    }

    private func startThreadIfNeeded() {
        guard thread == nil else { return }
        let ready = DispatchSemaphore(value: 0)
        let t = Thread { [weak self] in
            self?.runLoop = CFRunLoopGetCurrent()
            // Keeps the run loop alive before the tap exists.
            let keepAlive = Timer(timeInterval: 1e9, repeats: true) { _ in }
            RunLoop.current.add(keepAlive, forMode: .default)
            ready.signal()
            while true { CFRunLoopRun() }
        }
        t.name = "MouseCraft.input"
        t.qualityOfService = .userInteractive
        t.start()
        thread = t
        ready.wait()
    }

    private func onInputThread(_ block: @escaping () -> Void) {
        guard let runLoop else { return }
        CFRunLoopPerformBlock(runLoop, CFRunLoopMode.commonModes.rawValue, block)
        CFRunLoopWakeUp(runLoop)
    }

    private func createTap() -> Bool {
        let types: [CGEventType] = [.scrollWheel, .otherMouseDown, .otherMouseUp, .otherMouseDragged]
        let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        guard let tap = CGEvent.tapCreate(tap: .cghidEventTap,
                                          place: .headInsertEventTap,
                                          options: .defaultTap,
                                          eventsOfInterest: mask,
                                          callback: inputEngineTapCallback,
                                          userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
            return false
        }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        return true
    }

    private func makeRecognizer() -> ButtonGestureRecognizer {
        let r = ButtonGestureRecognizer(scheduler: scheduler)
        r.onAction = { action, button in SystemActions.shared.perform(action, button: button) }
        r.onDragScroll = { [unowned self] dx, dy in self.dragScroll(dx: dx, dy: dy) }
        r.onDragScrollEnded = { [unowned self] in self.dragCarry = (0, 0) }
        r.onSwipeBegan = { [unowned self] axis, follows in
            let g = self.config.gestures
            self.dockSwipe.begin(axis: axis, followsMouse: follows,
                                 speed: axis == .horizontal ? g.spacesSpeed : g.missionControlSpeed)
        }
        r.onSwipeMoved = { [unowned self] delta in self.dockSwipe.move(delta) }
        r.onSwipeEnded = { [unowned self] in self.dockSwipe.end() }
        return r
    }

    // MARK: Event dispatch (input thread)

    fileprivate func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)

        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return pass
        }
        if event.getIntegerValueField(.eventSourceUserData) == EventMarker.value { return pass }

        let cfg = config
        let bundleID = frontmostBundleID
        let active = cfg.enabled && !(bundleID.map(cfg.excludedApps.contains) ?? false)
        let button = Int(event.getIntegerValueField(.mouseEventButtonNumber))

        switch type {
        case .scrollWheel:
            return active ? handleScroll(event, cfg, bundleID) : pass

        case .otherMouseDown:
            if let notify = onButtonDetected { DispatchQueue.main.async { notify(button) } }
            guard active else { return pass }
            return recognizer.buttonDown(button, mapping: cfg.mapping(for: button)) ? nil : pass

        case .otherMouseDragged:
            // Always routed: the recognizer only swallows presses it started itself.
            let dx = event.getDoubleValueField(.mouseEventDeltaX)
            let dy = event.getDoubleValueField(.mouseEventDeltaY)
            return recognizer.buttonDragged(button, dx: dx, dy: dy) ? nil : pass

        case .otherMouseUp:
            return recognizer.buttonUp(button) ? nil : pass

        default:
            return pass
        }
    }

    // MARK: Scrolling

    private func handleScroll(_ event: CGEvent, _ cfg: AppConfig, _ bundleID: String?) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        let s = cfg.scroll

        // Trackpad, Magic Mouse and "smooth" mice already send pixel-precise events.
        if event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0 {
            let hasPhase = event.getIntegerValueField(.scrollWheelEventScrollPhase) != 0
                || event.getIntegerValueField(.scrollWheelEventMomentumPhase) != 0
            if hasPhase {
                if s.reverseTrackpad { Self.rewrite(event, swap: false, flipVertical: true, flipHorizontal: true, scale: 1) }
            } else if s.reverseVertical || s.reverseHorizontal {
                Self.rewrite(event, swap: false, flipVertical: s.reverseVertical, flipHorizontal: s.reverseHorizontal, scale: 1)
            }
            return pass
        }

        // Classic wheel mouse: one event per notch.
        let rawY = event.getIntegerValueField(.scrollWheelEventDeltaAxis1)
        let rawX = event.getIntegerValueField(.scrollWheelEventDeltaAxis2)
        guard rawX != 0 || rawY != 0 else { return pass }
        let flags = event.flags.rawValue
        let now = ProcessInfo.processInfo.systemUptime

        // Zoom (⌘ + wheel by default): follows the physical wheel, whatever the scroll direction settings.
        if s.zoomModifier.isPressed(in: flags), rawY != 0 {
            if now - lastZoomTime > 0.05 {
                lastZoomTime = now
                let invertedBySystem = NSEvent(cgEvent: event)?.isDirectionInvertedFromDevice ?? false
                let physicalUp = (rawY > 0) != invertedBySystem
                SystemActions.shared.zoom(in: physicalUp)
            }
            return nil
        }

        var consumed: UInt64 = 0
        let horizontal = s.horizontalModifier.isPressed(in: flags) && rawY != 0
        if horizontal { consumed |= s.horizontalModifier.flagMask }
        let precise = s.preciseModifier.isPressed(in: flags)
        if precise { consumed |= s.preciseModifier.flagMask }

        var dy = Double(horizontal ? 0 : rawY.signum())
        var dx = Double(horizontal ? rawY.signum() : rawX.signum())
        if s.reverseVertical { dy = -dy }
        if s.reverseHorizontal { dx = -dx }
        let outFlags = CGEventFlags(rawValue: flags & ~consumed)

        if precise {
            postPixelScroll(dx: Int32(dx * s.preciseStep), dy: Int32(dy * s.preciseStep), flags: outFlags)
            return nil
        }

        let smoothHere = s.smooth && !(bundleID.map(cfg.smoothDisabledApps.contains) ?? false)
        guard smoothHere else {
            Self.rewrite(event, swap: horizontal, flipVertical: s.reverseVertical,
                         flipHorizontal: s.reverseHorizontal, scale: s.speed)
            event.flags = outFlags
            return pass
        }

        let direction = dy != 0 ? Int(dy) : 2 * Int(dx)
        let multiplier = s.acceleration
            ? accelerator.multiplier(at: now, direction: direction, strength: s.accelerationStrength)
            : 1
        let distance = ScrollConfig.basePixelsPerTick * s.speed * multiplier
        scroller.add(dx: dx * distance, dy: dy * distance)
        animationFlags = outFlags
        animationDuration = s.smoothness
        startAnimationIfNeeded()
        return nil
    }

    /// Edits a scroll event in place: optional vertical→horizontal swap, direction flips, speed scale.
    private static func rewrite(_ e: CGEvent, swap: Bool, flipVertical: Bool, flipHorizontal: Bool, scale: Double) {
        let fv = flipVertical ? -1.0 : 1.0
        let fh = flipHorizontal ? -1.0 : 1.0

        func remap(_ v1: Double, _ v2: Double) -> (Double, Double) {
            let (a, b) = swap ? (0.0, v1) : (v1, v2)
            return (a * fv, b * fh)
        }

        let (l1, l2) = remap(Double(e.getIntegerValueField(.scrollWheelEventDeltaAxis1)),
                             Double(e.getIntegerValueField(.scrollWheelEventDeltaAxis2)))
        let (f1, f2) = remap(e.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1),
                             e.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2))
        let (p1, p2) = remap(Double(e.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)),
                             Double(e.getIntegerValueField(.scrollWheelEventPointDeltaAxis2)))

        e.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: Int64(l1))
        e.setIntegerValueField(.scrollWheelEventDeltaAxis2, value: Int64(l2))
        e.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: f1 * scale)
        e.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: f2 * scale)
        e.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: Int64((p1 * scale).rounded()))
        e.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: Int64((p2 * scale).rounded()))
    }

    private func startAnimationIfNeeded() {
        guard frameTimer == nil else { return }
        lastFrameTime = ProcessInfo.processInfo.systemUptime - 1.0 / 120
        animationFrame() // first frame right away: no added latency
        guard !scroller.isIdle else { return }
        let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] _ in self?.animationFrame() }
        timer.tolerance = 0
        RunLoop.current.add(timer, forMode: .common)
        frameTimer = timer
    }

    private func animationFrame() {
        let now = ProcessInfo.processInfo.systemUptime
        let dt = min(now - lastFrameTime, 0.05)
        lastFrameTime = now
        let step = scroller.step(dt: dt, duration: animationDuration)
        if step.dx != 0 || step.dy != 0 {
            postPixelScroll(dx: Int32(step.dx), dy: Int32(step.dy), flags: animationFlags)
        }
        if scroller.isIdle {
            frameTimer?.invalidate()
            frameTimer = nil
        }
    }

    private func dragScroll(dx: Double, dy: Double) {
        let s = config.scroll
        let sign = s.dragScrollGrabStyle ? 1.0 : -1.0
        let x = dx * s.dragScrollSpeed * sign + dragCarry.x
        let y = dy * s.dragScrollSpeed * sign + dragCarry.y
        let wx = x.rounded(.towardZero), wy = y.rounded(.towardZero)
        dragCarry = (x - wx, y - wy)
        if wx != 0 || wy != 0 {
            postPixelScroll(dx: Int32(wx), dy: Int32(wy), flags: CGEventSource.flagsState(.combinedSessionState))
        }
    }

    private func postPixelScroll(dx: Int32, dy: Int32, flags: CGEventFlags) {
        guard let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                              wheel1: dy, wheel2: dx, wheel3: 0) else { return }
        e.setIntegerValueField(.eventSourceUserData, value: EventMarker.value)
        e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        e.flags = flags
        e.post(tap: .cgSessionEventTap)
    }
}

private func inputEngineTapCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent,
                                    refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let refcon else { return Unmanaged.passUnretained(event) }
    let engine = Unmanaged<InputEngine>.fromOpaque(refcon).takeUnretainedValue()
    return engine.handle(type: type, event: event)
}

/// `Scheduler` backed by timers on the calling thread's run loop (the input thread).
final class RunLoopScheduler: Scheduler {
    private final class Token: Cancellable {
        let timer: Timer
        init(_ timer: Timer) { self.timer = timer }
        func cancel() { timer.invalidate() }
    }

    func schedule(after delay: Double, _ block: @escaping () -> Void) -> Cancellable {
        let timer = Timer(timeInterval: delay, repeats: false) { _ in block() }
        timer.tolerance = 0.005
        RunLoop.current.add(timer, forMode: .common)
        return Token(timer)
    }
}
