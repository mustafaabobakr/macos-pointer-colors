# DeviceDock — Project Instructions

## Required Skills

Always load and follow Apple's official Xcode skills (installed from `xcode-skills`; authoritative where they overlap with third-party skills):

### Core (load for Swift, SwiftUI, App Intents, and tests)

- `/swiftui-specialist` — Authoritative Apple SwiftUI best practices and performance guidance (`@Animatable`, `Environment`/`@Entry`, `@Observable`, `ForEach`/`List` identity, localization, soft-deprecated APIs).
- `/swiftui-whats-new-27` — OS 27 SwiftUI APIs, behaviors, and deprecations (`@State` macro, `@ViewBuilder`/`@ContentBuilder`, `reorderable()`, `AsyncImage` caching, `swipeActionsContainer()`, toolbar overflow, optional-item alerts/confirmation dialogs).
- `/app-intents-specialist` — Authoritative Apple App Intents best practices (execution model, `AppEntity`/queries, `AppEnum`, parameters, `@Dependency`, errors, donation, localization, App Shortcuts, URL representation).
- `/app-intents-whats-new-27` — OS 26/27 App Intents APIs, behaviors, and deprecations (`supportedModes`, `continueInForeground`, `UndoableIntent`, `requestChoice`, `CancellableIntent`, `LongRunningIntent`, `SnippetIntent`, Spotlight indexing, `AppIntentsTesting`).
- `/modernize-tests` — Modernizing test suites to Swift Testing (`@Test`, `#expect`, `#require`) and recommended patterns, or migrating from XCTest.

### Task-Specific Official Xcode Skills (load whenever the task touches these areas)

- `/xctrace` — Profiling, performance investigation, and optimization via Apple's `xctrace` CLI / Instruments (`.trace` and `.atrc` files).
- `/app-resizability` — Adapting layouts to resizable windows and multi-window support; replacing legacy shared-state APIs with context-appropriate alternatives.
- `/building-document-based-swiftui-applications` — Building or migrating document-based SwiftUI apps (`Document`, `DocumentGroup`, `DocumentReader`/`DocumentWriter`, `UTType`).
- `/audit-xcode-security-settings` — Auditing and enabling security-oriented compiler warnings, static analyzer checkers, and Enhanced Security build settings.
- `/device-interaction` — Verifying app behavior on device or simulator via screenshots, UI hierarchy, and touch interactions.
- `/adopt-c-bounds-safety` — Working with C code using or adopting `-fbounds-safety` pointer annotations, compiler settings, and runtime bounds debugging.

### Additional Swift & Concurrency Skills

- `/swift-concurrency-pro` — Swift 6.4 strict concurrency, structured concurrency, actor reentrancy, cancellation, and Swift Testing async patterns.
- `/write-swift` — Value-first modeling, approachable concurrency (`NonisolatedNonsendingByDefault`, `InferIsolatedConformances`, `.defaultIsolation(MainActor.self)` on the app target, `nonisolated` APIs on `DeviceDockCore`), Swift Testing (`@Test`, `#expect`, `#require`), `Logger` from `os` (never `print`).
- `/swiftui-pro` — Complementary SwiftUI conventions (one primary type per Swift file, folder layout grouped by feature); defer to `/swiftui-specialist` and `/swiftui-whats-new-27` on any conflict.
