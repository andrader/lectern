import Foundation

/// A high-level action produced by `KeyMapper`.
public enum KeyCommand: Equatable, Sendable {
    case next
    case previous
    case nextLogical
    case previousLogical
    case first
    case last
    /// Committed go-to buffer (digits), to be interpreted as a page label first, else a 1-based page number.
    case gotoPage(String)
    case swapScreens
    case toggleBlackout
    case toggleFullscreen
    case toggleTimer
    case resetTimer
    case notesLarger
    case notesSmaller
    case toggleVideo
    case quit
    case none
}

/// Hardware key codes (macOS virtual key codes) used by `KeyMapper`.
public enum KeyCode {
    public static let leftArrow: UInt16 = 123
    public static let rightArrow: UInt16 = 124
    public static let downArrow: UInt16 = 125
    public static let upArrow: UInt16 = 126
    public static let home: UInt16 = 115
    public static let end: UInt16 = 119
    public static let pageUp: UInt16 = 116
    public static let pageDown: UInt16 = 121
    public static let space: UInt16 = 49
    public static let escape: UInt16 = 53
    public static let returnKey: UInt16 = 36
    public static let keypadEnter: UInt16 = 76
    public static let backspace: UInt16 = 51
    public static let forwardDelete: UInt16 = 117
    /// "=" / "+" key on the main block.
    public static let equals: UInt16 = 24
    public static let keypadPlus: UInt16 = 69
    /// "-" key on the main block.
    public static let minus: UInt16 = 27
    public static let keypadMinus: UInt16 = 78
    /// Sentinel for synthetic keys that have no hardware key code (QA injection of letters/digits).
    public static let unknown: UInt16 = 0xFFFF
}

/// A platform-independent key event.
public struct KeyInput: Equatable, Sendable {
    public var characters: String
    public var keyCode: UInt16
    public var shift: Bool
    public var command: Bool
    public var option: Bool
    public var control: Bool

    public init(
        characters: String = "",
        keyCode: UInt16 = KeyCode.unknown,
        shift: Bool = false,
        command: Bool = false,
        option: Bool = false,
        control: Bool = false
    ) {
        self.characters = characters
        self.keyCode = keyCode
        self.shift = shift
        self.command = command
        self.option = option
        self.control = control
    }

    private static let namedKeys: [String: (code: UInt16, characters: String)] = [
        "enter": (KeyCode.returnKey, "\r"),
        "return": (KeyCode.returnKey, "\r"),
        "esc": (KeyCode.escape, "\u{1B}"),
        "escape": (KeyCode.escape, "\u{1B}"),
        "backspace": (KeyCode.backspace, "\u{7F}"),
        "delete": (KeyCode.backspace, "\u{7F}"),
        "right": (KeyCode.rightArrow, ""),
        "left": (KeyCode.leftArrow, ""),
        "up": (KeyCode.upArrow, ""),
        "down": (KeyCode.downArrow, ""),
        "space": (KeyCode.space, " "),
        "pgup": (KeyCode.pageUp, ""),
        "pgdn": (KeyCode.pageDown, ""),
        "home": (KeyCode.home, ""),
        "end": (KeyCode.end, ""),
        // Bare QA words.
        "next": (KeyCode.rightArrow, ""),
        "prev": (KeyCode.leftArrow, ""),
        "first": (KeyCode.home, ""),
        "last": (KeyCode.end, ""),
    ]

    private static let modifierPrefixes: [(prefix: String, apply: @Sendable (inout KeyInput) -> Void)] = [
        ("shift+", { $0.shift = true }),
        ("cmd+", { $0.command = true }),
        ("command+", { $0.command = true }),
        ("ctrl+", { $0.control = true }),
        ("control+", { $0.control = true }),
        ("opt+", { $0.option = true }),
        ("alt+", { $0.option = true }),
        ("option+", { $0.option = true }),
    ]

    /// Builds the `KeyInput` for a QA key name so the harness uses the same `KeyMapper` path as real keys.
    ///
    /// Accepts a single character (`b`, `+`, `-`, `7`), a name (`enter`, `esc`, `backspace`, `right`,
    /// `left`, `up`, `down`, `space`, `pgup`, `pgdn`, `home`, `end`, and the words `next prev first last`),
    /// optionally prefixed by modifiers (`shift+`, `cmd+`, `ctrl+`, `opt+`), e.g. `shift+right`, `shift++`.
    /// Returns `nil` for an unrecognised name.
    public static func fromQAKeyName(_ name: String) -> KeyInput? {
        var rest = Substring(name)
        var input = KeyInput()
        var matched = true
        while matched {
            matched = false
            for (prefix, apply) in modifierPrefixes where rest.count > prefix.count {
                if rest.lowercased().hasPrefix(prefix) {
                    apply(&input)
                    rest = rest.dropFirst(prefix.count)
                    matched = true
                    break
                }
            }
        }
        let key = String(rest)
        if key.isEmpty { return nil }

        if let named = namedKeys[key.lowercased()] {
            input.keyCode = named.code
            input.characters = named.characters
            return input
        }
        guard key.count == 1 else { return nil }

        input.characters = key
        switch key {
        case "+":
            input.keyCode = KeyCode.equals
            input.shift = true
        case "=":
            input.keyCode = KeyCode.equals
        case "-":
            input.keyCode = KeyCode.minus
        default:
            input.keyCode = KeyCode.unknown
        }
        return input
    }
}

/// Maps key events to commands. Holds the `g <digits> Enter` go-to state machine.
///
/// Go-to: `g` opens the buffer (`gotoBuffer == ""`); digits append (max 9); Backspace deletes;
/// Return/Enter commits (`.gotoPage`), or just closes when the buffer is empty; Esc cancels (does not quit);
/// navigation keys (arrows, Page Up/Down, Space, Home/End) cancel the buffer and perform their navigation;
/// any other key cancels and is swallowed (returns `.none`). Keys with Command/Control/Option return `.none`
/// and leave the buffer untouched, so menus can handle them.
public struct KeyMapper: Equatable, Sendable {
    /// Non-nil while the go-to buffer is open.
    public private(set) var gotoBuffer: String?

    public static let maxGotoDigits = 9

    public init() {
        gotoBuffer = nil
    }

    public mutating func cancelGoto() {
        gotoBuffer = nil
    }

    public mutating func handle(_ input: KeyInput) -> KeyCommand {
        if input.command || input.control || input.option {
            return .none
        }
        if gotoBuffer != nil {
            return handleGoto(input)
        }

        if let command = Self.navigation(for: input) {
            return command
        }

        // Only the keypad has fixed key codes; "+", "=" and "-" on the main block move between keyboard
        // layouts, so those are matched by the characters the layout produces.
        switch input.keyCode {
        case KeyCode.escape:
            return .quit
        case KeyCode.keypadPlus:
            return .notesLarger
        case KeyCode.keypadMinus:
            return .notesSmaller
        default:
            break
        }

        switch input.characters.lowercased() {
        case "g":
            gotoBuffer = ""
            return .none
        case "s": return .swapScreens
        case "b", ".": return .toggleBlackout  // "." is the black-screen key of most clickers
        case "f": return .toggleFullscreen
        case "p": return .toggleTimer
        case "v": return .toggleVideo
        case "q": return .quit
        case "+", "=": return .notesLarger
        case "-": return .notesSmaller
        default: return .none
        }
    }

    private static func navigation(for input: KeyInput) -> KeyCommand? {
        switch input.keyCode {
        case KeyCode.rightArrow, KeyCode.downArrow:
            return input.shift ? .nextLogical : .next
        case KeyCode.leftArrow, KeyCode.upArrow:
            return input.shift ? .previousLogical : .previous
        case KeyCode.space, KeyCode.pageDown:
            return .next
        case KeyCode.pageUp:
            return .previous
        case KeyCode.home:
            return .first
        case KeyCode.end:
            return .last
        default:
            return nil
        }
    }

    private mutating func handleGoto(_ input: KeyInput) -> KeyCommand {
        let buffer = gotoBuffer ?? ""
        switch input.keyCode {
        case KeyCode.returnKey, KeyCode.keypadEnter:
            gotoBuffer = nil
            return buffer.isEmpty ? .none : .gotoPage(buffer)
        case KeyCode.escape:
            gotoBuffer = nil
            return .none
        case KeyCode.backspace, KeyCode.forwardDelete:
            gotoBuffer = String(buffer.dropLast())
            return .none
        default:
            break
        }
        // Navigation keys close the buffer and still navigate (a clicker must never be swallowed).
        if let command = Self.navigation(for: input) {
            gotoBuffer = nil
            return command
        }
        if input.characters.count == 1,
           let scalar = input.characters.unicodeScalars.first,
           scalar.value >= 0x30, scalar.value <= 0x39,
           input.keyCode != KeyCode.escape {
            if buffer.count < Self.maxGotoDigits {
                gotoBuffer = buffer + input.characters
            }
            return .none
        }
        gotoBuffer = nil
        return .none
    }
}
