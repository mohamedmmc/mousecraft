import AppKit
import MouseCraftCore

/// Tag placed in `eventSourceUserData` of every event MouseCraft posts, so its own tap ignores them.
enum EventMarker {
    static let value: Int64 = 0x4D43_5246 // "MCRF"
}

/// Executes `MouseAction`s by posting synthetic events. Safe to call from any thread.
final class SystemActions {
    static let shared = SystemActions()

    // MARK: Entry point

    func perform(_ action: MouseAction, button: Int) {
        switch action {
        case .doNothing: break
        case .native: postClick(button: button)
        case .middleClick: postClick(button: 2)
        case .commandClick: postClick(button: 0, flags: .maskCommand)
        case .back: postNavigationSwipe(back: true)
        case .forward: postNavigationSwipe(back: false)
        case .missionControl: SymbolicHotKeys.trigger(.missionControl)
        case .appExpose: SymbolicHotKeys.trigger(.applicationWindows)
        case .showDesktop: SymbolicHotKeys.trigger(.showDesktop)
        case .launchpad: SymbolicHotKeys.trigger(.launchpad)
        case .spaceLeft: SymbolicHotKeys.trigger(.spaceLeft)
        case .spaceRight: SymbolicHotKeys.trigger(.spaceRight)
        case .lookUp: SymbolicHotKeys.trigger(.lookUp)
        case .spotlight: SymbolicHotKeys.trigger(.spotlight)
        case .smartZoom: postSmartZoom()
        case .playPause: postMediaKey(.play)
        case .nextTrack: postMediaKey(.next)
        case .previousTrack: postMediaKey(.previous)
        case .volumeUp: postMediaKey(.soundUp)
        case .volumeDown: postMediaKey(.soundDown)
        case .mute: postMediaKey(.mute)
        case let .keyboardShortcut(keyCode, modifiers):
            guard keyCode != KeyboardLayout.unsetKeyCode else { return }
            postKey(keyCode, flags: CGEventFlags(rawValue: modifiers))
        case let .openApp(path):
            DispatchQueue.main.async {
                NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path),
                                                   configuration: NSWorkspace.OpenConfiguration())
            }
        }
    }

    /// ⌘+ / ⌘− in the frontmost app, using whatever key produces "=" / "-" on the current layout
    /// (works on AZERTY, QWERTZ, …).
    func zoom(in zoomIn: Bool) {
        let code: UInt16
        if zoomIn {
            code = KeyboardLayout.keyCode(for: "=") ?? KeyboardLayout.keyCode(for: "+") ?? 0x18
        } else {
            code = KeyboardLayout.keyCode(for: "-") ?? 0x1B
        }
        postKey(code, flags: .maskCommand)
    }

    // MARK: Mouse

    private func postClick(button: Int, flags: CGEventFlags = []) {
        let location = CGEvent(source: nil)?.location ?? .zero
        let types: (CGEventType, CGEventType)
        switch button {
        case 0: types = (.leftMouseDown, .leftMouseUp)
        case 1: types = (.rightMouseDown, .rightMouseUp)
        default: types = (.otherMouseDown, .otherMouseUp)
        }
        let cgButton = CGMouseButton(rawValue: UInt32(button)) ?? .center
        for type in [types.0, types.1] {
            guard let e = CGEvent(mouseEventSource: nil, mouseType: type,
                                  mouseCursorPosition: location, mouseButton: cgButton) else { continue }
            e.setIntegerValueField(.mouseEventButtonNumber, value: Int64(button))
            e.setIntegerValueField(.mouseEventClickState, value: 1)
            e.setIntegerValueField(.eventSourceUserData, value: EventMarker.value)
            e.flags = flags
            e.post(tap: .cgSessionEventTap)
        }
    }

    // MARK: Keyboard

    func postKey(_ keyCode: UInt16, flags: CGEventFlags, upFlags: CGEventFlags? = nil) {
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: false) else { return }
        down.flags = flags
        up.flags = upFlags ?? flags
        for e in [down, up] {
            e.setIntegerValueField(.eventSourceUserData, value: EventMarker.value)
            e.post(tap: .cgSessionEventTap)
        }
    }

    private enum MediaKey: Int {
        // Values from IOKit's ev_keymap.h (NX_KEYTYPE_*).
        case soundUp = 0, soundDown = 1, mute = 7, play = 16, next = 17, previous = 18
    }

    private func postMediaKey(_ key: MediaKey) {
        for down in [true, false] {
            let state = down ? 0xA : 0xB
            let event = NSEvent.otherEvent(with: .systemDefined, location: .zero,
                                           modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(state << 8)),
                                           timestamp: 0, windowNumber: 0, context: nil,
                                           subtype: 8, data1: (key.rawValue << 16) | (state << 8), data2: -1)
            event?.cgEvent?.post(tap: .cghidEventTap)
        }
    }

    // MARK: Fake trackpad gestures
    //
    // Undocumented CGEvent fields (55 = NSEvent type, 110 = IOHIDEvent type, 115 = swipe direction,
    // 132 = phase). Long-known reverse-engineered technique (Sesamouse, SensibleSideButtons…).

    private enum GestureField {
        static let nsEventType = CGEventField(rawValue: 55)!
        static let hidEventType = CGEventField(rawValue: 110)!
        static let swipeDirection = CGEventField(rawValue: 115)!
        static let phase = CGEventField(rawValue: 132)!
    }

    private let nsEventTypeGesture: Int64 = 29
    private let hidNavigationSwipe: Int64 = 16
    private let hidZoomToggle: Int64 = 22
    private let phaseBegan: Int64 = 1
    private let phaseEnded: Int64 = 4
    private let swipeLeft: Int64 = 1 << 2
    private let swipeRight: Int64 = 1 << 3

    /// Back/forward the way a two-finger swipe does it: works in Safari, Finder, Xcode, App Store…
    private func postNavigationSwipe(back: Bool) {
        guard let e = CGEvent(source: nil) else { return }
        e.setIntegerValueField(GestureField.nsEventType, value: nsEventTypeGesture)
        e.setIntegerValueField(GestureField.hidEventType, value: hidNavigationSwipe)
        e.setIntegerValueField(GestureField.phase, value: phaseBegan)
        e.setIntegerValueField(GestureField.swipeDirection, value: back ? swipeLeft : swipeRight)
        e.post(tap: .cghidEventTap)
        e.setIntegerValueField(GestureField.swipeDirection, value: 0)
        e.setIntegerValueField(GestureField.phase, value: phaseEnded)
        e.post(tap: .cghidEventTap)
    }

    /// Two-finger double tap ("smart zoom").
    private func postSmartZoom() {
        guard let e = CGEvent(source: nil) else { return }
        e.setIntegerValueField(GestureField.nsEventType, value: nsEventTypeGesture)
        e.setIntegerValueField(GestureField.hidEventType, value: hidZoomToggle)
        e.post(tap: .cghidEventTap)
    }
}

// MARK: - Symbolic hot keys (Mission Control, Spaces, Show Desktop…)

/// Triggers macOS "symbolic hot keys" through private CoreGraphics/SkyLight functions.
///
/// To be independent from the user's shortcuts and keyboard layout, the hot key is temporarily
/// bound to a key code no real keyboard can produce (400 + id), enabled, fired, then restored.
enum SymbolicHotKeys {
    enum ID: UInt32 {
        case missionControl = 32, applicationWindows = 33, showDesktop = 36
        case spotlight = 64, lookUp = 70, spaceLeft = 79, spaceRight = 81, launchpad = 160
    }

    private typealias GetValue = @convention(c) (UInt32, UnsafeMutablePointer<UInt16>, UnsafeMutablePointer<UInt16>, UnsafeMutablePointer<UInt32>) -> Int32
    private typealias SetValue = @convention(c) (UInt32, UInt16, UInt16, UInt32) -> Int32
    private typealias IsEnabled = @convention(c) (UInt32) -> Bool
    private typealias SetEnabled = @convention(c) (UInt32, Bool) -> Int32

    private struct Functions {
        let getValue: GetValue
        let setValue: SetValue
        let isEnabled: IsEnabled
        let setEnabled: SetEnabled
    }

    private static let functions: Functions? = {
        let handle = UnsafeMutableRawPointer(bitPattern: -2) // RTLD_DEFAULT
        func load<T>(_ name: String, as: T.Type) -> T? {
            guard let symbol = dlsym(handle, name) else { return nil }
            return unsafeBitCast(symbol, to: T.self)
        }
        guard let get = load("CGSGetSymbolicHotKeyValue", as: GetValue.self),
              let set = load("CGSSetSymbolicHotKeyValue", as: SetValue.self),
              let isEnabled = load("CGSIsSymbolicHotKeyEnabled", as: IsEnabled.self),
              let setEnabled = load("CGSSetSymbolicHotKeyEnabled", as: SetEnabled.self) else {
            NSLog("MouseCraft: symbolic hot key functions unavailable")
            return nil
        }
        return Functions(getValue: get, setValue: set, isEnabled: isEnabled, setEnabled: setEnabled)
    }()

    private struct Original {
        var keyEquivalent: UInt16
        var keyCode: UInt16
        var modifiers: UInt32
        var enabled: Bool
        var restore: DispatchWorkItem?
    }

    /// Main-thread only.
    private static var originals: [UInt32: Original] = [:]

    /// Modifier value accepted by CGS as "no modifiers" (numeric pad + fn bits; 0 does not work).
    private static let neutralModifiers: UInt32 = 0x00A0_0000

    static func trigger(_ id: ID) {
        DispatchQueue.main.async { triggerOnMain(id.rawValue) }
    }

    private static func triggerOnMain(_ id: UInt32) {
        guard let f = functions else { return }

        // Remember the user's real binding, unless a previous trigger is still pending restore.
        if originals[id] == nil {
            var keyEquivalent: UInt16 = 0, keyCode: UInt16 = 0, modifiers: UInt32 = 0
            _ = f.getValue(id, &keyEquivalent, &keyCode, &modifiers)
            originals[id] = Original(keyEquivalent: keyEquivalent, keyCode: keyCode,
                                     modifiers: modifiers, enabled: f.isEnabled(id))
        }

        let tempKeyCode = UInt16(400 + id)
        _ = f.setEnabled(id, true)
        _ = f.setValue(id, 0xFFFF, tempKeyCode, neutralModifiers)

        let realFlags = CGEventSource.flagsState(.combinedSessionState)
        SystemActions.shared.postKey(tempKeyCode,
                                     flags: CGEventFlags(rawValue: UInt64(neutralModifiers)),
                                     upFlags: realFlags)

        originals[id]?.restore?.cancel()
        let restore = DispatchWorkItem {
            guard let o = originals.removeValue(forKey: id) else { return }
            _ = f.setValue(id, o.keyEquivalent, o.keyCode, o.modifiers)
            _ = f.setEnabled(id, o.enabled)
        }
        originals[id]?.restore = restore
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: restore)
    }
}
