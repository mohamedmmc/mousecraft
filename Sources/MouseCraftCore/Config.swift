import Foundation

// MARK: - Tolerant decoding helper

extension KeyedDecodingContainer {
    /// Decodes a value if present and valid, otherwise returns `fallback`.
    /// Lets old/partial config files keep working when new settings are added.
    func value<T: Decodable>(_ key: Key, _ fallback: T) -> T {
        (try? decodeIfPresent(T.self, forKey: key)) ?? fallback
    }
}

// MARK: - Modifier keys

public enum ModifierKey: String, Codable, CaseIterable, Identifiable, Sendable {
    case none, shift, control, option, command

    public var id: String { rawValue }

    /// Matching `CGEventFlags` bit.
    public var flagMask: UInt64 {
        switch self {
        case .none: return 0
        case .shift: return 0x0002_0000
        case .control: return 0x0004_0000
        case .option: return 0x0008_0000
        case .command: return 0x0010_0000
        }
    }

    public func isPressed(in flags: UInt64) -> Bool {
        self != .none && (flags & flagMask) != 0
    }

    public var label: String {
        switch self {
        case .none: return "Aucune"
        case .shift: return "⇧ Maj"
        case .control: return "⌃ Contrôle"
        case .option: return "⌥ Option"
        case .command: return "⌘ Commande"
        }
    }
}

// MARK: - Actions

public enum MouseAction: Hashable, Sendable {
    /// Swallow the input, do nothing.
    case doNothing
    /// Keep the button's normal behaviour (re-emits the original click).
    case native
    case back, forward
    case missionControl, appExpose, showDesktop, launchpad
    case spaceLeft, spaceRight
    case lookUp, spotlight, smartZoom
    case middleClick, commandClick
    case playPause, nextTrack, previousTrack, volumeUp, volumeDown, mute
    case keyboardShortcut(keyCode: UInt16, modifiers: UInt64)
    case openApp(path: String)

    /// For secondary triggers (double click, hold, drag), both of these mean "not configured".
    public var isUnset: Bool { self == .doNothing || self == .native }
}

extension MouseAction: Codable {
    private enum CodingKeys: String, CodingKey { case type, keyCode, modifiers, path }

    public var typeName: String {
        switch self {
        case .doNothing: return "doNothing"
        case .native: return "native"
        case .back: return "back"
        case .forward: return "forward"
        case .missionControl: return "missionControl"
        case .appExpose: return "appExpose"
        case .showDesktop: return "showDesktop"
        case .launchpad: return "launchpad"
        case .spaceLeft: return "spaceLeft"
        case .spaceRight: return "spaceRight"
        case .lookUp: return "lookUp"
        case .spotlight: return "spotlight"
        case .smartZoom: return "smartZoom"
        case .middleClick: return "middleClick"
        case .commandClick: return "commandClick"
        case .playPause: return "playPause"
        case .nextTrack: return "nextTrack"
        case .previousTrack: return "previousTrack"
        case .volumeUp: return "volumeUp"
        case .volumeDown: return "volumeDown"
        case .mute: return "mute"
        case .keyboardShortcut: return "keyboardShortcut"
        case .openApp: return "openApp"
        }
    }

    /// All actions that carry no parameters, in display order.
    public static let simpleActions: [MouseAction] = [
        .doNothing, .native, .back, .forward,
        .missionControl, .appExpose, .showDesktop, .launchpad, .spaceLeft, .spaceRight,
        .lookUp, .spotlight, .smartZoom, .middleClick, .commandClick,
        .playPause, .nextTrack, .previousTrack, .volumeUp, .volumeDown, .mute,
    ]

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let type = try c.decode(String.self, forKey: .type)
        switch type {
        case "keyboardShortcut":
            self = .keyboardShortcut(keyCode: try c.decode(UInt16.self, forKey: .keyCode),
                                     modifiers: try c.decode(UInt64.self, forKey: .modifiers))
        case "openApp":
            self = .openApp(path: try c.decode(String.self, forKey: .path))
        default:
            guard let action = Self.simpleActions.first(where: { $0.typeName == type }) else {
                throw DecodingError.dataCorruptedError(forKey: .type, in: c, debugDescription: "Action inconnue: \(type)")
            }
            self = action
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(typeName, forKey: .type)
        switch self {
        case let .keyboardShortcut(keyCode, modifiers):
            try c.encode(keyCode, forKey: .keyCode)
            try c.encode(modifiers, forKey: .modifiers)
        case let .openApp(path):
            try c.encode(path, forKey: .path)
        default:
            break
        }
    }
}

// MARK: - Buttons

public enum DragMode: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Dragging is not handled.
    case none
    /// Hold + drag in a direction triggers an action (Mission Control, Spaces…).
    case gestures
    /// Hold + drag scrolls the content (like a hand tool / autoscroll).
    case scroll

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .none: return "Désactivé"
        case .gestures: return "Gestes directionnels"
        case .scroll: return "Défiler en glissant"
        }
    }
}

public struct ButtonMapping: Codable, Hashable, Identifiable, Sendable {
    /// `CGMouseButton` number: 2 = middle, 3 = back side button, 4 = forward side button, …
    public var button: Int
    public var click: MouseAction
    public var doubleClick: MouseAction
    public var hold: MouseAction
    public var dragMode: DragMode
    public var dragUp: MouseAction
    public var dragDown: MouseAction
    public var dragLeft: MouseAction
    public var dragRight: MouseAction
    /// In gesture mode, horizontal drags slide between Spaces / full-screen apps continuously,
    /// following the mouse like a three-finger trackpad swipe (instead of dragLeft/dragRight).
    public var smoothSpaces: Bool
    /// true: the screen moves with the mouse (drag left → the screen slides left → next Space on the right).
    /// false: the opposite.
    public var spacesFollowMouse: Bool
    /// In gesture mode, vertical drags open Mission Control (up) / App Exposé (down) progressively,
    /// following the mouse (instead of dragUp/dragDown).
    public var smoothMissionControl: Bool

    public var id: Int { button }

    public init(button: Int,
                click: MouseAction = .native,
                doubleClick: MouseAction = .doNothing,
                hold: MouseAction = .doNothing,
                dragMode: DragMode = .none,
                dragUp: MouseAction = .doNothing,
                dragDown: MouseAction = .doNothing,
                dragLeft: MouseAction = .doNothing,
                dragRight: MouseAction = .doNothing,
                smoothSpaces: Bool = false,
                spacesFollowMouse: Bool = true,
                smoothMissionControl: Bool = false) {
        self.button = button
        self.click = click
        self.doubleClick = doubleClick
        self.hold = hold
        self.dragMode = dragMode
        self.dragUp = dragUp
        self.dragDown = dragDown
        self.dragLeft = dragLeft
        self.dragRight = dragRight
        self.smoothSpaces = smoothSpaces
        self.spacesFollowMouse = spacesFollowMouse
        self.smoothMissionControl = smoothMissionControl
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let button = try c.decode(Int.self, forKey: .button)
        let d = ButtonMapping(button: button)
        self.init(button: button,
                  click: c.value(.click, d.click),
                  doubleClick: c.value(.doubleClick, d.doubleClick),
                  hold: c.value(.hold, d.hold),
                  dragMode: c.value(.dragMode, d.dragMode),
                  dragUp: c.value(.dragUp, d.dragUp),
                  dragDown: c.value(.dragDown, d.dragDown),
                  dragLeft: c.value(.dragLeft, d.dragLeft),
                  dragRight: c.value(.dragRight, d.dragRight),
                  smoothSpaces: c.value(.smoothSpaces, d.smoothSpaces),
                  spacesFollowMouse: c.value(.spacesFollowMouse, d.spacesFollowMouse),
                  smoothMissionControl: c.value(.smoothMissionControl, d.smoothMissionControl))
    }

    /// True when the button behaves exactly like without MouseCraft: no need to intercept it.
    public var isPassthrough: Bool {
        click == .native && doubleClick.isUnset && hold.isUnset && dragMode == .none
    }

    /// True when only the click is remapped: the action can fire on press, with zero latency.
    public var isClickOnly: Bool {
        doubleClick.isUnset && hold.isUnset && dragMode == .none
    }

    /// Human-facing button number (macOS counts from 0, users count from 1).
    public var displayName: String { Self.displayName(for: button) }

    public static func displayName(for button: Int) -> String {
        switch button {
        case 2: return "Bouton du milieu (molette)"
        case 3: return "Bouton 4 (latéral arrière)"
        case 4: return "Bouton 5 (latéral avant)"
        default: return "Bouton \(button + 1)"
        }
    }
}

// MARK: - Scroll

public struct ScrollConfig: Codable, Equatable, Sendable {
    /// Reverse the vertical direction of the mouse wheel (trackpad untouched).
    public var reverseVertical = false
    /// Reverse horizontal wheel / tilt and Shift-scroll.
    public var reverseHorizontal = false
    /// Also reverse trackpad and Magic Mouse scrolling (independent from the system setting).
    public var reverseTrackpad = false

    public var smooth = true
    /// Distance multiplier (1 = 60 px per wheel notch).
    public var speed = 1.0
    /// Animation length in seconds for one notch.
    public var smoothness = 0.22
    public var acceleration = true
    public var accelerationStrength = 1.0

    public var horizontalModifier: ModifierKey = .shift
    public var preciseModifier: ModifierKey = .option
    public var zoomModifier: ModifierKey = .command
    /// Pixels per notch while the precise modifier is held.
    public var preciseStep = 6.0

    /// Pixels scrolled per pixel of mouse movement in "drag to scroll" mode.
    public var dragScrollSpeed = 2.0
    /// true: content follows the hand (like grabbing a page). false: like the wheel.
    public var dragScrollGrabStyle = true

    public static let basePixelsPerTick = 60.0

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ScrollConfig()
        reverseVertical = c.value(.reverseVertical, d.reverseVertical)
        reverseHorizontal = c.value(.reverseHorizontal, d.reverseHorizontal)
        reverseTrackpad = c.value(.reverseTrackpad, d.reverseTrackpad)
        smooth = c.value(.smooth, d.smooth)
        speed = c.value(.speed, d.speed)
        smoothness = c.value(.smoothness, d.smoothness)
        acceleration = c.value(.acceleration, d.acceleration)
        accelerationStrength = c.value(.accelerationStrength, d.accelerationStrength)
        horizontalModifier = c.value(.horizontalModifier, d.horizontalModifier)
        preciseModifier = c.value(.preciseModifier, d.preciseModifier)
        zoomModifier = c.value(.zoomModifier, d.zoomModifier)
        preciseStep = c.value(.preciseStep, d.preciseStep)
        dragScrollSpeed = c.value(.dragScrollSpeed, d.dragScrollSpeed)
        dragScrollGrabStyle = c.value(.dragScrollGrabStyle, d.dragScrollGrabStyle)
    }
}

// MARK: - Smooth gestures

public struct GestureConfig: Codable, Equatable, Sendable {
    /// Speed of the Space / full-screen app slide. 1 = the screen follows the pointer exactly.
    public var spacesSpeed = 1.0
    /// Speed of Mission Control / App Exposé. 1 = fully open after 45 % of the screen height,
    /// 0.6 (default) = after 75 %.
    public var missionControlSpeed = 0.6

    /// Fraction of the screen height that fully opens Mission Control at speed 1.
    public static let missionControlTravelAtSpeed1 = 0.45

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = GestureConfig()
        spacesSpeed = c.value(.spacesSpeed, d.spacesSpeed)
        missionControlSpeed = c.value(.missionControlSpeed, d.missionControlSpeed)
    }
}

// MARK: - Whole config

public struct AppConfig: Codable, Equatable, Sendable {
    public static let currentVersion = 3

    public var version = AppConfig.currentVersion
    public var enabled = true
    public var scroll = ScrollConfig()
    public var buttons: [ButtonMapping] = AppConfig.defaultButtons
    public var gestures = GestureConfig()
    /// Bundle identifiers where MouseCraft steps aside completely.
    public var excludedApps: [String] = []
    /// Bundle identifiers where smooth scrolling is off (direction & buttons still apply).
    public var smoothDisabledApps: [String] = []

    public static let defaultButtons: [ButtonMapping] = [
        ButtonMapping(button: 2, click: .native, dragMode: .gestures,
                      dragUp: .missionControl, dragDown: .appExpose,
                      dragLeft: .spaceRight, dragRight: .spaceLeft,
                      smoothSpaces: true, spacesFollowMouse: true, smoothMissionControl: true),
        ButtonMapping(button: 3, click: .back),
        ButtonMapping(button: 4, click: .forward),
    ]

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppConfig()
        enabled = c.value(.enabled, d.enabled)
        scroll = c.value(.scroll, d.scroll)
        buttons = c.value(.buttons, d.buttons)
        gestures = c.value(.gestures, d.gestures)
        excludedApps = c.value(.excludedApps, d.excludedApps)
        smoothDisabledApps = c.value(.smoothDisabledApps, d.smoothDisabledApps)
        version = c.value(.version, 1)
        migrate()
    }

    /// Upgrades settings written by older versions.
    mutating func migrate() {
        if version < 2 {
            // v1 switched Spaces with instant shortcuts, in the "drag left → Space on the left" direction.
            // Untouched v1 defaults move to the smooth, screen-follows-the-mouse behaviour.
            for i in buttons.indices where buttons[i].dragMode == .gestures
                && buttons[i].dragLeft == .spaceLeft && buttons[i].dragRight == .spaceRight {
                buttons[i].smoothSpaces = true
                buttons[i].spacesFollowMouse = true
                buttons[i].dragLeft = .spaceRight
                buttons[i].dragRight = .spaceLeft
            }
        }
        if version < 3 {
            // v2 opened Mission Control / App Exposé instantly; the default pair now follows the mouse.
            for i in buttons.indices where buttons[i].dragMode == .gestures
                && buttons[i].dragUp == .missionControl && buttons[i].dragDown == .appExpose {
                buttons[i].smoothMissionControl = true
            }
        }
        version = AppConfig.currentVersion
    }

    public func mapping(for button: Int) -> ButtonMapping? {
        buttons.first { $0.button == button }
    }
}
