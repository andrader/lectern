import Foundation

/// How long a stretch of speech takes, with a margin of error. `low` and `high` are `seconds` scaled by `1 - margin`
/// and `1 + margin` (video time, which is exact, is added to all three).
public struct SpeechEstimate: Equatable, Sendable {
    public var seconds: TimeInterval
    public var low: TimeInterval
    public var high: TimeInterval

    public static let zero = SpeechEstimate(seconds: 0, low: 0, high: 0)

    public init(seconds: TimeInterval, low: TimeInterval, high: TimeInterval) {
        self.seconds = seconds
        self.low = low
        self.high = high
    }

    public static func + (a: SpeechEstimate, b: SpeechEstimate) -> SpeechEstimate {
        SpeechEstimate(seconds: a.seconds + b.seconds, low: a.low + b.low, high: a.high + b.high)
    }

    /// Adds a duration that carries no uncertainty (a video).
    public func adding(exactSeconds extra: TimeInterval) -> SpeechEstimate {
        SpeechEstimate(seconds: seconds + extra, low: low + extra, high: high + extra)
    }
}

/// Estimates how long speaker notes take to say: `words / wpm * 60` plus pauses for punctuation.
///
/// Words are whitespace-separated tokens that contain a letter or a digit. A short pause is added for each
/// `,` `;` `:` and for each spaced dash (` - `, ` – `, ` — `), a long pause for each sentence end `.` `!` `?`.
/// A run of sentence-end marks (`...`, `?!`) counts once. A `,` `;` `:` `.` between two digits (`0,05`, `1.5`)
/// belongs to the number and is not a pause.
public struct SpeechEstimator: Equatable, Sendable {
    public static let defaultWordsPerMinute = 130.0
    public static let defaultMargin = 0.15
    public static let defaultShortPause = 0.25
    public static let defaultLongPause = 0.5

    public var wordsPerMinute: Double
    /// Fraction, 0.15 for ±15%.
    public var margin: Double
    public var shortPause: TimeInterval
    public var longPause: TimeInterval

    public static let `default` = SpeechEstimator()

    public init(
        wordsPerMinute: Double = defaultWordsPerMinute,
        margin: Double = defaultMargin,
        shortPause: TimeInterval = defaultShortPause,
        longPause: TimeInterval = defaultLongPause
    ) {
        self.wordsPerMinute = wordsPerMinute
        self.margin = margin
        self.shortPause = shortPause
        self.longPause = longPause
    }

    public struct Counts: Equatable, Sendable {
        public var words = 0
        public var shortPauses = 0
        public var longPauses = 0
    }

    /// Words and pauses of `text`.
    public static func counts(in text: String) -> Counts {
        var counts = Counts()
        for token in text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }) {
            if token.contains(where: { $0.isLetter || $0.isNumber }) { counts.words += 1 }
        }
        let chars = Array(text)
        func isDigit(_ index: Int) -> Bool { chars.indices.contains(index) && chars[index].isNumber }
        func isBlank(_ index: Int) -> Bool { chars.indices.contains(index) && (chars[index].isWhitespace || chars[index].isNewline) }
        func isSentenceEnd(_ index: Int) -> Bool { chars.indices.contains(index) && ".!?".contains(chars[index]) }
        for i in chars.indices {
            let c = chars[i]
            switch c {
            case ",", ";", ":":
                if !(isDigit(i - 1) && isDigit(i + 1)) { counts.shortPauses += 1 }
            case ".", "!", "?":
                if c == ".", isDigit(i - 1), isDigit(i + 1) { continue }
                if isSentenceEnd(i - 1) { continue }  // part of a run ("...", "?!")
                counts.longPauses += 1
            case "-", "\u{2013}", "\u{2014}":
                if isBlank(i - 1), isBlank(i + 1) { counts.shortPauses += 1 }
            default:
                break
            }
        }
        return counts
    }

    /// The estimate for one note; an empty note is zero.
    public func estimate(note: String) -> SpeechEstimate {
        let c = Self.counts(in: note)
        guard wordsPerMinute > 0 else { return .zero }
        let seconds =
            Double(c.words) / wordsPerMinute * 60 + Double(c.shortPauses) * shortPause + Double(c.longPauses) * longPause
        return SpeechEstimate(seconds: seconds, low: seconds * (1 - margin), high: seconds * (1 + margin))
    }
}

/// Speaking-time estimates per logical slide for a whole deck.
///
/// A logical slide (a page with overlay 0 and the overlay pages after it) counts once, however many pages it has.
/// Its text is the distinct notes of its visible pages in order (an overlay page without a note of its own
/// inherits the previous one, which is not said twice). A slide whose pages are all hidden is not presented and
/// is left out. Slides are keyed by their first page (0-based), as in `SlideTimingAccumulator`.
public struct DeckSpeech: Equatable, Sendable {
    /// Estimate per slide start, only for presented slides.
    public let slides: [Int: SpeechEstimate]
    /// Slide starts in deck order.
    public let order: [Int]
    public let total: SpeechEstimate

    public init(slides: [Int: SpeechEstimate]) {
        self.slides = slides
        order = slides.keys.sorted()
        total = order.reduce(.zero) { $0 + slides[$1]! }
    }

    public static let empty = DeckSpeech(slides: [:])

    /// - Parameters:
    ///   - note: the note of a 0-based page (`NotesSource.note(forPage:)`).
    ///   - videoSeconds: duration of the videos of each slide, by slide start (see `videoSeconds`).
    public static func make(
        note: (Int) -> String,
        map: OverlayMap,
        estimator: SpeechEstimator,
        videoSeconds: [Int: TimeInterval] = [:]
    ) -> DeckSpeech {
        var slides: [Int: SpeechEstimate] = [:]
        var page = 0
        while page < map.count {
            let start = page
            let end = map.logicalSlideEnd(of: start)
            page = end + 1
            var texts: [String] = []
            var anyVisible = false
            for p in start...end where !map.isHidden(p) {
                anyVisible = true
                let text = note(p)
                if !text.allSatisfy({ $0.isWhitespace || $0.isNewline }), text != texts.last { texts.append(text) }
            }
            guard anyVisible else { continue }
            let speech = texts.reduce(SpeechEstimate.zero) { $0 + estimator.estimate(note: $1) }
            slides[start] = speech.adding(exactSeconds: videoSeconds[start] ?? 0)
        }
        return DeckSpeech(slides: slides)
    }

    /// Video time per slide start: each distinct video file linked from the slide's pages counts once.
    /// Videos without a known duration are left out.
    public static func videoSeconds(
        linksByPage: [Int: [URL]],
        durations: [URL: TimeInterval],
        map: OverlayMap
    ) -> [Int: TimeInterval] {
        var urlsBySlide: [Int: Set<URL>] = [:]
        for (page, urls) in linksByPage where page < map.count {
            urlsBySlide[map.logicalSlideStart(of: page), default: []].formUnion(urls)
        }
        var result: [Int: TimeInterval] = [:]
        for (start, urls) in urlsBySlide {
            let sum = urls.reduce(0.0) { $0 + (durations[$1] ?? 0) }
            if sum > 0 { result[start] = sum }
        }
        return result
    }

    /// What the presenter bar shows for the slide at `slideStart`.
    ///
    /// The projected end is `elapsed` plus what is left of the current slide (`max(0, estimate - slideElapsed)`)
    /// plus the estimates of every later slide.
    public func readout(elapsed: TimeInterval, slideStart: Int, slideElapsed: TimeInterval) -> SpeechReadout {
        let current = slides[slideStart] ?? .zero
        let later = order.filter { $0 > slideStart }.reduce(0.0) { $0 + slides[$1]!.seconds }
        let remaining = max(0, current.seconds - slideElapsed) + later
        return SpeechReadout(slide: current, total: total, projectedEnd: elapsed + remaining)
    }
}

/// The numbers and texts of the presenter bar's estimate labels.
public struct SpeechReadout: Equatable, Sendable {
    public let slide: SpeechEstimate
    public let total: SpeechEstimate
    public let projectedEnd: TimeInterval

    public init(slide: SpeechEstimate, total: SpeechEstimate, projectedEnd: TimeInterval) {
        self.slide = slide
        self.total = total
        self.projectedEnd = projectedEnd
    }

    /// `MM:SS` of the nearest second (the timer format truncates).
    private static func clock(_ seconds: TimeInterval) -> String {
        TimerModel.format(seconds.rounded())
    }

    /// "~01:05"
    public var slideText: String { "~" + Self.clock(slide.seconds) }

    /// "~38:20 (32:35\u{2013}44:05)"
    public var totalText: String {
        "~" + Self.clock(total.seconds) + " (" + Self.clock(total.low) + "\u{2013}" + Self.clock(total.high) + ")"
    }

    /// "end ~41:10"
    public var endText: String { "end ~" + Self.clock(projectedEnd) }
}
