# 01: Opt-In Live Music Telemetry Toggle

**What to build:** Add a persisted **Live Music Telemetry** on/off switch inside **Music → Dimming & Dynamics** (defaulting to **Off** for new and upgraded v1.0.0 settings) that cleanly hides the live readout/level-meter panel, clears stale telemetry immediately, and completely bypasses both the background wire-byte telemetry scan and the 10 Hz observable UI updates whenever turned off.

**Blocked by:** None (can start immediately)

**Status:** resolved

- [x] Persisted settings include `showLiveMusicTelemetry` defaulting to `false`, and existing v1.0.0 persisted JSON missing the key decodes safely to `false`.
- [x] Turning **Live Music Telemetry** off inside **Dimming & Dynamics** immediately clears stale telemetry metrics to empty, hides the telemetry readout/level-meter panel without leaving an empty placeholder box, and skips both the background wire-byte scan and observable telemetry updates on subsequent render ticks.
- [x] Turning **Live Music Telemetry** on while Music Sync is active displays the live audio input, gated level, auto-gain peak/boost, physical wire peak/average, dark LED count, and visual level bars immediately.
- [x] The **Live Music Telemetry** toggle preference persists cleanly across restarts via the debounced settings store.
- [x] `OpenDXSession` seam tests cover default `false`, backward-compatible decoding, skipped telemetry while off, populated telemetry while on, immediate reset when toggled off, and persistence round-trip.

## Comments

- Resolved on integration branch `feat/music-target-telemetry-menubar` (`0041f2a` / `ec7ec70`). Verified via `./scripts/check.sh`.
