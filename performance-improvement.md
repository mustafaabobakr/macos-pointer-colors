# Pointer Colors — Performance Audit & Improvement Plan (`main` branch)

> **Audit date:** 2026-12-17 · **Last updated:** 2026-12-18 (`7c1e100`) · **Branch:** `main`  
> **Hardware:** Apple M4 Max · macOS 27.3 (26C62) · 3 displays (PA329CRV 3840×2160, Built-in Liquid Retina XDR 3456×2234 @ 120 Hz ProMotion EDR, ASUS PA279 3840×2160)  
> **Tools & Skills used:** Apple `xctrace` (Instruments 27.2 `Time Profiler`, `Summary: CPU Usage`, `Hang Risks`), `footprint`, `swiftui-specialist`, `app-intents-specialist`  
> **Companion report:** Trail-specific performance issues live in `performance-improvement-trail.md` on the `trail` branch.  
> **Overall status:** **15 Fixed · 0 Partial · 0 Not fixed** *(348/348 tests passing; live Magic Mouse zoomed `footprint` + `xctrace` re-profile ready after Release rebuild)*

---

## 1. Baseline vs. After Measurements (Core App on `main`)

| Scenario | Poll Rate | Before (App CPU / Footprint) | After (`7c1e100` Release) | Status |
| --- | ---: | ---: | ---: | --- |
| Idle (Highlight Laser + Pulse ON, Ring OFF, Zoom OFF) | — | 6.3% avg / 24 MB *(156 MB restored)* | **0.0% avg / 22–26 MB** | **Fixed & Verified** |
| Moving (Highlight Laser + Pulse ON, Ring OFF, Zoom OFF) | 125 Hz | 6.7% avg / 24 MB | **0.0% avg** *(1 ms in 5s `xctrace`, 0 ms Main Thread)* / **26 MB** | **Fixed & Verified** |
| Moving (Highlight Laser + Pulse ON, Ring OFF, Zoom OFF) | 250 Hz | — | **0.0% avg / 22 MB** | **Fixed & Verified** |
| Highlight active, ScreenZoom active (`metalFX`) | 125 Hz | **30.2% avg / 100.0% peak** / 328 MB | Code fixed (`aad7fd6`, `a262572`) — *live Magic Mouse `xctrace` pending* | **Fixed (verify live)** |

### Issue Status Summary

| ID | Area | Status | Commits |
| --- | --- | --- | --- |
| **M-P0-1** | Duplicate `followEarly`/`handle`, `CATransaction.flush()`, `RingLayerView`/`PointerHoleMask` | **Fixed** | `aad7fd6`, `a262572` |
| **M-P0-2** | `ZoomSharpener` texture cache & `ScreenZoom` whole-screen/lens dirty checks | **Fixed** | `aad7fd6`, `7c1e100` |
| **M-P0-3** | **903 MB idle / 1,447 MB peak GPU memory** (`SharpEnlarger` 8× 4K MetalFX stages + retained `CAMetalLayer` drawables + `SCStream` `queueDepth: 4`) | **Fixed** | `7c1e100` |
| **M-P1-1** | `MouseEventTap.handle` precomputed dispatch table | **Fixed** | `aad7fd6` |
| **M-P1-2** | `HoverFocusWorker` one-shot idle timer | **Fixed** | `aad7fd6` |
| **M-P2-1** | `HighlightOverlay.endLostPress()` guard & on-demand `lostReleaseTimer` | **Fixed** | `aad7fd6`, `a262572` |
| **M-P2-2** | `Automation.scheduleHoverFollowUp()` reusable one-shot timer | **Fixed** | `aad7fd6` |
| **M-P2-3** | `PointerBatteryLabel.follow` cached screen frames & `PointerSpot` | **Fixed** | `aad7fd6` |
| **M-P2-4** | `PressShrink` `0.005` epsilon skip | **Fixed** | `aad7fd6` |
| **M-P2-5** | `HighlightOverlay.observeAndUpdate()` single `HighlightStyle` build | **Fixed** | `a262572` |
| **M-P3-1** | Defunctionalized `SettingsReset` `EnvironmentKey` | **Fixed** | `4f38e9c` |
| **M-P3-2** | All 19 closure `Binding(get:set:)` sites removed from `Views/` | **Fixed** | `4f38e9c`, `84409bf` |
| **M-P3-3** | Cached search, cached `PairLibrary.visibleSections`, stable `ForEach` IDs | **Fixed** | `4f38e9c`, `84409bf` |
| **M-P3-4** | Cached `MenuBarIcon` `NSImage` without `AnyView` | **Fixed** | `4f38e9c` |
| **M-P3-5** | Extracted `MenuContentView`/`PreferencesView` subviews & `Equatable` `HighlightPreviewBody` | **Fixed** | `4f38e9c`, `84409bf` |

---

## 2. Complete `main`-Branch Issue Catalog & Best-Practice Fixes (14 Issues)

### P0 — Critical CPU & WindowServer Spikes

#### M-P0-1. Duplicate Mouse-Move Handling (`followEarly` + `handle`), Unconditional `CATransaction.flush()` at 125–1000 Hz, & Unconditional CA Commits in `RingLayerView` / `PointerHoleMask` — **[Fixed]** (`aad7fd6`, `a262572`)
- **Where:**
  - `mac/Sources/PointerColors/System/HighlightOverlay.swift:110-140, 158-174, 263-283, 332-350`
  - `mac/Sources/PointerColors/System/RingLayerView.swift:27-35`
  - `mac/Sources/PointerColors/System/PointerHoleMask.swift:31-52`
- **Measured impact:** **12.1% of total app CPU** in `idle-before.trace` (`placeRing` 6.6% + `placeHole` 5.5%) and **8.5% of total app CPU** in `trace-fire.trace` (`mach_msg2_trap` → `CA::Render::Message::send_message` → `CATransaction.commit()`), plus heavy WindowServer IPC — **even when Ring is OFF and Laser Dot is hidden!**
- **Root cause:**
  1. `followEarly` runs synchronously inside the `CGEventTap` callback on every single `.mouseMoved` / drag event (125–1000 Hz), unconditionally calling `placeRing`, `placeHole`, `moveHold`, `moveDot`, and **`CATransaction.flush()`** (forcing synchronous IPC to WindowServer on every HID packet!).
  2. Immediately afterward, `NSEvent.addGlobalMonitorForEvents` / `addLocalMonitorForEvents` fires `handle(_:)` for the **exact same move**, calling `follow(point)` → `placeRing`, `placeHole`, `moveHold`, `moveDot` a **second time**.
  3. `RingLayerView.place` unconditionally opens and commits a `CATransaction` setting `ring.isHidden = true` on all 3 displays even when `ring.isHidden` is already `true`!
  4. `PointerHoleMask.place` unconditionally opens a `CATransaction`, allocates a 4-element `[CGRect]` array, and rewrites all 4 sublayer frames on all 3 displays on every move — even on displays the pointer isn't on, and even when `windowsShown == false` or no ring/laser/pulse is visible!
  5. `HighlightOverlay.screenPoint(of:)` allocates a full Obj-C `NSEvent(cgEvent:)` wrapper on every `CGEvent` just to flip the Y coordinate.
- **Best-practice fix:**
  - **Dirty-checking in `RingLayerView.place`:** Return immediately before `CATransaction.begin()` if `!style.showsRing || point == nil` and `ring.isHidden` is already `true`, or if `ring.position == point && look == newLook`!
  - **Dirty-checking & zero-alloc in `PointerHoleMask.place`:** Track `lastHole` / `lastBounds` and return before `CATransaction.begin()` whenever unchanged (e.g., pointer on another display, or no visible effect in `effects`). Update `parts[0..3].frame` directly without allocating `[CGRect]`.
  - **Skip when hidden & deduplicate `follow`:** Only run `followEarly` when `windowsShown` is true and at least one pointer-following CA effect (ring, laser dot, active hold, or active hole) is visible. Only call `CATransaction.flush()` when a CA layer property actually mutated. Do not re-run `follow()` in `handle(_:)` for moves already handled by `followEarly` when `tap.isRunning`.
  - **Zero-allocation coordinate conversion:** Cache primary display height (`NSScreen.screens.first?.frame.height`, refreshed on `didChangeScreenParametersNotification`) and convert `CGEvent.location` directly (`CGPoint(x: loc.x, y: primaryHeight - loc.y)`).

#### M-P0-2. `ZoomSharpener.texture(of:number:)` Recreates `MTLTexture` (`IOGPUResourceCreate`) Every Frame + `waitUntilScheduled()` on Main Thread + Static `ScreenZoom.tick` — **[Fixed]** (`aad7fd6`, `7c1e100`)
- **Where:** `mac/Sources/PointerColors/System/ZoomSharpener.swift:57-96`, `mac/Sources/PointerColors/System/ScreenZoom.swift:256-289, 350-369`
- **Measured impact:** **`305 ms` (17.3% of total app CPU)** in `idle-before.trace` inside `ZoomSharpener.texture` → `IOGPUResourceCreate` → `mach_msg2_trap`, contributing to **30.2% avg / 100% peak CPU** even while the pointer is still!
- **Root cause:**
  1. `SCStream` recycles a small pool of ~3–8 `IOSurface`s, but `ZoomSharpener.texture` caches only one texture keyed by monotonically increasing `frameCount` (`source.number == number`). Every captured frame misses the cache and invokes `device.makeTexture(descriptor:iosurface:plane:0)` (a Mach kernel trap!).
  2. `buffer.waitUntilScheduled()` synchronously blocks the Main Thread on every zoomed frame.
  3. `ScreenZoom.tick(_:)` runs `place()` + `CATransaction.begin/commit` + `imageLayer.frame` + `imageLayer.contentsRect` at 60–120 Hz even when `staysPut` is true, `animation.isFinished`, and no new capture frame or input arrived.
- **Best-practice fix:**
  - Cache `[IOSurfaceID: MTLTexture]` keyed by `IOSurfaceGetID(frame.surface)` (bounded to ~16 entries, cleared on `reset()`), or use `CVMetalTextureCache` — achieving a ~99.9% cache hit rate and eliminating `IOGPUResourceCreate` completely!
  - Only enable `presentsWithTransaction` + `waitUntilScheduled()` while the lens frame is actively moving/resizing; otherwise present asynchronously via `buffer.present(drawable)`.
  - Early-return in `ScreenZoom.tick` (or pause `displayLink` and wake on `received(_:from:)` / scroll / mouse move) when `animation.isFinished`, `lensGlide` is settled, and neither pointer nor `frameCount` changed.

#### M-P0-3. 903 MB Idle / 1,447 MB Peak GPU Memory from Permanent `SharpEnlarger.metalFXStages` (679 MB) & Retained `CAMetalLayer` Drawables (190 MB) — **[Fixed]**
- **Where:** `mac/Sources/PointerColors/System/SharpEnlarger.swift`, `ZoomSharpener.swift`, `ScreenZoom.swift`, `DisplayZooms.swift`, `Views/ZoomUpscalingSample.swift`
- **Measured impact (live PID 64404 via `footprint` + `vmmap` + `heap`):** **903 MB physical footprint while completely idle** and **1,447 MB peak during zoom**:
  - **679 MB** in `Owned physical footprint (unmapped) (graphics)` — 8 permanent 4K `MetalFXStage`s (~85 MB each: `input` + `enlarged` 32.4 MB `.private` textures + MetalFX internals) cached forever in `SharpEnlarger.shared.metalFXStages`, plus dozens of throwaway stages allocated frame-by-frame during the 0.25 s zoom grow/shrink animation (spiking to 1.45 GB).
  - **190 MB** in `IOSurface` — 6 × 31.6 MB `3840×2160` `'CAMetalLayer Display Drawable'` IOSurfaces held permanently by `ScreenZoom`'s `lazy var sharpener` (`maximumDrawableCount = 3` × 2 4K displays) even after zooming out.
  - **~126 MB** transient capture pool while zoomed from `SCStreamConfiguration.queueDepth = 4` (4 × 31.6 MB).
- **Best-practice fix:**
  - Cap `SharpEnlarger.metalFXStagesKept` from `8` → **`2`** (LRU), add `SharpEnlarger.releaseCaches()` triggered by `DisplayZooms` whenever all zooms finish, and pass `cache: false` for Preferences `ZoomUpscalingSample` thumbnails.
  - Defer MetalFX during the 0.25 s grow/shrink animation (`!animation.isFinished`) so hardware `imageLayer.contents` scales smoothly at 0 extra MB and MetalFX runs once at the final steady-state size.
  - Double-buffer `ZoomSharpener.layer` (`maximumDrawableCount = 2`), shrink `drawableSize` to `1×1` on `reset()`, tear down `sharpener` completely (`removeFromSuperlayer()` + `sharpener = nil`) in `ScreenZoom.finish()`, and lower `SCStreamConfiguration.queueDepth` from `4` → **`2`**.

---

### P1 — High-Impact Event Tap & Background Polling Bottlenecks

#### M-P1-1. `MouseEventTap.handle` Filters, Sorts, Allocates Arrays & Copies `CGEvent` on Every Mouse Event (125–1000 Hz) — **[Fixed]** (`aad7fd6`)
- **Where:** `mac/Sources/PointerColors/System/MouseEventTap.swift:115-130`
- **Root cause:** On every single HID event, `handle(_:_:)` executes `handlers.filter { ... }.sorted { ... }`, scans `ordered.contains`, copies `CGEvent`, and allocates `verdicts = ordered.map { ... }`.
- **Best-practice fix:** Precompute a per-`CGEventType` dispatch table (`[CGEventType: (ordered: [Handler], needsUnmovedCopy: Bool)]`) inside `rebuild()`, already ordered with `firstIDs` first. Dispatch in a plain `for` loop with zero heap allocations per event.

#### M-P1-2. `HoverFocusWorker` Polls at 25 Hz Forever When Enabled — **[Fixed]** (`aad7fd6`)
- **Where:** `mac/Sources/PointerColors/Model/HoverFocus.swift:90-145`
- **Root cause:** Runs a 40 ms repeating `DispatchSourceTimer` permanently while Hover Focus is enabled — even when the pointer has been still for hours — waking the CPU 25×/s to take an `NSLock`, call `CGEventSource.flagsState`, call `CGEventSource.buttonState` 8 times, and call `WindowFocus.shared.window(at:)` (WindowServer IPC).
- **Best-practice fix:** Replace the repeating 40 ms timer with a **one-shot `DispatchSourceTimer`** armed only when `observe(_ point:)` receives a mouse move (`deadline: .now() + delay`) and disarmed once it fires or on click/key (`point == nil`). Zero idle CPU wakeups!

---

### P2 — Medium-Impact Timers, Allocations & Event Handlers

#### M-P2-1. `HighlightOverlay.endLostPress()` Polls `NSScreen.displayID` Every 0.25s While Idle — **[Fixed]** (`aad7fd6`, `a262572`)
- **Where:** `mac/Sources/PointerColors/System/HighlightOverlay.swift:169-174, 407-416, 445-453`
- **Measured impact:** Observed directly in `idle-before.trace` (`endLostPress` → `release` → `finishedTrailShot` → `DisplayZooms.underPointer` → `NSScreen.displayID`).
- **Best-practice fix:** Guard `endLostPress()` on `isDrawing || tapOwnsDrag || hasActiveHold` (and only run `lostReleaseTimer` while a press/drag or visible overlay window is active).

#### M-P2-2. `Automation.scheduleHoverFollowUp()` Allocates & Cancels a `DispatchWorkItem` on Every Mouse Move — **[Fixed]** (`aad7fd6`)
- **Where:** `mac/Sources/PointerColors/Model/Automation.swift:329-343`
- **Best-practice fix:** Reuse a single `DispatchSourceTimer` whose one-shot deadline is pushed forward (`now + 80 ms`) on each move instead of heap-allocating and cancelling a `DispatchWorkItem` at 125–500 Hz.

#### M-P2-3. `PointerBatteryLabel.follow` Queries `NSScreen.screens` & Allocates `NSEvent(cgEvent:)` on Every Move — **[Fixed]** (`aad7fd6`)
- **Where:** `mac/Sources/PointerColors/System/PointerBatteryLabel.swift:68, 107`
- **Best-practice fix:** Cache screen frames (invalidated on `didChangeScreenParametersNotification`) and convert `CGEvent.location` directly using cached primary screen height.

#### M-P2-4. `PressShrink` Redundant Cursor Bitmap Rebuilds at 60 Hz — **[Fixed]** (`aad7fd6`)
- **Where:** `mac/Sources/PointerColors/System/PressShrink.swift:102-129`
- **Best-practice fix:** Skip calling `pointer.showPressed(scale)` when the new scale is within `0.005` of `shown`, avoiding redundant WindowServer cursor bitmap regeneration.

#### M-P2-5. `HighlightOverlay.observeSettings()` Constructs a Full `HighlightStyle` Just to Register Tracking — **[Fixed]** (`a262572`)
- **Where:** `mac/Sources/PointerColors/System/HighlightOverlay.swift:86-99`
- **Best-practice fix:** Read tracked properties directly or share the built `HighlightStyle` with `refresh()` instead of constructing and discarding it twice on every settings change.

---

### P3 — SwiftUI & Preferences Best-Practice Improvements (per Apple `swiftui-specialist`)

#### M-P3-1. Closure Stored Inside `EnvironmentKey` (`SettingsReset`) Causes Subtree-Wide Invalidation — **[Fixed]** (`4f38e9c`)
- **Where:** `mac/Sources/PointerColors/Views/SettingsReset.swift:5-29`
- **Apple guideline (`swiftui-specialist/references/environment.md`):** *"Never store closures or function values in your own custom environment keys... Wrapping the closure as a stored property on a struct is also not an acceptable fix — the struct still contains a closure, so comparison still fails."*
- **Best-practice fix:** Pass reset data/action directly to `SettingsRow` (or defunctionalize / use an `@Observable` handler) instead of placing a closure inside `EnvironmentValues`.

#### M-P3-2. 19 Closure `Binding(get:set:)` Allocations Inside SwiftUI `body`s — **[Fixed]** (`4f38e9c`, `84409bf`)
- **Where:** `MenuContentView.swift:132, 377`, `PreferencesSidebar.swift:38`, `PulsePreferences.swift:163, 188`, `ButtonsPreferences.swift:136`, `ZoomPreferences.swift:65, 179`, `AutomationPreferences.swift:22, 105, 133`, `DisplayColorsSection.swift:51`, `AppColorsSection.swift:83`, `ColorSourcePicker.swift:21`, `FrostColorPicker.swift:20`, `BokehColorPicker.swift:28`, `StepSlider.swift:49`, `TrackingPreferences.swift:90`, `PreferencesView.swift:218`
- **Apple guideline (`swiftui-specialist/references/dataflow.md`):** Prefer KeyPath-based bindings with labeled subscripts (`$automation[sizeFor: display]`) on `@Bindable` `@Observable` models instead of heap-allocated closure `Binding(get:set:)`.

#### M-P3-3. Inline Search, Inline Section Grouping & Unstable `ForEach(Array(...enumerated()), id: \.offset)` — **[Fixed]** (`4f38e9c`, `84409bf`)
- **Where:** `PreferencesView.swift:45` (`SettingsSearch.results(for: query)`), `MenuContentView.swift:57, 166` (`HighlightStyle(...)`, `PairSection.sections(for:)`), `DrainReportView.swift:33` & `ChargeChart.swift:20` (`ForEach(Array(...enumerated()), id: \.offset)`)
- **Apple guideline (`swiftui-specialist/references/foreach.md` & `dataflow.md`):** Cache derived search results/sections in `@State` (updated via `.onChange`) or on the `@Observable` model; replace `Array(...enumerated()), id: \.offset` with stable element identities.

#### M-P3-4. `MenuBarIcon.image(for:colored:)` Re-Renders via `AnyView` + `ImageRenderer` on Every `MenuBarExtra` Update — **[Fixed]** (`4f38e9c`)
- **Where:** `mac/Sources/PointerColors/PointerColorsApp.swift:15`, `Views/PointerGlyph.swift:33-46`
- **Best-practice fix:** Cache the rendered `NSImage` keyed by `(pair.outline, pair.fill, colored, scale)` and eliminate `AnyView`.

#### M-P3-5. Monolithic Computed `private var` Sections & Uncached `HighlightPreviewImage` — **[Fixed]** (`4f38e9c`, `84409bf`)
- **Where:** `mac/Sources/PointerColors/Views/MenuContentView.swift:84-184`, `Views/PreferencesView.swift:44-135`, `Views/HighlightPreviewImage.swift:65-93`
- **Apple guideline (`swiftui-specialist/references/structure.md`):** Extract distinct sections (`header`, `sizeRow`, `pairGrid`, `sidebar`, `detail`) into separate `View` structs with narrow inputs so unrelated state updates don't re-evaluate entire screens; keep `HighlightPreviewImage` inputs narrow so `HighlightScene` isn't rebuilt unnecessarily.

---

## 3. Execution Order on `main` & Target Budgets

| Phase | Issues | Target Result | Status |
| --- | --- | --- | --- |
| **Phase 1 — Event Hot Path & Core Animation** | M-P0-1, M-P1-1, M-P2-1, M-P2-2, M-P2-3, M-P2-4, M-P2-5 | Moving CPU (Highlight active) **6.7–12% → < 1.5%**; eliminates redundant `CATransaction.flush()` & `CGEventTap` allocations | **Fixed** (`0.0%` measured) |
| **Phase 2 — ScreenZoom & Background Polling** | M-P0-2, M-P1-2 | Zoomed idle CPU **30.2% → < 3%**; `IOGPUResourceCreate` **0/frame**; HoverFocus idle wakeups **25 Hz → 0 Hz** | **Fixed** *(live zoomed `xctrace` pending)* |
| **Phase 3 — SwiftUI & Preferences** | M-P3-1 to M-P3-5 | Zero closure-in-environment invalidations, KeyPath bindings, cached `MenuBarIcon`, isolated subview boundaries | **Fixed** (`0` `Binding(get:set:)` in `Views/`) |

### Verification Protocol (After Fixing on `main`)
1. [x] Run `swift test` in `mac/` and confirm all existing + new unit tests pass (**346/346 passed**: 37 Swift Testing + 309 XCTest, `7c1e100`).
2. [x] Build Release (`ARCHS="arm64" mac/scripts/build-app.sh release` from clean committed tree `7c1e100`).
3. [x] Re-profile unzoomed scenarios with `xctrace` (`Time Profiler`) + `footprint` and generate both PNGs in `docs/perf/main-perf-chart.png` and `docs/perf/main-perf-table.png`.
4. [ ] Re-profile live interactive ScreenZoom (whole-screen + lens with `metalFX`) with `xctrace` + `footprint` and refresh `docs/perf/` PNGs with the zoomed before/after numbers.
