# 06: Hardware modes & full Settings / Diagnostics panel

**What to build:** Complete OpenDX feature parity for raw hardware controller effects and full global Settings & Diagnostics. Users can trigger and tune the controller's built-in animations directly, return cleanly to software streaming, configure every global strip parameter (Brightness, Speed, FPS, LED count, Color order, Reverse strip, `SC`/`RB` send method), manually query device info, and inspect a rolling 200-line TX/RX hex debug log.

**Blocked by:** 01 (Walking skeleton — Swift package, wire protocol, Static color, menu bar popover & app bundle).

**Status:** resolved

- [x] Hardware modes panel sends raw `setLedEffect` (`0x85`) with type (0–255) and index (0–255) plus Prev/Next index steppers, Hardware Brightness (`0x87`), Hardware Speed (`0x8A`), Hardware Sound Sensitivity (`0x8B`), and Hardware Turn Off (`0x97`), pausing software frame streaming while active
- [x] "Back to app control" exits hardware mode and restores the user's previous software lighting mode cleanly
- [x] Settings panel exposes Brightness (0–100), Speed (1–100), FPS (1–60), Number of LEDs (1–253), Color order (`RGB`, `GRB`, `BRG`, `RBG`, `GBR`, `BGR`), Reverse strip toggle, and Send method (`SC` vs `RB`), applying changes live and persisting them
- [x] Toggleable Debug log records a rolling 200-line TX/RX hex and event stream (clearing when toggled off), and "Read device info" manually queries `0x82` and surfaces the decoded controller info
- [x] Automated tests through the session seam verify every hardware command frame, "Back to app control" mode restoration, live settings mutations affecting emitted frames and timer cadence, 200-line debug log trimming/clearing, and manual `readDeviceInfo`

## Comments

- Resolved on integration branch `feat/macos-native-port` via `748fbe7` (and Debug Log wall-clock timestamps fixed in `fb06003`). Verified with `swift test`.
