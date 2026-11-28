import Foundation

public struct AudioTargetSections: Equatable, Sendable {
    public let favorites: [AudioTargetApplication]
    public let offlineSelected: AudioTargetApplication?
    public let playingNow: [AudioTargetApplication]
    public let otherRunning: [AudioTargetApplication]

    public init(
        favorites: [AudioTargetApplication],
        offlineSelected: AudioTargetApplication?,
        playingNow: [AudioTargetApplication],
        otherRunning: [AudioTargetApplication]
    ) {
        self.favorites = favorites
        self.offlineSelected = offlineSelected
        self.playingNow = playingNow
        self.otherRunning = otherRunning
    }

    public var hasMatchingApplications: Bool {
        !favorites.isEmpty || offlineSelected != nil || !playingNow.isEmpty || !otherRunning.isEmpty
    }
}

extension OpenQuikSession {
    public func audioTargetSections(searchQuery: String = "") -> AudioTargetSections {
        let runningByBundleID = Dictionary(
            uniqueKeysWithValues: availableAudioTargets.map { ($0.bundleIdentifier, $0) }
        )
        let deduplicatedFavorites = FavoriteAudioTarget.deduplicated(settings.favoriteAudioTargets)
        let favoriteBundleIDs = Set(deduplicatedFavorites.map(\.bundleIdentifier))

        let favorites: [AudioTargetApplication] = deduplicatedFavorites.compactMap { favorite in
            let app: AudioTargetApplication
            if let running = runningByBundleID[favorite.bundleIdentifier] {
                let displayName = (running.displayName == running.bundleIdentifier && favorite.displayName != favorite.bundleIdentifier)
                    ? favorite.displayName
                    : running.displayName
                app = AudioTargetApplication(
                    bundleIdentifier: running.bundleIdentifier,
                    displayName: displayName,
                    isPlayingAudio: running.isPlayingAudio,
                    isRunning: true
                )
            } else {
                app = AudioTargetApplication(
                    bundleIdentifier: favorite.bundleIdentifier,
                    displayName: favorite.displayName,
                    isPlayingAudio: false,
                    isRunning: false
                )
            }
            return app.matchesSearchQuery(searchQuery) ? app : nil
        }

        let offlineSelected: AudioTargetApplication?
        if case let .application(bundleID, displayName) = settings.musicAudioTarget,
           !favoriteBundleIDs.contains(bundleID),
           runningByBundleID[bundleID] == nil {
            let candidate = AudioTargetApplication(
                bundleIdentifier: bundleID,
                displayName: displayName,
                isPlayingAudio: false,
                isRunning: false
            )
            offlineSelected = candidate.matchesSearchQuery(searchQuery) ? candidate : nil
        } else {
            offlineSelected = nil
        }

        let playingNow = availableAudioTargets.filter { app in
            app.isPlayingAudio
                && !favoriteBundleIDs.contains(app.bundleIdentifier)
                && app.matchesSearchQuery(searchQuery)
        }

        let otherRunning = availableAudioTargets.filter { app in
            !app.isPlayingAudio
                && !favoriteBundleIDs.contains(app.bundleIdentifier)
                && app.matchesSearchQuery(searchQuery)
        }

        return AudioTargetSections(
            favorites: favorites,
            offlineSelected: offlineSelected,
            playingNow: playingNow,
            otherRunning: otherRunning
        )
    }

    public func isFavoriteAudioTarget(bundleIdentifier: String) -> Bool {
        let trimmedBundleID = bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedBundleID.isEmpty else { return false }
        return settings.favoriteAudioTargets.contains { $0.bundleIdentifier == trimmedBundleID }
    }

    public func toggleFavoriteAudioTarget(_ app: AudioTargetApplication) {
        toggleFavoriteAudioTarget(bundleIdentifier: app.bundleIdentifier, displayName: app.displayName)
    }

    public func toggleFavoriteAudioTarget(bundleIdentifier: String, displayName: String) {
        let trimmedBundleID = bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedBundleID.isEmpty else { return }
        let currentlyFavorite = isFavoriteAudioTarget(bundleIdentifier: trimmedBundleID)
        setFavoriteAudioTarget(!currentlyFavorite, bundleIdentifier: trimmedBundleID, displayName: displayName)
    }

    public func setFavoriteAudioTarget(_ isFavorite: Bool, bundleIdentifier: String, displayName: String) {
        let trimmedBundleID = bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedBundleID.isEmpty,
              trimmedBundleID.lowercased() != AppBranding.bundleIdentifier.lowercased() else {
            return
        }

        var updated = FavoriteAudioTarget.deduplicated(settings.favoriteAudioTargets)

        if isFavorite {
            let resolvedName = resolvedFavoriteDisplayName(
                bundleIdentifier: trimmedBundleID,
                fallbackDisplayName: displayName
            )
            if let existingIndex = updated.firstIndex(where: { $0.bundleIdentifier == trimmedBundleID }) {
                let currentName = updated[existingIndex].displayName
                let shouldUpdateName = resolvedName != currentName
                    && !(resolvedName == trimmedBundleID && currentName != trimmedBundleID)
                if shouldUpdateName {
                    updated[existingIndex].displayName = resolvedName
                }
            } else {
                updated.append(
                    FavoriteAudioTarget(
                        bundleIdentifier: trimmedBundleID,
                        displayName: resolvedName
                    )
                )
            }
        } else {
            updated.removeAll { $0.bundleIdentifier == trimmedBundleID }
        }

        guard updated != settings.favoriteAudioTargets else { return }
        settings.favoriteAudioTargets = updated
        scheduleSettingsSave()
    }

    private func resolvedFavoriteDisplayName(bundleIdentifier: String, fallbackDisplayName: String) -> String {
        let trimmedFallback = fallbackDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
        if let running = availableAudioTargets.first(where: { $0.bundleIdentifier == bundleIdentifier }) {
            if running.displayName != bundleIdentifier || trimmedFallback.isEmpty {
                return running.displayName
            }
        }
        return trimmedFallback.isEmpty ? bundleIdentifier : trimmedFallback
    }

    internal func refreshFavoriteAudioTargetDisplayNames(from runningTargets: [AudioTargetApplication]) {
        guard !settings.favoriteAudioTargets.isEmpty else { return }
        let runningByBundleID = Dictionary(
            uniqueKeysWithValues: runningTargets.map { ($0.bundleIdentifier, $0.displayName) }
        )
        var updated = FavoriteAudioTarget.deduplicated(settings.favoriteAudioTargets)
        var changed = updated != settings.favoriteAudioTargets

        for idx in updated.indices {
            let bundleID = updated[idx].bundleIdentifier
            guard let liveName = runningByBundleID[bundleID], !liveName.isEmpty else { continue }
            let currentName = updated[idx].displayName
            let shouldReplace = liveName != currentName
                && !(liveName == bundleID && currentName != bundleID)
            if shouldReplace {
                updated[idx].displayName = liveName
                changed = true
            }
        }

        if changed {
            settings.favoriteAudioTargets = updated
            scheduleSettingsSave()
        }
    }
}
