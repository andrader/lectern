import Foundation

/// What `stat` says about one file: identity (inode), size and modification time. Two reads that compare equal
/// mean the file was neither rewritten in place nor replaced in between.
public struct FileSignature: Equatable, Sendable {
    public var inode: UInt64
    public var size: Int64
    /// Modification time in nanoseconds since the epoch.
    public var mtimeNanoseconds: Int64

    public init(inode: UInt64, size: Int64, mtimeNanoseconds: Int64) {
        self.inode = inode
        self.size = size
        self.mtimeNanoseconds = mtimeNanoseconds
    }

    /// The signature of the file at `path` (symlinks followed), or nil when it does not exist or cannot be read.
    public static func read(at path: String) -> FileSignature? {
        var info = stat()
        guard stat(path, &info) == 0 else { return nil }
        let nanos = Int64(info.st_mtimespec.tv_sec) &* 1_000_000_000 &+ Int64(info.st_mtimespec.tv_nsec)
        return FileSignature(inode: UInt64(info.st_ino), size: Int64(info.st_size), mtimeNanoseconds: nanos)
    }
}

/// The two files a deck is made of: the PDF and its pdfpc sidecar (either may be absent).
public struct DeckFilesState: Equatable, Sendable {
    public var pdf: FileSignature?
    public var sidecar: FileSignature?

    public init(pdf: FileSignature?, sidecar: FileSignature?) {
        self.pdf = pdf
        self.sidecar = sidecar
    }

    public static func capture(pdf url: URL) -> DeckFilesState {
        DeckFilesState(
            pdf: FileSignature.read(at: url.path),
            sidecar: FileSignature.read(at: PdfpcDocument.sidecarURL(forPDF: url).path)
        )
    }
}

/// Decides when a changed deck is worth loading. Pure: the caller passes the current file state and the time
/// (any monotonic clock, in seconds), and acts on the returned `Action`.
///
/// A change is acted on only once the files have shown the same state for `stableFor` seconds (an editor or
/// `typst watch` may still be writing). If loading then fails (half-written file), it is retried after each of
/// `retryDelays`, and then left alone until the files change again. The failure is reported to the caller once
/// per change (`attemptFailed` returns true only the first time).
public struct ReloadDebouncer: Sendable {
    public enum Action: Equatable, Sendable {
        /// Nothing to do until the files change.
        case idle
        /// Look again after this many seconds.
        case wait(TimeInterval)
        /// Load the deck now; this is the state it was observed in.
        case attempt(DeckFilesState)
    }

    public let stableFor: TimeInterval
    public let retryDelays: [TimeInterval]
    /// The state of the deck that is currently shown.
    public private(set) var applied: DeckFilesState

    private var observed: DeckFilesState?
    private var observedSince: TimeInterval = 0
    private var failures = 0
    private var nextRetryAt: TimeInterval?

    public init(applied: DeckFilesState, stableFor: TimeInterval = 0.3, retryDelays: [TimeInterval] = [0.5, 1, 2]) {
        self.applied = applied
        self.stableFor = stableFor
        self.retryDelays = retryDelays
    }

    public mutating func observe(_ current: DeckFilesState, now: TimeInterval) -> Action {
        if current == applied {
            clearPending()
            return .idle
        }
        if current != observed {
            observed = current
            observedSince = now
            failures = 0
            nextRetryAt = nil
            return .wait(stableFor)
        }
        // The PDF is gone (deleted, about to be recreated): there is nothing to load yet.
        guard current.pdf != nil else { return .idle }
        if failures == 0 {
            let remaining = stableFor - (now - observedSince)
            return remaining > 0 ? .wait(remaining) : .attempt(current)
        }
        guard let due = nextRetryAt else { return .idle }
        return now < due ? .wait(due - now) : .attempt(current)
    }

    /// The deck of the last attempted state is now the one shown.
    public mutating func attemptSucceeded() {
        if let observed { applied = observed }
        clearPending()
    }

    /// The attempt failed; the old deck stays. Returns true the first time for a given change (log it once).
    @discardableResult
    public mutating func attemptFailed(now: TimeInterval) -> Bool {
        failures += 1
        nextRetryAt = failures <= retryDelays.count ? now + retryDelays[failures - 1] : nil
        return failures == 1
    }

    private mutating func clearPending() {
        observed = nil
        failures = 0
        nextRetryAt = nil
    }
}

/// Cheap sanity check for a PDF that may still be being written.
public enum PDFCompleteness {
    /// True when `%%EOF` appears in the last 1024 bytes (where the PDF specification puts it).
    public static func looksComplete(_ data: Data) -> Bool {
        let marker = Data("%%EOF".utf8)
        return data.suffix(1024).range(of: marker) != nil
    }
}

/// What a reload keeps and what it restarts.
public enum ReloadPolicy {
    public enum TimingsPlan: Equatable, Sendable {
        /// Same number of pages: keep accumulating into the same session and file.
        case keep
        /// The deck changed shape: finish the session and start a fresh one.
        case restart
    }

    /// True when a reload would change nothing: same PDF bytes and same sidecar bytes (a touch, a re-save, a
    /// sync client rewriting the file).
    public static func isContentIdentical(oldPDF: Data, newPDF: Data, oldSidecar: Data?, newSidecar: Data?) -> Bool {
        oldSidecar == newSidecar && oldPDF == newPDF
    }

    /// Whether a reload may proceed with this sidecar. The first open tolerates a broken sidecar (no notes);
    /// a reload does not, so a half-written or mistyped `.pdfpc` never replaces a deck that has notes.
    public static func acceptsSidecar(_ read: PdfpcDocument.SidecarRead, isReload: Bool) -> Bool {
        if case .broken = read { return !isReload }
        return true
    }

    public static func timings(oldPageCount: Int, newPageCount: Int) -> TimingsPlan {
        oldPageCount == newPageCount ? .keep : .restart
    }

    /// The page to show after the deck was replaced: `previous` clamped into the new deck, and when it is
    /// hidden there, the nearest visible page (the following one on a tie).
    public static func pageIndex(previous: Int, map: OverlayMap) -> Int {
        guard map.count > 0 else { return 0 }
        let clamped = min(max(previous, 0), map.count - 1)
        let after = map.nearestVisible(atOrAfter: clamped)
        let before = map.previousVisible(before: clamped + 1)
        switch (after, before) {
        case let (a?, b?): return a - clamped <= clamped - b ? a : b
        case let (a?, nil): return a
        case let (nil, b?): return b
        case (nil, nil): return clamped
        }
    }
}
