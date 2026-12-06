import Foundation
import Testing
import LecternCore

struct ReloadDebouncerTests {
    private func sig(_ inode: UInt64 = 1, size: Int64 = 100, mtime: Int64 = 1_000) -> FileSignature {
        FileSignature(inode: inode, size: size, mtimeNanoseconds: mtime)
    }

    private func state(pdf: FileSignature? = nil, sidecar: FileSignature? = nil) -> DeckFilesState {
        DeckFilesState(pdf: pdf, sidecar: sidecar)
    }

    @Test func unchangedStateIsIdle() {
        let applied = state(pdf: sig())
        var d = ReloadDebouncer(applied: applied)
        #expect(d.observe(applied, now: 0) == .idle)
        #expect(d.observe(applied, now: 10) == .idle)
    }

    @Test func changeWaitsUntilStableThenAttempts() {
        var d = ReloadDebouncer(applied: state(pdf: sig()), stableFor: 0.5)
        let changed = state(pdf: sig(size: 200, mtime: 2_000))
        #expect(d.observe(changed, now: 5.0) == .wait(0.5))
        #expect(d.observe(changed, now: 5.25) == .wait(0.25))
        #expect(d.observe(changed, now: 5.5) == .attempt(changed))
    }

    @Test func aFileThatKeepsChangingKeepsRestartingTheWait() {
        var d = ReloadDebouncer(applied: state(pdf: sig()), stableFor: 0.3)
        #expect(d.observe(state(pdf: sig(size: 10, mtime: 1)), now: 0) == .wait(0.3))
        #expect(d.observe(state(pdf: sig(size: 20, mtime: 2)), now: 0.25) == .wait(0.3))
        #expect(d.observe(state(pdf: sig(size: 30, mtime: 3)), now: 0.5) == .wait(0.3))
        let last = state(pdf: sig(size: 30, mtime: 3))
        #expect(d.observe(last, now: 0.81) == .attempt(last))
    }

    @Test func sameSizeButNewMtimeOrInodeIsAChange() {
        let applied = state(pdf: sig(1, size: 100, mtime: 1))
        var d = ReloadDebouncer(applied: applied)
        #expect(d.observe(state(pdf: sig(1, size: 100, mtime: 2)), now: 0) == .wait(0.3))
        var e = ReloadDebouncer(applied: applied)
        #expect(e.observe(state(pdf: sig(2, size: 100, mtime: 1)), now: 0) == .wait(0.3))
    }

    @Test func sidecarAppearingChangingAndDisappearingCountsAsAChange() {
        let pdf = sig()
        var d = ReloadDebouncer(applied: state(pdf: pdf))
        let withSidecar = state(pdf: pdf, sidecar: sig(9))
        #expect(d.observe(withSidecar, now: 0) == .wait(0.3))
        #expect(d.observe(withSidecar, now: 0.3) == .attempt(withSidecar))
        d.attemptSucceeded()
        #expect(d.observe(withSidecar, now: 1) == .idle)
        let edited = state(pdf: pdf, sidecar: sig(9, size: 5, mtime: 7))
        #expect(d.observe(edited, now: 2) == .wait(0.3))
        d = ReloadDebouncer(applied: withSidecar)
        #expect(d.observe(state(pdf: pdf), now: 0) == .wait(0.3))
    }

    @Test func successMakesTheAttemptedStateTheAppliedOne() {
        var d = ReloadDebouncer(applied: state(pdf: sig()))
        let changed = state(pdf: sig(2))
        _ = d.observe(changed, now: 0)
        #expect(d.observe(changed, now: 0.3) == .attempt(changed))
        d.attemptSucceeded()
        #expect(d.observe(changed, now: 0.4) == .idle)
        // Changing back to the original is again a change.
        #expect(d.observe(state(pdf: sig()), now: 1) == .wait(0.3))
    }

    @Test func aFileChangingDuringTheLoadIsPickedUpAfterwards() {
        var d = ReloadDebouncer(applied: state(pdf: sig()))
        let first = state(pdf: sig(size: 1, mtime: 1))
        _ = d.observe(first, now: 0)
        #expect(d.observe(first, now: 0.3) == .attempt(first))
        d.attemptSucceeded()
        let second = state(pdf: sig(size: 2, mtime: 2))
        #expect(d.observe(second, now: 0.4) == .wait(0.3))
    }

    @Test func failureRetriesWithBackoffThenGivesUp() {
        var d = ReloadDebouncer(applied: state(pdf: sig()), stableFor: 0.5, retryDelays: [0.5, 1, 2])
        let changed = state(pdf: sig(size: 7, mtime: 7))
        _ = d.observe(changed, now: 0)
        #expect(d.observe(changed, now: 0.5) == .attempt(changed))
        #expect(d.attemptFailed(now: 0.5) == true)  // first failure of this change: log it
        #expect(d.observe(changed, now: 0.75) == .wait(0.25))
        #expect(d.observe(changed, now: 1.0) == .attempt(changed))
        #expect(d.attemptFailed(now: 1.0) == false)  // not logged again
        #expect(d.observe(changed, now: 2.0) == .attempt(changed))
        #expect(d.attemptFailed(now: 2.0) == false)
        #expect(d.observe(changed, now: 4.0) == .attempt(changed))
        #expect(d.attemptFailed(now: 4.0) == false)
        // Out of retries: nothing more until the file changes again.
        #expect(d.observe(changed, now: 100) == .idle)
        let again = state(pdf: sig(size: 8, mtime: 8))
        #expect(d.observe(again, now: 101) == .wait(0.5))
        #expect(d.observe(again, now: 101.5) == .attempt(again))
        #expect(d.attemptFailed(now: 101.5) == true)  // a new change logs its own first failure
    }

    @Test func aFailedLoadKeepsTheOldAppliedState() {
        let applied = state(pdf: sig())
        var d = ReloadDebouncer(applied: applied)
        let broken = state(pdf: sig(size: 3, mtime: 3))
        _ = d.observe(broken, now: 0)
        _ = d.observe(broken, now: 0.3)
        _ = d.attemptFailed(now: 0.3)
        // The file is then restored to what is shown: nothing to do.
        #expect(d.observe(applied, now: 1) == .idle)
    }

    @Test func aMissingPDFIsNeverAttempted() {
        var d = ReloadDebouncer(applied: state(pdf: sig()))
        let gone = state(pdf: nil, sidecar: sig(5))
        #expect(d.observe(gone, now: 0) == .wait(0.3))
        #expect(d.observe(gone, now: 5) == .idle)
        // It comes back (delete + recreate): the wait starts again and then it is loaded.
        let back = state(pdf: sig(2, size: 300, mtime: 9), sidecar: sig(5))
        #expect(d.observe(back, now: 6) == .wait(0.3))
        #expect(d.observe(back, now: 6.5) == .attempt(back))
    }
}

struct FileSignatureTests {
    private func scratch() throws -> URL {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("lectern-reload-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func missingFileHasNoSignature() throws {
        let dir = try scratch()
        #expect(FileSignature.read(at: dir.appendingPathComponent("nope.pdf").path) == nil)
    }

    @Test func inPlaceWriteChangesSizeAndMtimeButKeepsTheInode() throws {
        let dir = try scratch()
        let url = dir.appendingPathComponent("a.pdf")
        try Data("one".utf8).write(to: url)
        let first = try #require(FileSignature.read(at: url.path))
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("more".utf8))
        try handle.close()
        let second = try #require(FileSignature.read(at: url.path))
        #expect(second.inode == first.inode)
        #expect(second.size == first.size + 4)
        #expect(second != first)
    }

    @Test func atomicReplaceChangesTheInode() throws {
        let dir = try scratch()
        let url = dir.appendingPathComponent("a.pdf")
        try Data("same".utf8).write(to: url)
        let first = try #require(FileSignature.read(at: url.path))
        let temp = dir.appendingPathComponent("a.pdf.tmp")
        try Data("same".utf8).write(to: temp)
        _ = try FileManager.default.replaceItemAt(url, withItemAt: temp)
        let second = try #require(FileSignature.read(at: url.path))
        #expect(second != first)
    }

    @Test func captureReadsThePDFAndItsSidecar() throws {
        let dir = try scratch()
        let pdf = dir.appendingPathComponent("deck.pdf")
        try Data("x".utf8).write(to: pdf)
        let without = DeckFilesState.capture(pdf: pdf)
        #expect(without.pdf != nil)
        #expect(without.sidecar == nil)
        try Data("{}".utf8).write(to: PdfpcDocument.sidecarURL(forPDF: pdf))
        let with = DeckFilesState.capture(pdf: pdf)
        #expect(with.sidecar != nil)
        #expect(with != without)
    }
}

struct PDFCompletenessTests {
    @Test func endOfFileMarkerNearTheEndMeansComplete() {
        #expect(PDFCompleteness.looksComplete(Data("%PDF-1.7\n...\nstartxref\n9\n%%EOF\n".utf8)))
        #expect(PDFCompleteness.looksComplete(Data("%PDF-1.7\n%%EOF".utf8)))
    }

    @Test func truncatedOrEmptyDataIsIncomplete() {
        #expect(!PDFCompleteness.looksComplete(Data()))
        #expect(!PDFCompleteness.looksComplete(Data("%PDF-1.7\n1 0 obj\n<<".utf8)))
    }

    @Test func markerFarFromTheEndDoesNotCount() {
        var data = Data("%PDF-1.7\n%%EOF\n".utf8)
        data.append(Data(repeating: 0x20, count: 4096))
        #expect(!PDFCompleteness.looksComplete(data))
    }

    @Test func theRealFixtureIsComplete() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("TestFixtures/deck.pdf"))
        #expect(PDFCompleteness.looksComplete(data))
        #expect(!PDFCompleteness.looksComplete(data.prefix(data.count / 2)))
    }
}

struct ReloadPolicyTests {
    @Test func timingsAreKeptWhenThePageCountIsTheSame() {
        #expect(ReloadPolicy.timings(oldPageCount: 9, newPageCount: 9) == .keep)
    }

    @Test func timingsRestartWhenThePageCountChanges() {
        #expect(ReloadPolicy.timings(oldPageCount: 9, newPageCount: 8) == .restart)
        #expect(ReloadPolicy.timings(oldPageCount: 9, newPageCount: 12) == .restart)
    }

    @Test func pageIsKeptWhenItExistsAndIsVisible() {
        let map = OverlayMap(pageCount: 10)
        #expect(ReloadPolicy.pageIndex(previous: 4, map: map) == 4)
        #expect(ReloadPolicy.pageIndex(previous: 0, map: map) == 0)
        #expect(ReloadPolicy.pageIndex(previous: 9, map: map) == 9)
    }

    @Test func pageIsClampedToTheNewLastPage() {
        let map = OverlayMap(pageCount: 5)
        #expect(ReloadPolicy.pageIndex(previous: 50, map: map) == 4)
        #expect(ReloadPolicy.pageIndex(previous: -3, map: map) == 0)
    }

    @Test func aHiddenPageMovesToTheNearestVisibleOne() {
        // 0 visible, 1..3 hidden, 4 visible
        let map = OverlayMap(overlays: [0, 0, 0, 0, 0], hidden: [false, true, true, true, false])
        #expect(ReloadPolicy.pageIndex(previous: 1, map: map) == 0)
        #expect(ReloadPolicy.pageIndex(previous: 3, map: map) == 4)
        // A tie goes forward (the direction of the talk).
        #expect(ReloadPolicy.pageIndex(previous: 2, map: map) == 4)
    }

    @Test func aHiddenLastPageFallsBackToThePrecedingVisibleOne() {
        let map = OverlayMap(overlays: [0, 0, 0, 0], hidden: [false, false, true, true])
        #expect(ReloadPolicy.pageIndex(previous: 3, map: map) == 1)
        #expect(ReloadPolicy.pageIndex(previous: 99, map: map) == 1)
    }

    @Test func allHiddenStaysPutInsideTheDeck() {
        let map = OverlayMap(overlays: [0, 0], hidden: [true, true])
        #expect(ReloadPolicy.pageIndex(previous: 5, map: map) == 1)
    }
}

struct SidecarReloadTests {
    private func pdfURL() throws -> URL {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("lectern-sidecar-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("deck.pdf")
    }

    @Test func readDistinguishesAbsentLoadedAndBroken() throws {
        let pdf = try pdfURL()
        #expect(PdfpcDocument.read(forPDF: pdf) == .absent)
        let sidecar = PdfpcDocument.sidecarURL(forPDF: pdf)
        try Data(#"{"pdfpcFormat":2,"pages":[]}"#.utf8).write(to: sidecar)
        guard case .loaded(_, let data) = PdfpcDocument.read(forPDF: pdf) else {
            Issue.record("expected a loaded sidecar")
            return
        }
        #expect(!data.isEmpty)
        try Data(#"{"pdfpcFormat":2,"pa"#.utf8).write(to: sidecar)
        #expect(PdfpcDocument.read(forPDF: pdf) == .broken)
        try Data().write(to: sidecar)
        #expect(PdfpcDocument.read(forPDF: pdf) == .broken)
        #expect(PdfpcDocument.load(forPDF: pdf) == nil)
    }

    @Test func aBrokenSidecarOnlyBlocksReloads() {
        #expect(ReloadPolicy.acceptsSidecar(.broken, isReload: false))
        #expect(!ReloadPolicy.acceptsSidecar(.broken, isReload: true))
        #expect(ReloadPolicy.acceptsSidecar(.absent, isReload: true))
        #expect(ReloadPolicy.acceptsSidecar(.loaded(PdfpcDocument(), Data("{}".utf8)), isReload: true))
    }

    @Test func identicalBytesAreNotAChange() {
        let a = Data("pdf".utf8), s = Data("side".utf8)
        #expect(ReloadPolicy.isContentIdentical(oldPDF: a, newPDF: a, oldSidecar: s, newSidecar: s))
        #expect(ReloadPolicy.isContentIdentical(oldPDF: a, newPDF: a, oldSidecar: nil, newSidecar: nil))
        #expect(!ReloadPolicy.isContentIdentical(oldPDF: a, newPDF: Data("pdg".utf8), oldSidecar: s, newSidecar: s))
        #expect(!ReloadPolicy.isContentIdentical(oldPDF: a, newPDF: a, oldSidecar: s, newSidecar: nil))
        #expect(!ReloadPolicy.isContentIdentical(oldPDF: a, newPDF: a, oldSidecar: s, newSidecar: Data("sidf".utf8)))
    }
}

struct NoReloadFlagTests {
    @Test func reloadIsOnByDefault() throws {
        #expect(try LaunchOptions.parse(["deck.pdf"]).noReload == false)
    }

    @Test func flagTurnsItOff() throws {
        let o = try LaunchOptions.parse(["deck.pdf", "--no-reload", "--windowed"])
        #expect(o.noReload && o.windowed && o.pdfPath == "deck.pdf")
        #expect(try LaunchOptions.parse(["--no-reload"]).pdfPath == nil)
    }

    @Test func usageListsTheFlag() {
        #expect(LaunchOptions.usage.contains("--no-reload"))
    }
}
