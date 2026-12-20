# Lectern

Lectern is a small native macOS PDF presenter, a replacement for pdfpc. It shows the slides to the audience in one window (full screen on a projector or external display) and a presenter console in another: current slide, next slide, speaker notes, slide counter, timer and clock. It is written in Swift with AppKit, PDFKit and AVKit, has no third-party dependencies, and is built with SwiftPM.

It is aimed at decks produced by Typst and Touying (pdfpc sidecar notes, overlays, local video links) but works with any PDF.

## Screenshots

The presenter console: current slide, next slide, speaker notes from the pdfpc sidecar, the slide counter, the talk timer with the current slide's time, and the clock.

![Presenter console on a build slide](docs/screenshots/presenter.png)

A local video linked from the slide plays inline, in both windows. Sound comes only from the audience window, and the counter shows the slide label next to the physical page, as in `5 (p 7)`.

![Presenter console playing an inline video](docs/screenshots/presenter-video.png)

The audience window shows only the slide, letterboxed:

![Audience window playing the same video](docs/screenshots/audience-video.png)

These come from the test deck in `TestFixtures/`, captured with the QA harness (`shot:` step).

## Requirements

- macOS 14 or later
- Swift 6 toolchain (Xcode or Command Line Tools; the package uses Swift language mode 6)

## Build and install

The recipes are run with [`just`](https://github.com/casey/just) (`brew install just`); `just` alone lists them.

```sh
just app        # swift build -c release, then assemble and sign build/Lectern.app
just install    # copy the app to ~/Applications and the `lectern` command to ~/.local/bin
just test       # swift test (Swift Testing, runs headless)
just fixtures   # regenerate TestFixtures/ (needs typst and ffmpeg; generated files are committed)
just icon       # regenerate Resources/AppIcon.icns (macOS tools only; the .icns is committed)
just clean      # move build/ and .build/ aside into $TMPDIR/lectern-removed-YYYYMMDD
```

`just install` moves an existing `~/Applications/Lectern.app` to `$TMPDIR/lectern-removed-YYYYMMDD/` before copying the new one. The `lectern` command is only installed when `~/.local/bin` exists; otherwise `just install` tells you how to create it and add it to your `PATH`.

Signing: `just app` signs with the first valid "Apple Development" identity in your keychain (any free Apple ID gives you one through Xcode > Settings > Accounts), or with the identity named in `LECTERN_SIGN_IDENTITY`. With a real identity macOS sees every build as the same app, so permissions such as Input Monitoring (needed for shutter remotes) survive rebuilds. Without one, or with `LECTERN_SIGN_IDENTITY=-`, the app is ad-hoc signed and every build is a new app to macOS: such permissions must be granted again after each build. The first build may ask for keychain access for `codesign`; choose Always Allow.

### Releases

Pushing a tag `vMAJOR.MINOR.PATCH` runs `.github/workflows/release.yml`: it takes the version from the tag (written into `Version.swift` and, through `LECTERN_VERSION`, into `Info.plist`), runs the tests, builds the app and publishes `Lectern-vX.Y.Z.zip` as a GitHub Release.

```sh
git tag v0.2.0 && git push origin v0.2.0
```

The build is Apple Silicon only and ad-hoc signed, not notarized: after downloading, open it the first time with right-click > Open (or `xattr -dr com.apple.quarantine Lectern.app`).

## Running

```sh
open -a Lectern deck.pdf                 # Launch Services; no options
lectern deck.pdf                         # CLI shim, supports options
lectern deck.pdf --windowed --page 12
~/Applications/Lectern.app/Contents/MacOS/Lectern deck.pdf --windowed   # the binary itself (stays attached to the terminal)
```

You can also use File > Open (Cmd+O), or drag a PDF onto the Dock icon. With no argument Lectern shows an Open dialog. If the path given on the command line cannot be opened, Lectern prints `lectern: cannot open <path>: <reason>` to stderr and exits with status 1 (no dialog). A document that fails to open from the Open dialog or Finder shows an alert and then asks for another document.

Opening a second document while presenting (audience full screen or timer running) asks "Replace the running presentation?" first; `--windowed` stays in effect for the replacement.

Options (the same for the shim and the binary):

| Option | Meaning |
|---|---|
| `--windowed` | Keep both windows as normal windows even when a second display is attached |
| `--page N` | Start at page N (1-based; an out-of-range value prints a warning to stderr and is clamped to the first or last page) |
| `--timings` | Write the slide timings CSV when this run ends (see "Slide timings"); this run only, the stored menu choice is not changed |
| `--no-reload` | Do not reload the deck when the PDF or its `.pdfpc` file changes on disk (see "Auto-reload") |
| `--no-remote` | Do not take over Bluetooth shutter remotes (see "Keys") |
| `--remote NAME` | Take over devices whose product name contains NAME (case-insensitive) instead of "Selfie" and "Shutter"; repeat the option for several names. Cannot be combined with `--no-remote` |
| `--wpm N` | Speaking speed of the time estimates in words per minute (default 130, Portuguese speech; see "Speaking-time estimates") |
| `--margin P` | Margin of error of the time estimates in percent, 0 up to below 100 (default 15) |
| `--help` | Show usage |
| `--version` | Show the version |

### The `lectern` shim

`scripts/lectern` resolves the PDF to an absolute path and starts the app with `open -n -a <Lectern.app> --args <pdf> [options]`, so the shell returns immediately. `open --args` only passes arguments to an instance that is not already running, which is why the shim always uses `-n` (a new instance per call). Consequences: each `lectern deck.pdf` call starts its own presentation, and `open -a Lectern deck.pdf` on its own cannot pass `--windowed` or `--page`. `--help` and `--version` run the binary directly and print to the terminal.

The app is looked up in `$LECTERN_APP`, `~/Applications/Lectern.app`, `/Applications/Lectern.app`, and finally `build/Lectern.app` in the repository (the last one only works when running the shim from the repo checkout, not from a copy in `~/.local/bin`).

## Windows and screens

- **Two or more displays** (and no `--windowed`): the audience window is borderless and full screen on the non-main display, and the presenter console opens on the main display.
- **One display, or `--windowed`**: two normal windows (audience and presenter). The audience window can be resized freely; the slide is scaled to fit and letterboxed in black.
- `s` swaps the two displays (with one display it swaps the window positions and keeps each window's size, so pressing it twice restores both). A swap between two displays also clears a previous `f` choice, so the planner's full-screen decision applies again; so does plugging or unplugging a display.
- `f` toggles the audience window between full screen and windowed. Leaving full screen restores the window's earlier frame; entering it again uses the audience display (not the presenter's).
- Keys work whichever of the two windows is in front. The cursor is hidden until the mouse moves when the audience window goes full screen and on every key press while it is full screen.
- Closing either window (the red button, File > Close, Cmd+W) is a quit request: it asks for confirmation while presenting, otherwise quits. The app never keeps running with one window.
- The Open panel and the confirmation alerts appear above a full-screen audience window.

## Keys

| Key | Action |
|---|---|
| Right, Down, Space, Page Down | Next page |
| Left, Up, Page Up | Previous page |
| Shift+Right, Shift+Down | Next logical slide (skips the remaining overlay pages) |
| Shift+Left, Shift+Up | Start of the previous logical slide |
| Home / End | First / last page |
| `g`, digits, Return | Go to a page. The number is matched against page labels first, then against page numbers; if a label occurs several times, repeating the jump cycles through the occurrences. Backspace deletes a digit, Esc cancels. A navigation key (arrows, Space, Page Up/Down, Home, End) cancels the entry and navigates. Any other key cancels it. An unknown target beeps. |
| `s` | Swap the audience and presenter displays |
| `b` or `.` | Black out the audience window (press again to restore). The presenter console keeps showing the slide, dimmed, with a BLACKED OUT badge. A playing video is paused while blacked out and resumes when the blackout ends. |
| `f` | Audience window full screen on/off |
| `p` | Start / pause the timer. Reset it with the Reset button or Timer > Reset (deliberately no shortcut). |
| `+` / `-` | Larger / smaller notes text (8 to 48 pt, step 2) |
| `v` | Start / stop the video on the current page |
| `q`, Esc | Quit. Asks for confirmation while presenting (audience full screen, or timer running); otherwise quits at once. Cmd+Q behaves the same. |

### Mouse

On the current slide, in the presenter window and in the audience window:

| Input | Action |
|---|---|
| Left click | Next page |
| Right click, control-click | Previous page |
| Wheel down / scroll toward later content | Next page |
| Wheel up | Previous page |

A click on a video link plays the video, and a click on an internal PDF link (such as the backup index) follows it; both take precedence over going to the next page. Clicks on the notes, the counter, the buttons and the next-slide preview do not navigate, and scrolling over the notes scrolls the notes. A mouse-wheel notch is one page. A trackpad gesture is one page, whatever its length: Lectern acts once when the gesture has moved far enough (30 points) and ignores the rest of it and its momentum, so a flick does not skip slides. Mostly horizontal scrolling is ignored. The direction follows the system's natural-scrolling setting (moving the content up, toward later slides, is next). Mouse navigation uses the same 30 ms throttle as the keys.

The slide counter in the presenter console is a field: click it, type a page label or number and press Return to jump there, with the same matching as `g` (labels first, then page numbers, cycling through repeated labels; an unknown target beeps). Esc, or clicking elsewhere or switching windows, restores the display. While the field is being edited every key goes to the field (arrows, `b`, Esc and the others do nothing else); after Return or Esc the keys work as before.

Clickers that send Page Up / Page Down or the arrow keys work out of the box. Key repeat is accepted for navigation and the notes size, and navigation is throttled to one step per 30 ms so a bouncing clicker cannot skip pages. Keys with Command, Control or Option are left to the menus (Edit > Copy and Select All work on the notes text; click the notes first). Other keys without a function are swallowed, so there is no error beep during a talk.

Bluetooth camera-shutter remotes (the cheap ones sold as "Selfie" or "AB Shutter3") are supported too. They send Volume Up and Volume Down, alternating, on each press. Lectern takes over any connected HID device whose product name contains "Selfie" or "Shutter" (case-insensitive; `--remote NAME` replaces these names, `--no-remote` turns the feature off). The device is opened exclusively, so the Mac volume does not change. The remote has one button, read as three gestures: a single press (a tap) goes to the next page after a short 250 ms wait (to see whether a second press follows), two quick presses go back one page, and holding the button (about a fifth of a second or more) always goes to the next page.

On a page with a video link the same gestures control the video (not when the only link is missing or unsupported: then the remote just navigates):

| Gesture | Video not started | Playing | Paused | Ended |
|---|---|---|---|---|
| Single press | Plays | Pauses | Resumes | Next page |
| Double press | Previous page | Stops the video | Stops the video | Stops the video |
| Hold | Next page | Next page | Next page | Next page |

Stopping puts the page back as it was before playing (like `v`): a single press then plays the video from the start, and another double press goes back a page. Like clicks, the remote makes no sound while the audience is blacked out: a video played or resumed then starts when the blackout ends. Devices are matched by product name only, so other keyboards keep their volume keys. The remote works while another app is in front, but not while an Open panel or alert is up, and navigation is throttled like the keyboard. A remote connected after launch is picked up when it appears and released when it disconnects.

These remotes go to sleep on their own after about 5 minutes without a press (measured on a "Selfie" remote: 5 min 6 s), and the press that wakes one is lost: it only reconnects the remote, and Lectern sees nothing until the next press. So after a pause of more than about 5 minutes (a long slide, a long video), press twice. A press every few minutes keeps the remote awake, but it acts like any other press.

This needs the Input Monitoring permission (System Settings > Privacy & Security > Input Monitoring). macOS does not show a prompt for it: the first time a matching remote is attached, Lectern is added to that list switched off. Switch it on and relaunch Lectern. Until then the remote does nothing and Lectern logs a message to stderr. With an ad-hoc signed build (see "Build and install"), each rebuild is a new app to macOS: remove the old Lectern entry with − and switch the new one on.

Navigation is by physical page: every PDF page, including overlay (build) pages, is shown to the audience. Pages marked `hidden` in the pdfpc file are skipped by next/previous, Home/End and go-to. The next-slide preview shows the next visible page.

## Presenter console

Two columns. The left one has the current slide at the top, as wide as the column allows, with the notes directly under it filling the rest. The right one (30% of the window width) has the next slide at the top and under it the slide counter, the timer (with its estimate lines and Start/Pause/Reset buttons) and the clock; there is no bottom bar. The counter reads `label / total`, with the current page in an editable field (see "Mouse"); when the page label differs from the page number it reads `label (p N) / total`, which keeps repeated labels unambiguous. When the deck has a `duration` in its pdfpc file the target is shown next to the timer. The layout adapts from the minimum window size (900x560) up to 4K, and to 4:3, 16:9 or portrait decks: a slide too tall for its column shrinks (and is centred in it) so that the notes keep a minimum height of 100 pt, and the next slide is capped at 40% of the column height. Pages with a `/Rotate` entry are displayed rotated, and video link rectangles follow the rotation.

### Speaking-time estimates

The console estimates how long each slide takes to say from its speaker notes (the notes are taken as the spoken text only), and the whole talk. Three small lines sit under the timer:

```
slide 00:42 / ~01:05      this slide: time so far / estimate
~38:20 (32:35–44:05)      the deck estimate and its margin
end ~41:10                projected end: elapsed + what is left of this slide + the later slides
```

- **Estimate:** `words / wpm * 60` plus pauses. Words are whitespace-separated tokens with a letter or digit. A short pause (0.25 s) for each `,` `;` `:` and each spaced dash (` - `, ` – `, ` — `); a longer one (0.5 s) for each sentence end `.` `!` `?`. Punctuation inside a number (`0,05`, `1.5`, `7,81`) is not a pause, and a run such as `...` or `?!` counts once. Defaults: 130 words per minute and a margin of ±15% (`low` and `high` are the estimate times 0.85 and 1.15); change them with `--wpm` and `--margin`. An empty note is 0.
- **Per logical slide:** overlay (build) pages of one slide count once. The text of a slide is the distinct notes of its pages, so an overlay page that only inherits the previous note is not said twice. Slides whose pages are all hidden are left out. The deck estimate is the sum over slides, with the margins summed.
- **Videos:** a linked local video adds its duration to its slide, without margin (once per file per slide). The duration is read in the background, so the estimate grows when it arrives; a video that cannot be read counts for nothing. After a reload the durations are read again.
- **Projected end:** `elapsed + max(0, slide estimate - slide time) + the estimates of the later slides`. It follows the timer, so it only moves while the timer runs. The pdfpc `duration` target stays next to the elapsed time.
- The estimates are recomputed whenever the deck is loaded or reloaded.

### Slide timings

Next to the total timer the console shows `slide MM:SS / ~MM:SS` (the same format as the timer, `H:MM:SS` from one hour; the second value is the estimate): how long the current logical slide has been shown while the timer ran (overlay/build pages of one slide count together, and the value includes earlier visits to that slide). It updates with the timer and when you change page. Time counts only while the timer is running; Pause stops it, and Timer > Reset (or the Reset button) clears all slide timings and visits. A visit is a contiguous stretch of counted time on one slide; coming back to a slide later is a new visit, and pausing and resuming on the same slide is not.

Recording to a file is off by default. Turn it on for one run with `--timings` (the `lectern` shim passes it through), or permanently with Timer > Record Slide Timings (a checkmark item, remembered in the app's preferences; `--timings` does not change it). When on, Lectern writes `<deck>.timings-YYYYMMDD-HHMMSS.csv` (local time) next to the PDF as it goes, so a crash or power loss keeps the run up to the last write, e.g. `main.pdf` gives `main.timings-20261208-141500.csv`. The name is chosen once, at the first write of a recording session, and the same file is then rewritten in place (atomically: a temp file in the same folder, then a rename). A session is one deck from load, or from Timer > Reset, until quit, replacement or the next reset. The file is rewritten on every page change while the timer runs, on pause, on reset, before File > Open or a Dock drop replaces the deck, on quit, and every 15 s while the timer runs; a write whose content is unchanged is skipped. Timer > Reset finalizes the current file and the next recorded time goes to a new file (an existing file is never wiped or overwritten). If you switch the menu toggle on mid-run, writing starts then; switching it off stops writing and keeps the file. An existing name is never overwritten: a clash gets `-2`, `-3`... before `.csv`. Nothing is written if the timer never ran (no slide has time or visits). If the folder is not writable the error is logged and printed to stderr once per session, later writes keep trying, and neither the app nor quitting is affected. `LECTERN: wrote timings <path>` is printed on stderr for the first and the final write of a session only.

```
slide label,first page,pages,seconds,visits
1,1,1,72.4,1
2,2,3,95.0,2
total,,4,167.4,3
```

One row per logical slide shown at least once, in deck order: the label of its first page (as in the slide counter), that page's 1-based number, the number of pages in the slide, seconds with one decimal, and visits. The total row sums the rounded values shown in the rows. If the first page of a slide is hidden in the pdfpc file, the label and first page are those of its first visible page (pages still counts every page of the slide). Labels with a comma, quote or newline are quoted per RFC 4180. The last row sums pages, seconds and visits of the listed rows. The path is printed as `LECTERN: wrote timings <path>` on stderr. No keys changed.

## Auto-reload

Lectern watches the PDF and its `.pdfpc` sidecar and picks up a new version by itself, so you can keep recompiling with `typst compile` or `typst watch` while the deck is open. In-place writes, atomic replacement (write to a temp file, rename over), delete and recreate, and the `.pdfpc` file appearing, changing or disappearing are all handled.

- **When:** after a change, the files must stay unchanged (same size and modification time) for about 300 ms before Lectern loads them. If the new PDF cannot be opened, has no pages, or looks half-written (no `%%EOF` at its end), the old deck stays on screen and loading is retried a few times over the next few seconds, then again at the next change. Each failed change is reported once (log and stderr), and Lectern never shows a blank deck.
- **Broken `.pdfpc`:** if the sidecar exists but cannot be read or parsed (half-written, a JSON typo), the reload counts as failed: the old deck, with its notes, stays and it is retried like a bad PDF. (Opening a deck at launch still tolerates a broken sidecar.)
- **Nothing changed:** if the files were only touched or re-saved (a sync client, an editor) and the PDF and `.pdfpc` bytes are identical, nothing is reloaded: no video stops, the notes do not move.
- **The shown deck is immune to the file:** the PDF is read into memory when it is loaded and rendered from those bytes, so overwriting or deleting the file mid-talk cannot corrupt what is on screen.
- **What is kept:** the current physical page (clamped to the new last page, and moved to the nearest visible page if it is hidden in the new `.pdfpc`), window frames, full-screen state, blackout, notes size and the presentation timer. A playing video stops. Notes, labels, the counter, the next-slide preview and video links are refreshed, and the render cache starts over. The notes scroll position is kept when the page stays the same. There is no confirmation and no new window.
- **Slide timings:** if the new deck has the same number of pages, the timings keep accumulating (same session, same CSV file). If the page count changed, the current timings session is finished (final CSV write when recording is on) and a new one starts at the current page, with the timer state carried over, so it goes to a new CSV file.
- Each reload prints `LECTERN: reloaded <file> (<n> pages) in <ms> ms` on stderr (the time spent loading and swapping, on the main thread); a failed attempt prints `lectern: reload of <file> failed: <reason>; keeping the current deck` once per change.
- **Off:** `--no-reload` (the shim passes it through). Opening another document with File > Open starts watching that one instead.

## Notes and page metadata

Notes are plain text: Markdown is not rendered (it shows raw), whatever `disableMarkdown` says. Per page, the first available source wins:

1. the `note` of that page in the pdfpc sidecar;
2. the text of PDF text annotations (sticky notes, and popup parents) on that page, from top to bottom;
3. for an overlay page, the note of the nearest earlier page of the same logical slide;
4. otherwise empty (no crash, empty notes pane).

### pdfpc sidecar

Lectern reads `<deck>.pdfpc` next to `<deck>.pdf` (JSON, `pdfpcFormat` 2). Parsing is tolerant: unknown keys are ignored, missing keys take defaults, malformed entries are skipped, and an unreadable or invalid file is logged and ignored. Used per page: `idx`, `label`, `overlay`, `forcedOverlay`, `hidden`, `note`. Used at top level: `duration` (minutes, shown as the timer target), `noteFontSize` (initial notes size). `endTime`, `lastMinutes` and `savedSlide` are parsed but not acted on.

```json
{"pdfpcFormat":2,"disableMarkdown":false,"pages":[
  {"idx":0,"label":"1","overlay":0,"forcedOverlay":false,"hidden":false},
  {"idx":1,"label":"2","overlay":0,"forcedOverlay":false,"hidden":false,"note":"First paragraph.\n\nSecond paragraph."},
  {"idx":2,"label":"2","overlay":1,"forcedOverlay":false,"hidden":false}
]}
```

With Touying, the deck embeds pdfpc metadata (page labels, overlays, notes, and an optional `pdfpc.config`) that `typst query` exports as the sidecar. A sketch (check the Touying documentation for the exact syntax of your version):

```typst
// In the deck: optional talk settings, and notes per slide
#pdfpc.config(duration-minutes: 30, note-font-size: 14)

#speaker-note[
  What to say on this slide.
]
```

```sh
typst compile deck.typ deck.pdf
typst query --root . deck.typ "<pdfpc-file>" --field value --one > deck.pdfpc
```

Lectern only needs the resulting `deck.pdfpc` next to the PDF; it does not call typst.

### Page labels and overlays

Label precedence: pdfpc `label` (non-empty), then the PDF's own page label, then the page number. Labels may repeat, which is how Touying numbers the sub-pages of a slide.

Overlays: a page with pdfpc `overlay > 0` belongs to the logical slide that started at the preceding page with `overlay == 0`. When there is no overlay information, consecutive pages that carry the same label are treated as overlays of one logical slide. Logical slides matter for Shift+arrows and for note inheritance; plain next/previous always step one visible page.

## Video

Lectern plays videos that the PDF links to. In Typst:

```typst
#link("assets/demo.mp4")[Play demo]
```

Accepted link targets, all resolved relative to the PDF's directory unless absolute:

- a relative path: `assets/demo.mp4`, `./assets/demo.mp4`, `../clips/x.mov`
- a relative `file:` URL: `file:assets/demo.mp4`
- an absolute path or URL: `/Users/me/talk/demo.mp4`, `file:///Users/me/talk/demo.mp4`
- percent-encoded paths and spaces; upper-case extensions; a trailing `#fragment` or `?query` is ignored

Supported containers: `mp4`, `m4v`, `mov` (whatever AVFoundation can decode). `webm` and `mkv` are recognised but not playable. `http(s)` and other non-file links are ignored.

Playback: click the link area in either window, or press `v` on the page. The video plays inline at the link's rectangle in both the audience and the presenter window, in sync (one player, two display layers). Sound comes out once, from the audience side; the presenter view is silent. `v` again stops it, and changing page stops it too. Black out (`b`) pauses the video and ending the blackout resumes it. The file's existence is checked each time playback starts. A link whose file does not exist gets a small "missing" badge at the top-left corner of its rectangle in the presenter window and does nothing when activated.

## Testing and QA harness

```sh
just test       # unit tests of LecternCore (Swift Testing)
just fixtures   # rebuild TestFixtures/ with typst and ffmpeg
```

Tests cover launch options, key mapping, navigation and overlays, screen planning, geometry, pdfpc parsing, labels, notes, video link resolution and the PDF scanners. `TestFixtures/` holds a generated 8-page deck (`deck.pdf`, `deck.pdfpc`, `assets/demo.mp4`), an annotation-notes PDF and a link-forms PDF.

The app has hidden automation flags for scripted checks (not listed in `--help`):

| Flag | Meaning |
|---|---|
| `--qa-script "<steps>"` | Comma-separated steps run after the first render |
| `--qa-out DIR` | Output directory for screenshots and state files (default `$TMPDIR/lectern-qa`) |
| `--qa-quit` | Quit when the script ends (the `quit` step implies it) |

Steps:

| Step | Effect |
|---|---|
| `next` `prev` `first` `last` | Navigation, through the real key path |
| `key:<name>` or a bare name | Inject a key through the same mapper as real keys: a character (`b`, `+`, `7`), or `enter`, `esc`, `backspace`, `right`, `left`, `up`, `down`, `space`, `pgup`, `pgdn`, `home`, `end`, with optional `shift+`, `cmd+`, `ctrl+`, `opt+` prefixes (e.g. `key:shift+right`) |
| `page:N` | Go to page N (1-based) |
| `nextlogical`, `prevlogical` | Logical-slide navigation |
| `wait:<ms>` | Pause |
| `shot[:name]` | Write `<name>-audience.png` and `<name>-presenter.png`, plus the state file. While a video is active its current frame is composited into each PNG at the video layer's frame, so the PNG shows what is on screen |
| `resize:<audience\|presenter>:<W>x<H>` | Set a window's content size (for layout checks, e.g. `resize:presenter:900x560`) |
| `alert:confirm`, `alert:cancel` | Answer the quit confirmation (the normal blocking alert; a run-loop timer presses the button). The step waits up to 2 s for the alert to appear. The state file records `alertShown`, `alertTitle` and an `alert` object with the alert's window level, visibility and whether it is above the audience window |
| `state[:name]` | Write `<name>.json` (page, label, counter, note, `speech` (estimates), `estimateLabels` (the three estimate lines), `counterField`, `counterEditing`, `notesScrollOffset`, `pageCount`, `reloadCount` (how many auto-reloads happened), blackout, timer, `slideTimings`, notes size, goto buffer, video state, window info, render-cache stats, last page-switch time) |
| `resettimer` | Timer > Reset (the timer has no reset key) |
| `open:<absolute pdf path>` | Open that PDF through the same path as File > Open, including the "Replace the running presentation?" confirmation while presenting (answer it with a following `alert:confirm` or `alert:cancel`). The script continues on the new deck. Use with `--timings` to check that the old deck's timings CSV is written before the replacement |
| `focus:audience`, `focus:presenter` | Make that window key |
| `click:video` | Click the centre of the current page's video link |
| `click:slide:<audience\|presenter>`, `rightclick:slide:<audience\|presenter>` | A synthetic left / right click at the centre of that window's current slide, through the window's event path. Navigation clicks share the 30 ms throttle: put `wait:40` between two |
| `click:notes`, `click:preview` | The same on the notes text or the next-slide preview (neither navigates) |
| `click:counter` | Focus the counter field for editing. While it is being edited, `key:` steps are delivered as real key events to the presenter window (`key:3,key:enter` types and commits) |
| `scroll:<down\|up>:slide:<audience\|presenter>`, `scroll:<down\|up>:notes` | One mouse-wheel notch over that view |
| `quit` | Finish and quit |

Example:

```sh
build/Lectern.app/Contents/MacOS/Lectern TestFixtures/deck.pdf --windowed \
  --qa-script "shot:a,next,next,b,shot:b,quit" --qa-out /tmp/lectern-qa
```

At startup it prints `LECTERN-QA: windows audience=<n> presenter=<n>` (window numbers, usable with `screencapture -l <n>` where screen recording is allowed). No screen-recording permission is needed for `shot`.

## Known limitations

- No Markdown rendering in notes; no drawing or pointer tools.
- Only one presentation per app instance; opening a second PDF in a running instance replaces the first (after a confirmation while presenting).
- Web links (`http(s)` and other non-file URLs) are not followed.
- Real second-display behaviour, hot-plugging a projector, dragging onto the Dock icon and physical clickers (including Bluetooth shutter remotes and the Input Monitoring permission) are checked manually; automated QA runs windowed on a single screen.
- The app is not notarised (release builds are ad-hoc signed; local builds use your Apple Development identity when there is one): build and install it locally.

## License

MIT, see [LICENSE](LICENSE).
