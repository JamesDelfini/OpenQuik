# 02: Native USB-HID (1A86:FE07) & USB-Serial (1A86:FE0C) transports, auto-connect & device switching

**What to build:** Connect OpenDX Remastered to real Robobloq/QuikLight hardware on macOS over both native USB-HID (`1A86:FE07`) and USB-Serial (`1A86:FE0C`) transports. Discover compatible devices automatically on launch and during USB hot-plug, connect without manual browser-style pickers (strictly targeting the HID vendor lighting interface `usagePage 0xFF00`, `usage 1` while ignoring the boot keyboard interface, and opening serial controllers at 115200 baud 8N1 with DTR asserted), automatically read device info (`0x82`) upon connection, and expose manual Connect/Disconnect plus a device switcher in both the main window and menu bar popover whenever multiple compatible controllers are attached.

**Blocked by:** 01 (Walking skeleton — Swift package, wire protocol, Static color, menu bar popover & app bundle).

**Status:** resolved

- [x] Native IOKit HID adapter matches `1A86:FE07` on vendor `usagePage 0xFF00` / `usage 1`, ignores the boot keyboard collection (`0x01`/`0x06`), sends serialized 64-byte zero-padded output reports (`reportId = 0`) with a 1 ms inter-report pause for multi-report frames, and trims incoming 64-byte input reports
- [x] Native IOKit/POSIX serial adapter discovers matching `1A86:FE0C` callout serial ports, opens them at 115200 baud 8N1 with DTR asserted, and streams outbound/inbound bytes cleanly without blocking the UI
- [x] Session auto-connects on startup preferring the user's last transport kind (`hid` or `serial`) and falling back to the other available variant, and automatically reconnects when a controller is unplugged and plugged back in
- [x] On connect, streaming pauses briefly to query `readDeviceInfo` (`0x82`), matching the request's sequence ID even if stale replies are queued ahead of it, updating LED count, firmware display, and `SC`/`RB` transport choice
- [x] Both the main window header and menu bar popover support manual Connect/Disconnect and allow switching the active controller when more than one compatible USB controller is attached
- [x] Automated tests through the session seam verify HID vs Serial preference and fallback, hot-plug disconnect/reconnect, multi-device switching, stale `0x82` reply filtering, and open/write error recovery

## Comments

- Resolved on integration branch `feat/macos-native-port` via `09224c2` (and serialized USB write gate hardened in `fb06003`). Verified with `swift test`.
