# 05: Searchable Audio Target Popover with Persisted Favorites

**What to build:** Upgrade the Music panel's **Audio Target** popover with a live **Search** bar (filtering by application name or bundle identifier) and persisted **Favorites (★)** so users can star/unstar any application, pin their go-to media apps near the top even when offline, and quickly find any open app when many applications are running.

**Blocked by:** 03: Per-App Audio Target Capture, Discovery & Live Hot-Swap

**Status:** ready-for-agent

- [ ] Persisted settings include `favoriteAudioTargets` (deduplicated list of bundle identifier + display name), defaulting to empty with backward-compatible decoding of v1.0.0 settings JSON.
- [ ] Every application row in the **Audio Target** popover displays an inline star (★) control to add or remove that app from **Favorites** without accidentally closing or disrupting active capture.
- [ ] The **Audio Target** popover orders entries into clear sections: **All Mac Audio** pinned at the top, followed by **Favorites (★)**, **Playing Now**, and **Other Running Apps** (avoiding duplicate app rows across sections).
- [ ] Favorited apps remain visible in the **Favorites** section even when currently closed, clearly labeled as not running (`Not running`) and selectable so the user can arm their favorite player before opening it.
- [ ] Typing in the popover's live **Search** box filters visible applications immediately by display name or bundle identifier (case-insensitive), keeping **All Mac Audio** accessible and showing a clear empty state when no apps match.
- [ ] `OpenDXSession` seam tests cover starring/unstarring Favorites, deduplication, display-name refresh when a favorited app runs, and persistence round-trip across restarts.
