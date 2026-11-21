# Coding Standards

Judgement rules for reviewing changes to OpenDX Remastered. Mechanical invariants (hardcoded bundle IDs, `[DEBUG-` tags, branding sync, single transport write choke point, and `swift test`) are enforced deterministically by `scripts/check.sh`.

## Architecture & Test Seams

- **Keep `OpenDXCore` platform-independent:** All state machines, protocol framing, renderers, DSP, and lifecycle orchestration live in `Sources/OpenDXCore/` with no UI or hardware framework imports (`AppKit`, `SwiftUI`, `IOKit`, `ScreenCaptureKit`, `CoreAudio`). OS/hardware access crosses `PlatformEnvironment` adapters wired in `Sources/OpenDXApp/Platform/`.
- **Test through `OpenDXSession`:** Write tests against `OpenDXSession`'s public intents using `FakePlatformEnvironment`. Assert observable outcomes—exact wire bytes/reports, preview colors, session state, persisted settings, and lifecycle transitions—rather than private internals.

## Time, Concurrency & Rendering

- **Split monotonic and wall-clock time:** Use `environment.clock.now` (monotonic uptime) for `dt`, FPS windows, keep-alive deduplication, timeouts, and debounce. Use `environment.clock.wallClockNow()` for user-visible timestamps such as `DebugLogEntry.timestamp`.
- **Keep per-frame compute off `@MainActor`:** Live repeating-timer ticks run rendering, FFT DSP, finalization, and 5-byte range compression on `RenderKernel`'s background queue, while `await session.renderTick()` stays deterministic for tests.
- **Serialize all outbound USB writes:** Route every controller write (`SC`, chunked `RB 0x86`, `RB 0x82`, `RB 0x85`/`0x87`/`0x8A`/`0x8B`/`0x97`/`0x98`, sleep/quit off-frames) through `OpenDXSession`'s serialized write gate (`withSerializedWireWrite` / `tryWithSerializedWireWrite`) so multi-report HID frames and chunked `RB` sequences never interleave.

## Mode & Hardware Parity

- **Cover all 6 `LightingMode` cases in global controls:** Any cross-cutting control (`setPower`, sleep/wake, quit, background music/screen feeds, mode transitions) must account for `.hardware` mode—both manual onboard effects (`0x85` / `0x97`) and hardware music sync (`.device` / `.pcdevice`).
- **Protect HID ownership cleanly:** On `1A86:FE07`, match only the vendor lighting interface (`0xFF00` / `1`), explicitly reject the boot keyboard collection (`0x01` / `0x06`), prefer exclusive `kIOHIDOptionsTypeSeizeDevice` with a shared-open fallback, and emit a diagnostic event when falling back.
- **Never trigger unsolicited TCC prompts on auto-resume:** Launch and wake auto-resume may only start audio or screen captures when macOS permission is already authorized/confirmed; otherwise leave capture stopped and surface an actionable status message.

## SwiftUI App Shell

- **Share reusable controls:** Put shared views and modifiers used across the main window, panels, and menu bar popover in `Sources/OpenDXApp/Shared/`.
- **Keep independent capture controls orthogonal:** Music Sync and Screen Sync quick actions in the menu bar popover must be rendered independently—never mutually exclusive `if / else if` branches—so an active capture always shows its Stop button regardless of the selected mode.
- **Sync initial navigation with persisted state:** Initialize window navigation selection from `session.settings.mode` rather than a hardcoded tab.
