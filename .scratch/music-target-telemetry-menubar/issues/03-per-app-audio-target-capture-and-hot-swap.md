# 03: Per-App Audio Target Capture, Discovery & Live Hot-Swap

**What to build:** Deliver end-to-end per-application **Audio Target** capture via macOS Core Audio Process Tap (ADR-0001) shared across both Mac system-audio **Audio Sources** (app-rendered effects and experimental `0x98` controller rhythm): discover running desktop apps with live `Playing` indicators, match multi-process audio helpers (Chrome, Edge, Arc, Spotify, Electron), isolate audio to the selected application or **All Mac Audio**, hot-swap the active tap live when changing **Audio Target**, persist the chosen target, and expose the **Audio Target** popover selector + Refresh button in the Music panel.

**Blocked by:** None (can start immediately)

**Status:** resolved

- [x] Persisted settings include `musicAudioTarget` (either **All Mac Audio** or a single application identified by bundle identifier and display name), defaulting to **All Mac Audio** with backward-compatible decoding of v1.0.0 settings JSON.
- [x] The extended `AudioCaptureAdapter` enumerates running desktop applications (excluding OpenDX Remastered itself), cross-references Core Audio active process output state to flag apps currently producing audio (`Playing`), and accepts an **Audio Target** when starting system audio capture.
- [x] Selecting a single application captures audio across its owning process and matching audio helper child processes (exact bundle identifier, sub-bundle prefix, and parent-PID ancestry) using a Core Audio process mixdown tap, with zero video-capture overhead; selecting **All Mac Audio** captures all system audio excluding OpenDX Remastered itself.
- [x] Changing **Audio Target** while Mac system-audio Music Sync (`.pc` or `.pcdevice`) is already running immediately hot-swaps the active tap without requiring Stop/Start.
- [x] The **Audio Target** selector row and **Refresh** button appear inside the Music panel's Audio Source card only when **Audio Source** is Mac system audio (`.pc` or `.pcdevice`), opening a popover listing **All Mac Audio**, **Playing Now**, and **Other Running Apps** (with offline selected targets displayed cleanly as `<App Name> (Not running)`).
- [x] Status badges clearly distinguish **All Mac Audio** vs a targeted application (`Listening · All Mac Audio`, `Listening · <App>`, `Streaming · 0x98 (<App>)`, `Listening · Mac mic`).
- [x] `OpenDXSession` seam tests cover Audio Target discovery, selection, persistence, shared `.pc`/`.pcdevice` scope, non-interference with `.mic`/`.device`, live hot-swap, and status badges.

## Comments

- Resolved on integration branch `feat/music-target-telemetry-menubar` (`8a3800a` / `142a748`) and hardened in code-review pass (`aec546e` / `d09164e`). Verified via `./scripts/check.sh`.
