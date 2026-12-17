# Pointer Colors — Performance Audit & Improvement Plan (`main` branch)

> **Audit date:** 2026-12-17 · **Branch:** `main`  
> **Hardware:** Apple M4 Max · macOS 27.3 (26C62) · 3 displays (PA329CRV 3840×2160, Built-in Liquid Retina XDR 3456×2234 @ 120 Hz ProMotion EDR, ASUS PA279 3840×2160)  
> **Tools & Skills used:** Apple `xctrace` (Instruments 27.2 `Time Profiler`, `Summary: CPU Usage`, `Hang Risks`), `footprint`, `swiftui-specialist`, `app-intents-specialist`  
> **Companion report:** Trail-specific performance issues live in `performance-improvement-trail.md` on the `trail` branch.

---

## 1. Baseline Measurements (Core App on `main`)

| Scenario | Poll Rate | App CPU (Avg / Peak via `xctrace` & `ps`) | WindowServer CPU | Physical Footprint (`footprint`) | Primary Bottlenecks Measured |
| --- | ---: | ---: | ---: | ---: | --- |
| Highlight active (Laser ON, Ring OFF), Zoom OFF | 125 Hz | 6.7% avg | 50.9% | 24 MB | Duplicate `followEarly` + `handle` + `CATransaction.flush()` on every mouse move; `RingLayerView`/`PointerHoleMask` CA IPC |
| Highlight active, ScreenZoom active | 125 Hz | **30.2% avg / 100.0% peak** | 68.2–92.4% | 328 MB | `ZoomSharpener.texture` `IOGPUResourceCreate` (17.3%), `RingLayerView` + `PointerHoleMask` `CATransaction.commit` (12.1%) |

---

## 2. Complete `main`-Branch Issue Catalog & Best-Practice Fixes (14 Issues)

### P0 — Critical CPU & WindowServer Spikes

#### M-P0-1. Duplicate Mouse-Move Handling (`followEarly` + `handle`), Unconditional `CATransaction.flush()` at 125–1000 Hz, & Unconditional CA Commits in `RingLayerView` / `PointerHoleMask`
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

#### M-P0-2. `ZoomSharpener.texture(of:number:)` Recreates `MTLTexture` (`IOGPUResourceCreate`) Every Frame + `waitUntilScheduled()` on Main Thread + Static `ScreenZoom.tick`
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

---

### P1 — High-Impact Event Tap & Background Polling Bottlenecks

#### M-P1-1. `MouseEventTap.handle` Filters, Sorts, Allocates Arrays & Copies `CGEvent` on Every Mouse Event (125–1000 Hz)
- **Where:** `mac/Sources/PointerColors/System/MouseEventTap.swift:115-130`
- **Root cause:** On every single HID event, `handle(_:_:)` executes `handlers.filter { ... }.sorted { ... }`, scans `ordered.contains`, copies `CGEvent`, and allocates `verdicts = ordered.map { ... }`.
- **Best-practice fix:** Precompute a per-`CGEventType` dispatch table (`[CGEventType: (ordered: [Handler], needsUnmovedCopy: Bool)]`) inside `rebuild()`, already ordered with `firstIDs` first. Dispatch in a plain `for` loop with zero heap allocations per event.

#### M-P1-2. `HoverFocusWorker` Polls at 25 Hz Forever When Enabled
- **Where:** `mac/Sources/PointerColors/Model/HoverFocus.swift:90-145`
- **Root cause:** Runs a 40 ms repeating `DispatchSourceTimer` permanently while Hover Focus is enabled — even when the pointer has been still for hours — waking the CPU 25×/s to take an `NSLock`, call `CGEventSource.flagsState`, call `CGEventSource.buttonState` 8 times, and call `WindowFocus.shared.window(at:)` (WindowServer IPC).
- **Best-practice fix:** Replace the repeating 40 ms timer with a **one-shot `DispatchSourceTimer`** armed only when `observe(_ point:)` receives a mouse move (`deadline: .now() + delay`) and disarmed once it fires or on click/key (`point == nil`). Zero idle CPU wakeups!

---

### P2 — Medium-Impact Timers, Allocations & Event Handlers

#### M-P2-1. `HighlightOverlay.endLostPress()` Polls `NSScreen.displayID` Every 0.25s While Idle
- **Where:** `mac/Sources/PointerColors/System/HighlightOverlay.swift:169-174, 407-416, 445-453`
- **Measured impact:** Observed directly in `idle-before.trace` (`endLostPress` → `release` → `finishedTrailShot` → `DisplayZooms.underPointer` → `NSScreen.displayID`).
- **Best-practice fix:** Guard `endLostPress()` on `isDrawing || tapOwnsDrag || hasActiveHold` (and only run `lostReleaseTimer` while a press/drag or visible overlay window is active).

#### M-P2-2. `Automation.scheduleHoverFollowUp()` Allocates & Cancels a `DispatchWorkItem` on Every Mouse Move
- **Where:** `mac/Sources/PointerColors/Model/Automation.swift:329-343`
- **Best-practice fix:** Reuse a single `DispatchSourceTimer` whose one-shot deadline is pushed forward (`now + 80 ms`) on each move instead of heap-allocating and cancelling a `DispatchWorkItem` at 125–500 Hz.

#### M-P2-3. `PointerBatteryLabel.follow` Queries `NSScreen.screens` & Allocates `NSEvent(cgEvent:)` on Every Move
- **Where:** `mac/Sources/PointerColors/System/PointerBatteryLabel.swift:68, 107`
- **Best-practice fix:** Cache screen frames (invalidated on `didChangeScreenParametersNotification`) and convert `CGEvent.location` directly using cached primary screen height.

#### M-P2-4. `PressShrink` Redundant Cursor Bitmap Rebuilds at 60 Hz
- **Where:** `mac/Sources/PointerColors/System/PressShrink.swift:102-129`
- **Best-practice fix:** Skip calling `pointer.showPressed(scale)` when the new scale is within `0.005` of `shown`, avoiding redundant WindowServer cursor bitmap regeneration.

#### M-P2-5. `HighlightOverlay.observeSettings()` Constructs a Full `HighlightStyle` Just to Register Tracking
- **Where:** `mac/Sources/PointerColors/System/HighlightOverlay.swift:86-99`
- **Best-practice fix:** Read tracked properties directly or share the built `HighlightStyle` with `refresh()` instead of constructing and discarding it twice on every settings change.

---

### P3 — SwiftUI & Preferences Best-Practice Improvements (per Apple `swiftui-specialist`)

#### M-P3-1. Closure Stored Inside `EnvironmentKey` (`SettingsReset`) Causes Subtree-Wide Invalidation
- **Where:** `mac/Sources/PointerColors/Views/SettingsReset.swift:5-29`
- **Apple guideline (`swiftui-specialist/references/environment.md`):** *"Never store closures or function values in your own custom environment keys... Wrapping the closure as a stored property on a struct is also not an acceptable fix — the struct still contains a closure, so comparison still fails."*
- **Best-practice fix:** Pass reset data/action directly to `SettingsRow` (or defunctionalize / use an `@Observable` handler) instead of placing a closure inside `EnvironmentValues`.

#### M-P3-2. 19 Closure `Binding(get:set:)` Allocations Inside SwiftUI `body`s
- **Where:** `MenuContentView.swift:132, 377`, `PreferencesSidebar.swift:38`, `PulsePreferences.swift:163, 188`, `ButtonsPreferences.swift:136`, `ZoomPreferences.swift:65, 179`, `AutomationPreferences.swift:22, 105, 133`, `DisplayColorsSection.swift:51`, `AppColorsSection.swift:83`, `ColorSourcePicker.swift:21`, `FrostColorPicker.swift:20`, `BokehColorPicker.swift:28`, `StepSlider.swift:49`, `TrackingPreferences.swift:90`, `PreferencesView.swift:218`
- **Apple guideline (`swiftui-specialist/references/dataflow.md`):** Prefer KeyPath-based bindings with labeled subscripts (`$automation[sizeFor: display]`) on `@Bindable` `@Observable` models instead of heap-allocated closure `Binding(get:set:)`.

#### M-P3-3. Inline Search, Inline Section Grouping & Unstable `ForEach(Array(...enumerated()), id: \.offset)`
- **Where:** `PreferencesView.swift:45` (`SettingsSearch.results(for: query)`), `MenuContentView.swift:57, 166` (`HighlightStyle(...)`, `PairSection.sections(for:)`), `DrainReportView.swift:33` & `ChargeChart.swift:20` (`ForEach(Array(...enumerated()), id: \.offset)`)
- **Apple guideline (`swiftui-specialist/references/foreach.md` & `dataflow.md`):** Cache derived search results/sections in `@State` (updated via `.onChange`) or on the `@Observable` model; replace `Array(...enumerated()), id: \.offset` with stable element identities.

#### M-P3-4. `MenuBarIcon.image(for:colored:)` Re-Renders via `AnyView` + `ImageRenderer` on Every `MenuBarExtra` Update
- **Where:** `mac/Sources/PointerColors/PointerColorsApp.swift:15`, `Views/PointerGlyph.swift:33-46`
- **Best-practice fix:** Cache the rendered `NSImage` keyed by `(pair.outline, pair.fill, colored, scale)` and eliminate `AnyView`.

#### M-P3-5. Monolithic Computed `private var` Sections & Uncached `HighlightPreviewImage`
- **Where:** `mac/Sources/PointerColors/Views/MenuContentView.swift:84-184`, `Views/PreferencesView.swift:44-135`, `Views/HighlightPreviewImage.swift:65-93`
- **Apple guideline (`swiftui-specialist/references/structure.md`):** Extract distinct sections (`header`, `sizeRow`, `pairGrid`, `sidebar`, `detail`) into separate `View` structs with narrow inputs so unrelated state updates don't re-evaluate entire screens; keep `HighlightPreviewImage` inputs narrow so `HighlightScene` isn't rebuilt unnecessarily.

---

## 3. Execution Order on `main` & Target Budgets

| Phase | Issues | Target Result |
| --- | --- | --- |
| **Phase 1 — Event Hot Path & Core Animation** | M-P0-1, M-P1-1, M-P2-1, M-P2-2, M-P2-3, M-P2-4, M-P2-5 | Moving CPU (Highlight active) **6.7–12% → < 1.5%**; eliminates redundant `CATransaction.flush()` & `CGEventTap` allocations |
| **Phase 2 — ScreenZoom & Background Polling** | M-P0-2, M-P1-2 | Zoomed idle CPU **30.2% → < 3%**; `IOGPUResourceCreate` **0/frame**; HoverFocus idle wakeups **25 Hz → 0 Hz** |
| **Phase 3 — SwiftUI & Preferences** | M-P3-1 to M-P3-5 | Zero closure-in-environment invalidations, KeyPath bindings, cached `MenuBarIcon`, isolated subview boundaries |

### Verification Protocol (After Fixing on `main`)
1. Run `swift test` in `mac/` and confirm all existing + new unit tests pass.
2. Build Release (`mac/scripts/build-app.sh release` — checking `git status` per project rules first).
3. Re-profile with `xctrace` (`Time Profiler` + `Summary: CPU Usage` + `Hang Risks`) + `footprint` on the exact same scenarios, and generate the neon dark before/after PNG via `perf-before-after`.
