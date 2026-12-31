import Foundation

/// Linux key codes (KEY_*) from ui/src/lib/keymap.ts in ZeroDesk 0.4.2.
public enum ZeroKey {
    public static let esc = 1
    public static let backspace = 14
    public static let tab = 15
    public static let enter = 28
    public static let shift = 42
    public static let space = 57
    public static let up = 103
    public static let left = 105
    public static let right = 106
    public static let down = 108

    /// The Zero keyboard has no such key. Linux ignores its release, but ZeroDesk
    /// captures a frame after each message instead of waiting 33 to 100 ms.
    static let pulse = 766

    static let plain: [Character: Int] = {
        var map: [Character: Int] = [
            " ": space, "\n": enter, "\r": enter, "\t": tab,
            "-": 12, "=": 13, "[": 26, "]": 27, ";": 39, "'": 40,
            "`": 41, "\\": 43, ",": 51, ".": 52, "/": 53,
        ]
        for (row, first) in [("1234567890", 2), ("qwertyuiop", 16), ("asdfghjkl", 30), ("zxcvbnm", 44)] {
            for (i, ch) in row.enumerated() { map[ch] = first + i }
        }
        return map
    }()

    static let shifted: [Character: Int] = {
        var map: [Character: Int] = [
            "_": 12, "+": 13, "{": 26, "}": 27, ":": 39, "\"": 40,
            "~": 41, "|": 43, "<": 51, ">": 52, "?": 53,
        ]
        for (i, ch) in "!@#$%^&*()".enumerated() { map[ch] = 2 + i }
        for (ch, code) in plain where ch.isLetter {
            map[Character(ch.uppercased())] = code
        }
        return map
    }()

    /// Keystroke for a character, or nil if the Zero keyboard lacks it (e.g. č, €).
    public static func stroke(for ch: Character) -> (code: Int, shift: Bool)? {
        if let code = plain[ch] { return (code, false) }
        if let code = shifted[ch] { return (code, true) }
        return nil
    }
}

public enum KeyAction: Int {
    case up = 0, down = 1, hold = 2
}

/// Prevents keys from getting stuck on the Zero.
public struct KeyLedger {
    private var pressed: Set<Int> = []
    /// Keys whose release the server has not yet acknowledged.
    /// Resend these releases after a disconnect.
    private var touched: Set<Int> = []
    private var presses = 0

    public init() {}

    public static func message(_ code: Int, _ action: KeyAction) -> String {
        "{\"t\":\"key\",\"c\":\(code),\"v\":\(action.rawValue)}"
    }

    public mutating func press(_ code: Int) {
        pressed.insert(code)
        touched.insert(code)
        presses += 1
    }

    public func isPressed(_ code: Int) -> Bool { pressed.contains(code) }

    /// True if the key was pressed and needs a release message.
    public mutating func release(_ code: Int) -> Bool { pressed.remove(code) != nil }

    /// Keys to release immediately when leaving the screen or entering the background.
    public mutating func releaseAll() -> [Int] {
        defer { pressed.removeAll() }
        return pressed.sorted()
    }

    /// Release these keys again after reconnecting. Remember them until
    /// `confirm` acknowledges delivery.
    public mutating func releaseAfterReconnect() -> (codes: [Int], mark: Int) {
        pressed.removeAll()
        return (touched.sorted(), presses)
    }

    /// If another key was pressed while waiting for the acknowledgment, keep the
    /// whole set. Sending an extra release for a key that is already up is harmless.
    public mutating func confirm(_ mark: Int) {
        if mark == presses { touched.removeAll() }
    }
}

/// Retry after 1, 2, 4, 8, then 10 seconds for all subsequent attempts.
public struct Backoff {
    private var attempt = 0
    public init() {}
    public mutating func next() -> Int {
        defer { attempt += 1 }
        return attempt >= 4 ? 10 : 1 << attempt
    }
    public mutating func reset() { attempt = 0 }
}
