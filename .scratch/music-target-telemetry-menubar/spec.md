# OpenDX Remastered — Per-App Audio Target, Live Music Telemetry Toggle & Menu Bar Quick Controls (v1.1)

Status: resolved

## Problem Statement

While OpenDX Remastered v1.0.0 captures Mac system audio natively without virtual audio drivers, daily use surfaces three areas of friction in Music Sync and quick menu-bar control:

- **No way to isolate a single application's audio:** Mac system audio capture always listens to *all* Mac audio at once. System notification dings, chat pings, video calls, and background browser tabs animate the LED strip alongside the user's music player—whereas browser OpenDX users were used to targeting just one media app.
- **Unnecessary UI redraw work from Live Music Telemetry:** The real-time signal and physical wire output readout inside **Dimming & Dynamics** is invaluable while tuning curves, but once a user is happy with their preset, keeping those live readouts active continues scanning outbound wire bytes and triggering 10 Hz SwiftUI view updates whenever the Music panel is open.
- **Extra trips to the Main Window & crowded Menu Bar slider:** Switching Music Sync **Visualization Style** or **Dimming & Dynamics** presets requires opening the full Main Window instead of clicking right from the Menu Bar popover. Additionally, the Menu Bar Brightness slider displays dense vertical tick lines instead of a clean flat track.

## Solution

Enhance Music Sync and the Menu Bar popover across four cohesive improvements while preserving OpenDX Remastered's lean native macOS architecture:

- **Per-App Audio Target via Core Audio Process Tap (ADR-0001):** Add an in-app **Audio Target** selector shared by both Mac system-audio sources (`Mac audio → effects in this app` and `Mac audio → controller rhythm 0x98`). Users can keep **All Mac Audio** or isolate any running application (such as Spotify, Apple Music, or Google Chrome) through a searchable popover with persisted **Favorites (★)**, **Playing Now** badges, live hot-swapping, and an armed **`Waiting for <App>…`** state that auto-attaches whenever the app launches, starts playing, or respawns audio helper processes.
- **Opt-In Live Music Telemetry:** Add a persisted **Live Music Telemetry** toggle inside **Dimming & Dynamics**, defaulting to **Off**. When turned off, the telemetry readout and level bars hide cleanly, stale metrics clear immediately, and both the background wire-byte scan and 10 Hz `@Observable` / UI updates are bypassed completely.
- **Menu Bar Music Quick Controls:** When **Music** mode is selected with an app-rendered **Audio Source**, widen the Menu Bar popover slightly (`310pt`) to surface compact pill grids for **Visualization Style** and **Dimming & Dynamics** presets plus the active **Audio Target** status line right alongside Start/Stop Music Sync—keeping non-Music popovers compact.
- **Flat Menu Bar Brightness Slider:** Give the Menu Bar Brightness slider a smooth, tick-free flat track while leaving all Main Window sliders unchanged.

## User Stories

### Per-App Audio Target Discovery, Search & Favorites

1. As a Music Sync user, I want to choose between **All Mac Audio** and a single running application as my **Audio Target**, so that only my chosen music player or browser animates the LED strip without Slack pings or system alerts interfering.
2. As a Music Sync user, I want the **Audio Target** selector to be available for both Mac system-audio **Audio Sources** (app-rendered effects and experimental controller rhythm `0x98`), so that per-app audio isolation works consistently regardless of where music effects are rendered.
3. As a Music Sync user, I want the **Audio Target** selector to stay hidden when using Mac microphone or the controller's built-in microphone, so that irrelevant controls do not clutter non-system-audio sources.
4. As a Music Sync user, I want clicking the **Audio Target** button in the Music panel to open a searchable popover listing **All Mac Audio** pinned at the top followed by **Favorites**, **Playing Now**, and **Other Running Apps**, so that I can find the app I want in seconds.
5. As a Music Sync user, I want to type in a live **Search** box inside the **Audio Target** popover to filter applications by display name or bundle identifier, so that I can quickly locate a specific app even when dozens of apps are open.
6. As a Music Sync user, I want apps that are currently producing audio output to appear in a **Playing Now** section (and show a clear playing indicator), so that I can spot whichever app is currently playing music immediately.
7. As a Music Sync user, I want all open desktop applications (excluding OpenDX Remastered itself) to appear in the **Audio Target** popover even before they start playing audio, so that I can select Spotify or Chrome first and press Play afterward.
8. As a Music Sync user, I want a **Refresh** button alongside the **Audio Target** selector, so that I can manually refresh the running application and playing-audio list on demand.
9. As a Music Sync user, I want to star or unstar any application row in the **Audio Target** popover as a Favorite (★), so that my go-to media apps are always pinned near the top.
10. As a Music Sync user, I want my Favorite **Audio Targets** to persist across app restarts and remain visible in the **Favorites** section even when those apps are currently closed (clearly marked as not running), so that I can arm my favorite music player even before opening it.
11. As a Music Sync user, I want my currently selected **Audio Target** (whether **All Mac Audio** or a specific app's bundle identifier and display name) to persist across app restarts and macOS sleep/wake, so that my setup resumes automatically without re-selecting my player.
12. As a Music Sync user, I want an offline persisted **Audio Target** to still display cleanly in the selector as `<App Name> (Not running)`, so that I always know which app is configured rather than seeing a broken or blank control.

### Per-App Audio Capture Lifecycle, Hot-Swap & Helper Processes

13. As a Music Sync user, I want changing the **Audio Target** while Music Sync is already running to hot-swap the active audio tap immediately without requiring me to click Stop and Start again, so that switching between apps or returning to **All Mac Audio** feels seamless.
14. As a Music Sync user, I want targeting a multi-process application (such as Google Chrome, Microsoft Edge, Arc, Spotify, or Electron apps) to capture audio from that application and its audio helper child processes, so that web players and desktop wrappers animate the LED strip reliably.
15. As a Music Sync user, I want starting Music Sync while targeting an app that is not yet open or has not initialized audio output yet to arm cleanly in a **`Waiting for <App>…`** state with dark LEDs instead of failing or bleeding other system sounds, so that my strip stays calm until my chosen app plays.
16. As a Music Sync user, I want an armed **`Waiting for <App>…`** session to automatically attach the audio tap and transition to **`Listening · <App>`** the moment the targeted app launches or starts outputting audio, so that lighting begins hands-free when I press Play.
17. As a Music Sync user, I want quitting or restarting the targeted app (or having a browser respawn its audio helper process) while Music Sync is running to smoothly return to **`Waiting for <App>…`** with dark LEDs and automatically re-attach when the app outputs audio again, so that restarts never break my Music Sync session.
18. As a Music Sync user, I want switching away from Music Sync, stopping Music Sync, or putting my Mac to sleep while in **`Waiting for <App>…`** to disarm the wait state cleanly and cancel target-watching capture state, so that no background capture resources linger.
19. As a Music Sync user, I want macOS wake and launch auto-resume to preserve my selected **Audio Target** without triggering unsolicited macOS permission prompts, so that per-app Music Sync integrates safely with existing macOS TCC rules.
20. As a Music Sync user, I want system audio permission to be marked confirmed only after a real Core Audio tap succeeds (not merely while waiting for an offline app), so that ungranted permissions are never falsely assumed on future auto-resumes.
21. As a Music Sync user, I want the Music panel status badge to clearly distinguish between **`Listening · All Mac Audio`**, **`Listening · <App>`**, **`Waiting for <App>…`**, **`Streaming · 0x98 (<App>)`**, and **`Listening · Mac mic`**, so that I can verify at a glance exactly what is driving the strip.

### Opt-In Live Music Telemetry

22. As a Music Sync user, I want a compact **Live Music Telemetry** toggle inside the **Dimming & Dynamics** card, so that I can turn the real-time signal and wire readout on while tuning and off during normal listening.
23. As a Music Sync user, I want **Live Music Telemetry** to default to **Off** (including when upgrading from v1.0.0 settings), so that steady-state listening avoids unnecessary UI redraws out of the box.
24. As a Music Sync user, I want turning **Live Music Telemetry** off to cleanly collapse and hide the telemetry box without leaving an empty placeholder frame, so that the **Dimming & Dynamics** card becomes cleaner and more compact.
25. As a Music Sync user, I want turning **Live Music Telemetry** off to clear stale telemetry numbers and completely skip both the background wire-byte scan and the 10 Hz observable UI updates, so that disabling telemetry genuinely saves processing work.
26. As a Music Sync user, I want turning **Live Music Telemetry** back on while listening to immediately resume live raw audio, gated level, auto-gain peak/boost, physical wire peak/average, and dark LED readouts, so that I can inspect dimming behavior anytime.
27. As a Music Sync user, I want my **Live Music Telemetry** on/off preference to persist across app restarts, so that it stays in whichever state I prefer.

### Menu Bar Popover Enhancements & Flat Brightness Slider

28. As a Menu Bar user, I want the Brightness slider in the Menu Bar popover to render as a clean flat track without vertical tick-mark lines while still snapping to exact integer percentages (`0–100%`), so that the Menu Bar popover looks crisp and uncluttered.
29. As a Main Window user, I want all sliders in the Main Window to remain unchanged with their existing behavior and appearance, so that only the Menu Bar Brightness slider changes.
30. As a Menu Bar user, I want compact **Visualization Style** pill buttons (`Spectrum`, `Bass pulse`, `VU meter`, `Beat flash`, `Energy flow`) directly inside the Menu Bar popover whenever **Music** mode is selected with an app-rendered **Audio Source**, so that I can switch visualizer styles in one click without opening the Main Window.
31. As a Menu Bar user, I want compact **Dimming & Dynamics** preset pill buttons (`Classic`, `Balanced`, `Deep Contrast`, `Ambient Glow`, `Fixed Ref`) directly inside the Menu Bar popover whenever **Music** mode is selected with an app-rendered **Audio Source**, plus a subtle indicator when a **Custom** dimming recipe is active, so that I can change contrast presets quickly from the menu bar.
32. As a Menu Bar user, I want the Menu Bar popover to widen slightly (`310pt`) so preset labels like **Deep Contrast** and **Ambient Glow** fit cleanly on single lines without awkward wrapping or truncation.
33. As a Menu Bar user, I want the Menu Bar Music quick controls to hide cleanly when another lighting mode (Static, Gradient, Effects, Screen) is selected, while keeping the independent **Stop Music Sync** button visible whenever Music Sync is running in the background, so that the popover stays compact and orthogonal.
34. As a Menu Bar user, I want the active Music Sync status and **Audio Target** (such as **`Listening · Spotify`** or **`Waiting for Spotify…`**) to display cleanly beneath the Start/Stop Music Sync button in the Menu Bar popover, so that I always know which app is driving the lights without needing an app picker in the menu bar.
35. As a user switching controls from either the Menu Bar popover or the Main Window, I want **Visualization Style**, **Dimming & Dynamics** presets, **Brightness**, and Music Sync status to stay instantaneously synchronized across both surfaces, so that both views always agree.

## Implementation Decisions

### Domain Model & Persistence (`OpenDXCore`)

- **Audio Target Value Type:** Introduce a `Codable`, `Equatable`, `Hashable`, `Sendable` **Audio Target** domain model representing either `.allSystemAudio` or `.application(bundleIdentifier: String, displayName: String)`, alongside a discovered **Audio Target Application** descriptor carrying `bundleIdentifier`, `displayName`, and `isPlayingAudio` (plus `isRunning` state for offline favorites).
- **Backward-Compatible `AppSettings` Schema Extensions:** Extend persisted application settings with three fields, all decoded via `decodeIfPresent` with safe defaults so v1.0.0 persisted JSON loads seamlessly:
  - `musicAudioTarget`: defaults to `.allSystemAudio`.
  - `favoriteAudioTargets`: ordered deduplicated array of pinned application targets (bundle identifier + display name), defaults to `[]`.
  - `showLiveMusicTelemetry`: boolean defaulting to `false`.
- **Music Sync Status Expansion:** Extend `MusicSyncStatus` to represent the armed waiting state explicitly (e.g., `waitingForTarget(source: MusicSource, targetName: String)` alongside `listening(source: MusicSource, target: AudioTarget)`), updating `isActive` so `waitingForTarget` counts as active (enabling **Stop**, showing in the Menu Bar, and participating cleanly in sleep/wake teardown and restore).

### Extended Bottom-Edge Audio Capture Adapter Contract (`OpenDXCore` ↔ `OpenDXApp`)

- **Single Adapter Boundary:** Extend the existing `AudioCaptureAdapter` protocol rather than introducing a separate process-monitor adapter:
  - Query available running desktop applications with live playing-audio status (`listAudioTargets()`).
  - Register a target/process-list change callback (`setTargetListChangeHandler`) so `OpenDXSession` receives live updates when apps launch, quit, start/stop audio output, or respawn Core Audio client processes.
  - Accept the desired **Audio Target** in `startCapture(source:target:handler:)`, returning an explicit capture start outcome (`.attached` vs `.waitingForTarget`) so `OpenDXSession` knows immediately whether a real Core Audio tap attached or whether capture is armed waiting for the app to initialize audio.
- **Native macOS Core Audio Process Matching (`OpenDXApp` Platform Adapter — ADR-0001):**
  - Enumerate desktop applications via `NSWorkspace.shared.runningApplications` (regular activation policy, excluding the current process bundle identifier) and cross-reference `kAudioHardwarePropertyProcessObjectList` (`kAudioProcessPropertyPID`, `kAudioProcessPropertyBundleID`, `kAudioProcessPropertyIsRunningOutput`) to mark apps actively outputting audio.
  - Match all Core Audio process objects belonging to a selected application by matching exact bundle identifier, helper sub-bundle prefix (`<bundleID>.`), and process ancestry (walking parent PIDs back to any running process with that bundle identifier) so multi-process browsers (Chrome, Edge, Arc, Firefox) and Electron wrappers (Spotify, Discord) are captured as one logical app.
  - When targeting `.allSystemAudio`, continue using `CATapDescription(stereoGlobalTapButExcludeProcesses:)` excluding OpenDX Remastered itself. When targeting a specific application and matching Core Audio process objects exist, create `CATapDescription(stereoMixdownOfProcesses:)` across all matched process `AudioObjectID`s.
  - Register Core Audio property listeners (`kAudioHardwarePropertyProcessObjectList`) and `NSWorkspace` launch/terminate notifications to push target-list change events and detect when a targeted app starts playing, exits, or respawns helper processes so the tap attaches or re-attaches cleanly.
  - Ensure Core Audio teardown order remains strictly `AudioDeviceStop` → `AudioDeviceDestroyIOProcID` → `AudioHardwareDestroyAggregateDevice` → `AudioHardwareDestroyProcessTap`, and ensure no active tap leaks when transitioning between attached and waiting states.

### Session Orchestration & Telemetry Gating (`OpenDXCore`)

- **Audio Target Intents on `OpenDXSession`:** Expose public intents on `OpenDXSession` for refreshing available targets (`refreshAudioTargets`), selecting an **Audio Target** (`selectAudioTarget`, hot-swapping live if Mac system-audio capture is currently running or armed), and toggling Favorites (`toggleFavoriteAudioTarget`). Maintain an observable `availableAudioTargets` list updated on startup/refresh/change events.
- **Wait & Auto-Attach Coordination:** When `startCapture` returns `.waitingForTarget`, set `musicSyncStatus = .waitingForTarget(...)`, keep `isMusicCaptureRunning = false` so the render kernel emits dark LEDs (and suppresses `0x98` loudness frames in `.pcdevice` mode), and **do not** mark `hasConfirmedSystemAudioPermission = true` until a subsequent attach returns `.attached`. When target-list change notifications indicate matching audio processes appeared (or vanished/changed while attached), re-sync the tap cleanly under a generation guard so stale async completions never override newer user actions.
- **Live Music Telemetry Gating:** Pass a boolean `collectMusicTelemetry` flag (equal to `settings.showLiveMusicTelemetry`) inside the per-frame render request to `RenderKernel`. When `false`, skip the `wireRGB` min/max/mean/dark-count loop completely and return `nil` telemetry so `OpenDXSession` never mutates `musicDimmingTelemetry` during ticks. When `setShowLiveMusicTelemetry(false)` is called, immediately reset `musicDimmingTelemetry = .empty`, persist the setting, and skip telemetry updates until re-enabled.

### SwiftUI App Shell (`OpenDXApp`)

- **Searchable Audio Target Popover (Music Panel):** Within the Music panel's Audio Source card (shown only when `musicSrc` is `.pc` or `.pcdevice`), display an **Audio Target** row with the active target label (including live playing dot or `(Not running)` indicator), a button opening a searchable `.popover`, and a **Refresh** button. Inside the popover, provide a search field filtering across **All Mac Audio**, **Favorites (★)**, **Playing Now**, and **Other Running Apps**, with an inline ★ button on every application row and instant selection.
- **Live Music Telemetry Toggle (Dimming & Dynamics Card):** Add a compact `Live Music Telemetry` toggle switch inside the **Dimming & Dynamics** card bound to `session.setShowLiveMusicTelemetry`. Conditionally render the `Live Signal & Physical Wire Output` block only when enabled so turning it off collapses the space cleanly.
- **Menu Bar Popover (`MenuBarPopoverView`):**
  - Remove the `step:` argument from the Menu Bar Brightness `Slider` only (retaining `Int($0.rounded())` in its binding) so macOS renders a flat, tick-free track without touching any Main Window sliders.
  - Widen the popover container from `288pt` to `310pt`.
  - When `settings.mode == .music` and `settings.musicSrc` is app-rendered (`.pc` or `.mic`), render compact pill grids for **Visualization Style** (all 5 styles) and **Dimming & Dynamics** presets (all 5 selectable presets + subtle `Custom` badge when custom settings are active) above the Music Start/Stop control.
  - Beneath the Music Start/Stop button, show a concise status/target line when listening or waiting (e.g., `Listening · Spotify`, `Waiting for Spotify…`, `Listening · All Mac Audio`) alongside existing permission/unavailable guidance.

## Testing Decisions

### What Makes a Good Test Here

Tests should exercise `OpenDXSession`'s public intents against `FakePlatformEnvironment` and assert **external, observable outcomes** only—persisted settings JSON, active capture requests (`source` and `target`), `musicSyncStatus` transitions, `previewColors`, encoded `SC`/`RB`/`0x98` wire bytes, `availableAudioTargets`, and `musicDimmingTelemetry`—without inspecting `RenderKernel` internals, private helper methods, or Core Audio C structs.

### Modules Tested

- **`OpenDXCore` via `OpenDXSession` seam tests (existing single seam):**
  - Extending `FakeAudioCaptureAdapter` in the test harness to simulate running/playing app lists, `.attached` vs `.waitingForTarget` outcomes, target-list change events, and permission/hardware errors.
  - Verifying Audio Target selection, Favorites (★) add/remove/deduplication, persistence round-trip, and backward-compatible v1.0.0 JSON decoding.
  - Verifying shared per-app targeting across both `.pc` and `.pcdevice` sources and non-interference with `.mic` and `.device`.
  - Verifying live hot-swap when changing **Audio Target** while listening.
  - Verifying the full **`Waiting for <App>…`** lifecycle: dark LEDs and suppressed `0x98` while waiting, `hasConfirmedSystemAudioPermission` held `false` until `.attached`, automatic attach when target appears/plays, return to waiting when target exits, automatic re-attach on respawn, clean cancellation on Stop / mode switch / sleep, and permission-safe launch/wake auto-resume.
  - Verifying **Live Music Telemetry** default `false`, skipped telemetry population while `Off`, active telemetry readouts while `On`, immediate reset to `.empty` on toggle `Off`, and persistence across restarts.
  - Verifying Menu Bar quick actions (switching `MusicStyle`, `MusicDimmingPreset`, `brightness`, and observing synchronized `musicSyncStatus.badgeText`) through `OpenDXSession`.

### Prior Art

- Existing `OpenDXSession` Music Sync, Screen Sync, and macOS Lifecycle seam test suites in `OpenDXCoreTests`—in particular the Screen Sync display-enumeration/reconfiguration/auto-recovery tests (which follow the exact same discovery + live hot-swap + unplug/replug auto-recovery pattern against `FakePlatformEnvironment`).

## Out of Scope

- **Multi-app simultaneous selection** (selecting two or more apps at once in a checkbox mixdown) — **Audio Target** is strictly either **All Mac Audio** or one application.
- **Per-window or per-browser-tab audio isolation** — macOS Core Audio isolates audio at the application/process level (see ADR-0001).
- **Audio Target picker dropdown inside the Menu Bar popover** — the Menu Bar remains focused, showing only the active status/target line alongside quick **Visualization Style** and **Dimming & Dynamics** pills.
- **Changing Main Window slider styles** — only the Menu Bar Brightness slider switches to a flat, tick-free track.
- **Modifying Screen Sync, Static Color, Gradient, Effects, Hardware Modes, or USB transports.**
- **Automated UI snapshot testing** — SwiftUI popover layouts, flat slider appearance, and real macOS Core Audio multi-process helper capture (Chrome, Spotify, Apple Music) will be verified via manual macOS hardware QA.

## Further Notes

- **macOS Safari WebKit Quirk:** Unlike Chromium browsers (whose helper processes share the `com.google.Chrome.*` bundle ID prefix and parent PID), macOS Safari delegates media playback to system-owned `com.apple.WebKit.GPU` XPC services that may not inherit Safari's bundle ID prefix. Native adapter matching should prioritize exact bundle ID, sub-bundle prefix, and parent-PID ancestry, and document any Safari-specific XPC caveat cleanly if encountered during real hardware QA.
- **ADR & Glossary Alignment:** All terminology follows `GLOSSARY.md` (**Audio Source**, **Audio Target**, **Live Music Telemetry**, **Debug Log**), and the Core Audio Process Tap architecture decision is recorded in `docs/adr/0001-per-app-audio-via-core-audio-process-tap.md`.
- **Target Release:** Planned for **OpenDX Remastered v1.1.0** on a dedicated feature branch (merged to `main` only after `./scripts/check.sh`, code review, and real-hardware QA pass).

## Comments

- Resolved on integration branch `feat/music-target-telemetry-menubar` (`aec546e`). All 5 vertical-slice tickets (`01`–`05`) implemented via TDD, reviewed along both Standards and Spec axes, all findings fixed with regression tests, and verified (`134/134` tests passing across 9 suites, 0 warnings).
