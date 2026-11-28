# OpenQuik

A standalone, native macOS-only menu-bar LED strip controller for **Robobloq / QuikLight** USB lighting controllers (`1A86:FE07` USB-HID and `1A86:FE0C` USB-Serial), built in Swift 6, SwiftUI, and AppKit.

---

## Inspiration & Acknowledgements

**OpenQuik** is directly inspired by — and built with deep gratitude to — the open-source **[OpenDX](https://github.com/ayhamo/OpenDX)** project by **[@ayhamo](https://github.com/ayhamo)**.

The original OpenDX reverse-engineered the Robobloq/QuikLight wire protocol (`SC` fast frames, `RB` commands, `0x82` device info, `0x85` onboard effects, and `0x98` computer-rhythm streaming) and created the rich set of lighting effects, music visualizers, and screen-sync modes. **OpenQuik** takes that foundation and builds a dedicated native macOS-only application from the ground up — removing the need for a browser tab, local web server, or virtual audio loopback drivers, while adding native Core Audio system capture, ScreenCaptureKit ambilight, exclusive HID seizure, macOS menu-bar & sleep/wake lifecycle integration, and a live Music Sync Dimming & DSP engine.

---

## Features

### Native USB Connectivity & Protocol
- **USB-HID (`1A86:FE07`) & USB-Serial (`1A86:FE0C`):** Direct native IOKit HID and POSIX termios serial transports — no browser WebHID/WebSerial or local Node server needed.
- **Exclusive HID Seize:** Prefers exclusive `kIOHIDOptionsTypeSeizeDevice` ownership on the vendor lighting collection (`0xFF00`) to prevent background apps from interleaving frames, with safe shared-open fallback and diagnostics.
- **Auto-Connect, Hot-Plug & Multi-Device Switching:** Remembers your preferred transport, reconnects automatically on USB plug/replug, and includes a device switcher when multiple controllers are attached.
- **Automatic Hardware Detection (`RB 0x82`):** Reads controller ID, display size, LED count, UUID, and firmware version on connect, automatically selecting fast `SC` streaming (or legacy `RB 0x86` chunked frames for firmware `≤ 1.0.2`).
- **Strip Calibration:** Configurable LED count (`1–253`), FPS (`1–60`), all 6 RGB wire channel orders (`RGB`, `GRB`, `BRG`, `RBG`, `GBR`, `BGR`), strip direction reversal, and a 3-second LED 1–5 orientation test.

### Lighting Modes
- **Static Color:** 11 instant preset swatches plus full custom RGB color picker.
- **Gradients:** Seamless mirrored 2- or 3-stop color gradients with optional smooth scrolling animation.
- **17 Software Effects:** Rainbow wave, Rainbow cycle, Breathing, Color fade, Color wipe, Comet, Dual comet, Theater chase, Scanner, Stars, Sparkle, Fire, Police, Aurora, Ocean, Candle, and Ripples — with speed and primary/secondary color controls.

### Music Sync + Dimming & Live DSP Telemetry
- **4 Audio Sources:**
  - **Mac System Audio (Recommended):** Native macOS **Core Audio Process Tap** (`macOS 14.2+`) — captures system audio across speakers, headphones, Bluetooth, and HDMI/DisplayPort with **zero virtual audio drivers**.
  - **Mac Microphone:** Live ambient capture via `AVAudioEngine`.
  - **Controller Built-In Microphone:** Direct hardware music mode (`RB 0x85 [3, idx]`) with `0–255` effect steppers.
  - **Mac Audio → Controller Rhythm (`0x98`, Experimental):** Streams Mac audio loudness (`0–100`) every 50 ms to compatible USB-HID firmware (`1.8.2+`).
- **Per-App Audio Target (`All Mac Audio` vs Single App):**
  - Target either **All Mac Audio** or isolate a single application (Spotify, Apple Music, Chrome, Safari, Discord, etc.) across both Mac system-audio sources (`pc` and `pcdevice`), including multi-process helper audio bundles.
  - **Search & Persisted Favorites (★):** Filter running apps by name or bundle ID, pin favorite apps to the top of the **Audio Target** popover, and select offline favorites before launching them.
  - **Live Hot-Swap & Armed `Waiting for <App>…` Auto-Attach:** Switch targets on the fly without stopping Music Sync. When a targeted app is closed or not playing yet, Music Sync enters an armed `Waiting for <App>…` state (LEDs dark, zero audio bleed from other apps) and attaches automatically the moment the app starts outputting audio.
- **5 Visualizer Styles:** Spectrum (`2048`-pt `vDSP` FFT across `40 Hz – 14 kHz`), Bass pulse, VU meter, Beat flash, and Energy flow — with sensitivity (`10–200%`), custom color / rainbow toggle, and symmetrical mirror mode.
- **Dimming & Dynamics Engine:**
  - **5 Persisted Presets:** `Classic`, `Balanced` (default), `Deep Contrast`, `Ambient Glow`, and `Fixed Ref` (disables auto-gain boost).
  - **Unified Dimming Slider (`0–100%`):** Smoothly sweeps from `Classic` → `Balanced` → `Deep Contrast`.
  - **Compare Classic & Reset Peak:** One-click live A/B comparison against original linear OpenDX response without losing your saved recipe, plus instant auto-gain peak reset.
  - **Opt-In Live Music Telemetry:** Toggleable real-time readouts and level bars (off by default for zero background overhead) for raw audio, gated level, auto-gain peak/boost, physical wire peak/average (`0–255`), and dark LED count.
  - **7 Advanced DSP & LED Knobs:** Auto-Gain Floor, Peak Memory Decay, Noise Gate, Response Curve, physical-strip LED Gamma (`1.0–3.0` for linear-PWM WS2812 LEDs), Idle Glow Floor, and Release Speed.

### Screen Sync (Ambilight)
- **Native `ScreenCaptureKit` Capture:** Low-overhead `128×72` BGRA screen sampling with multi-display selection and automatic recovery when external monitors disconnect/reconnect.
- **Edges (Ambilight) & Whole-Screen Average:** Configurable Left/Top/Right/Bottom LED counts, start corner, clockwise/counter-clockwise walking direction, smoothing, saturation boost, edge sample depth, and dark-scene black cut.

### Hardware Onboard Modes
- **Direct Controller Effects:** Send arbitrary `RB 0x85 [type, index]` onboard patterns with Previous/Next steppers, read live `0x82` Device Info on demand, and return cleanly to app streaming.
- **Master Power Sync:** Master power Off/On seamlessly sends `RB 0x97` (hardware light off) and restores the active hardware effect (`RB 0x85`) on power-on.

### Native macOS Menu Bar & Lifecycle
- **Menu-Bar Resident (`LSUIElement`):** Runs quietly in the macOS menu bar with a focused popover for instant connection status, device switching, master power, a flat continuous brightness slider, quick mode switching, in-popover **Visualization Style** & **Dimming & Dynamics** preset pill grids (when Music mode is selected with an app-rendered source), independent Music/Screen Sync Start/Stop controls with live Audio Target status, and opening the Full Main Window.
- **System Lifecycle Integration:** Launch at Login (`SMAppService`), optional auto-off on macOS sleep with clean restore on wake, optional turn-off on quit, and automatic App Nap prevention while actively streaming LED frames.
- **Diagnostics:** Built-in **Settings → Debug Log** showing live TX/RX hex frames and transport events (capped at 200 lines) with one-click **Copy** and **Clear**.

---

## Requirements

- **macOS 14.2 (Sonoma) or later** (required for native Core Audio Process Tap system audio capture)
- **Xcode / Swift 6.0+** (to build from source)
- **Supported Hardware:** Robobloq / QuikLight USB LED controllers (`VID 0x1A86`, `PID 0xFE07` USB-HID or `PID 0xFE0C` USB-Serial)

---

## Building & Running

### From the Command Line

Build and package a signed `dist/OpenQuik.app`:

```bash
make app
# or directly:
./scripts/build-app.sh
```

Build and launch immediately:

```bash
make run
```

### Development & Verification

All `make` targets isolate Swift/Clang module caches per worktree under `/tmp/openquik-*` so concurrent builds and sandboxed environments stay clean:

```bash
make check          # Mechanical invariant checks + -warnings-as-errors swift test (or ./scripts/check.sh)
make build          # Build OpenQuikCore and OpenQuikApp
make test           # Full verbose swift test output
make test-quiet     # Concise test suite summary (full output on failure)
make install-hooks  # Configure git core.hooksPath=.githooks (pre-commit runs scripts/check.sh)
make clean          # Remove .build and dist/OpenQuik.app
```

### Retaining macOS Permissions Across Rebuilds
macOS binds **Screen & System Audio Recording** and **Microphone** permissions to the app bundle's code signature. When no persistent certificate is found, `build-app.sh` falls back to ad-hoc signing (`codesign -s -`), which changes the signature hash on rebuild and may require re-toggling permissions in **System Settings → Privacy & Security**.

To retain permissions across rebuilds, create a local self-signed **Code Signing** certificate in **Keychain Access** (Certificate Assistant → Create a Certificate → Certificate Type: *Code Signing*) — `scripts/build-app.sh` automatically selects it, or you can specify one explicitly:

```bash
CODESIGN_IDENTITY="Your Local Cert Name" ./scripts/build-app.sh
```

---

## Project Structure

```text
Sources/
  OpenQuikCore/           # Platform-independent Swift 6 core (OpenQuikSession, wire protocol, renderers, vDSP FFT, dimming engine)
  OpenQuikApp/
    App/                # App entry point & AppDelegate lifecycle
    MainWindow/         # Full desktop window, sidebar navigation & live strip preview bar
    MenuBar/            # NSStatusItem & quick-control menu bar popover
    Panels/             # Static, Gradient, Effects, Music (+ Dimming & Telemetry), Screen Sync, Hardware & Settings views
    Platform/           # IOKit HID, POSIX Serial, Core Audio Process Tap, ScreenCaptureKit, SMAppService & UserDefaults adapters
    Shared/             # Shared SwiftUI controls & styles
Tests/
  OpenQuikCoreTests/      # Deterministic OpenQuikSession seam tests via FakePlatformEnvironment
scripts/
  build-app.sh          # Release/debug macOS .app assembler & code signer
  check.sh              # Mechanical invariant checks + -warnings-as-errors swift test runner
  install-hooks.sh      # Activates .githooks/pre-commit via git core.hooksPath
  test-quiet.sh         # Concise test summary wrapper (full output on failure)
```

---

## License

Released under the [MIT License](LICENSE).
