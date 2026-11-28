import AppKit
import OpenQuikCore
import SwiftUI

struct AudioTargetPopoverView: View {
    let session: OpenQuikSession
    let onSelect: (AudioTarget) -> Void

    @State private var searchText: String = ""
    @FocusState private var isSearchFocused: Bool

    private var trimmedSearch: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        let sections = session.audioTargetSections(searchQuery: searchText)
        let isSearching = !trimmedSearch.isEmpty

        VStack(alignment: .leading, spacing: 0) {
            headerBar
            searchBar
            Divider().overlay(Color.white.opacity(0.08))

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    AllMacAudioTargetRow(
                        isSelected: session.settings.musicAudioTarget.isAllSystemAudio,
                        onSelect: { onSelect(.allSystemAudio) }
                    )
                    .padding(.bottom, 4)

                    if !sections.favorites.isEmpty {
                        favoritesSectionHeader
                        ForEach(sections.favorites) { app in
                            AudioTargetApplicationRow(
                                app: app,
                                isSelected: session.settings.musicAudioTarget.matches(bundleIdentifier: app.bundleIdentifier),
                                isFavorite: true,
                                showBundleIDSubtitle: isSearching || !app.isRunning,
                                onSelect: { onSelect(app.asAudioTarget) },
                                onToggleFavorite: { session.toggleFavoriteAudioTarget(app) }
                            )
                        }
                    }

                    if let offline = sections.offlineSelected {
                        sectionHeader("Selected")
                        AudioTargetApplicationRow(
                            app: offline,
                            isSelected: session.settings.musicAudioTarget.matches(bundleIdentifier: offline.bundleIdentifier),
                            isFavorite: false,
                            showBundleIDSubtitle: true,
                            onSelect: { onSelect(offline.asAudioTarget) },
                            onToggleFavorite: { session.toggleFavoriteAudioTarget(offline) }
                        )
                    }

                    if !sections.playingNow.isEmpty {
                        sectionHeader("Playing Now")
                        ForEach(sections.playingNow) { app in
                            AudioTargetApplicationRow(
                                app: app,
                                isSelected: session.settings.musicAudioTarget.matches(bundleIdentifier: app.bundleIdentifier),
                                isFavorite: false,
                                showBundleIDSubtitle: isSearching,
                                onSelect: { onSelect(app.asAudioTarget) },
                                onToggleFavorite: { session.toggleFavoriteAudioTarget(app) }
                            )
                        }
                    }

                    if !sections.otherRunning.isEmpty {
                        sectionHeader("Other Running Apps")
                        ForEach(sections.otherRunning) { app in
                            AudioTargetApplicationRow(
                                app: app,
                                isSelected: session.settings.musicAudioTarget.matches(bundleIdentifier: app.bundleIdentifier),
                                isFavorite: false,
                                showBundleIDSubtitle: isSearching,
                                onSelect: { onSelect(app.asAudioTarget) },
                                onToggleFavorite: { session.toggleFavoriteAudioTarget(app) }
                            )
                        }
                    }

                    if !sections.hasMatchingApplications {
                        if isSearching {
                            emptySearchState
                                .padding(.top, 4)
                        } else {
                            Text("No other running desktop apps detected.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                        }
                    }
                }
                .padding(10)
            }
            .frame(maxHeight: 360)
        }
        .frame(width: 348)
        .background(Color(red: 0.10, green: 0.11, blue: 0.14))
        .preferredColorScheme(.dark)
        .onAppear {
            isSearchFocused = true
        }
    }

    // MARK: - Header & Search

    private var headerBar: some View {
        HStack {
            Text("Audio Target")
                .font(.headline)
                .foregroundStyle(.white)
            Spacer()
            Button {
                session.refreshAudioTargets()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.borderless)
            .help("Refresh running applications")
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 8)
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.caption)
                .foregroundStyle(.secondary)

            TextField("Search apps or bundle ID…", text: $searchText)
                .textFieldStyle(.plain)
                .font(.subheadline)
                .foregroundStyle(.white)
                .focused($isSearchFocused)

            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Clear search")
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
        )
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
    }

    // MARK: - Section Headers & Empty State

    private var favoritesSectionHeader: some View {
        HStack(spacing: 4) {
            Image(systemName: "star.fill")
                .font(.system(size: 9))
                .foregroundStyle(.yellow)
            Text("FAVORITES")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 8)
        .padding(.top, 6)
        .padding(.bottom, 2)
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.top, 6)
            .padding(.bottom, 2)
    }

    private var emptySearchState: some View {
        VStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.title3)
                .foregroundStyle(.secondary)

            Text("No apps match “\(trimmedSearch)”")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white.opacity(0.9))
                .multilineTextAlignment(.center)

            Text("Try another app name or bundle ID, or choose All Mac Audio above.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Button("Clear Search") {
                searchText = ""
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 14)
        .padding(.vertical, 16)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

// MARK: - Isolated Row Subviews (Per-Row Hover State)

private func audioTargetRowBackground(isSelected: Bool, isHovered: Bool) -> Color {
    if isSelected {
        return Color.accentColor.opacity(0.22)
    }
    if isHovered {
        return Color.white.opacity(0.08)
    }
    return Color.clear
}

private struct AllMacAudioTargetRow: View {
    let isSelected: Bool
    let onSelect: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 10) {
                Image(systemName: "speaker.wave.2.fill")
                    .font(.subheadline)
                    .foregroundStyle(isSelected ? .white : .secondary)
                    .frame(width: 20, height: 20)

                VStack(alignment: .leading, spacing: 1) {
                    Text("All Mac Audio")
                        .font(.subheadline.weight(isSelected ? .semibold : .medium))
                        .foregroundStyle(.white)
                    Text("Every app except \(AppBranding.displayName)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 6)

                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color.accentColor)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                audioTargetRowBackground(isSelected: isSelected, isHovered: isHovered),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

private struct AudioTargetApplicationRow: View {
    let app: AudioTargetApplication
    let isSelected: Bool
    let isFavorite: Bool
    let showBundleIDSubtitle: Bool
    let onSelect: () -> Void
    let onToggleFavorite: () -> Void

    @State private var isHovered = false

    var body: some View {
        let shouldShowSubtitle = showBundleIDSubtitle && app.bundleIdentifier != app.displayName

        HStack(spacing: 4) {
            Button(action: onSelect) {
                HStack(spacing: 10) {
                    AudioTargetAppIconView(
                        bundleIdentifier: app.bundleIdentifier,
                        isRunning: app.isRunning
                    )
                    .frame(width: 20, height: 20)

                    VStack(alignment: .leading, spacing: 1) {
                        Text(app.displayName)
                            .font(.subheadline.weight(isSelected ? .semibold : .regular))
                            .foregroundStyle(app.isRunning ? .white.opacity(0.95) : .white.opacity(0.75))
                            .lineLimit(1)
                            .truncationMode(.tail)

                        if shouldShowSubtitle {
                            Text(app.bundleIdentifier)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }

                    Spacer(minLength: 6)

                    if app.isPlayingAudio {
                        playingBadge
                    } else if !app.isRunning {
                        notRunningBadge
                    }

                    if isSelected {
                        Image(systemName: "checkmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(Color.accentColor)
                    }
                }
                .padding(.leading, 10)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button(action: onToggleFavorite) {
                Image(systemName: isFavorite ? "star.fill" : "star")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isFavorite ? Color.yellow : Color.secondary.opacity(0.75))
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isFavorite ? "Remove \(app.displayName) from Favorites" : "Add \(app.displayName) to Favorites")
            .accessibilityLabel(isFavorite ? "Remove \(app.displayName) from Favorites" : "Add \(app.displayName) to Favorites")
            .padding(.trailing, 4)
        }
        .background(
            audioTargetRowBackground(isSelected: isSelected, isHovered: isHovered),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .onHover { isHovered = $0 }
    }

    private var playingBadge: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(.green)
                .frame(width: 6, height: 6)
            Text("Playing")
                .font(.caption2.weight(.medium))
                .foregroundStyle(.green)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(Color.green.opacity(0.16), in: Capsule())
    }

    private var notRunningBadge: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(.orange.opacity(0.9))
                .frame(width: 6, height: 6)
            Text("Not running")
                .font(.caption2.weight(.medium))
                .foregroundStyle(.orange)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(Color.orange.opacity(0.14), in: Capsule())
    }
}

// MARK: - Bounded Application Icon Cache & View

@MainActor
private enum AudioTargetAppIconCache {
    private static let maxEntries = 128
    private static var entries: [String: NSImage?] = [:]

    static func cachedEntry(for bundleIdentifier: String) -> NSImage?? {
        entries[bundleIdentifier]
    }

    static func cachedImage(for bundleIdentifier: String) -> NSImage? {
        entries[bundleIdentifier] ?? nil
    }

    private static func store(_ image: NSImage?, for bundleIdentifier: String) {
        if entries.count >= maxEntries, entries[bundleIdentifier] == nil {
            entries.removeAll(keepingCapacity: true)
        }
        entries[bundleIdentifier] = image
    }

    static func resolveIcon(for bundleIdentifier: String, isRunning: Bool) async -> NSImage? {
        if let cached = entries[bundleIdentifier],
           cached != nil || !isRunning {
            return cached
        }

        if isRunning,
           let runningIcon = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).first?.icon {
            store(runningIcon, for: bundleIdentifier)
            return runningIcon
        }

        let appURL: URL? = await Task.detached(priority: .utility) {
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier)
        }.value

        let resolved: NSImage? = appURL.map { NSWorkspace.shared.icon(forFile: $0.path) }
        store(resolved, for: bundleIdentifier)
        return resolved
    }
}

private struct AudioTargetAppIconView: View {
    let bundleIdentifier: String
    let isRunning: Bool

    @State private var icon: NSImage?

    init(bundleIdentifier: String, isRunning: Bool) {
        self.bundleIdentifier = bundleIdentifier
        self.isRunning = isRunning
        self._icon = State(initialValue: AudioTargetAppIconCache.cachedImage(for: bundleIdentifier))
    }

    var body: some View {
        Group {
            if let icon {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 18, height: 18)
                    .opacity(isRunning ? 1.0 : 0.55)
            } else if !isRunning {
                Image(systemName: "app.dashed")
                    .font(.subheadline)
                    .foregroundStyle(.secondary.opacity(0.8))
            } else {
                Image(systemName: "app.fill")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .task(id: "\(bundleIdentifier)#\(isRunning)") {
            if let cached = AudioTargetAppIconCache.cachedEntry(for: bundleIdentifier),
               cached != nil || !isRunning {
                if icon !== cached {
                    icon = cached
                }
                return
            }
            let resolved = await AudioTargetAppIconCache.resolveIcon(
                for: bundleIdentifier,
                isRunning: isRunning
            )
            guard !Task.isCancelled else { return }
            icon = resolved
        }
    }
}
