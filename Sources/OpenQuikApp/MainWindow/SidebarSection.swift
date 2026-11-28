import Foundation
import OpenQuikCore

enum SidebarSection: String, CaseIterable, Identifiable {
    case staticColor
    case gradient
    case effects
    case music
    case screenSync
    case hardware
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .staticColor: return "Static color"
        case .gradient: return "Gradient"
        case .effects: return "Effects"
        case .music: return "Music"
        case .screenSync: return "Screen sync"
        case .hardware: return "Hardware modes"
        case .settings: return "Settings"
        }
    }

    var systemImage: String {
        switch self {
        case .staticColor: return "paintpalette.fill"
        case .gradient: return "rectangle.fill.on.rectangle.angled.fill"
        case .effects: return "sparkles"
        case .music: return "music.note"
        case .screenSync: return "display"
        case .hardware: return "cpu"
        case .settings: return "gearshape"
        }
    }

    var associatedMode: LightingMode? {
        switch self {
        case .staticColor: return .staticColor
        case .gradient: return .gradient
        case .effects: return .effects
        case .music: return .music
        case .screenSync: return .screen
        case .hardware: return .hardware
        case .settings: return nil
        }
    }

    static func from(mode: LightingMode) -> SidebarSection {
        switch mode {
        case .staticColor: return .staticColor
        case .gradient: return .gradient
        case .effects: return .effects
        case .music: return .music
        case .screen: return .screenSync
        case .hardware: return .hardware
        }
    }
}
