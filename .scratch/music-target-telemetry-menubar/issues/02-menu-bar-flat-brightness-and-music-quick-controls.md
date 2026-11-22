# 02: Menu Bar Flat Brightness Slider & Music Quick Controls

**What to build:** Refine the **Menu Bar popover** (`310pt` wide) so the **Brightness** slider uses a clean flat track without vertical tick-mark lines (leaving all Main Window sliders untouched), and expose compact **Visualization Style** and **Dimming & Dynamics** preset pill grids plus the active Music Sync status line directly inside the Menu Bar popover whenever **Music** mode is selected with an app-rendered **Audio Source**.

**Blocked by:** None (can start immediately)

**Status:** resolved

- [x] The Menu Bar popover **Brightness** slider renders as a smooth, flat, tick-free track while still snapping to exact integer values (`0–100%`) and syncing instantaneously with the Main Window.
- [x] All sliders inside the Main Window remain completely unchanged.
- [x] When **Music** mode is selected and the active **Audio Source** is app-rendered (Mac system audio or Mac microphone), the Menu Bar popover renders compact pill grids for all 5 **Visualization Styles** (`Spectrum`, `Bass pulse`, `VU meter`, `Beat flash`, `Energy flow`) and all 5 selectable **Dimming & Dynamics** presets (`Classic`, `Balanced`, `Deep Contrast`, `Ambient Glow`, `Fixed Ref`) plus a subtle `Custom` badge when custom dimming settings are active.
- [x] The Menu Bar popover width accommodates preset labels like **Deep Contrast** and **Ambient Glow** on single lines without awkward wrapping or truncation.
- [x] When a non-Music mode (Static, Gradient, Effects, Screen) is selected, the Music Visualization Style and Dimming preset grids hide cleanly while keeping the independent **Stop Music Sync** action visible whenever Music Sync is running in the background.
- [x] Beneath Start/Stop Music Sync in the Menu Bar popover, the active Music Sync status text displays cleanly (reflecting active listening, waiting, or permission/unavailable guidance).
- [x] `OpenDXSession` seam tests verify synchronized style, dimming preset, brightness, and status badge updates across Menu Bar and Main Window intents.

## Comments

- Resolved on integration branch `feat/music-target-telemetry-menubar` (`89860a4` / `e6b06c0`). Verified via `./scripts/check.sh`.
