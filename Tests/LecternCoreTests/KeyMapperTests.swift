import Testing
import LecternCore

struct KeyMapperTests {
    private func key(_ code: UInt16, _ chars: String = "", shift: Bool = false) -> KeyInput {
        KeyInput(characters: chars, keyCode: code, shift: shift)
    }

    private func ch(_ c: String) -> KeyInput {
        KeyInput(characters: c, keyCode: KeyCode.unknown)
    }

    @Test(arguments: [
        (124 as UInt16, KeyCommand.next), (125, .next), (49, .next), (121, .next),
        (123, .previous), (126, .previous), (116, .previous),
        (115, .first), (119, .last),
    ])
    func navigationKeycodes(code: UInt16, expected: KeyCommand) {
        var m = KeyMapper()
        #expect(m.handle(key(code)) == expected)
    }

    @Test func shiftArrowsAreLogicalJumps() {
        var m = KeyMapper()
        #expect(m.handle(key(124, shift: true)) == .nextLogical)
        #expect(m.handle(key(125, shift: true)) == .nextLogical)
        #expect(m.handle(key(123, shift: true)) == .previousLogical)
        #expect(m.handle(key(126, shift: true)) == .previousLogical)
    }

    @Test func letterCommands() {
        var m = KeyMapper()
        #expect(m.handle(ch("s")) == .swapScreens)
        #expect(m.handle(ch("b")) == .toggleBlackout)
        #expect(m.handle(ch("f")) == .toggleFullscreen)
        #expect(m.handle(ch("p")) == .toggleTimer)
        #expect(m.handle(ch("v")) == .toggleVideo)
        #expect(m.handle(ch("q")) == .quit)
        #expect(m.handle(ch("Q")) == .quit)
        #expect(m.handle(ch("z")) == .none)
        #expect(m.handle(ch("")) == .none)
    }

    @Test func escapeQuitsOutsideGoto() {
        var m = KeyMapper()
        #expect(m.handle(key(KeyCode.escape, "\u{1B}")) == .quit)
    }

    @Test func plusAndMinusWithAndWithoutShift() {
        var m = KeyMapper()
        #expect(m.handle(key(24, "=")) == .notesLarger)
        #expect(m.handle(key(24, "+", shift: true)) == .notesLarger)
        #expect(m.handle(key(69, "+")) == .notesLarger)
        #expect(m.handle(key(27, "-")) == .notesSmaller)
        #expect(m.handle(key(78, "-")) == .notesSmaller)
        #expect(m.handle(ch("+")) == .notesLarger)
        #expect(m.handle(ch("-")) == .notesSmaller)
    }

    @Test func gotoPageSequence() {
        var m = KeyMapper()
        #expect(m.gotoBuffer == nil)
        #expect(m.handle(ch("g")) == .none)
        #expect(m.gotoBuffer == "")
        #expect(m.handle(ch("1")) == .none)
        #expect(m.gotoBuffer == "1")
        #expect(m.handle(ch("2")) == .none)
        #expect(m.gotoBuffer == "12")
        #expect(m.handle(key(KeyCode.returnKey, "\r")) == .gotoPage("12"))
        #expect(m.gotoBuffer == nil)
    }

    @Test func gotoCommitsWithKeypadEnter() {
        var m = KeyMapper()
        _ = m.handle(ch("g"))
        _ = m.handle(ch("7"))
        #expect(m.handle(key(KeyCode.keypadEnter)) == .gotoPage("7"))
    }

    @Test func gotoEscapeCancelsAndDoesNotQuit() {
        var m = KeyMapper()
        _ = m.handle(ch("g"))
        _ = m.handle(ch("4"))
        #expect(m.handle(key(KeyCode.escape)) == .none)
        #expect(m.gotoBuffer == nil)
        // A second Esc quits again.
        #expect(m.handle(key(KeyCode.escape)) == .quit)
    }

    @Test func gotoBackspaceDeletes() {
        var m = KeyMapper()
        _ = m.handle(ch("g"))
        _ = m.handle(ch("1"))
        _ = m.handle(ch("2"))
        #expect(m.handle(key(KeyCode.backspace)) == .none)
        #expect(m.gotoBuffer == "1")
        _ = m.handle(key(KeyCode.backspace))
        #expect(m.gotoBuffer == "")
        _ = m.handle(key(KeyCode.backspace))
        #expect(m.gotoBuffer == "")
        // Enter with an empty buffer closes it without a command.
        #expect(m.handle(key(KeyCode.returnKey)) == .none)
        #expect(m.gotoBuffer == nil)
    }

    @Test func gotoOtherKeyCancelsAndIsSwallowed() {
        var m = KeyMapper()
        _ = m.handle(ch("g"))
        _ = m.handle(ch("3"))
        #expect(m.handle(ch("x")) == .none)
        #expect(m.gotoBuffer == nil)
        // Letters that would act outside the buffer are swallowed too.
        _ = m.handle(ch("g"))
        #expect(m.handle(ch("b")) == .none)
        #expect(m.gotoBuffer == nil)
    }

    @Test(arguments: [
        (124 as UInt16, false, KeyCommand.next), (125, false, .next), (49, false, .next), (121, false, .next),
        (123, false, .previous), (126, false, .previous), (116, false, .previous),
        (124, true, .nextLogical), (123, true, .previousLogical),
        (115, false, .first), (119, false, .last),
    ])
    func gotoNavigationKeysCancelAndNavigate(code: UInt16, shift: Bool, expected: KeyCommand) {
        var m = KeyMapper()
        _ = m.handle(ch("g"))
        _ = m.handle(ch("3"))
        #expect(m.handle(key(code, shift: shift)) == expected)
        #expect(m.gotoBuffer == nil)
    }

    @Test func periodIsBlackout() {
        var m = KeyMapper()
        #expect(m.handle(ch(".")) == .toggleBlackout)
    }

    @Test func notesSizeKeysFollowTheLayoutNotTheKeyCode() {
        var m = KeyMapper()
        // A layout where key code 24 / 27 produce other characters must not change the notes size.
        #expect(m.handle(key(24, "´")) == .none)
        #expect(m.handle(key(27, "ß")) == .none)
        // And "+" / "-" on another key code (e.g. the German "+" key) work.
        #expect(m.handle(key(30, "+")) == .notesLarger)
        #expect(m.handle(key(44, "-")) == .notesSmaller)
    }

    @Test func gotoBufferIsBounded() {
        var m = KeyMapper()
        _ = m.handle(ch("g"))
        for _ in 0..<20 { _ = m.handle(ch("9")) }
        #expect(m.gotoBuffer?.count == KeyMapper.maxGotoDigits)
    }

    @Test func gotoEnterOutsideGotoDoesNothing() {
        var m = KeyMapper()
        #expect(m.handle(key(KeyCode.returnKey)) == .none)
        #expect(m.handle(ch("1")) == .none)
        #expect(m.gotoBuffer == nil)
    }

    @Test func modifiersPassThrough() {
        var m = KeyMapper()
        #expect(m.handle(KeyInput(characters: "q", keyCode: KeyCode.unknown, command: true)) == .none)
        #expect(m.handle(KeyInput(characters: "b", keyCode: KeyCode.unknown, control: true)) == .none)
        #expect(m.handle(KeyInput(characters: "s", keyCode: KeyCode.unknown, option: true)) == .none)
        #expect(m.handle(KeyInput(characters: "", keyCode: KeyCode.rightArrow, command: true)) == .none)
        #expect(m.handle(KeyInput(characters: "+", keyCode: 24, shift: true, command: true)) == .none)
    }

    @Test func modifiersDoNotDisturbOpenGotoBuffer() {
        var m = KeyMapper()
        _ = m.handle(ch("g"))
        _ = m.handle(ch("5"))
        #expect(m.handle(KeyInput(characters: "r", keyCode: KeyCode.unknown, command: true)) == .none)
        #expect(m.gotoBuffer == "5")
    }

    @Test func cancelGoto() {
        var m = KeyMapper()
        _ = m.handle(ch("g"))
        m.cancelGoto()
        #expect(m.gotoBuffer == nil)
    }

    // MARK: QA key names go through the same mapper

    @Test(arguments: [
        ("right", KeyCommand.next), ("left", .previous), ("down", .next), ("up", .previous),
        ("space", .next), ("pgdn", .next), ("pgup", .previous), ("home", .first), ("end", .last),
        ("shift+right", .nextLogical), ("shift+left", .previousLogical),
        ("shift+down", .nextLogical), ("shift+up", .previousLogical),
        ("esc", .quit), ("q", .quit), ("b", .toggleBlackout), ("v", .toggleVideo),
        ("s", .swapScreens), ("f", .toggleFullscreen), ("p", .toggleTimer),
        ("+", .notesLarger), ("shift++", .notesLarger), ("=", .notesLarger), ("-", .notesSmaller),
        ("next", .next), ("prev", .previous), ("first", .first), ("last", .last),
        ("cmd+q", .none), ("enter", .none),
    ])
    func qaKeyNames(name: String, expected: KeyCommand) throws {
        let input = try #require(KeyInput.fromQAKeyName(name))
        var m = KeyMapper()
        #expect(m.handle(input) == expected)
    }

    @Test func qaGotoSequence() throws {
        var m = KeyMapper()
        var last = KeyCommand.none
        for name in ["g", "1", "2", "enter"] {
            last = m.handle(try #require(KeyInput.fromQAKeyName(name)))
        }
        #expect(last == .gotoPage("12"))
    }

    @Test func qaBackspaceAndEscInGoto() throws {
        var m = KeyMapper()
        for name in ["g", "1", "backspace"] { _ = m.handle(try #require(KeyInput.fromQAKeyName(name))) }
        #expect(m.gotoBuffer == "")
        _ = m.handle(try #require(KeyInput.fromQAKeyName("esc")))
        #expect(m.gotoBuffer == nil)
    }

    @Test func qaKeyNameDetails() throws {
        let plus = try #require(KeyInput.fromQAKeyName("+"))
        #expect(plus.keyCode == 24 && plus.shift)
        let cmd = try #require(KeyInput.fromQAKeyName("cmd+r"))
        #expect(cmd.command && cmd.characters == "r")
        let sr = try #require(KeyInput.fromQAKeyName("SHIFT+Right"))
        #expect(sr.shift && sr.keyCode == KeyCode.rightArrow)
        #expect(KeyInput.fromQAKeyName("") == nil)
        #expect(KeyInput.fromQAKeyName("nonsense") == nil)
        #expect(KeyInput.fromQAKeyName("shift+") == nil)
    }
}
