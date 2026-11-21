# 05: Screen Sync — ScreenCaptureKit, saved display selector & visual LED layout editor

**What to build:** Deliver full OpenDX Screen Sync (ambilight) parity natively on macOS using ScreenCaptureKit with a persistent display selector showing real macOS display names, graceful monitor disconnect/reconnect handling, edge and whole-screen sampling with full visual tuning controls, an interactive monitor LED layout editor with live frame preview and LED orientation test, and Quick Start/Stop Screen Sync in the menu bar popover.

**Blocked by:** 01 (Walking skeleton — Swift package, wire protocol, Static color, menu bar popover & app bundle).

**Status:** resolved

- [x] Native ScreenCaptureKit adapter enumerates connected displays with real display names, captures the selected display at 128×72, persists the chosen display identity across launches, and handles display unplug/replug or missing Screen Recording permission gracefully with clear status feedback
- [x] Screen Sync engine supports Edges (ambilight) and Whole screen average styles, Smoothing (0–95), Saturation boost (0–100), Edge depth % (3–40), and Black cutoff (0–60)
- [x] LED perimeter mapping supports configurable Left/Top/Right/Bottom counts (0–253 each), all 4 First LED corners (Bottom-left, Top-left, Top-right, Bottom-right), Clockwise and Counter-clockwise walking directions, 16:9 auto-layout for 3 sides (L/T/R) and 4 sides, and a mismatch warning when layout total differs from strip LED count
- [x] "Light LEDs 1–5 white" test button overrides the strip for 3 seconds (LEDs 1–5 white, final LED red, remaining LEDs off) and then restores normal rendering
- [x] Main window Screen Sync panel includes the display selector, Start/Stop controls, all tuning sliders, interactive monitor preview rendering the captured frame with perimeter LED dots and LED `#1` labeled, and layout controls; menu bar popover provides Quick Start/Stop for Screen Sync
- [x] Automated tests through the session seam feed synthetic 128×72 frames across styles, corners, directions, saturation/black cutoff/smoothing, auto-layout, mismatch warnings, LED 1–5 orientation override, and display unplug recovery

## Comments

- Resolved on integration branch `feat/macos-native-port` via `dd002ba` (and refined with independent menu bar Quick Start/Stop and `DisplayIdentity` cleanup in `fb06003`). Verified with `swift test`.
