# 04: Armed Wait & Auto-Attach Lifecycle for Offline/Restarting Audio Targets

**What to build:** Make per-application **Audio Target** capture resilient whenever the selected app is not running yet, has not initialized audio output yet, quits, or restarts/respawns audio helper processes: arm cleanly in a **`Waiting for <App>…`** state with dark LEDs (zero system-audio bleed), automatically attach and re-attach the Core Audio tap when audio processes appear or change, and integrate cleanly with Stop, mode switches, sleep/wake, and permission-safe launch auto-resume.

**Blocked by:** 03: Per-App Audio Target Capture, Discovery & Live Hot-Swap

**Status:** resolved

- [x] Starting Mac system-audio Music Sync (`.pc` or `.pcdevice`) when the targeted application has no active Core Audio process enters an armed `Waiting for <App>…` status (counting as active so **Stop** works and the Menu Bar reflects it) while keeping LEDs dark and suppressing `0x98` loudness packets.
- [x] System audio permission (`hasConfirmedSystemAudioPermission`) is marked confirmed only after a real Core Audio tap succeeds (`.attached`), never merely upon entering `Waiting for <App>…`.
- [x] Native Core Audio process-list and workspace app launch/terminate observers emit live change updates so an armed session automatically attaches the tap and transitions to `Listening · <App>` (or `Streaming · 0x98 (<App>)`) the instant the targeted app opens or begins audio output.
- [x] When a targeted app quits, restarts, or respawns audio helper processes while Music Sync is listening, the session cleanly tears down any stale tap, returns to `Waiting for <App>…` with dark LEDs (never bleeding unrelated system sounds), and automatically re-attaches when matching audio processes return—guarded against stale async task races.
- [x] Stopping Music Sync, switching away from system-audio capture, or entering macOS sleep cleanly disarms the wait state and tears down active taps; macOS wake and launch auto-resume preserve the targeted app without triggering unsolicited OS permission prompts.
- [x] `OpenDXSession` seam tests cover waiting dark-LED & suppressed-`0x98` behavior, deferred permission confirmation, auto-attach on app appearance, quit/respawn recovery, stale async cancellation, and sleep/wake/launch auto-resume.

## Comments

- Resolved on integration branch `feat/music-target-telemetry-menubar` (`b517965` / `c5797de`) and hardened in code-review pass (`aec546e` / `d09164e`). Verified via `./scripts/check.sh`.
