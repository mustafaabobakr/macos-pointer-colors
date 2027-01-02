# Pointer Colors 0.11.2: stress test and optimization report

2027-01-02 · measured at commit `f5a7379` · Release build · Apple M4 Max, macOS 27.3.1, 3 displays (two 4K, one built-in)

**17 of the 18 items are applied** and merged into `main` (`79d160c`), each in a commit of its own. Item 11 is left as it is, because every way found to speed
it up loses something. [What's in this folder](#whats-in-this-folder) lists the images, logs and tools.

![Before and after of every applied fix](before-after-all-fixes.png)

## Applied

Every fix had to leave the app doing exactly what it did. Where one of the proposals below would not have, it was built another way. Items 6 and 7 are the
exception: their edges differ by a shade, which was looked at side by side and accepted.

| # | Fix | Before | After | How it was checked against the old code |
|---|---|---|---|---|
| 1 | Core Animation plays the locator preview's ring | **In the app:** 18.2% of a core after the window closes | 1.7% | As wide and as solid at every moment checked. Feature clips keep the old drawing |
| 2 | The estimate chart goes through the log once | 1,068 ms | 5.8 ms | 42,672 digits identical; clock changes |
| 3 | Laser screenshots become PNGs off the main thread | 98.6 ms standing still | 3.3 ms | Same file to the byte; the newest stays on the clipboard; quitting finishes them |
| 4 | Plain moves are heard only while one matters | 864 K instructions a move | 82 K | The hole under the pointer still follows while a pulse fades |
| 5 | A long laser trail draws only its newest stretch again | 2.02 ms a point, +608 MB in a second | 0.063 ms, +4 MB | 48 finished trails identical to the pixel. **While one longer than 97 points grows**, up to about 300 edge pixels of 1.5 million, where it crosses itself, are more than 8 of 255 levels apart, and a see-through part can be off by 1. That ends when the button comes up, before the screenshot and the fade |
| 6 | Frost: each shard's glow is given its outline | 503 ms of graphics time a second at 20 clicks a second | 287 ms | **Not identical:** the glow differs by up to 19 of 255 levels at a shard's edge. Not visible at 8× zoom |
| 7 | Bokeh: no blur filter with Blur at 0 | 340 ms a second | 214 ms | **Not identical:** curved edges differ by up to 63 of 255 levels. Not visible at 8× zoom. With any blur, 21 pictures are identical |
| 8 | Hover focus no longer makes moves wait | 4.3 ms behind a busy app | 0.5 ms, as with it off | Clicks and keys still wait, as they may change the focus. A move that arrives after the click that followed it is left out |
| 9 | Hidden settings rows are made after the page is up | Pulse opens in 446 ms, Smart zoom in 439, 100 switches take 11.3 s | 109 ms, 117 ms, 6.0 s | 24 pictures of pages closed, opened, closed and opened again identical; rows start to open after the same 90 ms; 36 search results lead to the same place |
| 10 | The menu's size slider updates only what shows the size | 8,255 M instructions for 100 steps | 4,538 M | 30 pictures identical |
| 12 | The battery label hears each move once | 1,707 K instructions a move | 1,446 K | Follows through the tap, through the monitors once Accessibility is taken away, and back |
| 13 | A thread of its own watches for display changes | 680 K instructions a move, on the main thread | 297 K, none of it there | Every crossing between 3 displays noticed once, in about 1 ms as before, with and without Accessibility |
| 14 | Smart zoom hooks in only while zoomed | 4.1 ms behind a busy app | 0.4 ms | Moves and scrolls reach the same spots in a real zoom; 2,000 moves with the hook coming and going 30 times: none lost or doubled |
| 15 | Applying a pair doesn't ask again whether it may | 200 ms | 133 ms | Measured on settings of the test's own |
| 16 | A battery check that changes no level goes in a small file | 26 MB an hour | 16 KB | After each of 1,600 made-up checks, a crash right then reads back the same as before. Nothing is lost, unlike in the proposal |
| 17 | Smart zoom sharpens in strips | Sharp 513 MB, Sharper 548, MetalFX 784 | 449, 485, 705 | 360 pictures identical, same graphics time |
| 18 | The live pointer sizes go through a lock | 5 data races; the size jumped back up in 60 of 60 tries | none, 0 of 60 | Thread Sanitizer, with stand-ins for macOS |

**6 and 7, the figures.** They are the middle of three rounds in turn, with other things on screen that took about 145 ms a second of each. With that taken off, Frost
goes from about 361 to 126 and Bokeh from 174 to 73.

**18 was a real bug.** A size above 4× and straight back down could leave the big one remembered, and the next pair you picked brought it back. In the test the two changes
came back to back; a slider moved by hand leaves more time between them, so it would be rare.

**17, what the memory is.** 137 MB of each figure is macOS's own, for any program that has used the graphics chip in the last seconds: copying one 64 × 64 picture costs it
too. That is why two earlier attempts found nothing to save.

**1, and the test's figures.** The stress test reads 51.5% of a core for item 1; the app itself used 14 to 18%. Read the suite's processor and power figures as comparisons.

## What changed on screen, before and after

Everywhere else the pictures are identical to the pixel. These three are the ones worth looking at.

**Items 6 and 7, the pulses.** Their edges differ by a shade.

![Frost and Bokeh pulses before and after, 8 times closer, and the difference](before-after-pulses.png)

**Item 5, a long laser trail.** A few edge pixels differ while it's drawn, and none once the button is up.

![A long laser trail before and after, while it is drawn and once it is finished](before-after-laser.png)

**Item 1, the pointer location preview.** The same ring, now played by Core Animation.

![The preview's ring before and after at four moments](before-after-locator-ring.png)

## Left as it is

| # | What was tried | Why not |
|---|---|---|
| 11 | Letting the closed Preferences window go saves 20 of 113 MB | Opening it again takes 108 ms or more instead of 8, and the scroll position, search text and a half-typed pair are lost. It doesn't grow: the same after visiting every page six times |

## The short version

- Everyday use is cheap: the installed copy averaged 1.8% of one core and about 5 mW over 6.6 awake hours.
- The cost is in spikes: one Preferences page that never stops drawing, a battery chart that can hold the app for a second, long laser
  strokes that take up to 1 GB, and a sharpened Smart zoom that takes 545 to 817 MB.
- Eight of the results reach 10× or more. Smart zoom's memory is the smallest gain, about a tenth.

## The proposals, ranked by impact against risk

As written before anything was applied. What was done, and how, is in the tables above. The "Measured" gains are those of quick trials, so they differ
from the final figures. Item 1 differs most, 52× here and 10.7× in the end: the trial was read in the test window, the final figure in the app itself.

![Before and after of the trial fixes, none of them applied yet](before-after-trials.png)

| # | Feature / File:Line | Category | Current behavior and measured baseline | Proposed optimization | Gain | Possible break behavior and edge cases | Zero-break verification |
|---|---|---|---|---|---|---|---|
| 1 ✅ | Automation page, locator preview. `Views/LocatorPreview.swift:18`, `Views/Reveal.swift:17` | CPU, Energy | A 120-a-second `TimelineView` sends SwiftUI through the page again for every frame, even with Show pointer location off. **30 to 52% of a core, 1.4 to 2.8 W in the test window; 14 to 18% and 15 to 54 mW in the app**, and it goes on after the window closes | Let Core Animation play the ring, as the real one on screen already does | **Measured:** 52.3% → 1.0% closed, 37.8% → 1.5% open (the rest is the test itself) | The feature-clip recorder draws offscreen and can't see a Core Animation ring, so clips need the old drawing. Changing a setting must restart the ring. Reduce Motion | `testPagesNamed` with `automation`; `testPages` (30 pictures identical with the locator off); record the pointer-location clip; try Reduce Motion |
| 2 ✅ | Battery page, estimate chart. `Views/DrainReportView.swift:44`, `Model/DrainEstimate.swift` | CPU | Every charge is worked out again for each day shown, inside `body`, on the main thread. A year of readings: **348 ms at 60 days, 1,043 ms at 180** | One pass over the log that adds up totals as it goes | **Measured:** 1,043 → 5.9 ms (177×), 348 → 5.8 ms (60×) | A log whose times run backwards, after a clock change, would need sorting first. Daylight-saving days | `testEstimateFingerprint`: 42,672 digits identical before and after; add a log with a clock change |
| 3 ✅ | Laser screenshots. `System/LaserShot.swift:90` | CPU (hitch) | A 4K picture is turned into a PNG on the main thread: **101 ms** standing still, about 12 frames at 120 Hz | Encode on another thread (`@concurrent`), then copy, save and open on the main actor | **Measured:** 101 → 2.4 ms longest gap | Two quick drawings could finish out of order and leave the older one on the clipboard. Quitting during an encode loses the file | `testMainThreadGaps`; new test: two shots in a row, the last one wins |
| 4 ✅ | Highlight on, nothing drawn. `System/HighlightOverlay.swift:61` | CPU, Energy | Every mouse move wakes the app, even when nothing follows the pointer. **957 to 997 K instructions a move, 9 to 10% CPU at 1,000 Hz** | Listen to plain moves only while a ring, a dot or a fading effect is on screen | **Measured:** 997 → 83 K, the same as with nothing on | The hole that lets Shottr and CleanShot find the window below must still follow while a pulse fades. Dot modes. Moves without Accessibility | `StressMovesTests`, `testClickStorm`, `PointerHoleMaskTests`; window capture by hand in Shottr during a pulse |
| 5 ✅ | Laser, GoodNotes look. `System/LaserLayerView.swift:162`, `System/LaserRibbon.swift:98` | CPU, Memory | Each new point copies and sends the whole stroke again (O(n²)). At 4,000 points, about 32 s of drawing: **1.70 ms a point, +612 MB in a second, 977 MB in all** | Keep finished pieces of 96 points and redraw only the newest | **Measured:** 1.70 → 0.055 ms (31×), +612 → +8 MB (77×), 977 → 75 MB | **Not pixel-identical:** edge smoothing differs where strokes cross, over 32 levels on 827 of 1.99 million drawn pixels. Not visible side by side. Pair change mid-stroke. Two `HotPathTests` read the old layer structure and need updating | `StressPictureTests/testLaser` (24 pictures) with an agreed limit; `testLaserStrokeGrowsLonger` |
| 6 ✅ | Frost clicks. `System/FrostBurstLayers.swift:109` | Energy (graphics) | Each shard's glow is worked out from its pixels on every frame. 20 clicks a second with 12 shards: **385 ms of graphics time a second**, window server +46 points | Give each glow its known outline (`shadowPath`) | **Measured:** 385 → 112 ms (3.4×) | The glow could differ by a hair at a shard's edge. Not compared yet, because shards are random | New picture test with a fixed seed |
| 7 ✅ | Bokeh with Blur at 0. `System/BokehBurstLayers.swift:134` | Energy (graphics) | A blur filter of radius 0 is still added and animated on every square: **165 ms a second** | Add the filter only when there's blur | **Measured:** 165 → 52 ms (3.2×). No change with blur on | None found. Dragging Blur from 0 upward takes effect on the next click, as now | `testClickStorm` (Bokeh without blur); picture at 0 and 0.1 |
| 8 ✅ | Hover focus. `Model/HoverFocus.swift:67` | Latency | Its hook never changes an event, yet macOS makes every move, click **and key press** wait for the app's answer | `onlyWatches: true`, as Highlight got in 0.11.2 | **Static Estimate:** the same switch took Highlight's waiting from 5.7 to 0.03 ms (p90, under load, 2027-01-02) | A listening tap for keys may ask for Input Monitoring. A key could reach the app just before the hook sees it | Mac with Accessibility only; `HoverFocusTests`; type while crossing windows |
| 9 ✅ | Hidden settings rows. `Views/Reveal.swift:17` | CPU | Rows that aren't shown are still built and measured: 21% of the time in page switching. 100 switches take **11.0 s** | Build them the first time they show, then keep them | **Measured:** 11.0 → 8.3 s (1.3×); Zoom page opens in 374 → 115 ms | The first reveal could pop instead of opening smoothly. Nested reveals | `testPages` (30 identical); watch each reveal once by hand; `testTypingAndSwitching` |
| 10 ✅ | Size slider in the menu. `Views/MenuContentView.swift:24,67` | CPU | The menu's `body` reads the size, so each step runs the whole menu, pair grid included: **79% CPU** while dragging | Small views that read the size themselves | **Measured:** 1.8× fewer instructions, 79 → 63% CPU | None found; the same views in the same order | `testPages` (menu identical); `testMenuOpenedAgainAndAgain` |
| 11 | Preferences window. `System/PreferencesWindow.swift:27` | Memory | The closed window keeps every page it showed: **131 to 143 MB** stays | Let the window go when it closes and remember the page | **Measured:** 131 → 94 MB (1.4×) | Scroll position, search text, folded groups and a half-typed custom pair are lost on closing. The size and place are saved by macOS | `testPreferencesVisitedThenLetGo`; reopen on each page |
| 12 ✅ | Battery label under the pointer. `System/PointerBatteryLabel.swift:49` | CPU, Energy | Each move wakes the app twice, and the second time it does nothing: **24% CPU, 0.68 W at 1,000 Hz**, 6% at 125 Hz | Drop the monitors while the tap runs, and move the label once per display frame | **Static Estimate:** about 2× at 125 Hz, more at 1,000 Hz | The label could trail by a frame, which 0.9.3 fixed. Accessibility switched off while running | `StressMovesTests/testBatteryLabel`; film it at 120 Hz against today |
| 13 ✅ | A pair or size for each display or app. `Model/Automation.swift:312` | CPU | AppKit event monitors wake the main thread for each move: **625 to 710 K instructions** | One listening tap on its own thread that wakes the main thread only at a display's edge | **Measured** for the tap alone: 250 to 274 K (about 2.5×), none of it on the main thread. Not built into the app yet | New threading. Needs the monitors as a fallback without Accessibility. Quick moves across a corner | `StressMovesTests/testAutomaticPairs`; cross every display edge quickly |
| 14 ✅ | Smart zoom, Stay where you zoomed. `Model/MagicMouseZoom.swift:341` | Latency | While the feature is on, all moves, clicks and scrolls wait for the app, zoomed in or not | Hook in only while something is zoomed | **Static Estimate:** the same gain as 8 while not zoomed | The first click after zooming in could land where it was, not on what the zoom shows | `SmartZoomTests`; zoom and click at once |
| 15 ✅ | Applying a pair without Full Disk Access. `System/DefaultsTool.swift`, `System/SystemPointer.swift:87` | Latency | Three runs of Apple's `defaults` tool, 67 ms each: **204 ms** before the change shows. The main thread keeps running meanwhile, so it isn't a freeze | Skip the third run, which only checks access, after a write that worked | **Static Estimate:** 204 → about 136 ms | The access banner could show late if access is taken away meanwhile | Count the runs in a test; take access away and apply |
| 16 ✅ | Battery history file. `Model/AppModel.swift:350` | Energy (disk) | The whole file is written again every minute: 7.7 MB an hour in the installed copy | Write when the level changes, every 10 minutes, and on quit or sleep | **Static Estimate:** about 10× fewer writes | A crash loses up to 10 minutes of use time, never a level | `BatteryTests`; force-quit and compare |
| 17 ✅ | Smart zoom memory. `System/SharpEnlarger.swift:85` | Memory | **Sharp 513 to 545 MB, Sharper 545 to 579, MetalFX 781 to 817** at 4K. Apple's Lanczos scaler alone holds 275 MB | A scaler of our own, or a note beside each choice that says what it costs | **Two fixes tried, no gain:** keeping the work pictures (513 → 512 MB) and one frame at a time (545 → 544 MB). Own scaler, **Static Estimate:** 370 → about 190 MB | The picture would change slightly, and that is the whole point of Sharp and MetalFX | `StressPictureTests/testZoom` needs an agreed limit |
| 18 ✅ | Pointer sizes above 4×. `System/SystemPointer.swift:54-58` | Correctness | Two threads read and write the same values without a lock. Found by reading, never seen failing | One lock, or keep them on one queue | No speed gain | None expected | Thread Sanitizer while changing size above 4× |

## What was covered

| Area | Stress | Result |
|---|---|---|
| Click pulses | 20 a second in each style, on every display | Items 6 and 7. Ring and Ripple are cheap |
| Laser | Up to 4,000 points, both looks | Item 5. Classic is milder: 0.16 → 0.02 ms a point |
| Ring, label, automatic pairs, hover focus | 125 and 1,000 moves a second | Items 4, 8, 12, 13. Ring: 17% CPU at 1,000 Hz, needed since it moves each time |
| Smart zoom | 60 frames a second at 4K, each way to enlarge; also watched in real use | Item 17, and 10 to 13% CPU while zoomed |
| Preferences | Every page opened, idle and closed; 200 keys in search; 100 page switches | Items 1, 2, 9, 11. Longest search key 60 to 84 ms |
| Menu | 36 openings, size slider | Item 10. Opens in 81 to 99 ms |
| Displays | 50 rebuilds of the overlay | No leak: 0 of 150 old windows left |
| Pairs | Up to 5,000 custom pairs | 19 ms for a change at 5,000, 0.5 ms at 100. Fine |
| Battery log | Up to 20,000 readings | Item 2 and 16. Save 43 ms at 20,000, 4 ms at a year |
| Backup | 2,000 settings and a year of readings | Export 3 ms, import 237 ms. Fine |
| Updates | 50 checks at once, offline, slow and nonsense answers | All 50 failed cleanly |
| Clicks, taps, swipes, locator keys | 20,000 to 50,000 events | Under a microsecond each |
| Locator ring, pointer shrink | 40 in a row; 60 sizes a second | Fine |
| SwiftUI | Row identity, bindings, environment, formatters | No unstable identities or closures in the environment. Findings are items 1, 2, 9 and 10 |

**Suspected and ruled out:** overlay windows leaking when displays change; Bokeh's blur being drawn in the app's own process; the
`defaults` tool freezing the main thread; the hidden menu or Preferences costing CPU when a setting changes.

**Not measured:** Bluetooth reconnect, the real update download, lens zoom under load, Intel Macs, and memory warnings (macOS apps don't get
them). The installed copy also holds one overlay window
more than it has displays; the rebuild test didn't reproduce it, and the cause is unknown.

## Running the suite

It lives in `mac/Tests/PointerColorsTests/Stress` and is skipped unless asked for. Run one class at a time, in Release:

```bash
cd mac && POINTER_STRESS=1 swift test -c release -Xswiftc -enable-testing --filter StressModelTests
```

The other classes are `StressOverlayTests`, `StressZoomTests` and `StressUITests`. `StressMovesTests` also needs `POINTER_STRESS_MOVES=1`, since it
nudges the real pointer by a point, and `StressPictureTests` needs `POINTER_STRESS_PICTURES=<folder>`. Results are the lines starting with `STRESS`.

Instruction counts are the steadiest numbers to compare. Window server and graphics times include whatever else is on screen, and CPU percentages
move with the system's load.

## What's in this folder

| File | What it is |
|---|---|
| `stress-report.md` | This report |
| `before-after-all-fixes.png` | **The final figures**, one row for each result |
| `before-after-pulses.png`, `before-after-laser.png`, `before-after-locator-ring.png` | The three effects side by side |
| `before-after-trials.png` | The trials behind the proposals. Nothing was applied yet |
| `before-after-first-four.png` | Items 1 to 4, measured right after they went in and before the rest |
| `logs/before-*`, `logs/after-*` | The stress suite before and after items 1 to 4. The lines that start with `STRESS` count |
| `logs/round2-*` | The same for items 5 and 8 to 18, every commit's test run, the old pictures compared with the new ones, and the data races of item 18 |
| `logs/round3-*` | Items 6 and 7: graphics time, and the pictures compared |
| `logs/installed-app-*`, `logs/footprint-*` | The installed 0.11.2 in real use |
| `logs/automation-page-*`, `logs/zoom-memory-by-step.txt` | Closer looks at items 1 and 17 |
| `tools/` | The small programs behind the figures the suite can't measure. Each says what it does in its first lines |

The logs are as they were written, apart from the test copy's folder, which was taken out of the paths.
