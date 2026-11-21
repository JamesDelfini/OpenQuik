# OpenDX Remastered — Native macOS Port (v1)

Status: resolved

## Problem Statement

Controlling Robobloq / QuikLight USB LED strip controllers (`1A86:FE07` USB-HID and `1A86:FE0C` USB-Serial) on macOS currently relies on the browser-based OpenDX web application. While functional, the browser setup creates constant friction for macOS users:

- Users must install Node.js, launch a local HTTP server via a shell script, and keep a dedicated Chromium (Chrome or Edge) app window alive to maintain USB streaming.
- WebHID and Web Serial require manual browser device pickers and depend on browser lifecycle rules rather than integrating with macOS USB hot-plug, sleep/wake, or Login Items.
- System audio music sync relies on Chrome's screen-sharing dialog (`getDisplayMedia`), forcing the user to pick a screen and manually tick "Share system audio" on every launch or reload—and preventing Music Sync or Screen Sync from resuming automatically.
- There is no native macOS menu bar presence, so quick actions like toggling power, adjusting brightness, or switching lighting modes require finding and focusing a browser window.

## Solution

Build **OpenDX Remastered**, a standalone native macOS application written in Swift, SwiftUI, and AppKit (targeting macOS 14.2+), that provides complete 1:1 feature parity with OpenDX in a native desktop window while living quietly in the macOS menu bar:

- **Menu-bar resident with quick access:** Runs without cluttering the Dock, keeps lighting/audio/screen streaming running when the main window is closed, and exposes a compact dark quick-control popover in the menu bar for connection status, power, brightness, mode switching, quick Start/Stop for Music & Screen Sync, opening the full window, and quitting.
- **Zero-friction native USB connectivity:** Talks directly to both `1A86:FE07` (USB-HID) and `1A86:FE0C` (USB-Serial) controllers over native macOS USB transports, auto-connecting on launch and reconnecting automatically on hot-plug.
- **Native macOS system audio & screen capture:** Uses Core Audio Process Tap to capture all Mac system audio automatically (no virtual audio drivers or screen-share pickers) and ScreenCaptureKit with a persistent monitor selector for Screen Sync, allowing both modes to auto-resume cleanly on launch and wake.
- **Full OpenDX feature parity:** Delivers every lighting mode and diagnostic tool from OpenDX—Static color, Gradient, all 17 Effects, Music Sync (all 4 audio sources and 5 styles), Screen Sync (with the interactive monitor LED layout editor), Hardware modes, and Settings/Debug log—plus macOS sleep/wake, quit-off, and Launch at Login controls.

## User Stories

### App Lifecycle, Menu Bar & Window Management

1. As a macOS user, I want OpenDX Remastered to run as a menu-bar resident app hidden from the Dock by default, so that it stays out of my Dock and Cmd-Tab switcher like native macOS utilities.
2. As a macOS user, I want the menu bar icon to visually reflect whether the LED strip is connected and powered on or off, so that I can tell the strip's state at a glance.
3. As a macOS user, I want clicking the menu bar icon to open a compact dark quick-control popover, so that I can adjust my lights without opening the full window.
4. As a macOS user, I want the menu bar popover to show the current controller connection status and a Connect/Disconnect control (plus a device selector when multiple controllers are attached), so that I can manage hardware connectivity directly from the menu bar.
5. As a macOS user, I want a master Power toggle in the menu bar popover, so that I can turn the LED strip on or off in one click.
6. As a macOS user, I want a Brightness slider in the menu bar popover, so that I can dim or brighten the strip quickly from any workspace.
7. As a macOS user, I want a Mode switcher (Static, Gradient, Effects, Music, Screen Sync) in the menu bar popover, so that I can change lighting modes without opening the full window.
8. As a macOS user, I want Quick Start/Stop controls for Music Sync and Screen Sync inside the menu bar popover, so that I can start or stop live audio/screen capture in one click.
9. As a macOS user, I want an "Open Full Window" action in the menu bar popover, so that I can jump to the full configuration interface whenever I want to tweak effects, colors, layouts, or settings.
10. As a macOS user, I want a "Quit" action in the menu bar popover, so that I can cleanly shut down the background app when needed.
11. As a macOS user, I want closing the main application window to keep lighting, Music Sync, and Screen Sync streaming uninterrupted in the background, so that my lights stay active without an open window on screen.
12. As a macOS user, I want the app to open the main window automatically on my very first launch, so that I can immediately see all controls and configure my setup.
13. As a macOS user, I want subsequent launches of the app to start quietly in the menu bar without popping open the main window, so that startup and login stay unobtrusive.
14. As a macOS user, I want a "Launch at Login" toggle in Settings, so that my LED strip lighting starts automatically whenever I log into my Mac.
15. As a macOS user, I want the app to automatically resume my last active lighting mode on launch—including Music Sync or Screen Sync when macOS permissions are already granted—so that my desk returns to my preferred lighting automatically.
16. As a macOS user, I want the app to handle missing macOS Audio or Screen Recording permissions gracefully on auto-resume by showing a clear actionable status message instead of failing silently, so that I know how to grant access in System Settings.
17. As a macOS user, I want the LED strip to automatically turn off when my Mac or display goes to sleep and automatically resume my prior lighting mode on wake (enabled by default, configurable in Settings), so that the backlight does not stay glowing while my computer is asleep.
18. As a macOS user, I want the LED strip to automatically turn off when I quit the app (enabled by default, configurable in Settings), so that exiting the app cleanly powers down my lights.
19. As a macOS user, I want changes made in either the main window or the menu bar popover to stay instantaneously synchronized, so that both views always reflect the true lighting state.

### USB Hardware Discovery, Transport & Protocol

20. As a user with a USB-HID controller (`1A86:FE07`), I want the app to automatically detect and connect to its vendor lighting interface (`usagePage 0xFF00`, `usage 1`) while ignoring its secondary boot keyboard interface, so that I never have to fight a manual picker or wrong USB interface.
21. As a user with a USB-Serial controller (`1A86:FE0C`), I want the app to automatically detect and connect to the controller at 115200 baud 8N1, so that older serial-based Robobloq/QuikLight strips work seamlessly on macOS.
22. As a user with either controller variant, I want the app to automatically reconnect when the USB cable is unplugged and plugged back in (or wakes from USB hub power loss), so that lighting recovers without manual intervention.
23. As a user with more than one compatible USB controller connected, I want to switch which controller is active from the connection menu, so that I can control the right strip without unplugging the others.
24. As a user, I want the app to automatically query `readDeviceInfo` (`0x82`) upon connecting, so that it detects my strip's LED count and firmware version and displays them in the status bar.
25. As a user, I want the app to automatically choose the fast `SC` streaming transport for firmware newer than `1.0.2` and fall back to chunked `RB` (`0x86`) frames for older firmware, so that my controller gets optimal performance out of the box.
26. As a user with a HID (`1A86:FE07`) controller, I want frames larger than 64 bytes to be split into consecutive zero-padded 64-byte output reports with a 1 ms inter-report pause, so that multi-LED frames transmit reliably without corrupting the controller.
27. As a user, I want contiguous runs of identically colored LEDs to be compressed into 5-byte `[startLed, R, G, B, endLed]` range groups, so that USB bandwidth and frame latency stay minimal.
28. As a user, I want unchanged consecutive frames to be skipped with a 1-second keep-alive resend, so that the controller stays responsive without flooding the USB bus.
29. As a user, I want the app to prevent overlapping USB frame writes and pause frame streaming during `readDeviceInfo` queries, so that frames and device replies never interleave or stall the controller.
30. As a user, I want to manually disconnect or reconnect my controller from the main window or menu bar, so that I can free the USB device or reset a connection on demand.

### Main Window & Live Preview

31. As a user, I want a native dark-themed main window with a sidebar listing Static color, Gradient, Effects, Music, Screen sync, Hardware modes, and Settings, so that every OpenDX feature is immediately familiar and easy to navigate.
32. As a user, I want a live horizontal LED strip preview bar at the top of the main window showing real-time rendered colors scaled by power and brightness, so that I can preview effects even when a controller is disconnected.
33. As a user, I want live status stats showing sent frames per second, bytes per frame, and the currently active mode, so that I can monitor streaming health and tune FPS.
34. As a user, I want a master Power toggle button and connection pill (showing transport type, LED count, and firmware version) in the main window header, so that device state is always visible while configuring effects.

### Static Color & Gradient Modes

35. As a user, I want to pick any custom static color and immediately switch the strip to Static color mode, so that I can set ambient bias lighting quickly.
36. As a user, I want 11 one-click preset color swatches (red, orange, yellow, green, cyan, sky blue, blue, violet, magenta, white, warm white), so that I can jump to common colors instantly.
37. As a user, I want a Gradient mode that blends smoothly across 2 colors (with an optional toggle for a 3rd color) along the strip, so that I can create multi-tone static or flowing backdrops.
38. As a user, I want a "Flow" animation toggle in Gradient mode driven by the global Speed setting and seamlessly mirrored along the strip, so that gradients animate smoothly without harsh seams.

### Software Effects Mode

39. As a user, I want all 17 OpenDX software effects available as selectable tiles—Rainbow wave, Rainbow cycle, Breathing, Color fade, Color wipe, Comet, Dual comet, Theater chase, Scanner, Stars, Sparkle, Fire, Police, Aurora, Ocean, Candle, and Ripples—so that I retain full creative parity with OpenDX.
40. As a user, I want Color 1 and Color 2 pickers in the Effects panel that immediately activate and update color-customizable effects, so that I can match animations to my desk theme.
41. As a user, I want effect animations to scale smoothly with the global Speed slider and remain timing-stable across frame rate changes, so that animations look consistent at any FPS.

### Music Sync Mode

42. As a user, I want to select among all 4 OpenDX audio sources: "Mac audio → effects in this app → USB (recommended)", "Controller's own built-in microphone", "Mac audio → controller's own music effects (experimental)", and "Mac microphone → effects in this app → USB", so that every music workflow from OpenDX is supported.
43. As a user, I want the "Mac audio" source to capture all system audio natively via Core Audio Process Tap regardless of which audio output device (speakers, headphones, Bluetooth, or HDMI/DisplayPort monitor audio) is active, so that I never have to install virtual audio drivers or pick a screen in a share dialog.
44. As a user, I want the "Mac microphone" source to capture my Mac's microphone input natively, so that I can react to ambient room sound using the app's effects.
45. As a user, I want to choose among all 5 Music Sync visualization styles—Spectrum, Bass pulse, VU meter, Beat flash, and Energy flow—so that I can match the light show to my music.
46. As a user, I want to adjust Sensitivity (10–200), primary Music color, Rainbow colors toggle, and Mirror (bass at both ends) toggle in real time while music is playing, so that I can tune the visualizer live.
47. As a user using the controller's built-in microphone or the experimental Mac audio → controller (`0x98`) source, I want to step through controller music effect indices (0–255) with Previous/Next buttons and see firmware compatibility hints based on my connected controller, so that hardware-rendered music modes remain fully accessible.
48. As a user, I want clear Start/Stop buttons and a live listening status badge in the Music panel, so that I always know whether audio capture is active, stopped, or awaiting macOS permission.

### Screen Sync Mode

49. As a user, I want Screen Sync to list all connected macOS displays by their real display names in a dropdown selector and remember my chosen display across launches, so that I can start Screen Sync with one click on the exact monitor behind my LED strip.
50. As a user, I want Screen Sync to capture the chosen display natively via ScreenCaptureKit at low resolution (128×72) with minimal CPU overhead, so that ambilight stays fluid even while gaming or watching video.
51. As a user, I want Screen Sync to handle my selected monitor being unplugged or reconnected gracefully (stopping or pausing cleanly and notifying status without crashing), so that docking/undocking a MacBook is seamless.
52. As a user, I want to switch between "Edges (ambilight)" and "Whole screen average" sync styles, so that I can choose directional bias lighting or uniform room wash.
53. As a user, I want Smoothing (0–95), Saturation boost (0–100), Edge depth % (3–40), and Black cutoff (0–60) sliders in Screen Sync, so that I can dial in responsiveness, color richness, sampling depth, and dark-scene blackout.
54. As a user, I want an interactive visual monitor preview in Screen Sync showing the captured frame alongside numbered LED dots positioned around the screen perimeter (with LED `#1` clearly marked), so that I can verify my physical strip mapping visually.
55. As a user, I want to configure LEDs per side (Left, Top, Right, Bottom), First LED corner (Bottom-left, Top-left, Top-right, Bottom-right), and walking direction (Clockwise, Counter-clockwise), with a warning whenever the layout total does not match the strip's LED count, so that every physical mounting orientation is supported.
56. As a user, I want one-click "3 sides (L/T/R)" and "4 sides" auto-layout buttons calculated from my strip's LED count, so that I can set up standard monitor strips in seconds.
57. As a user, I want a "Light LEDs 1–5 white" test button (lighting LEDs 1–5 white and the last LED red for 3 seconds), so that I can confirm where my strip starts and which direction it runs behind my monitor.

### Hardware Modes & Settings / Diagnostics

58. As a user, I want a Hardware modes panel to send raw `setLedEffect` (type 0–255, index 0–255 with Prev/Next steppers), Hardware Brightness, Hardware Speed, Hardware Sound Sensitivity, Hardware Turn Off (`0x97`), and "Back to app control", so that I can experiment with the controller's onboard animations and cleanly resume software streaming.
59. As a user, I want global Settings for Brightness (0–100), Speed (1–100), FPS (1–60), Number of LEDs (1–253), Color order (`RGB`, `GRB`, `BRG`, `RBG`, `GBR`, `BGR`), Reverse strip toggle, and Send method (`SC` vs `RB`), so that any strip wiring or firmware quirk can be configured cleanly.
60. As a user, I want a toggleable Debug log (rolling 200-line TX/RX hex and event log) and a manual "Read device info" button in Settings, so that I can troubleshoot protocol or hardware issues without needing external tools.
61. As a user, I want all of my settings to persist automatically across restarts, so that I never lose my color order, LED layout, selected display, or favorite mode.

### Packaging & Open Source Distribution

62. As a macOS developer/user building from source, I want a single packaging command that compiles the Swift package and produces a runnable, code-signed `.app` bundle with all required macOS permission usage descriptions, so that I can run and install OpenDX Remastered like any standard Mac app.

## Implementation Decisions

### Package & Module Architecture

- **Two-target Swift Package targeting macOS 14.2+**:
  - **Core library module (`OpenDXCore`)**: Contains all platform-independent and testable domain logic—settings model, wire protocol encoder/decoder, range compression, USB controller transport abstractions, render loop and frame finalization, all 17 lighting effects, music DSP and 5 visualization styles, screen-sync layout geometry and pixel sampling, hardware command builder, and the central `OpenDXSession` state machine.
  - **macOS Application target (`OpenDXApp`)**: Thin SwiftUI + AppKit shell providing the menu bar status item and quick-control popover, the full native dark desktop window, and the production macOS adapters (IOKit HID/Serial, Core Audio Process Tap, `AVAudioEngine`, ScreenCaptureKit, `NSWorkspace` sleep/wake, `SMAppService`, `UserDefaults`).
- **Central Deep Module (`OpenDXSession`)**:
  - Single source of truth owning active state, persisted settings, connected controller info, live preview RGB buffer, frame stats (sent FPS, bytes/frame), capture status, permission/error messages, and debug log entries.
  - Exposes a concise intent-driven interface shared by both the main window and the menu bar popover (toggle power, select mode/effect/music style, mutate settings, connect/disconnect/switch device, start/stop music or screen sync, trigger LED 1–5 orientation test, issue hardware mode commands, query device info, handle sleep/wake/quit lifecycle events, advance render tick).
  - Keeps state updates observable so the main window and menu bar popover remain automatically in sync.
- **Bottom-Edge Adapter Bundle (`PlatformEnvironment`)**:
  - `OpenDXSession` receives a single injected environment bundle containing thin adapters for external OS/hardware boundaries:
    1. **Controller Transport Adapter**: Discovers, opens, closes, hot-plug notifies, sends raw frames/64-byte HID reports, and streams incoming RX bytes for both HID (`1A86:FE07`) and Serial (`1A86:FE0C`) devices.
    2. **Audio Capture Adapter**: Provides system audio capture (Core Audio Process Tap) and microphone capture (`AVAudioEngine`) as mono/stereo PCM buffers or FFT magnitude frames, along with permission status/error reporting.
    3. **Screen Capture Adapter**: Lists connected displays (stable display ID + localized display name), captures 128×72 RGBA frames for a chosen display via ScreenCaptureKit, reports display attach/detach events, and reports Screen Recording permission status.
    4. **System & Clock Adapter**: Persists and loads serialized settings (`UserDefaults`), manages Launch at Login registration (`SMAppService`), relays macOS system-sleep / display-sleep / wake notifications (`NSWorkspace`), and supplies wall-clock timestamps plus the configurable FPS tick driver.

### Protocol & Hardware Transport Decisions

- **Exact wire-protocol parity** with the verified Robobloq/QuikLight specification:
  - `RB` frame: header `0x52 0x42`, 1-byte total length, sequence ID cycling `1...254`, action byte, payload, 8-bit additive checksum.
  - `SC` frame: header `0x53 0x43`, big-endian 2-byte total length, sequence ID cycling `1...254`, action `0x80`, 5-byte range groups, 8-bit additive checksum.
  - `toGroups` range compression merges adjacent LEDs with identical finalized RGB bytes into 5-byte `[startLed, R, G, B, endLed]` tuples (1-based inclusive).
  - `RB` fallback transport splits groups into chunks of up to 55 bytes (11 groups) sent as `RB 0x86` frames with a 20 ms inter-chunk delay.
  - `readDeviceInfo` (`0x82`) pauses streaming, clears RX buffer, sends `RB 0x82`, waits up to 300 ms for a 24-byte `RB` reply with action `0x82` matching the request's sequence ID (falling back to the latest `0x82` reply if sequence mismatch occurs), and parses device ID, display size, LED count (applied when `1...253`), and firmware version (`fwNum > 10002` auto-selects `SC`, otherwise `RB`).
- **USB-HID (`1A86:FE07`) native adapter**:
  - Uses IOKit `IOHIDManager` matching vendor `0x1A86`, product `0xFE07`, primary usage page `0xFF00`, primary usage `1` so the boot keyboard interface (`0x01`/`0x06`) is never opened.
  - Serializes outbound writes on a single ordered queue; splits frames exceeding 64 bytes into sequential zero-padded 64-byte output reports (`reportId = 0`) with a 1 ms delay between continuation reports of the same frame.
  - Trims incoming 64-byte input reports using the `RB` length byte at offset 2 (when `6...64`) or trailing zero stripping.
- **USB-Serial (`1A86:FE0C`) native adapter**:
  - Discovers matching callout serial ports via IOKit USB registry matching `idVendor = 0x1A86`, `idProduct = 0xFE0C`; opens with POSIX termios at 115200 baud, 8N1, DTR asserted, non-blocking read loop, and serialized write queue.
- **Connection management**:
  - Single active controller at a time, preferring the user's last transport kind (`hid` or `serial`) during auto-connect on launch and USB hot-plug, falling back to the other variant if available.
  - Tracks all currently attached compatible devices so the user can switch manually when multiple controllers are plugged in.

### Render Engine, Music DSP & Screen Sync Decisions

- **Render pipeline parity**:
  - Runs off-main-thread on a high-precision timer (`DispatchSourceTimer` / Swift concurrency ticker) unaffected by window occlusion or App Nap (disabling App Nap activity while streaming to a connected controller).
  - Clamps frame delta `dt` to at most `0.25s`, skips overlapping ticks when a USB write is in flight, applies power/brightness/reverse/color-order finalization, and suppresses duplicate consecutive frames while enforcing a 1-second keep-alive resend.
  - Supports temporary 3-second LED orientation override (LEDs 1–5 white, final LED red, others black).
- **17 Effects & Gradient**:
  - Direct numerical port of all 17 OpenDX effects (`rainbowWave`, `rainbowCycle`, `breathing`, `colorFade`, `wipe`, `comet`, `dualComet`, `chase`, `scanner`, `twinkle`, `sparkle`, `fire`, `police`, `aurora`, `ocean`, `candle`, `ripple`) and mirrored 2/3-color Gradient using the exact speed multiplier `(speed / 50)^1.4`.
- **Music Sync DSP & Audio Capture**:
  - System audio uses macOS **Core Audio Process Tap** (`AudioHardwareCreateProcessTap` configured as a global stereo tap excluding the app's own process if needed, wired into an aggregate device with an I/O proc) so it captures all Mac output automatically without virtual audio devices or screen pickers.
  - Microphone audio uses `AVAudioEngine` input tap.
  - Performs a 2048-point real FFT via Apple Accelerate (`vDSP`) matching OpenDX's `AnalyserNode` behavior (Hann window, dB-mapped 0–255 frequency bins, `0.55` temporal smoothing), followed by the exact OpenDX band-averaging (`0.5 * mean + 0.5 * max`), logarithmic 40 Hz–14 kHz band splitting, fast-attack/slow-release band envelope, auto-gain peak tracker (floor `0.12`), and all 5 visualizers (`spectrum`, `pulse`, `vu`, `beat`, `flow`) plus the 50 ms `0x98` computer-rhythm feed.
  - Music Sync dimming math stays **as-is** in v1; improved dimming will be explored separately in a Phase 2 prototype.
- **Screen Sync & Layout**:
  - Uses ScreenCaptureKit (`SCShareableContent` + `SCStream`) configured for 128×72 BGRA output at the target capture rate (`<= 30 fps`) for the user's selected display.
  - Persists the selected display identifier (`CGDirectDisplayID` paired with display UUID/name fallback so reconnected monitors match reliably).
  - Implements exact OpenDX `SIDES`, `sidePoint`, `layoutLeds`, `autoLayout(3)` / `autoLayout(4)` (16:9), edge-region averaging, saturation boost (`1 + satBoost / 50`), black cutoff, and exponential temporal smoothing (`1 - smooth / 100`).

### UI, Lifecycle, Persistence & Packaging Decisions

- **Menu Bar & Main Window UX**:
  - Application declares `LSUIElement = true` (accessory policy, no Dock icon).
  - Status bar item (`NSStatusItem` + `NSPopover`, or SwiftUI `MenuBarExtra` with `.window` style) presents a compact dark quick-control popover card styled cleanly for macOS: connection status pill + Connect/Disconnect (+ device picker if >1 attached), master Power toggle, Brightness slider, segmented/list Mode switcher (Static, Gradient, Effects, Music, Screen Sync), contextual Quick Start/Stop for Music & Screen Sync, Open Full Window button, and Quit button.
  - Main window (`NSWindow` hosting SwiftUI) uses a dark theme with header (title, connection status pill, device info pill, power toggle, connect menu), top live strip preview + FPS/bytes/mode telemetry, left sidebar navigation, and detail views for all 7 panels.
  - Closing the main window hides/closes only the window without terminating the app or interrupting background streaming.
- **Launch, Auto-Resume, Sleep/Wake & Quit**:
  - Persists a `hasLaunchedBefore` flag; opens the main window automatically on first launch only, and starts quietly in the menu bar on subsequent launches.
  - On launch (and upon controller auto-connect), restores the saved mode: Static, Gradient, and Effects resume immediately; Music Sync and Screen Sync attempt automatic start only if required macOS permissions are already authorized (avoiding intrusive unsolicited permission popups at login), surfacing a non-blocking status message if permission is needed.
  - Subscribes to `NSWorkspace` system-sleep, screen-sleep, and wake notifications: when "Auto-off on sleep" is enabled (default `true`), saves active state, stops active audio/screen capture, and sends a black/off frame before sleep; on wake, reconnects if needed and restores the saved state.
  - When "Turn off on quit" is enabled (default `true`), stops streaming and synchronously flushes an all-black / off frame before process exit.
  - Settings are persisted as JSON in `UserDefaults` with debounced saves (~300 ms) matching OpenDX's defaults plus macOS-specific fields (`launchAtLogin`, `autoOffOnSleep`, `turnOffOnQuit`, `selectedDisplayUUID`, `selectedDisplayName`, `hasLaunchedBefore`).
- **App Bundle & Repository Hygiene**:
  - A standalone build/packaging script compiles the Swift package, assembles a properly structured macOS `.app` bundle with required bundle property-list metadata (bundle ID `com.jamesdelfini.OpenDXRemastered`, display name `OpenDX Remastered`, `LSUIElement`, and TCC usage strings), and signs it using a stable local signing identity when available (falling back to ad-hoc signing with a warning about macOS TCC permission retention across rebuilds).
  - Repository includes an MIT license and ignores local reference artifacts, macOS directory metadata, and Swift/bundle build outputs.

## Testing Decisions

### What Makes a Good Test

- Tests must exercise **external behavior through the public module interface**, never internal implementation details, private helpers, or specific internal algorithms.
- Assertions should verify observable user and hardware outcomes: the exact wire bytes (`RB`/`SC` frames, checksums, compressed LED groups, 64-byte HID report chunks) written to the controller adapter, the session's observable state and live preview RGB values, persisted settings, and lifecycle transitions.
- Tests must be fast, deterministic (controlled clock and synthetic audio/screen frames), and runnable headlessly via `swift test` with zero dependency on physical USB devices or macOS TCC permission prompts.

### Modules & Seams Under Test

- **Primary Test Seam — `OpenDXSession` (in `OpenDXCore`)**:
  - **Protocol & Hardware Framing**: Verified through `OpenDXSession` actions—asserting exact `RB` and `SC` frame headers, sequence rollover (`1...254`), additive checksums, 5-byte range compression, firmware-based `SC` vs chunked `RB 0x86` selection, 64-byte HID multi-report chunking + padding, `0x82` device-info parsing (including queued stale replies and sequence matching), and `0x98` computer-rhythm payloads.
  - **Render & Output Pipeline**: Power on/off, brightness scaling, all 6 color channel orders, strip reversal, frame deduplication and 1-second keep-alive resend, write-in-flight backpressure, and 3-second LED 1–5 orientation test override.
  - **Modes & Generators**: Static color & presets, 2/3-color Gradient (static and flowing), all 17 Effects producing valid bounded RGB frames across time steps, Music Sync across all 4 sources and 5 styles given deterministic spectrum/audio inputs, Screen Sync across edges/average styles with all 4 start corners, CW/CCW directions, 3/4-side auto-layout, saturation boost, black cutoff, and smoothing, plus Hardware mode commands and "Back to app control".
  - **Connection & Lifecycle Orchestration**: Auto-connect preference (`hid` vs `serial`), fallback, USB hot-plug disconnect/reconnect, multi-device switching, quiet launch vs first-launch window intent, auto-resume with granted vs missing permissions, sleep auto-off and wake restoration, quit auto-off, and settings persistence round-trips.
- **Bottom-Edge Adapters — `PlatformEnvironment`**:
  - Swapped with deterministic in-memory test adapters in `swift test` (fake USB transport recording wire bytes/reports, fake audio feeder, fake screen frame/display feeder, fake persistence/clock/lifecycle).
- **Thin UI Shell & Real Hardware (`OpenDXApp`)**:
  - Not unit-tested with brittle UI mocks; verified by manual smoke-testing of the signed `.app` bundle on real macOS hardware against an actual `1A86:FE07` (and/or `1A86:FE0C`) LED strip, real Core Audio Process Tap output, real ScreenCaptureKit monitors, and real display/system sleep-wake cycles.

### Prior Art

- This is a greenfield Swift repository with no pre-existing automated test suite.
- Behavioral reference vectors come directly from the verified OpenDX protocol documentation and implementation (such as the verified `readDeviceInfo` request `52 42 06 02 82 1e`, solid-color `RB 0x86 [1, R, G, B, 254]`, `SC` per-LED framing, 64-byte HID framing rules, and OpenDX's effect/music/screen-sync math).

## Out of Scope

- **Improved Music Sync dimming controls/curves** (deferred to a dedicated Phase 2 `/prototype` branch so dimming feel can be tuned live against real physical LEDs before committing to a control surface).
- **Full BetterDisplay-style rich expandable menu bar popover** with inline collapsible cards, nested submenus, and sliders for every mode (deferred to a dedicated Phase 3 `/prototype`).
- **Windows or Linux support** (OpenDX Remastered is macOS-only).
- **Simultaneous multi-controller rendering** (v1 controls one active strip at a time, with a device switcher if multiple controllers are plugged in).
- **Hardware-DRM screen capture bypass** (ScreenCaptureKit returns black frames for hardware-DRM streams such as Safari Netflix/Apple TV+; standard macOS ScreenCaptureKit behavior applies).
- **Additional controller transports** such as BLE or wireless dongle `5656:FFAA`.
- **SignalRGB plugin**, **Apple notarization / DMG installer**, **Homebrew Cask**, and **in-app auto-updater** (Sparkle).

## Further Notes

- **App Display Name**: Currently set to **OpenDX Remastered**; the user may finalize or rename the display branding later, so user-facing brand strings should be centralized in one configuration location for easy renaming.
- **macOS TCC Permission Retention**: macOS binds Screen Recording and System Audio Recording permissions to the `.app` bundle identifier and code signature. Rebuilding with an ad-hoc signature (`codesign -s -`) changes the code hash and may require re-granting permissions; the build script should prefer a persistent local development or self-signed certificate when available and document this clearly.
- **Notes Saved for Phase 2 (Music Sync Dimming Prototype)**: Analysis of the reference OpenDX music visualizer shows why lights stay overly bright during quieter passages: the auto-gain peak tracker decays down to a `0.12` floor (boosting quiet passages back up), `Spectrum` uses a mild `v ** 1.5` power curve with slow release, `Bass pulse` and `Beat flash` apply permanent `4–5%` non-zero floors (which appear much brighter on linear-PWM WS2812 LEDs), and `finalize` outputs linear RGB without perceptual LED gamma. These findings are intentionally left untouched in v1 for 1:1 parity and will guide the Phase 2 dimming prototype.

## Comments

- Resolved on integration branch `feat/macos-native-port` (`fb06003`). All 7 tickets implemented, code-reviewed along both Standards and Spec axes, fixed, and verified (102/102 tests passing across 7 suites, 0 warnings, signed release `dist/OpenDXRemastered.app` verified).
