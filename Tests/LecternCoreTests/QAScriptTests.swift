import Testing
import LecternCore

struct QAScriptTests {
    @Test func planExample() throws {
        let steps = try QAScript.parse("next,next,b,v,shot:s1")
        #expect(steps == [.key("next"), .key("next"), .key("b"), .key("v"), .shot("s1")])
    }

    @Test func bareWordsAreKeys() throws {
        #expect(try QAScript.parse("next,prev,first,last") == [.key("next"), .key("prev"), .key("first"), .key("last")])
    }

    @Test func keyStepsIncludingNamesAndModifiers() throws {
        let steps = try QAScript.parse("key:g,key:1,key:2,key:enter,key:shift+right,key:+,key:-,key:esc,key:backspace,key:pgup")
        #expect(steps == [
            .key("g"), .key("1"), .key("2"), .key("enter"), .key("shift+right"),
            .key("+"), .key("-"), .key("esc"), .key("backspace"), .key("pgup"),
        ])
    }

    @Test func pageWaitShotState() throws {
        let steps = try QAScript.parse("page:5,wait:250,shot,shot:x,state,state:y")
        #expect(steps == [.page(5), .wait(250), .shot(nil), .shot("x"), .state(nil), .state("y")])
    }

    @Test func focusClickLogicalQuit() throws {
        let steps = try QAScript.parse("focus:audience,focus:presenter,click:video,nextLogical,prevLogical,quit")
        #expect(steps == [.focus(.audience), .focus(.presenter), .clickVideo, .nextLogical, .prevLogical, .quit])
    }

    @Test func resizeStep() throws {
        #expect(try QAScript.parse("resize:presenter:900x560,resize:audience:1920X1080")
            == [.resize(.presenter, width: 900, height: 560), .resize(.audience, width: 1920, height: 1080)])
        #expect(throws: QAScriptError.missingArgument("resize")) { try QAScript.parse("resize") }
        #expect(throws: QAScriptError.badArgument(step: "resize", value: "presenter")) { try QAScript.parse("resize:presenter") }
        #expect(throws: QAScriptError.badArgument(step: "resize", value: "x:10x10")) { try QAScript.parse("resize:x:10x10") }
        #expect(throws: QAScriptError.badArgument(step: "resize", value: "presenter:0x10")) { try QAScript.parse("resize:presenter:0x10") }
        #expect(throws: QAScriptError.badArgument(step: "resize", value: "presenter:10")) { try QAScript.parse("resize:presenter:10") }
    }

    @Test func pointerSteps() throws {
        let steps = try QAScript.parse(
            "click:slide:audience,click:slide:presenter,rightclick:slide:presenter,click:notes,click:preview,click:counter,"
                + "scroll:down:slide:audience,scroll:up:slide:presenter,scroll:down:notes")
        #expect(steps == [
            .click(.slide(.audience), secondary: false), .click(.slide(.presenter), secondary: false),
            .click(.slide(.presenter), secondary: true), .click(.notes, secondary: false),
            .click(.preview, secondary: false), .click(.counter, secondary: false),
            .scroll(down: true, over: .slide(.audience)), .scroll(down: false, over: .slide(.presenter)),
            .scroll(down: true, over: .notes),
        ])
        #expect(try QAScript.parse("click:video") == [.clickVideo])
    }

    @Test func pointerStepErrors() {
        #expect(throws: QAScriptError.badArgument(step: "click", value: "slide")) { try QAScript.parse("click:slide") }
        #expect(throws: QAScriptError.badArgument(step: "click", value: "slide:both")) { try QAScript.parse("click:slide:both") }
        #expect(throws: QAScriptError.missingArgument("rightclick")) { try QAScript.parse("rightclick") }
        #expect(throws: QAScriptError.badArgument(step: "rightclick", value: "video")) { try QAScript.parse("rightclick:video") }
        #expect(throws: QAScriptError.missingArgument("scroll")) { try QAScript.parse("scroll") }
        #expect(throws: QAScriptError.badArgument(step: "scroll", value: "sideways:notes")) { try QAScript.parse("scroll:sideways:notes") }
        #expect(throws: QAScriptError.badArgument(step: "scroll", value: "down")) { try QAScript.parse("scroll:down") }
    }

    @Test func resetTimerStep() throws {
        #expect(try QAScript.parse("key:p,resettimer,quit") == [.key("p"), .resetTimer, .quit])
    }

    @Test func openStepTakesAnAbsolutePath()throws {
        #expect(try QAScript.parse("open:/tmp/b/deck.pdf,quit") == [.open("/tmp/b/deck.pdf"), .quit])
        #expect(throws: QAScriptError.missingArgument("open")) { try QAScript.parse("open:") }
        #expect(throws: QAScriptError.badArgument(step: "open", value: "rel.pdf")) { try QAScript.parse("open:rel.pdf") }
    }

    @Test func alertStep()throws {
        #expect(try QAScript.parse("alert:cancel,alert:CONFIRM") == [.alert(confirm: false), .alert(confirm: true)])
        #expect(throws: QAScriptError.missingArgument("alert")) { try QAScript.parse("alert") }
        #expect(throws: QAScriptError.badArgument(step: "alert", value: "maybe")) { try QAScript.parse("alert:maybe") }
    }

    @Test func openPanelStep() throws {
        #expect(try QAScript.parse("openpanel,OpenPanel") == [.openPanel, .openPanel])
        #expect(throws: QAScriptError.unknownStep("openpanel:x")) { try QAScript.parse("openpanel:x") }
    }

    @Test func whitespaceAndEmptyTokensAreSkipped() throws {
        #expect(try QAScript.parse(" next , ,page:2,") == [.key("next"), .page(2)])
        #expect(try QAScript.parse("") == [])
    }

    @Test func singleCharAndNamedBareKeys() throws {
        #expect(try QAScript.parse("b,enter,shift+right") == [.key("b"), .key("enter"), .key("shift+right")])
    }

    @Test func colonKeyViaKeyStep() throws {
        #expect(try QAScript.parse("key::") == [.key(":")])
    }

    @Test func errors() {
        #expect(throws: QAScriptError.unknownStep("frobnicate")) { try QAScript.parse("frobnicate") }
        #expect(throws: QAScriptError.missingArgument("page")) { try QAScript.parse("page") }
        #expect(throws: QAScriptError.missingArgument("key")) { try QAScript.parse("key:") }
        #expect(throws: QAScriptError.badArgument(step: "page", value: "0")) { try QAScript.parse("page:0") }
        #expect(throws: QAScriptError.badArgument(step: "page", value: "x")) { try QAScript.parse("page:x") }
        #expect(throws: QAScriptError.badArgument(step: "wait", value: "-1")) { try QAScript.parse("wait:-1") }
        #expect(throws: QAScriptError.badArgument(step: "focus", value: "x")) { try QAScript.parse("focus:x") }
        #expect(throws: QAScriptError.badArgument(step: "click", value: "x")) { try QAScript.parse("click:x") }
        #expect(throws: QAScriptError.badArgument(step: "key", value: "nokey")) { try QAScript.parse("key:nokey") }
        #expect(throws: QAScriptError.badArgument(step: "shot", value: "../x")) { try QAScript.parse("shot:../x") }
    }
}
