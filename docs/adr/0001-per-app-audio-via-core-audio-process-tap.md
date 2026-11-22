# Per-App Music Sync Audio via Core Audio Process Tap

## Status
accepted

We chose an in-app **Audio Target** picker backed by macOS **Core Audio Process Tap** (`CATapDescription` process mixdown) instead of macOS's **ScreenCaptureKit** window-sharing sheet (`SCContentSharingPicker`) for per-application Music Sync capture. On macOS, audio isolation is strictly per-process/application (not per window or browser tab) even when using the OS window picker; Core Audio Process Tap isolates a single application's audio processes with zero video-capture overhead, avoids macOS's persistent menu-bar screen-sharing indicator, requires no extra permission beyond the existing system audio grant, and allows silent launch and wake auto-resume with automatic re-attachment when the targeted app quits or relaunches.

## Considered Options

- **In-app Audio Target picker via Core Audio Process Tap (chosen):** Native per-application process mixdown, no video frames, supports persisted favorites and automatic wait/re-attach (`Waiting for <App>…`) across app restarts and sleep/wake.
- **Native OS Window/App Share Sheet (`SCContentSharingPicker` + `SCStream` audio):** Visually closer to browser OpenDX's `getDisplayMedia` picker, but still captures the whole owning app's audio, incurs video stream overhead and macOS's purple screen-sharing pill, and requires re-picking manually after relaunch or wake.
