# Lectern - Implementation Plan

Native macOS PDF presenter (pdfpc replacement). Swift 6.4 / Xcode 27 / macOS 26 arm64, SwiftPM only, AppKit + PDFKit + AVKit, no third-party packages.

## 0. Verified facts and decisions

- `swift --version`: Apple Swift 6.4, target arm64-apple-macosx26.0. `ffmpeg` and `typst` are in `/opt/homebrew/bin`.
- **Test framework: Swift Testing works** with plain `swift test` (verified with a throwaway package in the scratchpad: `import Testing`, `@Test`, `#expect` ran and passed; Testing Library 2084). Use Swift Testing (`import Testing`) for all tests. XCTest is also available, but do not mix without a reason. Tests needing AppKit/PDFKit objects must still run headless (no windows).
- Tools-version: `// swift-tools-version:6.0`, `platforms: [.macOS(.v14)]`, Swift language mode 6 (strict concurrency) on all targets.
- Real deck for QA: `/Users/rubens/projects/masters/thesis/defense/main.pdf` (100 pages, 453.5x283.5 pt = 16:10, so letterboxing matters) with `main.pdfpc` (format 2, only idx 10 has a note, labels repeat: idx 51 and 52 both "52"). Read-only; never copy it into the repo (fixtures are generated instead).
- Only one physical screen on the dev machine, so automated QA runs windowed. Two-screen behaviour is covered by pure-logic unit tests (ScreenManager decision function) and manual checklist items.

### Behaviour decisions (resolving ambiguities in the brief)

1. **Navigation is by physical page** (every PDF page, including overlay/build pages, is shown to the audience). Pages with `hidden: true` in pdfpc are skipped by next/prev and by `g` (jumping to a hidden page lands on the nearest following visible page). Home/End go to first/last visible page.
2. **Overlay model.** The effective overlay is derived in one place (`PdfpcDocument.derivedOverlays`): real Touying output has `overlay: 0` on every page and marks build pages only by a repeated label, so (pdfpc's own rule) a page whose non-empty label equals the previous page's label gets `max(pdfpc.overlay, previous + 1)`. A page with effective overlay 0 starts a new logical slide; following pages with overlay > 0 belong to it (`forcedOverlay` is parsed and stored but treated the same). The derived values feed both `OverlayMap` and `NotesProvider`. `OverlayMap` derives `logicalSlideStart(of:)`, `logicalSlideEnd(of:)`, `nextLogicalSlide(after:)`, `previousLogicalSlide(before:)`.
3. **Next-slide preview** = the next *visible physical page* (so the speaker sees the next build). Extra keys (documented in README): Shift+Right / Shift+Down = jump to next logical slide (skip remaining overlays), Shift+Left / Shift+Up = start of previous logical slide. With no pdfpc data every page is `overlay == 0`, so both behaviours are identical.
4. **Slide counter** shows `label / total` where `label` is the current page label and `total` is the page count. If the label differs from `idx+1`, show `label (p idx+1) / total`. The label of repeated labels is therefore unambiguous.
5. **Label precedence:** pdfpc `label` (non-empty) > PDF page label (`PDFPage.label`) > `String(idx+1)`.
6. **Notes precedence (per page):** pdfpc `note` for that idx; else, even when a pdfpc file exists, the concatenation of `/Contents` of PDFAnnotation of type Text (and Popup parents) on that page, in reading order (top to bottom); else, if the page is an overlay (derived `overlay > 0`), the note of the nearest previous page in the same logical slide; else empty string. Rendered as plain text (`disableMarkdown` is ignored; markdown shown raw).
7. Parsing pdfpc is **tolerant**: unknown keys ignored, missing keys default, `pages` entries with bad types skipped, `idx` out of range ignored, file unreadable/invalid JSON gives `nil` and a log line (never a crash). Optional keys parsed: `duration` (minutes), `endTime`, `lastMinutes`, `noteFontSize`, `savedSlide`. `duration` seeds the timer's target display (elapsed vs. target is shown as secondary text, optional); `noteFontSize` seeds the notes font size; `savedSlide` is ignored unless `--page` absent and decision made in M5 (default: ignored).
8. **Video link detection:** for each page, scan `page.annotations` of subtype `/Link`. Candidate targets, in order: `PDFActionURL.url`, `PDFActionRemoteGoTo` (`url`); launch actions (`/Launch` with `/F`) may not be exposed by PDFKit, so read them via `CGPDFDocument` dictionary parsing in `PdfLinkScanner` (fallback path). A target is a video if its path extension is in `{mp4, m4v, mov}`; `webm`/`mkv` are recognised but reported as "unsupported" (badge, no playback). Resolution: `file:///abs/path`, `file:rel/path` (opaque-path file URL; exact Typst encoding to be verified against the fixture PDF in the first WP2.2 spike), bare relative `assets/demo.mp4`, percent-encoded paths; all relative forms resolve against the PDF's directory. `http(s)` targets are never played (v1: ignored).
9. **Video playback:** ONE `AVPlayer` per active video with TWO `AVPlayerLayer`s (audience layer + presenter layer) both attached to the same player. This gives perfect sync with no clock-drift code, and audio comes out once (system default output; the presenter layer has no audio path). "Presenter muted" is therefore satisfied by construction; the plan still exposes `isMuted` for the `m` toggle (not required). Fallback if layer sharing misbehaves: two players, presenter muted, drift-corrected every 250 ms (>150 ms drift => seek). Video starts on click of the link rect (either window) or `v`; `v` again stops/hides it. Page change stops the video. Space/arrows keep navigating (not play/pause) to keep clicker semantics.
10. **Timer:** `TimerModel` (pure, injectable clock): states `idle/running/paused`, `start()`, `pause()`, `toggle()`, `reset()`, `elapsed(at:)`. Starts automatically on first slide change away from page 0 is NOT done; user presses `p` (or clicks Start). `p` toggles start/pause. Reset via button and `Cmd+R`.
11. **Quit:** `q`/`Esc` => if presenting (audience window is full-screen on a display, or timer running) show an `NSAlert` "Quit presentation?" (Return = Quit, Esc = Cancel). In windowed mode with the timer not running, quit immediately. `Esc` is identical to `q`; `f` is the only full-screen toggle. Cmd+Q uses the same confirm path.
12. **Go-to:** `g` enters a goto buffer (HUD text "Go to: 12_" shown in presenter window and a small badge on audience? only presenter). Digits append, Backspace deletes, Enter commits (interpreted as *page label* first, else 1-based page number, else ignored with beep), Esc cancels the buffer (not quit). Any other key cancels.

## 1. Architecture

### 1.1 Package layout

```
lectern/
  Package.swift
  Makefile
  README.md
  PLAN.md
  .gitignore                    (.build, build/, *.xcodeproj, .DS_Store)
  Resources/Info.plist          (template; bundle script substitutes version)
  Resources/AppIcon.icns        (generated by scripts/make-icon.sh via sips/iconutil from a CoreGraphics-drawn PNG; M5)
  scripts/make-fixtures.sh
  scripts/bundle.sh             (executable -> build/Lectern.app, plist, icon, ad-hoc codesign)
  scripts/lectern               (CLI shim: `open -a`-less wrapper, see 1.8)
  Sources/LecternCore/          (library: no AppKit window code; may import Foundation, PDFKit, CoreGraphics)
  Sources/Lectern/              (executable: AppKit/AVKit)
  Tests/LecternCoreTests/
  TestFixtures/                 (typst source, assets, generated pdf/pdfpc/mp4)
```

Targets: `LecternCore` (library), `Lectern` (executableTarget, depends on LecternCore), `LecternCoreTests` (testTarget, depends on LecternCore). An optional `LecternTests` for AppKit-dependent tests is avoided: AppKit logic stays thin and is verified by the QA hook.

### 1.2 LecternCore (pure logic; every file unit-tested)

| File | Types / API | ~Lines |
|---|---|---|
| `LaunchOptions.swift` | `struct LaunchOptions: Equatable, Sendable { var pdfPath: String?; var windowed: Bool; var page: Int?; var qaScript: [QAStep]?; var qaOut: URL?; var qaQuitWhenDone: Bool }`; `static func parse(_ args: [String]) throws(LaunchError) -> LaunchOptions`; `LaunchError` (`.unknownFlag`, `.missingValue`, `.badPage`), `static var usage: String`. Accepts `--windowed`, `--page N` / `--page=N`, positional PDF, `-psn_*` (ignored), `-NS*` pairs (ignored), `--help`, `--version`. Hidden: `--qa-script`, `--qa-out`, `--qa-quit`. | 120 |
| `QAScript.swift` | `enum QAStep: Equatable, Sendable { case key(String), page(Int), wait(Int), shot(String?), state(String?), quit }`; `QAScript.parse("next,next,b,v,shot:s1") throws -> [QAStep]`. Bare words `next prev first last` etc. map to `.key`. | 80 |
| `PdfpcDocument.swift` | `struct PdfpcPage { idx, label: String?, overlay: Int, forcedOverlay: Bool, hidden: Bool, note: String? }`; `struct PdfpcDocument { format: Int; disableMarkdown: Bool; pages: [Int: PdfpcPage]; duration: Double?; noteFontSize: Double?; lastMinutes: Double?; endTime: String?; savedSlide: Int? }`; `static func parse(data: Data) -> PdfpcDocument?`; `static func sidecarURL(forPDF: URL) -> URL` (`deck.pdf` -> `deck.pdfpc`); `static func load(forPDF:) -> PdfpcDocument?`. Uses `JSONSerialization` (tolerant), not strict `Codable`. | 150 |
| `PageLabels.swift` | `struct PageLabelProvider: Sendable { init(pageCount:, pdfpc:, pdfLabels: [String?]) ; func label(at:) -> String; func index(forLabel:) -> Int? }` (first match for repeated labels, then second, via `indices(forLabel:)`). | 70 |
| `OverlayMap.swift` | `struct OverlayMap { init(overlays:[Int], hidden:[Bool]); logicalSlideStart(of:), logicalSlideEnd(of:), nextVisible(after:), previousVisible(before:), nextLogical(after:), previousLogical(before:), firstVisible, lastVisible, nearestVisible(atOrAfter:) }` | 110 |
| `Navigator.swift` | `struct Navigator: Equatable { private(set) var current: Int; let map: OverlayMap; let pageCount }`; mutating `next()`, `previous()`, `first()`, `last()`, `nextLogical()`, `previousLogical()`, `go(to:)`; `var preview: Int?` (next visible page or nil at end); each mutator returns `Bool` moved. Pure value type. | 90 |
| `KeyCommand.swift` | `enum KeyCommand: Equatable, Sendable { next, previous, nextLogical, previousLogical, first, last, gotoPage(String), swapScreens, toggleBlackout, toggleFullscreen, toggleTimer, resetTimer, notesLarger, notesSmaller, toggleVideo, quit, none }`; `struct KeyInput { characters: String; keyCode: UInt16; shift, command, option, control: Bool }`; `struct KeyMapper { mutating func handle(_ input: KeyInput) -> KeyCommand; var gotoBuffer: String? }` containing the `g`-number-Enter state machine and clicker keycodes (123 left, 124 right, 125 down, 126 up, 115 home, 119 end, 116 pgup, 121 pgdn, 49 space, 53 esc, 36/76 return). Modifiers: Cmd/Ctrl/Opt-bearing keys return `.none` (let menu handle). | 140 |
| `TimerModel.swift` | `struct TimerModel { state; start(at:), pause(at:), toggle(at:), reset(); elapsed(at: Date) -> TimeInterval }` plus `static func format(_: TimeInterval) -> String` (`H:MM:SS` or `MM:SS`). | 60 |
| `NotesProvider.swift` | `protocol NotesSource { func note(forPage: Int) -> String }`; `struct PdfpcNotes`, `struct AnnotationNotes` (takes `[Int: [NoteAnnotation]]` prefetched by app on main), `struct CompositeNotes`; `NotesProvider.make(pdfpc:, annotationNotes:, overlayMap:)`. | 90 |
| `PdfAnnotationExtractor.swift` | PDFKit-bound (imports PDFKit, not AppKit views): `static func textNotes(from: PDFDocument) -> [Int: String]` and `static func videoLinks(from: PDFDocument) -> [Int: [RawLink]]` (reads `PDFAnnotation.subtype`, `.action`, `.contents`, `.bounds`; launch-action fallback via `CGPDFDocument`). Must be called on the main thread (PDFDocument is non-Sendable). | 140 |
| `VideoLinkResolver.swift` | `struct RawLink { page: Int; bounds: CGRect; target: String }`; `struct VideoLink: Sendable { page: Int; rectInPage: CGRect; url: URL; exists: Bool }`; `enum VideoLinkResolver { static func resolve(raw: String, pdfURL: URL, fileExists: (URL) -> Bool) -> ResolvedTarget }` where `ResolvedTarget` is `.video(URL, exists: Bool) / .notVideo / .unsupportedScheme`. Pure string/URL logic: unit-testable with no PDF. | 110 |
| `ScreenPlanner.swift` | `struct ScreenInfo: Equatable { id: Int; frame: CGRect; isMain: Bool }`; `enum ScreenPlanner { static func plan(screens:, windowed: Bool, swapped: Bool) -> Plan }`; `Plan { audienceScreen: Int?; presenterScreen: Int; audienceFullscreen: Bool }`: with 1 screen or `--windowed` => windowed mode, with 2+ => audience fullscreen on the non-main screen (or main if swapped). Pure, tested. | 60 |
| `SpeechEstimate.swift` | (added later) `SpeechEstimator` (words / wpm + punctuation pauses, margin), `DeckSpeech` (per logical slide, video time, projected end), `SpeechReadout` (bar texts); `--wpm`, `--margin` in `LaunchOptions`. See README "Speaking-time estimates". | 200 |
| `Geometry.swift` | `fitRect(content: CGSize, in: CGRect) -> CGRect` (letterbox), `rectOnView(pageRect:, pageSize:, viewFit: CGRect) -> CGRect` (PDF page coords, origin bottom-left, to view coords) used by video overlay + link hit testing; `pixelSize(forViewSize:, scale:)`. | 60 |

Total core ~1300 lines + ~900 lines of tests.

### 1.3 Lectern app target (AppKit)

| File | Responsibility | ~Lines |
|---|---|---|
| `main.swift` | Parses `CommandLine.arguments` via `LaunchOptions.parse`; `--help`/`--version` print and exit before touching AppKit; `NSApplication.shared`, `setActivationPolicy(.regular)`, installs `AppDelegate`, `app.run()`. | 40 |
| `AppDelegate.swift` | `@MainActor`. `applicationDidFinishLaunching`: builds menu, opens CLI file if given, else shows open panel only if no document opened by `application(_:open:)` within a short grace (use `applicationShouldOpenUntitledFile` => false; show a small "Open a PDF" window / NSOpenPanel after the first runloop turn if nothing opened). `application(_:open:)` (`[URL]`) and `application(_:openFile:)`. `activate(ignoringOtherApps: true)`. `applicationShouldTerminateAfterLastWindowClosed` => true. `applicationShouldTerminate` uses the quit-confirm logic. | 160 |
| `MainMenu.swift` | Programmatic menu: App (About, Quit Cmd+Q), File (Open Cmd+O, Close), View (Toggle Full Screen `f`... via key handler not menu key equivalent, Swap Screens, Black Out, Notes +/-), Timer (Start/Pause, Reset), Window. Items carry no single-letter key equivalents (those go through `KeyHandler`, which must work with either window key). | 120 |
| `PresentationController.swift` | `@MainActor final class PresentationController`: owns `Deck` (document, labels, notes, overlayMap, videoLinks), `Navigator`, `TimerModel`, flags (`blackout`, `notesFontSize`, `videoActive`, `swapped`, `isFullscreen`), `RenderCache`. `func perform(_ cmd: KeyCommand)`. Observers: `protocol PresentationObserver: AnyObject { @MainActor func presentationDidChange(_ s: PresentationState, change: Change) }` with `struct PresentationState: Equatable` (current, preview, label, total, notes, blackout, timer snapshot, videoLink for current page, notesFontSize). Observers are held weakly; both window controllers register. | 280 |
| `Deck.swift` | `@MainActor struct Deck`: `init(url:) throws` loads `PDFDocument`, pdfpc sidecar, annotation notes, video links (extracted once on main at load: pages x annotations), exposes `pageCount`, `pageSize(at:)`, `label(at:)`, `note(at:)`, `videoLinks(at:)`. | 110 |
| `ScreenManager.swift` | Wraps `NSScreen.screens` -> `[ScreenInfo]`, observes `NSApplication.didChangeScreenParametersNotification`, applies `ScreenPlanner.plan` by moving/sizing both windows; full-screen on the audience display uses a borderless window at `.screenSaver`-free level `.normal`+`NSWindow.CollectionBehavior.fullScreenPrimary` is NOT used for the audience (Spaces animation, steals presenter screen); instead a borderless `NSWindow` with frame = target screen frame, level `.mainMenu + 1` hidden menu bar impact: `NSApp.presentationOptions = [.hideDock, .hideMenuBar]` only when audience is full-screen on the *main* screen. Presenter `f` toggles native full screen (`toggleFullScreen`) in windowed mode. | 170 |
| `KeyHandler.swift` | `@MainActor final class KeyHandler`: installs `NSEvent.addLocalMonitorForEvents(matching: .keyDown)` (works for either window, and for key repeat), converts to `KeyInput`, feeds `KeyMapper`, calls `controller.perform`. Returns `nil` (swallowed) when mapped, else the event. Also `NSApplication` subclass `LecternApplication.sendEvent` is NOT used (monitor is enough; see risk R2). | 90 |
| `PageRenderer.swift` | `actor PageRenderer`: owns its own `CGPDFDocument` opened from URL (never shared with main-thread `PDFDocument`). `func render(page: Int, pixelSize: PixelSize) -> RenderedPage?` draws into a `CGContext` (sRGB, premultiplied, white fill, aspect-fit, `CGPDFPage.getDrawingTransform(.cropBox, ...)`), returns `RenderedPage` (`@unchecked Sendable` wrapper around an immutable `CGImage`). Two renderer instances (current/prefetch) to allow parallelism. | 130 |
| `RenderCache.swift` | `@MainActor final class RenderCache`: key `(page, pixelW, pixelH)`; `func image(page:, size:) -> CGImage?` (sync hit) and `func request(page:, size:, completion:)`; prefetch policy: on page change request `current`, then `next`, `prev` for each registered view size (distinct sizes of audience, presenter-current, presenter-next); LRU eviction bounded by bytes (default 192 MB) and by pages (keep window +-2 around current); cancels stale `Task`s. Exposes `stats` (hits, misses, bytes) for QA state dump. | 170 |
| `SlideView.swift` | `NSView` (layer-backed, `layer.contents = CGImage`, `contentsGravity = .resizeAspect`, black background; `contentsScale = window.backingScaleFactor`). `var pageIndex`, `var blackedOut`. Handles `viewDidChangeBackingProperties` and `setFrameSize` by re-requesting renders (debounced 80 ms); while the right-resolution image is pending shows the previous/lower-res image scaled (no flash). Hit-tests video link rects (mouse down -> `onLinkClick`). Hosts overlay sublayer for video. | 200 |
| `AudienceWindowController.swift` | Borderless/titled `NSWindow` (titled when windowed, resizable, 16:10 default 960x600 at second location; borderless full-screen when presenting), content = `SlideView`, black. `canBecomeKey` true. Cursor hidden when fullscreen + idle (`NSCursor.setHiddenUntilMouseMoves`). | 110 |
| `PresenterWindowController.swift` | Titled window "Lectern - deck name". Layout via `NSStackView`/Auto Layout: left column current `SlideView` (60% width, aspect locked to page), right column: next `SlideView` (top), notes `NSScrollView`+`NSTextView` (read-only, selectable, font size adjustable, `isEditable=false`), bottom bar: slide counter label, timer label + Start/Pause/Reset buttons, clock label (`HH:mm`, updated by 1 s `Timer` in `.common` mode), blackout/video indicators, goto HUD. Header shows "Next: label". | 330 |
| `PresenterViews.swift` | `ClockTimerView`, `CounterLabel`, `GotoHUD`, `StatusBadge` small NSView subclasses to keep the controller short. | 140 |
| `VideoOverlayController.swift` | `@MainActor`: given `VideoLink`, builds one `AVPlayer` + two `AVPlayerLayer`s (one added to audience SlideView overlay, one to presenter current-SlideView overlay), each placed at `Geometry.rectOnView(...)`, re-laid-out on resize via `layoutSublayers`. `start()`, `stop()`, `toggle()`; end-of-video => stays on last frame until stop (or optionally loops: no). Missing file => `MissingVideoBadge` (small "video missing" NSTextField-style badge over link rect + log) and `start()` is a no-op. Audience layer mirrors full audio; observers for `AVPlayerItem.status == .failed` show the badge. | 220 |
| `QAHarness.swift` | Hidden automation (see 1.6). | 220 |
| `Log.swift` | `os.Logger` category helpers + `qaPrint` (stdout lines prefixed `LECTERN-QA:`). | 30 |

App target ~2400 lines. Hard rule: no AppKit in LecternCore, no business logic in views (views only send `KeyCommand`s or mouse events to the controller).

### 1.4 Concurrency (Swift 6 strict)

- `PresentationController`, all views/controllers, `RenderCache`, `VideoOverlayController`, `KeyHandler`, `Deck` are `@MainActor`. Core value types are `Sendable` structs.
- **PDF thread-safety:** PDFKit `PDFDocument`/`PDFPage` are used only on the main actor (page count, labels, annotations, text, sizes, extracted once at load). Rendering never touches that document: `PageRenderer` is an `actor` owning a separate `CGPDFDocument` (thread-safe for read-only drawing on distinct instances; each actor instance is serial). The rendered `CGImage` crosses the isolation boundary inside `RenderedPage: @unchecked Sendable` (immutable after creation). This avoids `PDFDocument` threading hazards and Sendable errors. Spike in WP3.2: confirm CGPDFPage rendering matches PDFKit visually on fixture (links/annotations not drawn is expected: slides only; check transparency, fonts, embedded images). Fallback: render via `PDFPage.draw(with:to:)` on a second `PDFDocument(url:)` owned by the actor.
- No `DispatchQueue.main.async` sprinkling; use `Task { @MainActor in }` and `await`. Timers: `Timer.scheduledTimer` on main (`MainActor.assumeIsolated` inside callback) or `AsyncStream`-less simple Timer in `.common` run-loop mode so it keeps ticking during menu tracking.
- `NSEvent` monitor closure is `@Sendable`-nonisolated; hop with `MainActor.assumeIsolated` (monitor fires on main).

### 1.5 Memory and performance bounds

- Render at `viewPixelSize = bounds * backingScaleFactor` (capped to 4096 on the long edge) so Retina and 4K projector are crisp. Page 453.5x283.5 pt at 3840x2400 = ~37 MB per image; budget 192 MB => ~5 audience-size images + small presenter images. Window: current, next, prev, and next+1 for each size. LRU eviction by bytes. Sizes unchanged on resize are debounced (80 ms) and old-size images evicted first.
- Page switch path: synchronous cache hit sets `layer.contents` (no rendering on main). Target: key press to pixels < 16 ms when prefetched; cold render < 150 ms for typical slides. QA records timings in state dump (`lastSwitchMs`).
- Load: `PDFDocument(url:)` is lazy; video link and annotation scan over 100 pages should stay < 200 ms (measure; if worse, scan lazily per page and cache).

### 1.6 QA hook (hidden, not in `--help`)

Flags (parsed by `LaunchOptions`): `--qa-script "<steps>"`, `--qa-out DIR`, `--qa-quit` (quit when script finishes; implied by `quit` step).
Steps (comma-separated): `next prev first last` (key equivalents), `page:N` (1-based go-to), `key:<char>` (injects through the SAME `KeyMapper`/`perform` path as real keys, e.g. `key:b`, `key:v`, `key:+`, `key:g`, `key:1`, `key:2`, `key:enter`), `wait:<ms>`, `shot[:name]`, `state[:name]`, `quit`.
Behaviour: after windows are shown and first render completes, the harness runs steps on the main actor with `await` pauses. `shot:name` writes `OUT/name-audience.png` and `OUT/name-presenter.png` using `contentView.bitmapImageRepForCachingDisplay(in:)` + `cacheDisplay(in:to:)` (PNG, Retina pixels), and `state:name` (also implied by `shot`) writes `OUT/name.json`: `{page, label, total, note, blackout, videoActive, videoTime, videoRate, videoMuted(audience/presenter), videoMissing, timerState, timerElapsed, notesFontSize, gotoBuffer, windows:{audience:{id,frame,fullscreen}, presenter:{...}}, cache:{hits,misses,bytes}, lastSwitchMs}`. It also prints `LECTERN-QA: windows audience=<windowNumber> presenter=<windowNumber>` to stdout at startup, so a separate process can run `screencapture -l <id> out.png` (windows must stay on-screen and ordered front, `sharingType = .readOnly`, which is the default; do not set `.none`).
Caveat: `cacheDisplay` does not capture `AVPlayerLayer` video content reliably; QA verifies video via the state JSON (`videoRate > 0`, `videoTime` advancing between two `state` steps) and, for pixels, via `screencapture -l`. The video overlay controller exposes a debug "tint" so the overlay rect can also be proven in `cacheDisplay` output (border drawn by a plain CALayer in QA mode: `qaOutlineVideoRect`).
No keyboard access, no screen-recording permission needed for the `shot` path.

### 1.7 Opening documents

- CLI: `Lectern.app/Contents/MacOS/Lectern deck.pdf --windowed --page 5` works directly (path resolved against cwd, tilde expanded). `scripts/lectern` shim (`make install` copies it to `~/.local/bin/lectern` only if that directory exists, otherwise prints instructions) runs `exec "$APP/Contents/MacOS/Lectern" "$(abs path)" ...` in the background with `&` and `disown` so the shell returns.
- Info.plist: `CFBundleIdentifier` `local.rubens.lectern`, `CFBundleName` Lectern, `CFBundleExecutable` Lectern, `LSMinimumSystemVersion` 14.0, `NSHighResolutionCapable` true, `NSPrincipalClass` NSApplication, `CFBundleIconFile` AppIcon, `CFBundleDocumentTypes` = PDF (`com.adobe.pdf`, role Viewer, `LSHandlerRank` Alternate), `NSSupportsAutomaticTermination` false.
- `application(_:open:)` can arrive before or after `didFinishLaunching`; `AppDelegate` queues URLs and a CLI `--page`/`--windowed` apply to the first document only. Only one presentation at a time: opening a second PDF replaces the current one (after quit-confirm if timer running).

### 1.8 Build and tooling

- `make build` (`swift build -c release`), `make app` (build + `scripts/bundle.sh`: copy `.build/release/Lectern` to `build/Lectern.app/Contents/MacOS/`, copy `Resources/Info.plist` and icon, `codesign --force --deep -s - build/Lectern.app`), `make install` (copy to `~/Applications/Lectern.app` via `ditto`), `make test` (`swift test`), `make fixtures` (`scripts/make-fixtures.sh`), `make clean` moves `build/` and `.build/` to `$TMPDIR` (no `rm -r`).
- `scripts/make-fixtures.sh` (idempotent; `set -euo pipefail`; checks `ffmpeg`, `typst`):
  1. `ffmpeg -y -f lavfi -i testsrc2=size=640x360:rate=30 -f lavfi -i sine=frequency=440 -t 4 -c:v libx264 -pix_fmt yuv420p -c:a aac -shortest TestFixtures/assets/demo.mp4` (tiny, a visible counter, with sound).
  2. `typst compile TestFixtures/deck.typ TestFixtures/deck.pdf` where `deck.typ` has 8 pages at 16:10 (`#set page(width: 453.5pt, height: 283.5pt)`): title, a bullet slide, three overlay-style pages (same title, content built up), a slide with `#link("assets/demo.mp4")[Play demo]` over a coloured box, a slide linking to missing `assets/missing.mp4`, a final slide. Typst page labels via `#set page(numbering: "1")` (so PDF page labels exist) and one page with repeated numbering reset using `counter(page).update(...)` if labels are emitted; otherwise the pdfpc sidecar supplies labels.
  3. Writes `TestFixtures/deck.pdfpc` (committed as a plain file; the script only verifies it exists, or copies it from `TestFixtures/src/deck.pdfpc`): pdfpcFormat 2 with overlays (pages 3-5: overlay 0,1,2), a hidden page, a repeated label, notes with `\n\n` paragraphs and unicode, and a note only on some pages.
  4. Annotation-notes fixture: `TestFixtures/noted/noted.pdf` produced by `scripts/make-annotated-pdf.swift` (run with `swift scripts/make-annotated-pdf.swift`; PDFKit adds Text annotations to a copy of deck.pdf; no sidecar). Unit tests build their own in-memory annotated PDFs. Generated artifacts (`*.pdf`, `*.mp4`) are committed so `swift test` and QA work without typst/ffmpeg.
  5. Link-form variants: `deck-linkforms.pdf` (relative path, `file:` relative, `file:///abs`), the absolute path injected with `typst compile --input abs=...`; covered by resolver tests plus an extractor test that opens the PDF.
- Fixture verification step (M1): `pdfinfo`-free check via a Swift test that opens `deck.pdf` and asserts page count 8 and >= 2 link annotations.

## 2. Milestones and work packages

Two developers: **Dev A** and **Dev B**, each in their own git worktree/branch. File sets are DISJOINT within a milestone; cross-package contracts are the type signatures listed in section 1. The orchestrator merges at milestone end and runs `swift build && swift test`. No work package edits a file owned by another.

### M1 - Skeleton, parsing, navigation (foundation)

- **WP1.1 (Dev A, FIRST, ~30 min, blocks everything)**: `Package.swift` (3 targets, Swift 6 mode, `swiftSettings: [.enableUpcomingFeature...]` none needed), `.gitignore`, `Makefile` (all targets stubbed to work: `build`, `app`, `install`, `test`, `fixtures`, `clean`), `scripts/bundle.sh`, `Resources/Info.plist`, stub `Sources/Lectern/main.swift` (prints version), stub `Sources/LecternCore/Version.swift`, stub test `Tests/LecternCoreTests/SmokeTests.swift`. DoD: `swift build`, `swift test`, `make app` produce `build/Lectern.app` that `codesign -v` accepts and `open`s with a Dock icon (empty app OK).
- **WP1.2 (Dev A, after 1.1)**: `scripts/make-fixtures.sh`, `scripts/make-annotated-pdf.swift`, everything under `TestFixtures/` (`deck.typ`, `deck.pdf`, `deck.pdfpc`, `assets/demo.mp4`, `noted/noted.pdf`), `Tests/LecternCoreTests/FixtureTests.swift`. DoD: `make fixtures` idempotent; fixture test passes.
- **WP1.3 (Dev B, after 1.1)**: `LaunchOptions.swift`, `QAScript.swift`, `KeyCommand.swift`, `TimerModel.swift`, + tests `LaunchOptionsTests`, `QAScriptTests`, `KeyMapperTests`, `TimerModelTests`. DoD: tests cover `--page=3`, `--page 0` error, unknown flag, missing PDF arg, `-psn_0_123` ignored, key table incl. `g 1 2 Enter`, `g` + Esc cancel, modifiers pass-through, `+` with and without shift (keyCode 24/69), timer pause/resume accumulation.
- **WP1.4 (Dev B, after 1.3 or in parallel, own files)**: `OverlayMap.swift`, `Navigator.swift`, `Geometry.swift`, `ScreenPlanner.swift`, tests `NavigatorTests`, `OverlayMapTests`, `GeometryTests`, `ScreenPlannerTests`. DoD: hidden pages skipped, overlay groups, end/start clamping, preview at last page = nil, letterbox math for 16:10 in 16:9 and 4:3 views, plan for 1/2/3 screens.

### M2 - Data model: pdfpc, labels, notes, video links

Depends on M1 merged (needs fixtures and OverlayMap).
- **WP2.1 (Dev A)**: `PdfpcDocument.swift`, `PageLabels.swift`, `NotesProvider.swift`, `PdfAnnotationExtractor.swift` (the `textNotes` half; Dev B must not touch this file, so `videoLinks` is placed in its own file below), tests `PdfpcDocumentTests` (real `main.pdfpc`-shaped string literal, trailing newline, unknown keys, missing `note`, wrong types, empty file, BOM), `PageLabelsTests`, `NotesProviderTests` (precedence, overlay inheritance, annotation fallback built via in-memory `PDFDocument` + `PDFAnnotation(bounds:forType:.text...)`).
- **WP2.2 (Dev B)**: `VideoLinkResolver.swift`, `PdfLinkScanner.swift` (`videoLinks(from: PDFDocument, pdfURL:)` incl. `CGPDFDocument` launch/GoToR fallback), tests `VideoLinkResolverTests` (relative, `file:` relative, `file:///abs`, percent-encoding, spaces, uppercase `.MP4`, `https://x/y.mp4` => ignored, `../up/x.mov`, missing file => `exists:false`, non-video ext), `PdfLinkScannerTests` (against `TestFixtures/deck.pdf`: finds the Typst link and its rect; confirms how Typst encodes the link (record in a test comment); missing-video link found with `exists:false`).
  Early spike (first hour): dump the Typst link annotation's action type via a tiny test to freeze the resolver inputs.

### M3 - Rendering and windows (first visible app)

Depends on M2 (Deck needs pdfpc/notes/video APIs) and M1 core. To parallelise, Dev B starts against the frozen `PresentationController` observer contract in 1.3.
- **WP3.1 (Dev A)**: `main.swift` (replace stub), `AppDelegate.swift`, `MainMenu.swift`, `Deck.swift`, `PresentationController.swift`, `KeyHandler.swift`, `ScreenManager.swift`, `Log.swift`. DoD: `Lectern deck.pdf --windowed` opens both windows (placeholder content ok if 3.2 not merged: uses `SlideView` stub protocol); keys drive `Navigator`; open via File > Open and `application(_:open:)` work; activation policy regular (Dock icon, window focused).
- **WP3.2 (Dev B)**: `PageRenderer.swift`, `RenderCache.swift`, `SlideView.swift`, `AudienceWindowController.swift`, plus a throwaway-free `RenderCacheTests`? (AppKit-bound: instead `Tests/LecternCoreTests` untouched; verify through QA `state` cache stats). DoD: slides render crisply, letterboxed black, window resize re-renders sharp, page switch from cache; spike result for CGPDFPage vs PDFKit drawn images recorded in the PR message.
Integration (orchestrator, end of M3): wire `SlideView` into controllers; run QA script `--qa-script "shot:a,next,shot:b" --qa-out ...`. (If QAHarness is not yet available, use manual screenshot via `screencapture -l`.)

### M4 - Presenter window, video, QA hook

Depends on M3 merged.
- **WP4.1 (Dev A)**: `PresenterWindowController.swift`, `PresenterViews.swift` (layout, notes view with font size, timer/clock/counter, goto HUD, indicators, Start/Pause/Reset buttons). DoD: all presenter requirements visible and consistent with controller state; notes scroll; `+`/`-` change size between 8 and 48 pt in steps of 2.
- **WP4.2 (Dev B)**: `VideoOverlayController.swift` and `QAHarness.swift`, plus changes confined to those two files (the controller call sites `PresentationController` already have forward stubs from WP3.1: `var videoHost: VideoHost?` protocol `VideoHost { func toggleVideo(); func startVideo(); func stopVideo(); var qaVideoState: VideoQAState }`, and `QAHarnessHost` protocol so no cross-file edits are needed). DoD: click on link rect and `v` both start playback in both windows; page change stops; missing file shows badge, no crash; QA harness produces PNG + JSON per section 1.6.
- Integration: orchestrator wires `AppDelegate` start of `QAHarness` if `LaunchOptions.qaScript != nil` (one-line change in WP3.1's file, performed by orchestrator or WP4.2 *after* A has merged).

### M5 - Polish, packaging, documentation, QA pass

- **WP5.1 (Dev A)**: `README.md` (usage, keys table, notes formats incl. pdfpc example and annotation fallback, video formats and link forms, QA flags), `scripts/lectern` shim, icon generator `scripts/make-icon.sh` + `Resources/AppIcon.icns`, `make install` polish, About panel.
- **WP5.2 (Dev B)**: performance pass (prefetch tuning, resize debounce), edge cases (0-page or encrypted PDF error alert, PDF with 1 page, `--page` out of range clamps with warning), screen hot-plug handling in `ScreenManager` (file ownership transfers to Dev B for this milestone), memory check.
- **WP5.3 (QA, no code ownership)**: runs the full checklist in section 3 on the real deck and fixtures, records evidence under `qa-evidence/` (not committed unless the orchestrator wants it).

Dependency summary: 1.1 -> {1.2, 1.3, 1.4}; M1 -> {2.1, 2.2}; M2 -> {3.1, 3.2}; M3 -> {4.1, 4.2}; M4 -> M5. 1.2 (fixtures) must land before 2.2 and 4.2 tests that read `TestFixtures/`.

## 3. Acceptance checklist

QA evidence is stored in `$TMPDIR/lectern-qa-YYYYMMDD/` with a log of commands and outputs. "QA script" means `build/Lectern.app/Contents/MacOS/Lectern <pdf> --windowed --qa-script "..." --qa-out DIR --qa-quit`.

| # | Requirement | Verification | Evidence |
|---|---|---|---|
| A1 | Builds with SwiftPM, no warnings-as-errors failures, Swift 6 strict concurrency | `swift build 2>&1` (full output) and `swift test` | Both outputs; zero errors; warnings listed |
| A2 | `make app` makes `build/Lectern.app` with Info.plist, ad-hoc signed | `make app`; `codesign -dv --verbose=2 build/Lectern.app`; `plutil -p build/Lectern.app/Contents/Info.plist` | Command output; shows `Signature=adhoc`, bundle id, document types |
| A3 | `make install` copies to `~/Applications/Lectern.app`; `make test`; `make fixtures` work | Run each; `ls -la ~/Applications/Lectern.app/Contents/MacOS` | Outputs |
| A4 | Test framework choice is Swift Testing and runs headless | `swift test` output lists Swift Testing tests, README mentions choice | Output |
| A5 | CLI parsing `lectern deck.pdf [--windowed] [--page N]` | Unit tests `LaunchOptionsTests`; live: launch with `--page 5` and QA `state` shows `page:5` | Test names passed; state JSON |
| A6 | File > Open, drag onto Dock icon, `application(_:open:)` | `open -a build/Lectern.app TestFixtures/deck.pdf` (exercises `application(_:open:)`); File > Open via `osascript` menu click or computer-use; drag-drop: manual check | Screenshot of windows with the deck; note which are manual |
| A7 | Dock icon, activation policy regular, app gets focus | `osascript -e 'tell application "System Events" to get name of every process whose background only is false'` includes Lectern while running; screenshot shows windows front; `LSUIElement` absent in plist | Command outputs + screenshot |
| A8 | Audience window: slide scaled to fit, black letterbox, full screen on external display | QA `shot` of audience at a non-16:10 window size (e.g. resize to 1000x700): PNG has black bars, slide centered, aspect preserved (check pixel rows/columns of bars are `#000`); `ScreenPlannerTests` for external-display choice. Real external display: manual item (not possible here), documented as such | PNG + test results |
| A9 | Presenter window shows current (large), next, notes, timer, clock, N/total | QA `shot` of presenter on `deck.pdf`; read PNG visually; `state` JSON | PNG + JSON |
| A10 | Single screen => two normal windows, no crash | Default launch on this machine with no `--windowed`: `state.windows` shows both non-fullscreen, both titled windows | JSON + screenshots |
| A11 | Keys: next (right/down/space/pgdn), prev (left/up/pgup), Home/End | `KeyMapperTests` for every keycode; QA `key:` steps drive pages (`state` after each) | Test output; JSON sequence |
| A12 | `g`+number+Enter jump; invalid input ignored; Esc cancels buffer | `KeyMapperTests` + QA `key:g,key:7,key:enter,state` => page 7; HUD visible in presenter shot while buffer open | Tests + shot |
| A13 | `s` swaps screens; `b` blackout; `f` full screen; `p` timer; `+`/`-` notes size; `q`/Esc quit with confirm; `v` video | `ScreenPlannerTests` (swap on 2 screens; no-op on 1 screen, no crash); QA shot after `key:b` shows black audience PNG (all pixels black) and presenter shows "BLACKED OUT" badge; `key:p` + two `state` steps show elapsed advancing then frozen; `key:+` notesFontSize increases; `f` toggles `fullscreen` in JSON (presenter window native FS; run last, verify returns); quit-confirm: `key:q` while timer running leaves app alive (alert visible in `screencapture`), without timer quits (exit code 0) | JSON/PNGs, process exit codes |
| A14 | Keys work whichever window is key | QA script runs with audience key window then presenter key window: add step `focus:audience` / `focus:presenter` (make that window key) before key steps; both give identical state | JSON |
| A15 | Clicker (page up/down, arrows) | Same keycodes as A11 (`KeyMapperTests`: keyCode 116/121/123/124/125/126) | Tests |
| A16 | Notes from pdfpc `<deck>.pdfpc` (format 2), plain text, scrollable, font size | Unit tests on `main.pdfpc` literal; live: `main.pdf` page 11 note appears in presenter shot (`state.note` contains "Why replace the log-likelihood", multi-paragraph); `+`/`-` change | Tests + PNG |
| A17 | Fallback to PDF text annotations; no notes / no sidecar => no crash | `NotesProviderTests`; live with `TestFixtures/noted/noted.pdf` (note shown) and with a PDF without anything (empty notes pane, no crash) | Tests + JSON |
| A18 | Page labels: pdfpc > PDF labels > numbers; repeated labels ok | `PageLabelsTests`; live on `main.pdf`: pages idx 51 and 52 both show "52" in counter with `(p 52)` and `(p 53)` suffixes; deck.pdf labels | Tests + JSON |
| A19 | Overlay logic: skip hidden; logical slide jumps; preview = next visible page | `OverlayMapTests`, `NavigatorTests`; live on `TestFixtures/deck.pdf` (overlay pages 3-5, hidden page): QA `key:shift+right`-style steps (`nextLogical`, `prevLogical` step names) land on expected pages | Tests + JSON |
| A20 | Video: link rect plays inline in BOTH windows via AVPlayer; audience audio, presenter muted/synced; started by click or `v` | `VideoLinkResolverTests` + `PdfLinkScannerTests`; live QA on `deck.pdf` video page: `key:v, wait:1000, state, wait:1000, state` => `videoRate==1`, time advances; `videoLayers` count 2; audience player audible/presenter layer silent; pixel check via `screencapture -l <ids>` of both windows showing the moving test pattern differing between frames; click path: QA step `click:video` (synthesises hit-test on the link rect) | JSON + PNG from `screencapture` of both windows |
| A21 | Video link forms (relative `file:`, relative path, `file:///abs`) | `VideoLinkResolverTests` for all forms; live with `deck-linkforms.pdf` | Tests |
| A22 | Missing video: no crash, indicator | QA on missing-link page: `key:v` then `state` shows `videoMissing:true`, app alive, shot shows badge | JSON + PNG |
| A23 | Video stops on page change, no leaked players | `state` after `next` shows `videoActive:false`; memory not growing across 20 toggles (check `ps -o rss` before/after) | JSON + rss numbers |
| A24 | Fast switching, cached prefetch, crisp Retina | `state.lastSwitchMs` < 30 ms after prefetch on `main.pdf` over 20 `next` steps; presenter-current PNG at 2x pixel dimensions (`sips -g pixelWidth`); window resize triggers sharper image (compare PNG sizes) | JSON series + sips output |
| A25 | Memory bounded | Run `page:1 ... next x 99` on `main.pdf`; `ps -o rss -p <pid>` stays < ~600 MB; `state.cache.bytes` <= 192 MB | Numbers |
| A26 | Test fixtures present and reproducible | `make fixtures` twice, `git status` clean except timestamps allowed in pdf; `ffprobe` of demo.mp4 shows h264+aac 4 s | Outputs |
| A27 | QA hook works, hidden, no screen-recording permission | `lectern --help` does not mention `--qa-*`; QA script produces PNGs/JSON; `LECTERN-QA: windows ...` line printed and `screencapture -l <id>` produces a non-blank PNG | Outputs |
| A28 | README covers usage, keys, notes and video formats | Read README; each key in the requirement appears in a table; QA flags documented under "Testing" | README review |
| A29 | Quit confirm and exit | See A13; also Cmd+Q path; no zombie process after quit (`pgrep -x Lectern` empty) | Command output |
| A30 | Dock/Finder document type | `plutil -p` shows `CFBundleDocumentTypes` with `com.adobe.pdf`; `lsregister -dump` optional | Output |

Manual-only (document as such, cannot be automated here): real second display full-screen, drag onto Dock icon, hot-plugging a projector, physical clicker.

## 4. Risks and mitigations

| ID | Risk | Mitigation |
|---|---|---|
| R1 | Full-screen on the second screen: native `toggleFullScreen` creates a Space and can blank the other display ("Displays have separate Spaces") | Audience uses a borderless window sized to the target screen frame at a higher window level, not native full screen; native FS only for `f` in windowed rehearsal. Pure `ScreenPlanner` is tested; real-display behaviour is a manual check. Hide the cursor when idle. |
| R2 | Key handling with two windows; first responder swallowing keys (notes text view, buttons with Space) | Local `NSEvent` monitor processes keys before responder chain; presenter buttons set `refusesFirstResponder = true`; notes text view not editable; QA step `focus:` verifies both windows. Cmd-modified keys pass through to menus. |
| R3 | Key repeat / double-fire from clickers | Accept repeats for next/prev but throttle to one command per 30 ms; `go` buffer ignores repeats. |
| R4 | AVPlayerLayer shared by two windows: layers must be created per window, AVPlayer is one; layer geometry on resize; `cacheDisplay` will not show video | One player, two layers (see decision 9), geometry via `Geometry.rectOnView`; verify visually with `screencapture -l`; fallback two players + drift correction. |
| R5 | PDFKit not thread-safe; Swift 6 Sendable errors around `PDFDocument`, `CGImage`, `NSImage` | PDFKit on main only; rendering with an actor-owned `CGPDFDocument`; `RenderedPage` `@unchecked Sendable` wrapper reviewed once; no `NSImage` across threads. |
| R6 | CGPDFPage rendering differs from PDFKit rendering (blend modes, annotations) | Spike in WP3.2 comparing PNGs on `main.pdf` and fixtures; fallback to `PDFPage.draw` on actor-owned second `PDFDocument`. |
| R7 | Typst link encoding unknown (`file:assets/...` vs URI action vs GoToR) and PDFKit may not expose Launch actions | WP2.2 spike first; scanner has a `CGPDFDocument` fallback; resolver tolerates all listed forms; tests pin the observed encoding. |
| R8 | App launched from SwiftPM binary vs `.app`: Dock icon/focus and `application(_:open:)` only work in a bundle | Always QA from `build/Lectern.app`; CLI path in `main.swift` also activates (`NSApp.activate`). Ad-hoc signing changes on each build; no entitlements needed (no sandbox). |
| R9 | Retina crispness: wrong `contentsScale` or window moved between displays with different scale | Re-render on `viewDidChangeBackingProperties`; cache key includes pixel size; test by moving window (manual) and via `state` pixel sizes. |
| R10 | `cacheDisplay` of layer-backed views with `layer.contents` images may render blank | Use `bitmapImageRepForCachingDisplay` on the content view and verify early in WP4.2; alternative: render `CALayer` via `layer.render(in:)` or composite from the cached `CGImage` directly in the QA path; `screencapture -l` is the independent fallback. |
| R11 | Notes pane or timer consuming main thread causing laggy switches | Timer at 1 Hz; notes set only on page change; no per-frame layout. |
| R12 | Window ordering/QA from background processes: app may not become frontmost when launched from a script | `NSApp.activate(ignoringOtherApps: true)` after launch; QA harness calls `makeKeyAndOrderFront`; `open -a` preferred in docs. |
| R13 | Merge conflicts between developers | Disjoint file sets per WP; shared contracts frozen in section 1; orchestrator does integration edits (wiring) explicitly listed in the milestone. |

## 5. Definition of done

All A-items pass or are explicitly marked manual with a note; `swift build`, `swift test`, `make app`, `make test`, `make fixtures`, `make install` succeed from a clean checkout; README complete; no process left running after QA (`pgrep -x Lectern` empty).
