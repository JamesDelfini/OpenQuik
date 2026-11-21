# 04: Music Sync — Core Audio Process Tap, Mac mic, FFT DSP & all 5 styles

**What to build:** Deliver full OpenDX Music Sync parity natively on macOS, replacing Chrome's screen-share audio workaround with native Core Audio Process Tap system audio capture (listening to all Mac output regardless of speakers, headphones, or monitor audio) alongside native Mac microphone input, controller built-in microphone mode, and the experimental Mac audio-to-controller (`0x98`) loudness feed. Implement OpenDX's 2048-point FFT DSP and all 5 visualization styles with live controls in the main window and Quick Start/Stop Music in the menu bar popover.

**Blocked by:** 01 (Walking skeleton — Swift package, wire protocol, Static color, menu bar popover & app bundle).

**Status:** resolved

- [x] Native Core Audio Process Tap adapter captures Mac system audio directly without virtual audio drivers or screen-share pickers, and native microphone adapter captures Mac mic input, both surfacing clear status when macOS audio permissions are missing or denied
- [x] Music DSP performs 2048-point real FFT with Hann windowing and temporal smoothing (`0.55`), logarithmic 40 Hz–14 kHz band splitting, `0.5 * mean + 0.5 * max` band averaging, fast-attack/slow-release band envelopes, and auto-gain peak tracking (`0.12` floor)
- [x] All 5 Music Sync styles work end-to-end: Spectrum, Bass pulse, VU meter, Beat flash, and Energy flow, honoring Sensitivity (10–200), Music Color, Rainbow colors, and Mirror (bass at both ends)
- [x] All 4 audio sources work end-to-end: Mac audio → app → USB, Controller's own built-in mic (`setLedEffect [3, idx]`), Mac audio → controller (`0x98` loudness 0–100 every 50 ms alongside firmware compatibility hint for HID >= 1.8.2), and Mac mic → app → USB
- [x] Main window Music panel exposes source selector, Start/Stop buttons, status badge, contextual hints, 5 style tiles, Sensitivity/Color/Rainbow/Mirror controls, and controller effect index steppers (0–255); menu bar popover provides Quick Start/Stop for Music Sync
- [x] Automated tests through the session seam drive deterministic audio inputs across all 4 sources and 5 styles, verifying sensitivity/rainbow/mirror output, `0x98` computer-rhythm wire frames, controller mic mode switching, and permission-denied behavior

## Comments

- Resolved on integration branch `feat/macos-native-port` via `18cf222` (and refined with shared `ColorMath`, off-main-thread `RenderKernel`, and independent menu bar quick controls in `fb06003`). Verified with `swift test`.
