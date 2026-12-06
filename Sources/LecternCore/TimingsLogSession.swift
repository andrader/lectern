import Foundation

/// Continuous writing of the timings CSV for one recording session (one deck, from load or from a timer reset
/// until quit, replacement or the next reset).
///
/// The file name is chosen once, at the first successful write, and the same file is then rewritten in place
/// (atomically) so a crash or power loss keeps everything up to the last write. `endSession()` forgets the file:
/// the next recorded time goes to a new one. Pure apart from the injected `exists` and `writer`.
public struct TimingsLogSession {
    public enum Trigger: Sendable {
        /// A page change, pause, reset, replacement or quit: write if the content changed.
        case event
        /// The 4 Hz ticker: write only when `periodicInterval` has passed since the last attempt.
        case periodic
    }

    public enum Outcome: Equatable, Sendable {
        /// Disabled, nothing recorded, or too early for a periodic write.
        case skipped
        /// Written; `isFirst` is true for the first write of the session.
        case wrote(URL, isFirst: Bool)
        /// The content equals what the file already holds.
        case unchanged(URL)
        /// The write failed; `shouldLog` is true only for the first failure of the session.
        case failed(message: String, shouldLog: Bool)
    }

    /// `createNew` is true for the first write of a session: it must never overwrite an existing file.
    public typealias Writer = @Sendable (_ data: Data, _ url: URL, _ createNew: Bool) throws -> Void

    public static let periodicInterval: TimeInterval = 15

    /// Every write goes through a temp file in the same folder, so a crash never leaves a truncated CSV. Later
    /// writes replace the file (rename); the first one hard-links the temp file to the new name, which fails if
    /// the name exists (`fileWriteFileExists`) instead of overwriting.
    public static let fileWriter: Writer = { data, url, createNew in
        if !createNew {
            try data.write(to: url, options: .atomic)
            return
        }
        let temp = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).tmp")
        try data.write(to: temp)
        defer { unlink(temp.path) }
        if link(temp.path, url.path) != 0 {
            let code = errno
            throw code == EEXIST ? CocoaError(.fileWriteFileExists) : CocoaError(.fileWriteUnknown)
        }
    }

    private let pdf: URL
    private let timeZone: TimeZone
    private let exists: (URL) -> Bool
    private let writer: Writer
    public private(set) var fileURL: URL?
    private var lastContent: String?
    private var lastAttempt: Date?
    private var failureLogged = false

    public init(
        pdf: URL,
        timeZone: TimeZone = .current,
        exists: @escaping (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) },
        writer: @escaping Writer = TimingsLogSession.fileWriter
    ) {
        self.pdf = pdf
        self.timeZone = timeZone
        self.exists = exists
        self.writer = writer
    }

    /// Forgets the current file: the next write starts a new session with a new file name.
    public mutating func endSession() {
        fileURL = nil
        lastContent = nil
        lastAttempt = nil
        failureLogged = false
    }

    public mutating func update(rows: [SlideTimingsCSV.Row], enabled: Bool, trigger: Trigger, now: Date) -> Outcome {
        guard enabled, !rows.isEmpty else { return .skipped }
        if trigger == .periodic, let last = lastAttempt, now.timeIntervalSince(last) < Self.periodicInterval {
            return .skipped
        }
        let content = SlideTimingsCSV.render(rows)
        if let url = fileURL, content == lastContent {
            lastAttempt = now
            return .unchanged(url)
        }
        lastAttempt = now
        let data = Data(content.utf8)
        do {
            if let url = fileURL {
                try writer(data, url, false)
                lastContent = content
                return .wrote(url, isFirst: false)
            }
            var created: URL?
            var lastError: Error = CocoaError(.fileWriteUnknown)
            for _ in 0..<5 {
                let url = SlideTimingsCSV.fileURL(forPDF: pdf, date: now, timeZone: timeZone, exists: exists)
                do {
                    try writer(data, url, true)
                    created = url
                    break
                } catch let error as CocoaError where error.code == .fileWriteFileExists {
                    lastError = error  // taken between the check and the write: pick again
                }
            }
            guard let url = created else { throw lastError }
            fileURL = url
            lastContent = content
            return .wrote(url, isFirst: true)
        } catch {
            let shouldLog = !failureLogged
            failureLogged = true
            return .failed(message: error.localizedDescription, shouldLog: shouldLog)
        }
    }
}
