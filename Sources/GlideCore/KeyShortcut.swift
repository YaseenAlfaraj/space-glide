import Foundation

/// A key plus modifiers that switches Spaces. Modifier bits are the
/// CGEventFlags / NSEvent.ModifierFlags values, which are the same.
package struct KeyShortcut: Codable, Equatable, Sendable {
    package static let shift: UInt64 = 0x20000
    package static let control: UInt64 = 0x40000
    package static let option: UInt64 = 0x80000
    package static let command: UInt64 = 0x100000
    /// Only these count. Arrow and function keys also carry fn and keypad
    /// bits, which would otherwise make them never match.
    package static let relevant = shift | control | option | command

    package let keyCode: Int
    package let modifiers: UInt64
    /// How the key is shown, such as "→" or "K".
    package let key: String

    package init(keyCode: Int, modifiers: UInt64, key: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers & Self.relevant
        self.key = key
    }

    package func matches(keyCode: Int, flags: UInt64) -> Bool {
        keyCode == self.keyCode && flags & Self.relevant == modifiers
    }

    /// In Apple's order: ⌃⌥⇧⌘ then the key.
    package var title: String {
        let symbols: [(UInt64, String)] = [(Self.control, "⌃"), (Self.option, "⌥"), (Self.shift, "⇧"), (Self.command, "⌘")]
        return symbols.filter { modifiers & $0.0 != 0 }.map(\.1).joined() + key
    }

    /// Names for keys whose typed character is blank or unclear.
    package static let keyNames: [Int: String] = [
        123: "←", 124: "→", 125: "↓", 126: "↑", 49: "Space", 36: "↩", 76: "⌤", 48: "⇥", 53: "⎋",
        51: "⌫", 117: "⌦", 115: "↖", 119: "↘", 116: "⇞", 121: "⇟",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8",
        101: "F9", 109: "F10", 103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15",
        106: "F16", 64: "F17", 79: "F18", 80: "F19", 90: "F20",
    ]
}
