import AppKit
import MouseCraftCore

/// Slides between Spaces / full-screen apps by posting fake three-finger "dock swipe" gestures,
/// so the screen follows the mouse like it follows the fingers on a trackpad.
///
/// macOS 27 ignores the old CGEvent gesture fields: the gesture must be a real IOHIDEvent attached
/// to the CGEvent (reverse-engineered technique, implemented here in Swift).
/// Use from a single thread (the input thread).
final class DockSwipe {
    /// Sign that makes the screen move with the mouse. Measured with `--test-swipe` on macOS 27.2
    /// (natural scrolling off): with +1, dragging left went to the Space on the left,
    /// i.e. the screen moved against the mouse.
    static var followSign = -1.0
    /// Sign that makes dragging *up* open Mission Control (and down App Exposé). See `--test-vswipe`.
    static var missionControlUpSign = 1.0

    private let scheduler: Scheduler
    private var tracker = DockSwipeTracker()
    private var axis: SwipeAxis = .horizontal
    private var scale = 0.001
    private var sign = 1.0
    private var resendEnd: Cancellable?
    private var total = 0.0

    init(scheduler: Scheduler) {
        self.scheduler = scheduler
    }

    /// `speed`: 1 = normal (see `GestureConfig`), lower = more mouse travel for the same motion.
    func begin(axis: SwipeAxis, followsMouse: Bool, speed: Double = 1) {
        resendEnd?.cancel()
        resendEnd = nil
        tracker.reset()
        total = 0
        self.axis = axis
        let display = Spaces.displayUnderCursor()
        let bounds = CGDisplayBounds(display)
        switch axis {
        case .horizontal:
            scale = DockSwipeTracker.scale(screenWidth: Double(bounds.width), spaceCount: Spaces.count(on: display))
            sign = followsMouse ? Self.followSign : -Self.followSign
        case .vertical:
            scale = 1.0 / (max(Double(bounds.height), 300) * GestureConfig.missionControlTravelAtSpeed1)
            sign = Self.missionControlUpSign
        }
        scale *= min(max(speed, 0.1), 3)
    }

    /// `delta`: mouse movement along the axis, in pixels (+x right, +y down).
    func move(_ delta: Double) {
        total += delta
        guard HIDGesture.isSupported else { return }
        // Conventions: horizontal delta = −dx × scale, vertical = dy × scale (then signed above).
        let d = (axis == .horizontal ? -delta : delta) * scale * sign
        if let out = tracker.move(d) { post(out) }
    }

    func end() {
        guard HIDGesture.isSupported else {
            // Fallback: instant action through the keyboard shortcut.
            guard abs(total) > 40 else { return }
            let action: MouseAction
            switch axis {
            case .horizontal: action = (total < 0) == (sign > 0) ? .spaceRight : .spaceLeft
            case .vertical: action = total < 0 ? .missionControl : .appExpose
            }
            SystemActions.shared.perform(action, button: 2)
            return
        }
        guard let out = tracker.end() else { return }
        post(out)
        // Under load macOS sometimes drops the end event and the transition stays stuck half-way.
        // Sending it again shortly after fixes it.
        resendEnd = scheduler.schedule(after: 0.2) { [weak self] in self?.post(out) }
    }

    private func post(_ out: DockSwipeTracker.Output) {
        let motion = axis == .horizontal ? 1 : 2
        if #available(macOS 27, *) {
            HIDGesture.postDockSwipe(motion: motion, progress: -out.progress, phase: out.phase, exitSpeed: out.exitSpeed)
        } else {
            LegacyGesture.postDockSwipe(motion: motion, progress: out.progress, phase: out.phase, exitSpeed: out.exitSpeed)
        }
    }
}

// MARK: - IOHIDEvent-based gestures (macOS 27+)

enum HIDGesture {
    private typealias Create = @convention(c) (CFAllocator?, UInt32, UInt64, UInt32) -> UnsafeMutableRawPointer?
    private typealias SetInt = @convention(c) (UnsafeMutableRawPointer, UInt32, Int) -> Void
    private typealias SetDouble = @convention(c) (UnsafeMutableRawPointer, UInt32, Double) -> Void
    private typealias Append = @convention(c) (UnsafeMutableRawPointer, UnsafeMutableRawPointer, UInt32) -> Void
    private typealias GetType = @convention(c) (UnsafeMutableRawPointer) -> UInt32
    private typealias CopyFromCGEvent = @convention(c) (CGEvent) -> UnsafeMutableRawPointer?

    private struct Functions {
        let create: Create
        let setInt: SetInt
        let setDouble: SetDouble
        let append: Append
        let getType: GetType
        let copyFromCGEvent: CopyFromCGEvent
    }

    private static let functions: Functions? = {
        let handle = UnsafeMutableRawPointer(bitPattern: -2) // RTLD_DEFAULT
        func load<T>(_ name: String, _: T.Type) -> T? {
            dlsym(handle, name).map { unsafeBitCast($0, to: T.self) }
        }
        guard let create = load("IOHIDEventCreate", Create.self),
              let setInt = load("IOHIDEventSetIntegerValue", SetInt.self),
              let setDouble = load("IOHIDEventSetDoubleValue", SetDouble.self),
              let append = load("IOHIDEventAppendEvent", Append.self),
              let getType = load("IOHIDEventGetType", GetType.self),
              let copy = load("CGEventCopyIOHIDEvent", CopyFromCGEvent.self) else { return nil }
        return Functions(create: create, setInt: setInt, setDouble: setDouble,
                         append: append, getType: getType, copyFromCGEvent: copy)
    }()

    // IOHIDEventTypes.h / IOHIDEventFieldDefs.h
    private static let typeVelocity: UInt32 = 9
    private static let typeDockSwipe: UInt32 = 23
    private static let dockSwipeBase = typeDockSwipe << 16
    private static let velocityBase = typeVelocity << 16
    private static let fieldDockSwipeMotion = dockSwipeBase | 1   // 1 horizontal, 2 vertical, 3 pinch
    private static let fieldDockSwipeProgress = dockSwipeBase | 2
    private static let fieldDockSwipeFlavor = dockSwipeBase | 5
    private static let flavorDockPrimary = 3
    private static let phaseShift: UInt32 = 24
    private static let cgEventTypeMagnify: UInt32 = 30

    /// Checked once: true if an IOHIDEvent can be attached to a CGEvent on this macOS version.
    static let isSupported: Bool = {
        guard #available(macOS 27, *) else { return true } // older systems use LegacyGesture
        guard let f = functions, let hid = f.create(nil, typeDockSwipe, 0, 0) else { return false }
        defer { release(hid) }
        guard let event = CGEvent(source: nil), attach(retaining: hid, to: event),
              let back = f.copyFromCGEvent(event) else { return false }
        defer { release(back) }
        return f.getType(back) == typeDockSwipe
    }()

    /// `motion`: 1 horizontal (Spaces), 2 vertical (Mission Control / App Exposé).
    static func postDockSwipe(motion: Int, progress: Double, phase: DockSwipeTracker.Phase, exitSpeed: Double) {
        guard isSupported, let f = functions,
              let hid = f.create(nil, typeDockSwipe, 0, UInt32(phase.rawValue) << phaseShift) else { return }
        defer { release(hid) }
        f.setInt(hid, fieldDockSwipeMotion, motion)
        f.setInt(hid, fieldDockSwipeFlavor, flavorDockPrimary)
        f.setDouble(hid, fieldDockSwipeProgress, progress)

        if phase == .ended || phase == .cancelled, let velocity = f.create(nil, typeVelocity, 0, 0) {
            f.setDouble(velocity, velocityBase | 0, exitSpeed)
            f.setDouble(velocity, velocityBase | 1, exitSpeed)
            f.setDouble(velocity, velocityBase | 2, 0)
            f.append(hid, velocity, 0)
            release(velocity)
        }

        guard let event = CGEvent(source: nil) else { return }
        event.type = CGEventType(rawValue: cgEventTypeMagnify) ?? .null
        guard attach(retaining: hid, to: event) else { return }
        event.post(tap: .cgSessionEventTap)
    }

    /// Stores `hid` in the CGEvent's private record (CGEvent+0x18 → record, record+0xD0 → IOHIDEventRef).
    /// Refuses unless the slot is empty, so an unexpected memory layout can't corrupt anything.
    private static func attach(retaining hid: UnsafeMutableRawPointer, to event: CGEvent) -> Bool {
        let object = Unmanaged.passUnretained(event).toOpaque()
        guard let record = object.load(fromByteOffset: 0x18, as: UnsafeMutableRawPointer?.self),
              record.load(fromByteOffset: 0xD0, as: UnsafeRawPointer?.self) == nil else {
            NSLog("MouseCraft: unexpected CGEvent layout, smooth Space swipes disabled")
            return false
        }
        _ = Unmanaged<AnyObject>.fromOpaque(hid).retain() // now owned by the CGEvent
        record.storeBytes(of: UnsafeRawPointer(hid), toByteOffset: 0xD0, as: UnsafeRawPointer.self)
        return true
    }

    private static func release(_ pointer: UnsafeMutableRawPointer) {
        Unmanaged<AnyObject>.fromOpaque(pointer).release()
    }
}

// MARK: - CGEvent-field gestures (before macOS 27)

enum LegacyGesture {
    static func postDockSwipe(motion: Int, progress: Double, phase: DockSwipeTracker.Phase, exitSpeed: Double) {
        func field(_ raw: UInt32) -> CGEventField { CGEventField(rawValue: raw)! }
        let magic = 33231.0
        let type = Double(motion)
        // Bits of the integer motion type reinterpreted as a float (1 → 1.4e-45, 2 → 2.8e-45).
        let encodedType = Double(Float(bitPattern: UInt32(motion)))

        guard let e29 = CGEvent(source: nil), let e30 = CGEvent(source: nil) else { return }
        e29.setDoubleValueField(field(55), value: 29) // NSEventTypeGesture
        e29.setDoubleValueField(field(41), value: magic)

        e30.setDoubleValueField(field(55), value: 30) // NSEventTypeMagnify
        e30.setDoubleValueField(field(110), value: 23) // dock swipe
        e30.setDoubleValueField(field(132), value: Double(phase.rawValue))
        e30.setDoubleValueField(field(134), value: Double(phase.rawValue))
        e30.setDoubleValueField(field(124), value: progress)
        e30.setIntegerValueField(field(135), value: Int64(Float32(progress).bitPattern))
        e30.setDoubleValueField(field(41), value: magic)
        e30.setDoubleValueField(field(119), value: encodedType)
        e30.setDoubleValueField(field(139), value: encodedType)
        e30.setDoubleValueField(field(123), value: type)
        e30.setDoubleValueField(field(165), value: type)
        e30.setIntegerValueField(field(136), value: 1) // inverted from device
        if phase == .ended || phase == .cancelled {
            e30.setDoubleValueField(field(129), value: exitSpeed)
            e30.setDoubleValueField(field(130), value: exitSpeed)
        }
        e30.post(tap: .cgSessionEventTap)
        e29.post(tap: .cgSessionEventTap)
    }
}

// MARK: - Spaces

enum Spaces {
    private typealias MainConnection = @convention(c) () -> Int32
    private typealias CopyManagedDisplaySpaces = @convention(c) (Int32) -> Unmanaged<CFArray>?

    private static let handle = UnsafeMutableRawPointer(bitPattern: -2)
    private static let mainConnection = dlsym(handle, "CGSMainConnectionID").map { unsafeBitCast($0, to: MainConnection.self) }
    private static let copyManaged = dlsym(handle, "CGSCopyManagedDisplaySpaces").map { unsafeBitCast($0, to: CopyManagedDisplaySpaces.self) }

    static func displayUnderCursor() -> CGDirectDisplayID {
        let point = CGEvent(source: nil)?.location ?? .zero
        var display: CGDirectDisplayID = 0
        var count: UInt32 = 0
        if CGGetDisplaysWithPoint(point, 1, &display, &count) == .success, count > 0 { return display }
        return CGMainDisplayID()
    }

    /// The Spaces list (ordered left → right) of the given display.
    private static func info(for display: CGDirectDisplayID) -> [String: Any]? {
        guard let connection = mainConnection?(),
              let all = copyManaged?(connection)?.takeRetainedValue() as? [[String: Any]], !all.isEmpty else { return nil }
        if all.count == 1 { return all[0] } // "Displays have separate Spaces" is off
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(display)?.takeRetainedValue(),
              let uuidString = CFUUIDCreateString(nil, uuid) as String? else { return all[0] }
        return all.first { ($0["Display Identifier"] as? String)?.caseInsensitiveCompare(uuidString) == .orderedSame }
            ?? all[0]
    }

    static func count(on display: CGDirectDisplayID) -> Int {
        (info(for: display)?["Spaces"] as? [Any])?.count ?? 2
    }

    /// Position of the current Space on that display (0 = leftmost), for diagnostics.
    static func currentIndex(on display: CGDirectDisplayID) -> Int? {
        guard let info = info(for: display),
              let spaces = info["Spaces"] as? [[String: Any]],
              let current = info["Current Space"] as? [String: Any],
              let id = current["ManagedSpaceID"] as? Int else { return nil }
        return spaces.firstIndex { ($0["ManagedSpaceID"] as? Int) == id }
    }
}
