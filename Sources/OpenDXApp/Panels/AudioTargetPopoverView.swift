import AppKit
import OpenDXCore
import SwiftUI

struct AudioTargetPopoverView: View {
    let session: OpenDXSession
    let onSelect: (AudioTarget) -> Void

    @State private var hoveredRowID: String?

    private var offlineSelectedTarget: (bundleIdentifier: String, displayName: String)? {
        guard case let .application(bundleID, displayName) = session.settings.musicAudioTarget,
              !session.isSelectedAudioTargetRunning else {
            return nil
        }
        return (bundleID, displayName)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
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
            .padding(.vertical, 10)

            Divider().overlay(Color.white.opacity(0.08))

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    allMacAudioRow

                    if let offline = offlineSelectedTarget {
                        sectionHeader("Selected")
                        offlineSelectedRow(
                            bundleIdentifier: offline.bundleIdentifier,
                            displayName: offline.displayName
                        )
                    }

                    if !session.playingAudioTargets.isEmpty {
                        sectionHeader("Playing Now")
                        VStack(spacing: 4) {
                            ForEach(session.playingAudioTargets) { app in
                                applicationRow(app)
                            }
                        }
                    }

                    if !session.otherRunningAudioTargets.isEmpty {
                        sectionHeader("Other Running Apps")
                        VStack(spacing: 4) {
                            ForEach(session.otherRunningAudioTargets) { app in
                                applicationRow(app)
                            }
                        }
                    }

                    if session.availableAudioTargets.isEmpty {
                        Text("No other running desktop apps detected.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                    }
                }
                .padding(10)
            }
            .frame(maxHeight: 340)
        }
        .frame(width: 320)
        .background(Color(red: 0.10, green: 0.11, blue: 0.14))
        .preferredColorScheme(.dark)
    }

    // MARK: - Rows

    private var allMacAudioRow: some View {
        let rowID = "__all_system_audio__"
        let isSelected = session.settings.musicAudioTarget.isAllSystemAudio
        return Button {
            onSelect(.allSystemAudio)
        } label: {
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
            .background(rowBackground(id: rowID, isSelected: isSelected), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering in
            hoveredRowID = isHovering ? rowID : (hoveredRowID == rowID ? nil : hoveredRowID)
        }
    }

    private func offlineSelectedRow(bundleIdentifier: String, displayName: String) -> some View {
        let rowID = "offline:\(bundleIdentifier)"
        return Button {
            onSelect(.application(bundleIdentifier: bundleIdentifier, displayName: displayName))
        } label: {
            HStack(spacing: 10) {
                Circle()
                    .fill(.orange)
                    .frame(width: 8, height: 8)
                    .frame(width: 20, height: 20)

                VStack(alignment: .leading, spacing: 1) {
                    Text("\(displayName) (Not running)")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.9))
                        .lineLimit(1)
                    Text(bundleIdentifier)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                Image(systemName: "checkmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color.accentColor)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(rowBackground(id: rowID, isSelected: true), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering in
            hoveredRowID = isHovering ? rowID : (hoveredRowID == rowID ? nil : hoveredRowID)
        }
    }

    private func applicationRow(_ app: AudioTargetApplication) -> some View {
        let rowID = app.bundleIdentifier
        let isSelected = session.settings.musicAudioTarget.matches(bundleIdentifier: app.bundleIdentifier)

        return Button {
            onSelect(app.asAudioTarget)
        } label: {
            HStack(spacing: 10) {
                appIcon(for: app.bundleIdentifier)
                    .frame(width: 20, height: 20)

                Text(app.displayName)
                    .font(.subheadline.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(.white.opacity(0.95))
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 6)

                if app.isPlayingAudio {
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

                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color.accentColor)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(rowBackground(id: rowID, isSelected: isSelected), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering in
            hoveredRowID = isHovering ? rowID : (hoveredRowID == rowID ? nil : hoveredRowID)
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.top, 2)
    }

    private func rowBackground(id: String, isSelected: Bool) -> Color {
        if isSelected {
            return Color.accentColor.opacity(0.22)
        }
        if hoveredRowID == id {
            return Color.white.opacity(0.08)
        }
        return Color.clear
    }

    @ViewBuilder
    private func appIcon(for bundleIdentifier: String) -> some View {
        if let icon = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).first?.icon {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: 18, height: 18)
        } else {
            Image(systemName: "app.fill")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }
}
