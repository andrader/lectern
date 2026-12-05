import Testing
import LecternCore

struct OverlayMapTests {
    // Pages:   0  1  2  3  4  5  6  7
    // overlay: 0  0  0  1  2  0  0  1
    // hidden:  .  .  .  .  .  .  x  .
    private let map = OverlayMap(
        overlays: [0, 0, 0, 1, 2, 0, 0, 1],
        hidden: [false, false, false, false, false, false, true, false]
    )

    @Test func logicalSlideBounds() {
        #expect(map.logicalSlideStart(of: 0) == 0)
        #expect(map.logicalSlideStart(of: 2) == 2)
        #expect(map.logicalSlideStart(of: 3) == 2)
        #expect(map.logicalSlideStart(of: 4) == 2)
        #expect(map.logicalSlideEnd(of: 2) == 4)
        #expect(map.logicalSlideEnd(of: 3) == 4)
        #expect(map.logicalSlideEnd(of: 4) == 4)
        #expect(map.logicalSlideEnd(of: 5) == 5)
        #expect(map.logicalSlideStart(of: 7) == 6)
        #expect(map.logicalSlideEnd(of: 6) == 7)
    }

    @Test func outOfRangeIndicesClamp() {
        #expect(map.logicalSlideStart(of: -5) == 0)
        #expect(map.logicalSlideEnd(of: 100) == 7)
        #expect(map.logicalSlideStart(of: 100) == 6)
    }

    @Test func firstPageWithOverlayStartsASlide() {
        let m = OverlayMap(overlays: [1, 2, 0])
        #expect(m.logicalSlideStart(of: 1) == 0)
        #expect(m.logicalSlideEnd(of: 0) == 1)
    }

    @Test func visibleNeighboursSkipHidden() {
        #expect(map.nextVisible(after: 5) == 7)
        #expect(map.previousVisible(before: 7) == 5)
        #expect(map.nextVisible(after: 4) == 5)
        #expect(map.nextVisible(after: 7) == nil)
        #expect(map.previousVisible(before: 0) == nil)
        #expect(map.nextVisible(after: -1) == 0)
        #expect(map.previousVisible(before: 100) == 7)
    }

    @Test func firstAndLastVisible() {
        #expect(map.firstVisible == 0)
        #expect(map.lastVisible == 7)
        let m = OverlayMap(overlays: [0, 0, 0], hidden: [true, false, true])
        #expect(m.firstVisible == 1)
        #expect(m.lastVisible == 1)
    }

    @Test func nearestVisible() {
        #expect(map.nearestVisible(atOrAfter: 6) == 7)
        #expect(map.nearestVisible(atOrAfter: 5) == 5)
        #expect(map.nearestVisible(atOrAfter: -3) == 0)
        let tail = OverlayMap(overlays: [0, 0, 0], hidden: [false, true, true])
        #expect(tail.nearestVisible(atOrAfter: 1) == nil)
    }

    @Test func nextLogical() {
        #expect(map.nextLogical(after: 0) == 1)
        #expect(map.nextLogical(after: 2) == 5)
        #expect(map.nextLogical(after: 3) == 5)
        #expect(map.nextLogical(after: 4) == 5)
        // Slide 6-7 has hidden first page; remaining overlay 7 is visible.
        #expect(map.nextLogical(after: 5) == 7)
        #expect(map.nextLogical(after: 7) == nil)
    }

    @Test func previousLogical() {
        #expect(map.previousLogical(before: 0) == nil)
        #expect(map.previousLogical(before: 1) == 0)
        #expect(map.previousLogical(before: 5) == 2)
        #expect(map.previousLogical(before: 4) == 1)
        #expect(map.previousLogical(before: 3) == 1)
        #expect(map.previousLogical(before: 7) == 5)
    }

    @Test func previousLogicalSkipsFullyHiddenSlides() {
        let m = OverlayMap(
            overlays: [0, 0, 1, 0],
            hidden: [false, true, true, false]
        )
        #expect(m.previousLogical(before: 3) == 0)
        #expect(m.nextLogical(after: 0) == 3)
    }

    @Test func hiddenArrayIsPaddedAndTruncated() {
        let short = OverlayMap(overlays: [0, 0, 0], hidden: [true])
        #expect(short.hidden == [true, false, false])
        let long = OverlayMap(overlays: [0], hidden: [false, true, true])
        #expect(long.hidden == [false])
        #expect(!long.isHidden(5))
    }

    @Test func pageCountInit() {
        let m = OverlayMap(pageCount: 3)
        #expect(m.count == 3)
        #expect(m.nextLogical(after: 0) == 1)
        #expect(m.previousLogical(before: 2) == 1)
        #expect(OverlayMap(pageCount: -4).count == 0)
    }

    @Test func emptyMap() {
        let m = OverlayMap(overlays: [])
        #expect(m.firstVisible == nil)
        #expect(m.lastVisible == nil)
        #expect(m.nextVisible(after: 0) == nil)
        #expect(m.previousVisible(before: 0) == nil)
        #expect(m.logicalSlideStart(of: 0) == 0)
        #expect(m.logicalSlideEnd(of: 0) == 0)
        #expect(m.nextLogical(after: 0) == nil)
        #expect(m.previousLogical(before: 0) == nil)
    }
}
