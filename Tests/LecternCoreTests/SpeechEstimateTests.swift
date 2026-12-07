import Foundation
import Testing
import LecternCore

struct SpeechEstimateTests {
    /// No pauses and an easy speed: 60 words per minute is one word per second.
    private let plain = SpeechEstimator(wordsPerMinute: 60, margin: 0.15, shortPause: 0, longPause: 0)

    @Test func defaults() {
        let e = SpeechEstimator.default
        #expect(e.wordsPerMinute == 130)
        #expect(e.margin == 0.15)
        #expect(e.shortPause == 0.25)
        #expect(e.longPause == 0.5)
    }

    @Test func wordsAreTokensWithALetterOrDigit() {
        let c = SpeechEstimator.counts(in: "one  two\tthree\nfour - 5 ... --- ?!")
        #expect(c.words == 5)  // "-", "...", "---" and "?!" are not words
        #expect(SpeechEstimator.counts(in: "  \n ").words == 0)
        #expect(SpeechEstimator.counts(in: "não é código-fonte").words == 3)
    }

    @Test func secondsFromWordsAtTheConfiguredSpeed() {
        let note = (1...30).map { _ in "word" }.joined(separator: " ")
        #expect(plain.estimate(note: note).seconds == 30)
        let fast = SpeechEstimator(wordsPerMinute: 120, margin: 0, shortPause: 0, longPause: 0)
        #expect(fast.estimate(note: note).seconds == 15)
    }

    @Test func shortPausesForCommaSemicolonColonAndSpacedDash() {
        let c = SpeechEstimator.counts(in: "a, b; c: d - e \u{2013} f \u{2014} g")
        #expect(c.shortPauses == 6)
        #expect(c.longPauses == 0)
        // An unspaced dash is part of a word, not a pause.
        #expect(SpeechEstimator.counts(in: "guarda-chuva e meia-noite").shortPauses == 0)
    }

    @Test func longPausesForSentenceEnds() {
        let c = SpeechEstimator.counts(in: "Hello. Really? Yes! Done.")
        #expect(c.longPauses == 4)
        #expect(c.shortPauses == 0)
    }

    @Test func punctuationInsideNumbersIsNotAPause() {
        let c = SpeechEstimator.counts(in: "o valor 0,05 e 1.5 e 7,81 e 3.000,50 aqui")
        #expect(c.shortPauses == 0)
        #expect(c.longPauses == 0)
        // At the end of a sentence the full stop still counts, a number before it or not.
        #expect(SpeechEstimator.counts(in: "vale 0,05.").longPauses == 1)
    }

    @Test func ellipsisAndRunsCountOnce() {
        #expect(SpeechEstimator.counts(in: "bem... talvez").longPauses == 1)
        #expect(SpeechEstimator.counts(in: "sério?! sim").longPauses == 1)
        #expect(SpeechEstimator.counts(in: "a.b").longPauses == 1)
    }

    @Test func pausesAddTime() {
        let e = SpeechEstimator(wordsPerMinute: 60, margin: 0, shortPause: 0.25, longPause: 0.5)
        // 4 words = 4 s, 1 comma = 0.25 s, 1 full stop = 0.5 s
        #expect(e.estimate(note: "um, dois tres quatro.").seconds == 4.75)
    }

    @Test func emptyNoteIsZero() {
        #expect(plain.estimate(note: "") == .zero)
        #expect(plain.estimate(note: "  \n\n ") == .zero)
        #expect(SpeechEstimator.default.estimate(note: "").low == 0)
    }

    @Test func marginGivesLowAndHigh() {
        let note = (1...100).map { _ in "w" }.joined(separator: " ")
        let e = plain.estimate(note: note)
        #expect(e.seconds == 100)
        #expect(abs(e.low - 85) < 1e-9)
        #expect(abs(e.high - 115) < 1e-9)
        let none = SpeechEstimator(wordsPerMinute: 60, margin: 0, shortPause: 0, longPause: 0).estimate(note: note)
        #expect(none.low == 100 && none.high == 100)
    }

    // MARK: - Per slide

    /// Pages 0-2 are one slide (overlays 0, 1, 2), page 3 a slide, pages 4-5 another.
    private let map = OverlayMap(overlays: [0, 1, 2, 0, 0, 1])

    private func words(_ n: Int) -> String { (0..<n).map { _ in "w" }.joined(separator: " ") }

    @Test func overlayPagesOfOneSlideCountOnce() {
        // The way NotesProvider hands them out: overlay pages inherit the first page's note.
        let notes = [0: words(10), 1: words(10), 2: words(10), 3: words(5), 4: words(7), 5: words(7)]
        let deck = DeckSpeech.make(note: { notes[$0] ?? "" }, map: map, estimator: plain)
        #expect(deck.order == [0, 3, 4])
        #expect(deck.slides[0]?.seconds == 10)
        #expect(deck.slides[3]?.seconds == 5)
        #expect(deck.slides[4]?.seconds == 7)
        #expect(deck.total.seconds == 22)
        #expect(abs(deck.total.low - 22 * 0.85) < 1e-9)
        #expect(abs(deck.total.high - 22 * 1.15) < 1e-9)
    }

    @Test func differentNotesOnOverlayPagesAreAdded() {
        let notes = [0: words(10), 1: words(10), 2: words(4)]
        let deck = DeckSpeech.make(note: { notes[$0] ?? "" }, map: map, estimator: plain)
        #expect(deck.slides[0]?.seconds == 14)
    }

    @Test func slidesWithoutNotesAreZero() {
        let deck = DeckSpeech.make(note: { _ in "" }, map: map, estimator: plain)
        #expect(deck.order == [0, 3, 4])
        #expect(deck.total == .zero)
    }

    @Test func hiddenPagesAreSkippedAndFullyHiddenSlidesLeftOut() {
        let hiddenMap = OverlayMap(overlays: [0, 1, 2, 0, 0, 1], hidden: [false, true, false, true, false, false])
        let notes = [0: words(10), 1: words(50), 2: words(2), 3: words(5), 4: words(7), 5: words(7)]
        let deck = DeckSpeech.make(note: { notes[$0] ?? "" }, map: hiddenMap, estimator: plain)
        #expect(deck.order == [0, 4])  // the slide of page 3 is entirely hidden
        #expect(deck.slides[0]?.seconds == 12)  // the hidden page 1 is not said
    }

    @Test func videoTimeIsAddedWithoutMargin() {
        let notes = [0: words(10)]
        let deck = DeckSpeech.make(note: { notes[$0] ?? "" }, map: map, estimator: plain, videoSeconds: [0: 62])
        let slide = try! #require(deck.slides[0])
        #expect(slide.seconds == 72)
        #expect(abs(slide.low - (8.5 + 62)) < 1e-9)
        #expect(abs(slide.high - (11.5 + 62)) < 1e-9)
    }

    @Test func videoSecondsPerSlideCountEachFileOnce() {
        let a = URL(fileURLWithPath: "/v/a.mp4")
        let b = URL(fileURLWithPath: "/v/b.mp4")
        let missing = URL(fileURLWithPath: "/v/c.mp4")
        let seconds = DeckSpeech.videoSeconds(
            linksByPage: [0: [a], 1: [a], 2: [b], 3: [missing], 9: [a]],
            durations: [a: 10, b: 5],
            map: map
        )
        #expect(seconds == [0: 15])  // a once, b; page 3 has an unknown duration; page 9 is out of range
    }

    @Test func readoutProjectsTheEnd() {
        let notes = [0: words(60), 3: words(30), 4: words(10)]
        let deck = DeckSpeech.make(note: { notes[$0] ?? "" }, map: map, estimator: plain)
        // On slide 0 (60 s), 20 s in, 100 s elapsed: 40 s left here + 30 + 10 later.
        let r = deck.readout(elapsed: 100, slideStart: 0, slideElapsed: 20)
        #expect(r.slide.seconds == 60)
        #expect(r.projectedEnd == 180)
        // Over the slide's estimate: nothing is left of it, only the later slides.
        #expect(deck.readout(elapsed: 100, slideStart: 0, slideElapsed: 90).projectedEnd == 140)
        // On the last slide.
        #expect(deck.readout(elapsed: 5, slideStart: 4, slideElapsed: 5).projectedEnd == 10)
        // Before starting: the whole deck.
        #expect(deck.readout(elapsed: 0, slideStart: 0, slideElapsed: 0).projectedEnd == 100)
    }

    @Test func readoutTexts() {
        let r = SpeechReadout(
            slide: SpeechEstimate(seconds: 65, low: 55, high: 75),
            total: SpeechEstimate(seconds: 2300, low: 1955, high: 2645),
            projectedEnd: 2470.4
        )
        #expect(r.slideText == "~01:05")
        #expect(r.totalText == "~38:20 (32:35\u{2013}44:05)")
        #expect(r.endText == "end ~41:10")
        let long = SpeechReadout(slide: .zero, total: SpeechEstimate(seconds: 3725, low: 3600, high: 3900), projectedEnd: 0)
        #expect(long.totalText == "~1:02:05 (1:00:00\u{2013}1:05:00)")
    }
}
