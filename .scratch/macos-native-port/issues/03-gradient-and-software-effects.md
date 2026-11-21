# 03: Gradient & all 17 software effects

**What to build:** Port OpenDX's full Gradient mode and all 17 software animations end-to-end into the core render engine and native macOS UI. Users can create 2- or 3-color static or flowing gradients and choose any of the 17 effects with custom Color 1 and Color 2 pickers, driven by the global Speed setting and switchable from both the main window and menu bar popover.

**Blocked by:** 01 (Walking skeleton — Swift package, wire protocol, Static color, menu bar popover & app bundle).

**Status:** resolved

- [x] Gradient mode blends smoothly across 2 colors (plus an optional 3rd color toggle) with seamless mirrored wrapping along the strip and an optional animated Flow toggle scaled by the global Speed setting
- [x] All 17 OpenDX software effects are implemented with faithful visual behavior: Rainbow wave, Rainbow cycle, Breathing, Color fade, Color wipe, Comet, Dual comet, Theater chase, Scanner, Stars, Sparkle, Fire, Police, Aurora, Ocean, Candle, and Ripples
- [x] Editing gradient colors/toggles switches to Gradient mode, and editing Color 1 or Color 2 in Effects switches to Effects mode and updates color-customizable animations live
- [x] Global Speed scales animations with OpenDX's `(speed / 50)^1.4` curve and stateful effects reset cleanly when switching effects or changing LED count
- [x] Native SwiftUI Gradient and Effects panels are wired into the main window sidebar (with selectable effect tiles and color pickers), and the menu bar popover mode switcher activates Gradient and Effects seamlessly
- [x] Automated tests through the session seam verify Gradient blending/mirroring/flow, bounded RGB output and time progression for all 17 effects, speed scaling, and stateful reset on LED count or effect change

## Comments

- Resolved on integration branch `feat/macos-native-port` via `71c6e96` (and refined in `fb06003`). Verified with `swift test`.
