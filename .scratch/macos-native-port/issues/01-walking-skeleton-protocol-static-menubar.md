# 01: Walking skeleton — Swift package, wire protocol, Static color, menu bar popover & app bundle

**What to build:** Establish the greenfield native macOS Swift application targeting macOS 14.2+ with clean repository hygiene (MIT license, ignore rules, two-target Swift package for core logic and macOS UI, and a packaging script that builds and signs a runnable macOS application bundle with required permission metadata). Implement the central session module and swappable platform environment seam, the complete Robobloq/QuikLight wire protocol (`RB` and `SC` frames, sequence ID rollover 1–254, 8-bit additive checksums, 5-byte range compression, 55-byte `RB 0x86` fallback chunking, 64-byte HID output splitting and input trimming, and `0x82` device-info parsing), the background render loop (power, brightness, color channel ordering, strip reversal, frame deduplication with 1-second keep-alive, write-in-flight guard), and debounced settings persistence. Deliver Static color mode (color picker and 11 preset swatches) end-to-end across a dark native main window (header status pills, master power toggle, live horizontal strip preview, FPS/bytes/mode telemetry, sidebar navigation) and a Dock-less menu bar quick-access popover (status icon, connection pill, master power toggle, brightness slider, mode switcher, Open Full Window, Quit, keeping streaming alive when the main window closes).

**Blocked by:** None (can start immediately).

**Status:** resolved

- [x] Repository includes MIT license, clean ignore rules excluding local reference files and build artifacts, two-target Swift package (core library + macOS app targeting macOS 14.2+), and a build/packaging command that produces a runnable, signed macOS application bundle with `LSUIElement` and audio/mic/screen TCC usage descriptions
- [x] Wire protocol encodes exact `RB` and `SC` frames with rolling sequence IDs (`1...254`), additive checksums, 5-byte `[startLed, R, G, B, endLed]` range compression, chunked `RB 0x86` fallback (55-byte payload chunks with 20 ms spacing), 64-byte HID report chunking/padding/trimming, and `0x82` device-info parsing that updates LED count (`1...253`) and selects `SC` vs `RB` transport by firmware (`> 1.0.2`)
- [x] Render pipeline applies power, brightness, strip reversal, and all 6 color channel orders, skips unchanged consecutive frames while resending a 1-second keep-alive, prevents overlapping in-flight writes, and updates live preview colors and FPS/bytes telemetry
- [x] Static color mode works end-to-end with a custom color picker and all 11 OpenDX preset swatches, immediately updating the strip output and persisting settings across restarts
- [x] Dark native main window displays header controls, live LED strip preview, telemetry bar, sidebar navigation, and Static color panel; closing the window keeps the app and streaming loop running in the menu bar
- [x] Dock-less menu bar status item reflects connection/power state and opens a compact dark quick-control popover with connection status, Power toggle, Brightness slider, Mode switcher, Open Full Window, and Quit, staying synchronized in real time with the main window
- [x] Automated test suite exercises the core session seam end-to-end using deterministic fake platform adapters and passes via `swift test`

## Comments

- Resolved on integration branch `feat/macos-native-port` via `fb8611f` (and refined by code-review fixes in `fb06003`). Verified with `swift test` and `./scripts/build-app.sh`.
