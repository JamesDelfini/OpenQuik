# 07: macOS lifecycle — quiet launch, Launch at Login, auto-resume, sleep/wake & quit power handling

**What to build:** Tie together native macOS desktop lifecycle behaviors across USB connectivity, Music Sync, Screen Sync, and Settings so OpenDX Remastered behaves like a first-class macOS utility: opening the main window only on first launch and starting quietly in the menu bar thereafter, optional Launch at Login, automatic resumption of the last active mode on startup, automatic LED shutoff on Mac/display sleep with restoration on wake, automatic LED shutoff on Quit, and App Nap prevention during active background streaming.

**Blocked by:** 02 (Native USB-HID & USB-Serial transports), 04 (Music Sync), 05 (Screen Sync), 06 (Hardware modes & full Settings / Diagnostics panel).

**Status:** resolved

- [x] First launch opens the main window automatically and marks onboarding complete; subsequent launches start quietly in the menu bar without popping open the main window
- [x] Settings includes a "Launch at Login" toggle backed by `SMAppService` that reflects and updates the macOS login item registration
- [x] On launch, the session automatically resumes the user's last active mode—immediately for Static/Gradient/Effects, and automatically starting Music Sync or Screen Sync when required macOS permissions are already authorized (falling back gracefully with a clear actionable status message if permission is missing rather than popping unsolicited login dialogs)
- [x] Settings includes an "Auto-off on Mac/display sleep & resume on wake" toggle (enabled by default); on system or display sleep, active audio/screen capture stops and a black/off frame is sent before sleep, and on wake the controller reconnects if needed and restores the prior power, mode, and capture state
- [x] Settings includes a "Turn strip off on Quit" toggle (enabled by default); quitting stops streaming and synchronously flushes an all-black/off frame to the controller before terminating
- [x] Background streaming holds a macOS activity assertion preventing App Nap throttling when the main window is closed or occluded
- [x] Automated tests through the session seam verify first vs quiet repeat launch, permission-gated auto-resume for Music and Screen Sync, sleep→off→wake→restore transitions (with toggle on and off), and quit-off flushing (with toggle on and off)

## Comments

- Resolved on integration branch `feat/macos-native-port` via `c65f454` (and non-music Hardware mode sleep/wake restoration added in `fb06003`). Verified with `swift test` and release `.app` bundle build.
