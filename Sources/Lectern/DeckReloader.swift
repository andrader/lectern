import AppKit
import LecternCore

/// Reloads the deck when its PDF or its pdfpc sidecar changes on disk (`typst compile`/`typst watch`).
///
/// Watching: a `DispatchSource` on the parent folder (files appearing, disappearing, being renamed over) and
/// one on each of the two files (writes in place, which do not touch the folder). A source follows an inode,
/// so after the file is replaced it is re-armed on the new one. A 1 s stat check backs this up in case an
/// event is missed. Every trigger only calls `check()`, which compares (inode, size, mtime) of both files
/// with what is shown; `ReloadDebouncer` decides when the change has been still long enough to try loading it.
///
/// A new deck that fails to load (half-written file, bad PDF) leaves the old one on screen; the attempt is
/// retried a few times with a short backoff, then left until the files change again. The shown deck itself is
/// held in memory (`Deck.data`), so nothing that happens to the file affects it.
@MainActor
final class DeckReloader {
    private weak var controller: PresentationController?
    private let pdfURL: URL
    private var debouncer: ReloadDebouncer
    private var folderSource: DispatchSourceFileSystemObject?
    private let pdfWatch = FileWatch()
    private let sidecarWatch = FileWatch()
    private var wakeTask: Task<Void, Never>?
    private var fallbackTimer: Timer?
    private var stopped = false

    init(controller: PresentationController) {
        self.controller = controller
        pdfURL = controller.deck.url
        debouncer = ReloadDebouncer(applied: controller.deck.loadedState)
    }

    func start() {
        let folder = pdfURL.deletingLastPathComponent().path
        let fd = open(folder, O_EVTONLY)
        if fd >= 0 {
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
            source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.check() } }
            source.setCancelHandler { close(fd) }
            source.resume()
            folderSource = source
        } else {
            Log.app.warning("cannot watch folder \(folder): errno \(errno); relying on the 1 s check")
        }
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        fallbackTimer = timer
        check()
    }

    func stop() {
        stopped = true
        folderSource?.cancel()
        folderSource = nil
        pdfWatch.cancel()
        sidecarWatch.cancel()
        wakeTask?.cancel()
        wakeTask = nil
        fallbackTimer?.invalidate()
        fallbackTimer = nil
    }

    // MARK: - Checking

    private func check() {
        guard !stopped else { return }
        let state = DeckFilesState.capture(pdf: pdfURL)
        let onChange: @Sendable () -> Void = { [weak self] in MainActor.assumeIsolated { self?.check() } }
        pdfWatch.arm(path: pdfURL.path, signature: state.pdf, onChange: onChange)
        sidecarWatch.arm(path: PdfpcDocument.sidecarURL(forPDF: pdfURL).path, signature: state.sidecar, onChange: onChange)

        switch debouncer.observe(state, now: ProcessInfo.processInfo.systemUptime) {
        case .idle:
            wakeTask?.cancel()
            wakeTask = nil
        case .wait(let delay):
            schedule(after: delay)
        case .attempt:
            attempt()
            check()  // it may have changed again meanwhile; a failure only returns `.wait`/`.idle`
        }
    }

    private func schedule(after delay: TimeInterval) {
        wakeTask?.cancel()
        wakeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(delay, 0.01)))
            guard !Task.isCancelled else { return }
            self?.check()
        }
    }

    private func attempt() {
        guard let controller else { return }
        let name = pdfURL.lastPathComponent
        do {
            let started = ContinuousClock.now
            let deck = try Deck(url: pdfURL, requireComplete: true)
            debouncer.attemptSucceeded()
            let old = controller.deck
            if ReloadPolicy.isContentIdentical(
                oldPDF: old.data, newPDF: deck.data, oldSidecar: old.sidecarData, newSidecar: deck.sidecarData)
            {
                Log.app.debug("\(name) changed on disk with identical content; not reloading")
                return
            }
            controller.replaceDeck(deck)
            let elapsed = ContinuousClock.now - started
            let ms = Int((Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15).rounded())
            Log.app.info("reloaded \(name) (\(deck.pageCount) pages) in \(ms) ms")
            printStderr("LECTERN: reloaded \(name) (\(deck.pageCount) pages) in \(ms) ms")
        } catch {
            if debouncer.attemptFailed(now: ProcessInfo.processInfo.systemUptime) {
                Log.app.warning("reload of \(name) failed: \(String(describing: error)); keeping the current deck")
                printStderr("lectern: reload of \(name) failed: \(error); keeping the current deck")
            }
        }
    }
}

/// A `DispatchSource` following one file. It is bound to an inode, so `arm` re-creates it when the path now
/// points to another file (atomic replace, delete and recreate) and drops it while the file does not exist.
private final class FileWatch: @unchecked Sendable {
    private var source: DispatchSourceFileSystemObject?
    private var inode: UInt64?

    func arm(path: String, signature: FileSignature?, onChange: @escaping @Sendable () -> Void) {
        guard let signature else {
            cancel()
            return
        }
        if source != nil, inode == signature.inode { return }
        cancel()
        let fd = open(path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .extend, .delete, .rename, .attrib, .link],
            queue: .main
        )
        source.setEventHandler(handler: onChange)
        source.setCancelHandler { close(fd) }
        source.resume()
        self.source = source
        inode = signature.inode
    }

    func cancel() {
        source?.cancel()
        source = nil
        inode = nil
    }
}
