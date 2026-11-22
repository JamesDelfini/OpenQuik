import Foundation
import Testing
@testable import OpenDXCore

@Suite("Audio Target Favorites & Search Seam")
@MainActor
struct AudioTargetFavoritesTests {
    @Test("favoriteAudioTargets defaults to empty, decodes v1.0.0 JSON safely, deduplicates on decode, and round-trips cleanly")
    func favoriteAudioTargetsDefaultsBackwardCompatibilityDeduplicationAndPersistence() throws {
        // 1. Fresh session defaults to empty favorites
        let freshHarness = TestHarness()
        let freshSession = freshHarness.makeSession()
        #expect(freshSession.settings.favoriteAudioTargets.isEmpty)

        // 2. Legacy v1.0.0 settings JSON without favoriteAudioTargets decodes safely to []
        let v100JSON = #"{"mode":"music","musicSrc":"pc","sens":110,"hasLaunchedBefore":true}"#.data(using: .utf8)!
        let decodedV100 = try JSONDecoder().decode(AppSettings.self, from: v100JSON)
        #expect(decodedV100.mode == .music)
        #expect(decodedV100.sens == 110)
        #expect(decodedV100.favoriteAudioTargets.isEmpty)

        // 3. Persisted JSON with duplicate bundle identifiers, blank entries, whitespace, and OpenDX itself deduplicates cleanly preserving order
        let noisyJSON = """
        {
          "mode": "music",
          "favoriteAudioTargets": [
            {"bundleIdentifier": "  com.spotify.client  ", "displayName": "Spotify"},
            {"bundleIdentifier": "com.spotify.client", "displayName": "Spotify Duplicate"},
            {"bundleIdentifier": "", "displayName": "Blank"},
            {"bundleIdentifier": "\(AppBranding.bundleIdentifier)", "displayName": "\(AppBranding.displayName)"},
            {"bundleIdentifier": "org.videolan.vlc", "displayName": ""},
            {"bundleIdentifier": "org.videolan.vlc", "displayName": "VLC"},
            {"bundleIdentifier": "com.apple.Music", "displayName": "Apple Music"}
          ]
        }
        """.data(using: .utf8)!

        let decodedNoisy = try JSONDecoder().decode(AppSettings.self, from: noisyJSON)
        #expect(decodedNoisy.favoriteAudioTargets == [
            FavoriteAudioTarget(bundleIdentifier: "com.spotify.client", displayName: "Spotify"),
            FavoriteAudioTarget(bundleIdentifier: "org.videolan.vlc", displayName: "VLC"),
            FavoriteAudioTarget(bundleIdentifier: "com.apple.Music", displayName: "Apple Music")
        ])

        // 4. AppSettings initializer also deduplicates favorites
        let initSettings = AppSettings(
            favoriteAudioTargets: [
                FavoriteAudioTarget(bundleIdentifier: "com.google.Chrome", displayName: "Google Chrome"),
                FavoriteAudioTarget(bundleIdentifier: "com.google.Chrome", displayName: "Chrome 2")
            ]
        )
        #expect(initSettings.favoriteAudioTargets == [
            FavoriteAudioTarget(bundleIdentifier: "com.google.Chrome", displayName: "Google Chrome")
        ])

        // 5. Round-trip persistence through JSONEncoder/JSONDecoder and TestHarness
        let encoded = try JSONEncoder().encode(decodedNoisy)
        let restoredHarness = TestHarness(initialSettingsData: encoded)
        let restoredSession = restoredHarness.makeSession()
        #expect(restoredSession.settings.favoriteAudioTargets == decodedNoisy.favoriteAudioTargets)
    }

    @Test("Starring and unstarring Audio Targets deduplicates, persists across restarts, and never disrupts active Music Sync capture")
    func starringUnstarringDeduplicationPersistenceAndNonDisruption() async {
        let harness = TestHarness()
        let spotify = AudioTargetApplication(bundleIdentifier: "com.spotify.client", displayName: "Spotify", isPlayingAudio: true)
        let chrome = AudioTargetApplication(bundleIdentifier: "com.google.Chrome", displayName: "Google Chrome", isPlayingAudio: false)
        harness.audio.setAvailableTargets([spotify, chrome])

        let session = harness.makeSession()
        session.setMusicSource(.pc)
        await session.selectAudioTarget(spotify.asAudioTarget)
        await session.startMusicSync(userInitiated: true)

        #expect(session.isMusicCaptureRunning == true)
        #expect(session.musicSyncStatus == .listening(.pc, spotify.asAudioTarget))
        let startCountBeforeStar = harness.audio.startedCaptures.count
        let stopCountBeforeStar = harness.audio.stopCount

        // Star Spotify and Chrome via toggle
        session.toggleFavoriteAudioTarget(spotify)
        #expect(session.isFavoriteAudioTarget(bundleIdentifier: spotify.bundleIdentifier) == true)
        #expect(session.settings.favoriteAudioTargets == [
            FavoriteAudioTarget(bundleIdentifier: "com.spotify.client", displayName: "Spotify")
        ])

        session.toggleFavoriteAudioTarget(bundleIdentifier: "com.google.Chrome", displayName: "Google Chrome")
        #expect(session.isFavoriteAudioTarget(bundleIdentifier: "com.google.Chrome") == true)
        #expect(session.settings.favoriteAudioTargets.map(\.bundleIdentifier) == [
            "com.spotify.client",
            "com.google.Chrome"
        ])

        // Re-adding an already favorited app via setFavoriteAudioTarget deduplicates (no duplicate entry)
        session.setFavoriteAudioTarget(true, bundleIdentifier: "com.spotify.client", displayName: "Spotify")
        #expect(session.settings.favoriteAudioTargets.map(\.bundleIdentifier) == [
            "com.spotify.client",
            "com.google.Chrome"
        ])

        // Attempting to favorite blank bundle ID or OpenDX Remastered itself is ignored
        session.toggleFavoriteAudioTarget(bundleIdentifier: "   ", displayName: "Empty")
        session.toggleFavoriteAudioTarget(bundleIdentifier: AppBranding.bundleIdentifier, displayName: AppBranding.displayName)
        #expect(session.settings.favoriteAudioTargets.map(\.bundleIdentifier) == [
            "com.spotify.client",
            "com.google.Chrome"
        ])

        // Active Music Sync capture was never stopped, restarted, or retargeted
        #expect(session.isMusicCaptureRunning == true)
        #expect(session.settings.musicAudioTarget == spotify.asAudioTarget)
        #expect(session.musicSyncStatus == .listening(.pc, spotify.asAudioTarget))
        #expect(harness.audio.startedCaptures.count == startCountBeforeStar)
        #expect(harness.audio.stopCount == stopCountBeforeStar)

        // Debounced save persists favorites across restart
        harness.clock.advance(by: 0.35)
        await Task.yield()

        let restarted = harness.makeSession()
        #expect(restarted.settings.favoriteAudioTargets == [
            FavoriteAudioTarget(bundleIdentifier: "com.spotify.client", displayName: "Spotify"),
            FavoriteAudioTarget(bundleIdentifier: "com.google.Chrome", displayName: "Google Chrome")
        ])
        #expect(restarted.isFavoriteAudioTarget(bundleIdentifier: "com.spotify.client") == true)

        // Unstarring removes the favorite cleanly and persists across restart
        restarted.toggleFavoriteAudioTarget(bundleIdentifier: "com.spotify.client", displayName: "Spotify")
        #expect(restarted.isFavoriteAudioTarget(bundleIdentifier: "com.spotify.client") == false)
        #expect(restarted.settings.favoriteAudioTargets == [
            FavoriteAudioTarget(bundleIdentifier: "com.google.Chrome", displayName: "Google Chrome")
        ])

        restarted.flushPendingSettingsSave()
        let afterUnstar = harness.makeSession()
        #expect(afterUnstar.settings.favoriteAudioTargets == [
            FavoriteAudioTarget(bundleIdentifier: "com.google.Chrome", displayName: "Google Chrome")
        ])
    }

    @Test("Favorited app displayName refreshes automatically when discovered running and persists without spurious saves")
    func favoriteDisplayNameRefreshesWhenAppDiscoveredRunning() async throws {
        let initial = AppSettings(
            favoriteAudioTargets: [
                FavoriteAudioTarget(bundleIdentifier: "com.apple.Music", displayName: "iTunes"),
                FavoriteAudioTarget(bundleIdentifier: "com.spotify.client", displayName: "Spotify")
            ]
        )
        let harness = TestHarness(initialSettingsData: try JSONEncoder().encode(initial))
        let session = harness.makeSession()

        // Neither app is running initially -> stored names preserved and no save scheduled
        #expect(session.settings.favoriteAudioTargets == [
            FavoriteAudioTarget(bundleIdentifier: "com.apple.Music", displayName: "iTunes"),
            FavoriteAudioTarget(bundleIdentifier: "com.spotify.client", displayName: "Spotify")
        ])
        harness.clock.advance(by: 0.4)
        await Task.yield()
        #expect(harness.store.saveCount == 0)

        // Apple Music launches and reports updated displayName via live change event
        harness.audio.emitTargetListChanged([
            AudioTargetApplication(bundleIdentifier: "com.apple.Music", displayName: "Apple Music", isPlayingAudio: true),
            AudioTargetApplication(bundleIdentifier: "com.spotify.client", displayName: "com.spotify.client", isPlayingAudio: false)
        ])
        for _ in 0..<50 {
            if session.settings.favoriteAudioTargets.first?.displayName == "Apple Music" { break }
            await Task.yield()
        }

        // Apple Music's stored displayName refreshed; Spotify's friendly name preserved over bundle-ID fallback
        #expect(session.settings.favoriteAudioTargets == [
            FavoriteAudioTarget(bundleIdentifier: "com.apple.Music", displayName: "Apple Music"),
            FavoriteAudioTarget(bundleIdentifier: "com.spotify.client", displayName: "Spotify")
        ])

        // Persisted via debounced save across restart
        harness.clock.advance(by: 0.35)
        await Task.yield()
        #expect(harness.store.saveCount == 1)

        let restarted = harness.makeSession()
        #expect(restarted.settings.favoriteAudioTargets == [
            FavoriteAudioTarget(bundleIdentifier: "com.apple.Music", displayName: "Apple Music"),
            FavoriteAudioTarget(bundleIdentifier: "com.spotify.client", displayName: "Spotify")
        ])

        // Refreshing again with unchanged names does NOT schedule a spurious save
        let savesBeforeNoOpRefresh = harness.store.saveCount
        restarted.refreshAudioTargets()
        harness.clock.advance(by: 0.4)
        await Task.yield()
        #expect(harness.store.saveCount == savesBeforeNoOpRefresh)
    }

    @Test("Audio Target popover sections deduplicate across Favorites, Playing Now, Other Running Apps, support offline favorites, and filter live by display name or bundle ID")
    func audioTargetSectionsDeduplicationOfflineFavoritesAndCaseInsensitiveSearch() async throws {
        let initial = AppSettings(
            favoriteAudioTargets: [
                FavoriteAudioTarget(bundleIdentifier: "com.spotify.client", displayName: "Spotify"),
                FavoriteAudioTarget(bundleIdentifier: "org.videolan.vlc", displayName: "VLC"),
                FavoriteAudioTarget(bundleIdentifier: "com.google.Chrome", displayName: "Google Chrome")
            ]
        )
        let harness = TestHarness(initialSettingsData: try JSONEncoder().encode(initial))
        harness.audio.setAvailableTargets([
            AudioTargetApplication(bundleIdentifier: "com.spotify.client", displayName: "Spotify", isPlayingAudio: true),
            AudioTargetApplication(bundleIdentifier: "com.apple.Music", displayName: "Apple Music", isPlayingAudio: true),
            AudioTargetApplication(bundleIdentifier: "com.google.Chrome", displayName: "Google Chrome", isPlayingAudio: false),
            AudioTargetApplication(bundleIdentifier: "com.apple.Safari", displayName: "Safari", isPlayingAudio: false)
        ])

        let session = harness.makeSession()

        // 1. Default unfiltered sections: Favorites (preserving pinned order with live state), Playing Now, Other Running Apps — 0 duplicates
        let unfiltered = session.audioTargetSections()
        #expect(unfiltered.favorites == [
            AudioTargetApplication(bundleIdentifier: "com.spotify.client", displayName: "Spotify", isPlayingAudio: true, isRunning: true),
            AudioTargetApplication(bundleIdentifier: "org.videolan.vlc", displayName: "VLC", isPlayingAudio: false, isRunning: false),
            AudioTargetApplication(bundleIdentifier: "com.google.Chrome", displayName: "Google Chrome", isPlayingAudio: false, isRunning: true)
        ])
        #expect(unfiltered.offlineSelected == nil)
        #expect(unfiltered.playingNow == [
            AudioTargetApplication(bundleIdentifier: "com.apple.Music", displayName: "Apple Music", isPlayingAudio: true, isRunning: true)
        ])
        #expect(unfiltered.otherRunning == [
            AudioTargetApplication(bundleIdentifier: "com.apple.Safari", displayName: "Safari", isPlayingAudio: false, isRunning: true)
        ])
        #expect(unfiltered.hasMatchingApplications == true)

        // Verify zero duplicate bundle identifiers across all sections
        let allBundleIDs = unfiltered.favorites.map(\.bundleIdentifier)
            + (unfiltered.offlineSelected.map { [$0.bundleIdentifier] } ?? [])
            + unfiltered.playingNow.map(\.bundleIdentifier)
            + unfiltered.otherRunning.map(\.bundleIdentifier)
        #expect(Set(allBundleIDs).count == allBundleIDs.count)

        // Whitespace-only query behaves identically to unfiltered
        #expect(session.audioTargetSections(searchQuery: "   \t  ") == unfiltered)

        // 2. Selecting an offline favorite arms it without duplicating it into offlineSelected
        let offlineVLC = try #require(unfiltered.favorites.first(where: { $0.bundleIdentifier == "org.videolan.vlc" }))
        #expect(offlineVLC.isRunning == false)
        await session.selectAudioTarget(offlineVLC.asAudioTarget)
        #expect(session.settings.musicAudioTarget == .application(bundleIdentifier: "org.videolan.vlc", displayName: "VLC"))
        #expect(session.selectedAudioTargetLabel == "VLC (Not running)")
        #expect(session.audioTargetSections().offlineSelected == nil)

        // 3. Selecting an offline NON-favorite exposes it in offlineSelected; starring moves it to Favorites with no duplicate
        let tidal = AudioTarget.application(bundleIdentifier: "com.tidal.desktop", displayName: "TIDAL")
        await session.selectAudioTarget(tidal)
        let withOfflineTidal = session.audioTargetSections()
        #expect(withOfflineTidal.offlineSelected == AudioTargetApplication(
            bundleIdentifier: "com.tidal.desktop",
            displayName: "TIDAL",
            isPlayingAudio: false,
            isRunning: false
        ))

        session.toggleFavoriteAudioTarget(bundleIdentifier: "com.tidal.desktop", displayName: "TIDAL")
        let afterStarringTidal = session.audioTargetSections()
        #expect(afterStarringTidal.offlineSelected == nil)
        #expect(afterStarringTidal.favorites.last == AudioTargetApplication(
            bundleIdentifier: "com.tidal.desktop",
            displayName: "TIDAL",
            isPlayingAudio: false,
            isRunning: false
        ))

        // Unstarring TIDAL restores it to offlineSelected cleanly
        session.toggleFavoriteAudioTarget(bundleIdentifier: "com.tidal.desktop", displayName: "TIDAL")
        #expect(session.audioTargetSections().offlineSelected?.bundleIdentifier == "com.tidal.desktop")

        // 4. Case-insensitive live Search by display name
        let byName = session.audioTargetSections(searchQuery: "mUsIc")
        #expect(byName.favorites.isEmpty)
        #expect(byName.offlineSelected == nil)
        #expect(byName.playingNow.map(\.bundleIdentifier) == ["com.apple.Music"])
        #expect(byName.otherRunning.isEmpty)
        #expect(byName.hasMatchingApplications == true)

        let byFavoriteName = session.audioTargetSections(searchQuery: "SPOT")
        #expect(byFavoriteName.favorites.map(\.bundleIdentifier) == ["com.spotify.client"])
        #expect(byFavoriteName.playingNow.isEmpty)
        #expect(byFavoriteName.otherRunning.isEmpty)

        // 5. Case-insensitive live Search by bundle identifier (including offline favorite & offline selected)
        let byOfflineFavoriteBundle = session.audioTargetSections(searchQuery: "ORG.VIDEOLAN")
        #expect(byOfflineFavoriteBundle.favorites.map(\.bundleIdentifier) == ["org.videolan.vlc"])
        #expect(byOfflineFavoriteBundle.offlineSelected == nil)
        #expect(byOfflineFavoriteBundle.playingNow.isEmpty)
        #expect(byOfflineFavoriteBundle.otherRunning.isEmpty)

        let byOfflineSelectedBundle = session.audioTargetSections(searchQuery: "tidal.desktop")
        #expect(byOfflineSelectedBundle.favorites.isEmpty)
        #expect(byOfflineSelectedBundle.offlineSelected?.bundleIdentifier == "com.tidal.desktop")
        #expect(byOfflineSelectedBundle.playingNow.isEmpty)
        #expect(byOfflineSelectedBundle.otherRunning.isEmpty)

        // 6. Non-matching search query yields clean empty sections
        let noMatch = session.audioTargetSections(searchQuery: "nonexistent-media-app-xyz")
        #expect(noMatch.favorites.isEmpty)
        #expect(noMatch.offlineSelected == nil)
        #expect(noMatch.playingNow.isEmpty)
        #expect(noMatch.otherRunning.isEmpty)
        #expect(noMatch.hasMatchingApplications == false)
    }
}
