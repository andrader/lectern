import Testing
import LecternCore

// Note: `#expect(n.next())` on a mutating call does not compile (the macro captures the value
// immutably), so mutators are compared with `== true` / `== false`.
struct NavigatorTests {
    // overlay: 0 0 0 1 2 0 0 1 ; page 6 hidden
    private let map = OverlayMap(
        overlays: [0, 0, 0, 1, 2, 0, 0, 1],
        hidden: [false, false, false, false, false, false, true, false]
    )

    @Test func startsAtFirstVisiblePage() {
        #expect(Navigator(map: map).current == 0)
        let hiddenFirst = Navigator(map: OverlayMap(overlays: [0, 0], hidden: [true, false]))
        #expect(hiddenFirst.current == 1)
    }

    @Test func startIsClampedAndSnapped() {
        #expect(Navigator(map: map, start: 6).current == 7)
        #expect(Navigator(map: map, start: 99).current == 7)
        #expect(Navigator(map: map, start: -3).current == 0)
        let trailingHidden = Navigator(map: OverlayMap(overlays: [0, 0, 0], hidden: [false, true, true]), start: 2)
        #expect(trailingHidden.current == 0)
    }

    @Test func nextSkipsHiddenAndClampsAtEnd() {
        var n = Navigator(map: map, start: 5)
        #expect(n.next() == true)
        #expect(n.current == 7)
        #expect(n.next() == false)
        #expect(n.current == 7)
        #expect(n.preview == nil)
    }

    @Test func previousSkipsHiddenAndClampsAtStart() {
        var n = Navigator(map: map, start: 7)
        #expect(n.previous() == true)
        #expect(n.current == 5)
        var s = Navigator(map: map)
        #expect(s.previous() == false)
        #expect(s.current == 0)
    }

    @Test func previewIsNextVisiblePhysicalPage() {
        var n = Navigator(map: map, start: 2)
        #expect(n.preview == 3) // next build, not next logical slide
        n.go(to: 5)
        #expect(n.preview == 7) // hidden page skipped
        n.go(to: 7)
        #expect(n.preview == nil)
    }

    @Test func firstAndLast() {
        var n = Navigator(map: map, start: 3)
        #expect(n.first() == true)
        #expect(n.current == 0)
        #expect(n.first() == false)
        #expect(n.last() == true)
        #expect(n.current == 7)
        #expect(n.last() == false)
    }

    @Test func lastSkipsTrailingHidden() {
        var n = Navigator(map: OverlayMap(overlays: [0, 0, 0], hidden: [false, false, true]))
        #expect(n.last() == true)
        #expect(n.current == 1)
    }

    @Test func logicalJumps() {
        var n = Navigator(map: map, start: 2)
        #expect(n.nextLogical() == true)
        #expect(n.current == 5)
        #expect(n.nextLogical() == true)
        #expect(n.current == 7)
        #expect(n.nextLogical() == false)
        #expect(n.previousLogical() == true)
        #expect(n.current == 5)
        #expect(n.previousLogical() == true)
        #expect(n.current == 2)
        #expect(n.previousLogical() == true)
        #expect(n.current == 1)
        #expect(n.previousLogical() == true)
        #expect(n.current == 0)
        #expect(n.previousLogical() == false)
    }

    @Test func logicalJumpFromMiddleOfOverlays() {
        var n = Navigator(map: map, start: 3)
        #expect(n.nextLogical() == true)
        #expect(n.current == 5)
    }

    @Test func goToIndex() {
        var n = Navigator(map: map)
        #expect(n.go(to: 4) == true)
        #expect(n.current == 4)
        #expect(n.go(to: 4) == false)
    }

    @Test func goToHiddenLandsOnFollowingVisible() {
        var n = Navigator(map: map)
        #expect(n.go(to: 6) == true)
        #expect(n.current == 7)
    }

    @Test func goToHiddenAtEndFallsBackToPreceding() {
        var n = Navigator(map: OverlayMap(overlays: [0, 0, 0], hidden: [false, false, true]))
        #expect(n.go(to: 2) == true)
        #expect(n.current == 1)
    }

    @Test func goToClampsOutOfRange() {
        var n = Navigator(map: map, start: 3)
        #expect(n.go(to: 500) == true)
        #expect(n.current == 7)
        #expect(n.go(to: -5) == true)
        #expect(n.current == 0)
    }

    @Test func singlePageDeck() {
        var n = Navigator(pageCount: 1)
        #expect(n.current == 0)
        #expect(n.next() == false)
        #expect(n.previous() == false)
        #expect(n.nextLogical() == false)
        #expect(n.previousLogical() == false)
        #expect(n.preview == nil)
        #expect(n.pageCount == 1)
    }

    @Test func emptyDeckNeverMoves() {
        var n = Navigator(pageCount: 0)
        #expect(n.current == 0)
        #expect(n.next() == false)
        #expect(n.first() == false)
        #expect(n.last() == false)
        #expect(n.go(to: 3) == false)
        #expect(n.preview == nil)
    }

    @Test func allHiddenNeverMoves() {
        var n = Navigator(map: OverlayMap(overlays: [0, 0], hidden: [true, true]))
        #expect(n.current == 0)
        #expect(n.next() == false)
        #expect(n.go(to: 1) == false)
        #expect(n.current == 0)
    }

    @Test func withoutPdfpcLogicalEqualsPhysical() {
        var a = Navigator(pageCount: 5)
        var b = Navigator(pageCount: 5)
        for _ in 0..<6 {
            a.next()
            b.nextLogical()
            #expect(a.current == b.current)
        }
    }
}
