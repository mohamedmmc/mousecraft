import Carbon.HIToolbox
import Foundation

/// Maps characters ↔ virtual key codes for the *current* keyboard layout (AZERTY, QWERTY, …).
/// `refresh()` must run on the main thread (Text Input Sources API); lookups work from any thread.
enum KeyboardLayout {
    static let unsetKeyCode: UInt16 = 0xFFFF

    private static let lock = NSLock()
    private static var charToCode: [String: UInt16] = [:]
    private static var codeToChar: [UInt16: String] = [:]

    static func refresh() {
        var c2k: [String: UInt16] = [:]
        var k2c: [UInt16: String] = [:]
        if let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
           let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) {
            let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
            data.withUnsafeBytes { buffer in
                guard let base = buffer.baseAddress else { return }
                let layout = base.assumingMemoryBound(to: UCKeyboardLayout.self)
                for code in UInt16(0)..<128 {
                    var deadKeys: UInt32 = 0
                    var length = 0
                    var chars = [UniChar](repeating: 0, count: 4)
                    let status = UCKeyTranslate(layout, code, UInt16(kUCKeyActionDown), 0,
                                                UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask),
                                                &deadKeys, chars.count, &length, &chars)
                    guard status == noErr, length > 0 else { continue }
                    let string = String(utf16CodeUnits: chars, count: length)
                    if c2k[string] == nil { c2k[string] = code }
                    k2c[code] = string
                }
            }
        }
        lock.lock()
        charToCode = c2k
        codeToChar = k2c
        lock.unlock()
    }

    static func keyCode(for character: String) -> UInt16? {
        lock.lock(); defer { lock.unlock() }
        return charToCode[character]
    }

    /// Readable name of a key, e.g. "K", "F5", "←".
    static func name(for keyCode: UInt16) -> String {
        if let special = specialKeys[keyCode] { return special }
        lock.lock(); defer { lock.unlock() }
        return codeToChar[keyCode]?.uppercased() ?? "#\(keyCode)"
    }

    static func describe(keyCode: UInt16, modifiers: UInt64) -> String {
        guard keyCode != unsetKeyCode else { return "Cliquer pour enregistrer" }
        var s = ""
        if modifiers & 0x0004_0000 != 0 { s += "⌃" }
        if modifiers & 0x0008_0000 != 0 { s += "⌥" }
        if modifiers & 0x0002_0000 != 0 { s += "⇧" }
        if modifiers & 0x0010_0000 != 0 { s += "⌘" }
        return s + name(for: keyCode)
    }

    private static let specialKeys: [UInt16: String] = [
        36: "↩", 48: "⇥", 49: "Espace", 51: "⌫", 53: "⎋", 117: "⌦",
        123: "←", 124: "→", 125: "↓", 126: "↑", 115: "↖", 119: "↘", 116: "⇞", 121: "⇟",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
        98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
        105: "F13", 107: "F14", 113: "F15", 106: "F16", 64: "F17", 79: "F18", 80: "F19",
    ]
}
