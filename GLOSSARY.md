# OpenQuik

Native macOS-only LED strip controller for Robobloq and QuikLight USB lighting controllers, inspired by the open-source OpenDX project and providing static colors, gradients, software effects, music sync, screen sync, and hardware onboard modes.

## Language

### Product & Hardware

**OpenQuik**:
This native macOS-only application for controlling Robobloq and QuikLight USB LED strips.
_Avoid_: OpenDX Remastered, OpenDXRemastered

**OpenDX**:
The upstream open-source project by `@ayhamo` whose wire protocol, software effects, and original linear math inspired OpenQuik.
_Avoid_: OpenQuik

**QuikLight**:
A supported USB LED strip hardware controller line alongside Robobloq controllers.
_Avoid_: OpenQuik

### Music Sync

**Audio Source**:
The input pathway that drives Music Sync: Mac system audio rendered in-app, Mac microphone, the controller's onboard microphone, or Mac system audio forwarded to the controller's onboard rhythm mode.
_Avoid_: Audio Target, Sound Input, Capture Source

**Audio Target**:
Which sound stream Mac system audio capture listens to — either All Mac Audio or a single running application.
_Avoid_: Window, Tab, Audio Source, Process

**Live Music Telemetry**:
The optional real-time readout and level meters in Music Sync showing audio input, auto-gain state, and physical wire output.
_Avoid_: Live Telemetry, Stats, Debug Log

### Diagnostics

**Debug Log**:
The optional rolling log in Settings showing raw outbound/inbound controller hex frames and USB transport diagnostics.
_Avoid_: Telemetry, Console, Live Music Telemetry
