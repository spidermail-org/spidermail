import Foundation

/// A key press, decoded from terminal input bytes.
public enum Key: Equatable, Sendable {
    case char(Character)
    case ctrl(Character)
    case up, down, left, right, home, end, pageUp, pageDown
    case enter, tab, backTab, backspace, delete, escape
}

/// Turns raw terminal input into keys. Handles UTF-8, control keys and the common escape
/// sequences (arrows, Home/End, Page Up/Down, Shift-Tab, Delete) in both CSI and SS3 forms.
public struct KeyParser {
    public init() {}

    public func parse(_ bytes: [UInt8]) -> [Key] {
        var keys: [Key] = []
        var i = 0
        while i < bytes.count {
            let b = bytes[i]
            if b == 0x1B {
                if i + 1 < bytes.count, bytes[i + 1] == UInt8(ascii: "[") || bytes[i + 1] == UInt8(ascii: "O") {
                    var j = i + 2
                    var params = ""
                    while j < bytes.count, (0x30...0x3F).contains(bytes[j]) { params.append(Character(UnicodeScalar(bytes[j]))); j += 1 }
                    if j < bytes.count {
                        let final = Character(UnicodeScalar(bytes[j]))
                        switch (final, params) {
                        case ("A", _): keys.append(.up)
                        case ("B", _): keys.append(.down)
                        case ("C", _): keys.append(.right)
                        case ("D", _): keys.append(.left)
                        case ("H", _): keys.append(.home)
                        case ("F", _): keys.append(.end)
                        case ("Z", _): keys.append(.backTab)
                        case ("~", "1"), ("~", "7"): keys.append(.home)
                        case ("~", "4"), ("~", "8"): keys.append(.end)
                        case ("~", "3"): keys.append(.delete)
                        case ("~", "5"): keys.append(.pageUp)
                        case ("~", "6"): keys.append(.pageDown)
                        default: break  // unknown sequence: ignored, never typed as text
                        }
                        i = j + 1
                        continue
                    }
                }
                keys.append(.escape)
                i += 1
                continue
            }
            switch b {
            case 0x0D, 0x0A: keys.append(.enter); i += 1; continue
            case 0x09: keys.append(.tab); i += 1; continue
            case 0x7F, 0x08: keys.append(.backspace); i += 1; continue
            case 0x01...0x1A: keys.append(.ctrl(Character(UnicodeScalar(b + 0x60)))); i += 1; continue
            default: break
            }
            // UTF-8 sequence.
            let length = b < 0x80 ? 1 : b < 0xE0 ? 2 : b < 0xF0 ? 3 : 4
            let end = min(i + length, bytes.count)
            if let s = String(bytes: bytes[i..<end], encoding: .utf8), let c = s.first { keys.append(.char(c)) }
            i = end
        }
        return keys
    }
}
