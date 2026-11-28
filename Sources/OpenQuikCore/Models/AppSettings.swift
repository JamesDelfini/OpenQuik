import Foundation

public struct LEDColor: Equatable, Hashable, Sendable {
    public var r: UInt8
    public var g: UInt8
    public var b: UInt8

    public init(r: UInt8, g: UInt8, b: UInt8) {
        self.r = r
        self.g = g
        self.b = b
    }

    public init(clampingR r: Double, g: Double, b: Double) {
        self.r = UInt8(max(0, min(255, Int(r.rounded()))))
        self.g = UInt8(max(0, min(255, Int(g.rounded()))))
        self.b = UInt8(max(0, min(255, Int(b.rounded()))))
    }

    public init?(hex: String) {
        let trimmed = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleaned = trimmed.hasPrefix("#") ? String(trimmed.dropFirst()) : trimmed
        guard cleaned.count == 6, let value = UInt32(cleaned, radix: 16) else {
            return nil
        }
        self.r = UInt8((value >> 16) & 0xFF)
        self.g = UInt8((value >> 8) & 0xFF)
        self.b = UInt8(value & 0xFF)
    }

    public var hexString: String {
        String(format: "#%02x%02x%02x", r, g, b)
    }

    public static let black = LEDColor(r: 0, g: 0, b: 0)
    public static let white = LEDColor(r: 255, g: 255, b: 255)
    public static let red = LEDColor(r: 255, g: 0, b: 0)
    public static let green = LEDColor(r: 0, g: 255, b: 0)
    public static let blue = LEDColor(r: 0, g: 0, b: 255)
}

extension LEDColor: Codable {
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let hex = try container.decode(String.self)
        guard let parsed = LEDColor(hex: hex) else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Invalid hex color string: \(hex)"
            )
        }
        self = parsed
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(hexString)
    }
}

public struct StaticColorSwatch: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let color: LEDColor

    public init(name: String, hex: String) {
        let parsed = LEDColor(hex: hex) ?? .white
        self.id = parsed.hexString
        self.name = name
        self.color = parsed
    }

    public static let presets: [StaticColorSwatch] = [
        StaticColorSwatch(name: "Red", hex: "#ff0000"),
        StaticColorSwatch(name: "Orange", hex: "#ff6a00"),
        StaticColorSwatch(name: "Yellow", hex: "#ffd000"),
        StaticColorSwatch(name: "Green", hex: "#00ff40"),
        StaticColorSwatch(name: "Cyan", hex: "#00ffd5"),
        StaticColorSwatch(name: "Sky Blue", hex: "#0080ff"),
        StaticColorSwatch(name: "Blue", hex: "#0000ff"),
        StaticColorSwatch(name: "Violet", hex: "#8000ff"),
        StaticColorSwatch(name: "Magenta", hex: "#ff00c8"),
        StaticColorSwatch(name: "White", hex: "#ffffff"),
        StaticColorSwatch(name: "Warm White", hex: "#ffb070")
    ]
}

public enum LightingMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case staticColor = "static"
    case gradient = "gradient"
    case effects = "effects"
    case music = "music"
    case screen = "screen"
    case hardware = "hardware"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .staticColor: return "Static color"
        case .gradient: return "Gradient"
        case .effects: return "Effects"
        case .music: return "Music"
        case .screen: return "Screen sync"
        case .hardware: return "Hardware"
        }
    }

    public var shortName: String {
        switch self {
        case .staticColor: return "Static"
        case .gradient: return "Gradient"
        case .effects: return "Effects"
        case .music: return "Music"
        case .screen: return "Screen"
        case .hardware: return "Hardware"
        }
    }

    public static let quickSwitchModes: [LightingMode] = [
        .staticColor, .gradient, .effects, .music, .screen
    ]
}

public enum EffectID: String, CaseIterable, Codable, Sendable, Identifiable {
    case rainbowWave
    case rainbowCycle
    case breathing
    case colorFade
    case wipe
    case comet
    case dualComet
    case chase
    case scanner
    case twinkle
    case sparkle
    case fire
    case police
    case aurora
    case ocean
    case candle
    case ripple

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .rainbowWave: return "Rainbow wave"
        case .rainbowCycle: return "Rainbow cycle"
        case .breathing: return "Breathing"
        case .colorFade: return "Color fade"
        case .wipe: return "Color wipe"
        case .comet: return "Comet"
        case .dualComet: return "Dual comet"
        case .chase: return "Theater chase"
        case .scanner: return "Scanner"
        case .twinkle: return "Stars"
        case .sparkle: return "Sparkle"
        case .fire: return "Fire"
        case .police: return "Police"
        case .aurora: return "Aurora"
        case .ocean: return "Ocean"
        case .candle: return "Candle"
        case .ripple: return "Ripples"
        }
    }
}

public enum MusicStyle: String, CaseIterable, Codable, Sendable, Identifiable {
    case spectrum
    case pulse
    case vu
    case beat
    case flow

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .spectrum: return "Spectrum"
        case .pulse: return "Bass pulse"
        case .vu: return "VU meter"
        case .beat: return "Beat flash"
        case .flow: return "Energy flow"
        }
    }
}

public enum MusicSource: String, CaseIterable, Codable, Sendable, Identifiable {
    case pc
    case device
    case pcdevice
    case mic

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .pc: return "Mac audio → effects in this app → USB (recommended)"
        case .device: return "Controller's own built-in microphone"
        case .pcdevice: return "Mac audio → controller's own music effects (experimental)"
        case .mic: return "Mac microphone → effects in this app → USB"
        }
    }

    public var isAppRendered: Bool {
        self == .pc || self == .mic
    }

    public var usesSystemAudio: Bool {
        self == .pc || self == .pcdevice
    }
}

public enum AudioTarget: Equatable, Hashable, Sendable {
    case allSystemAudio
    case application(bundleIdentifier: String, displayName: String)

    public var displayName: String {
        switch self {
        case .allSystemAudio:
            return "All Mac Audio"
        case let .application(_, displayName):
            return displayName
        }
    }

    public var bundleIdentifier: String? {
        switch self {
        case .allSystemAudio:
            return nil
        case let .application(bundleIdentifier, _):
            return bundleIdentifier
        }
    }

    public var isAllSystemAudio: Bool {
        if case .allSystemAudio = self { return true }
        return false
    }

    public func matches(bundleIdentifier: String) -> Bool {
        self.bundleIdentifier == bundleIdentifier
    }
}

extension AudioTarget: Codable {
    private enum CodingKeys: String, CodingKey {
        case kind
        case bundleIdentifier
        case displayName
    }

    private enum Kind: String, Codable {
        case allSystemAudio
        case application
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try c.decodeIfPresent(Kind.self, forKey: .kind) ?? .allSystemAudio
        switch kind {
        case .allSystemAudio:
            self = .allSystemAudio
        case .application:
            let rawBundleID = try c.decodeIfPresent(String.self, forKey: .bundleIdentifier) ?? ""
            let bundleID = rawBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !bundleID.isEmpty else {
                self = .allSystemAudio
                return
            }
            let rawName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? ""
            let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
            self = .application(
                bundleIdentifier: bundleID,
                displayName: name.isEmpty ? bundleID : name
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .allSystemAudio:
            try c.encode(Kind.allSystemAudio, forKey: .kind)
        case let .application(bundleIdentifier, displayName):
            try c.encode(Kind.application, forKey: .kind)
            try c.encode(bundleIdentifier, forKey: .bundleIdentifier)
            try c.encode(displayName, forKey: .displayName)
        }
    }
}

public struct FavoriteAudioTarget: Identifiable, Equatable, Hashable, Sendable {
    public var id: String { bundleIdentifier }
    public var bundleIdentifier: String
    public var displayName: String

    public init(bundleIdentifier: String, displayName: String) {
        let trimmedBundleID = bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.bundleIdentifier = trimmedBundleID
        self.displayName = trimmedName.isEmpty ? trimmedBundleID : trimmedName
    }

    public var asAudioTarget: AudioTarget {
        .application(bundleIdentifier: bundleIdentifier, displayName: displayName)
    }

    public static func deduplicated(_ targets: [FavoriteAudioTarget]) -> [FavoriteAudioTarget] {
        let selfBundleID = AppBranding.bundleIdentifier.lowercased()
        var indexByBundleID: [String: Int] = [:]
        var result: [FavoriteAudioTarget] = []
        result.reserveCapacity(targets.count)

        for target in targets {
            let trimmedBundleID = target.bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedBundleID.isEmpty,
                  trimmedBundleID.lowercased() != selfBundleID else {
                continue
            }
            let trimmedName = target.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedName = trimmedName.isEmpty ? trimmedBundleID : trimmedName

            if let existingIdx = indexByBundleID[trimmedBundleID] {
                if result[existingIdx].displayName == trimmedBundleID && resolvedName != trimmedBundleID {
                    result[existingIdx].displayName = resolvedName
                }
            } else {
                indexByBundleID[trimmedBundleID] = result.count
                result.append(
                    FavoriteAudioTarget(
                        bundleIdentifier: trimmedBundleID,
                        displayName: resolvedName
                    )
                )
            }
        }
        return result
    }
}

extension FavoriteAudioTarget: Codable {
    private enum CodingKeys: String, CodingKey {
        case bundleIdentifier
        case displayName
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawBundleID = try c.decodeIfPresent(String.self, forKey: .bundleIdentifier) ?? ""
        let rawName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? ""
        self.init(bundleIdentifier: rawBundleID, displayName: rawName)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(bundleIdentifier, forKey: .bundleIdentifier)
        try c.encode(displayName, forKey: .displayName)
    }
}

public enum ScreenSyncStyle: String, CaseIterable, Codable, Sendable, Identifiable {
    case edges
    case average

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .edges: return "Edges (ambilight)"
        case .average: return "Whole screen average"
        }
    }
}

public enum StartCorner: String, CaseIterable, Codable, Sendable, Identifiable {
    case bottomLeft = "bl"
    case topLeft = "tl"
    case topRight = "tr"
    case bottomRight = "br"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .bottomLeft: return "Bottom-left"
        case .topLeft: return "Top-left"
        case .topRight: return "Top-right"
        case .bottomRight: return "Bottom-right"
        }
    }
}

public enum WalkDirection: String, CaseIterable, Codable, Sendable, Identifiable {
    case clockwise = "cw"
    case counterClockwise = "ccw"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .clockwise: return "Clockwise"
        case .counterClockwise: return "Counter-clockwise"
        }
    }
}

public struct ScreenLayout: Codable, Equatable, Hashable, Sendable {
    public var left: Int
    public var top: Int
    public var right: Int
    public var bottom: Int
    public var start: StartCorner
    public var direction: WalkDirection

    public init(
        left: Int = 16,
        top: Int = 31,
        right: Int = 16,
        bottom: Int = 0,
        start: StartCorner = .bottomLeft,
        direction: WalkDirection = .clockwise
    ) {
        self.left = left
        self.top = top
        self.right = right
        self.bottom = bottom
        self.start = start
        self.direction = direction
    }

    public var totalLEDs: Int {
        left + top + right + bottom
    }
}

public enum ColorOrder: String, CaseIterable, Codable, Sendable, Identifiable {
    case rgb = "RGB"
    case grb = "GRB"
    case brg = "BRG"
    case rbg = "RBG"
    case gbr = "GBR"
    case bgr = "BGR"

    public var id: String { rawValue }

    /// Indices into `(r, g, b)` emitted in wire byte order `(byte0, byte1, byte2)`.
    public var channelIndices: (Int, Int, Int) {
        switch self {
        case .rgb: return (0, 1, 2)
        case .grb: return (1, 0, 2)
        case .brg: return (2, 0, 1)
        case .rbg: return (0, 2, 1)
        case .gbr: return (1, 2, 0)
        case .bgr: return (2, 1, 0)
        }
    }
}

public enum SendTransport: String, CaseIterable, Codable, Sendable, Identifiable {
    case sc = "SC"
    case rb = "RB"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .sc: return "SC (Fast streaming)"
        case .rb: return "RB (Legacy 0x86)"
        }
    }
}

public enum ConnectionType: String, CaseIterable, Codable, Sendable, Identifiable {
    case hid
    case serial

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .hid: return "USB-HID"
        case .serial: return "USB-Serial"
        }
    }

    public var opposite: ConnectionType {
        self == .hid ? .serial : .hid
    }
}

public struct AppSettings: Codable, Equatable, Sendable {
    public var mode: LightingMode
    public var color: LEDColor
    public var grad1: LEDColor
    public var grad2: LEDColor
    public var grad3: LEDColor
    public var grad3on: Bool
    public var gradAnim: Bool

    public var effect: EffectID
    public var eff1: LEDColor
    public var eff2: LEDColor

    public var music: MusicStyle
    public var musicSrc: MusicSource
    public var musicAudioTarget: AudioTarget
    public var favoriteAudioTargets: [FavoriteAudioTarget]
    public var devMusicIdx: Int
    public var sens: Int
    public var musicColor: LEDColor
    public var musicRainbow: Bool
    public var musicMirror: Bool
    public var musicDimming: MusicDimmingSettings
    public var showLiveMusicTelemetry: Bool

    public var syncStyle: ScreenSyncStyle
    public var smooth: Int
    public var satBoost: Int
    public var depth: Int
    public var blackCut: Int
    public var screenLayout: ScreenLayout

    public var brightness: Int
    public var speed: Int
    public var fps: Int
    public var ledCount: Int
    public var order: ColorOrder
    public var reverse: Bool
    public var transport: SendTransport
    public var connType: ConnectionType
    public var log: Bool
    public var power: Bool

    // macOS-native lifecycle & display preferences
    public var launchAtLogin: Bool
    public var autoOffOnSleep: Bool
    public var turnOffOnQuit: Bool
    public var selectedDisplayUUID: String?
    public var selectedDisplayName: String?
    public var hasLaunchedBefore: Bool
    public var hasConfirmedSystemAudioPermission: Bool
    public var hardwareMusicSyncActive: Bool

    public init(
        mode: LightingMode = .effects,
        color: LEDColor = LEDColor(hex: "#ff2a6d")!,
        grad1: LEDColor = LEDColor(hex: "#ff0080")!,
        grad2: LEDColor = LEDColor(hex: "#00c8ff")!,
        grad3: LEDColor = LEDColor(hex: "#ffd000")!,
        grad3on: Bool = false,
        gradAnim: Bool = true,
        effect: EffectID = .rainbowWave,
        eff1: LEDColor = LEDColor(hex: "#00aaff")!,
        eff2: LEDColor = LEDColor(hex: "#ff0066")!,
        music: MusicStyle = .spectrum,
        musicSrc: MusicSource = .pc,
        musicAudioTarget: AudioTarget = .allSystemAudio,
        favoriteAudioTargets: [FavoriteAudioTarget] = [],
        devMusicIdx: Int = 0,
        sens: Int = 100,
        musicColor: LEDColor = LEDColor(hex: "#ff2a6d")!,
        musicRainbow: Bool = true,
        musicMirror: Bool = true,
        musicDimming: MusicDimmingSettings = .default,
        showLiveMusicTelemetry: Bool = false,
        syncStyle: ScreenSyncStyle = .edges,
        smooth: Int = 40,
        satBoost: Int = 25,
        depth: Int = 12,
        blackCut: Int = 12,
        screenLayout: ScreenLayout = ScreenLayout(),
        brightness: Int = 100,
        speed: Int = 50,
        fps: Int = 30,
        ledCount: Int = 63,
        order: ColorOrder = .rgb,
        reverse: Bool = false,
        transport: SendTransport = .sc,
        connType: ConnectionType = .hid,
        log: Bool = false,
        power: Bool = true,
        launchAtLogin: Bool = false,
        autoOffOnSleep: Bool = true,
        turnOffOnQuit: Bool = true,
        selectedDisplayUUID: String? = nil,
        selectedDisplayName: String? = nil,
        hasLaunchedBefore: Bool = false,
        hasConfirmedSystemAudioPermission: Bool = false,
        hardwareMusicSyncActive: Bool = false
    ) {
        self.mode = mode
        self.color = color
        self.grad1 = grad1
        self.grad2 = grad2
        self.grad3 = grad3
        self.grad3on = grad3on
        self.gradAnim = gradAnim
        self.effect = effect
        self.eff1 = eff1
        self.eff2 = eff2
        self.music = music
        self.musicSrc = musicSrc
        self.musicAudioTarget = musicAudioTarget
        self.favoriteAudioTargets = FavoriteAudioTarget.deduplicated(favoriteAudioTargets)
        self.devMusicIdx = devMusicIdx
        self.sens = sens
        self.musicColor = musicColor
        self.musicRainbow = musicRainbow
        self.musicMirror = musicMirror
        self.musicDimming = musicDimming.clamped()
        self.showLiveMusicTelemetry = showLiveMusicTelemetry
        self.syncStyle = syncStyle
        self.smooth = smooth
        self.satBoost = satBoost
        self.depth = depth
        self.blackCut = blackCut
        self.screenLayout = screenLayout
        self.brightness = brightness
        self.speed = speed
        self.fps = fps
        self.ledCount = ledCount
        self.order = order
        self.reverse = reverse
        self.transport = transport
        self.connType = connType
        self.log = log
        self.power = power
        self.launchAtLogin = launchAtLogin
        self.autoOffOnSleep = autoOffOnSleep
        self.turnOffOnQuit = turnOffOnQuit
        self.selectedDisplayUUID = selectedDisplayUUID
        self.selectedDisplayName = selectedDisplayName
        self.hasLaunchedBefore = hasLaunchedBefore
        self.hasConfirmedSystemAudioPermission = hasConfirmedSystemAudioPermission
        self.hardwareMusicSyncActive = hardwareMusicSyncActive
    }

    public static let `default` = AppSettings()

    public var clampedLEDCount: Int {
        max(1, min(253, ledCount))
    }

    public var clampedFPS: Int {
        max(1, min(60, fps))
    }

    public var clampedBrightness: Int {
        max(0, min(100, brightness))
    }

    public var clampedSpeed: Int {
        max(1, min(100, speed))
    }

    public init(from decoder: Decoder) throws {
        let defaults = AppSettings.default
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.mode = try c.decodeIfPresent(LightingMode.self, forKey: .mode) ?? defaults.mode
        self.color = try c.decodeIfPresent(LEDColor.self, forKey: .color) ?? defaults.color
        self.grad1 = try c.decodeIfPresent(LEDColor.self, forKey: .grad1) ?? defaults.grad1
        self.grad2 = try c.decodeIfPresent(LEDColor.self, forKey: .grad2) ?? defaults.grad2
        self.grad3 = try c.decodeIfPresent(LEDColor.self, forKey: .grad3) ?? defaults.grad3
        self.grad3on = try c.decodeIfPresent(Bool.self, forKey: .grad3on) ?? defaults.grad3on
        self.gradAnim = try c.decodeIfPresent(Bool.self, forKey: .gradAnim) ?? defaults.gradAnim
        self.effect = try c.decodeIfPresent(EffectID.self, forKey: .effect) ?? defaults.effect
        self.eff1 = try c.decodeIfPresent(LEDColor.self, forKey: .eff1) ?? defaults.eff1
        self.eff2 = try c.decodeIfPresent(LEDColor.self, forKey: .eff2) ?? defaults.eff2
        self.music = try c.decodeIfPresent(MusicStyle.self, forKey: .music) ?? defaults.music
        self.musicSrc = try c.decodeIfPresent(MusicSource.self, forKey: .musicSrc) ?? defaults.musicSrc
        self.musicAudioTarget = try c.decodeIfPresent(AudioTarget.self, forKey: .musicAudioTarget) ?? defaults.musicAudioTarget
        self.favoriteAudioTargets = FavoriteAudioTarget.deduplicated(
            try c.decodeIfPresent([FavoriteAudioTarget].self, forKey: .favoriteAudioTargets) ?? defaults.favoriteAudioTargets
        )
        self.devMusicIdx = try c.decodeIfPresent(Int.self, forKey: .devMusicIdx) ?? defaults.devMusicIdx
        self.sens = try c.decodeIfPresent(Int.self, forKey: .sens) ?? defaults.sens
        self.musicColor = try c.decodeIfPresent(LEDColor.self, forKey: .musicColor) ?? defaults.musicColor
        self.musicRainbow = try c.decodeIfPresent(Bool.self, forKey: .musicRainbow) ?? defaults.musicRainbow
        self.musicMirror = try c.decodeIfPresent(Bool.self, forKey: .musicMirror) ?? defaults.musicMirror
        self.musicDimming = (try c.decodeIfPresent(MusicDimmingSettings.self, forKey: .musicDimming) ?? defaults.musicDimming).clamped()
        self.showLiveMusicTelemetry = try c.decodeIfPresent(Bool.self, forKey: .showLiveMusicTelemetry) ?? defaults.showLiveMusicTelemetry
        self.syncStyle = try c.decodeIfPresent(ScreenSyncStyle.self, forKey: .syncStyle) ?? defaults.syncStyle
        self.smooth = try c.decodeIfPresent(Int.self, forKey: .smooth) ?? defaults.smooth
        self.satBoost = try c.decodeIfPresent(Int.self, forKey: .satBoost) ?? defaults.satBoost
        self.depth = try c.decodeIfPresent(Int.self, forKey: .depth) ?? defaults.depth
        self.blackCut = try c.decodeIfPresent(Int.self, forKey: .blackCut) ?? defaults.blackCut
        self.screenLayout = try c.decodeIfPresent(ScreenLayout.self, forKey: .screenLayout) ?? defaults.screenLayout
        self.brightness = try c.decodeIfPresent(Int.self, forKey: .brightness) ?? defaults.brightness
        self.speed = try c.decodeIfPresent(Int.self, forKey: .speed) ?? defaults.speed
        self.fps = try c.decodeIfPresent(Int.self, forKey: .fps) ?? defaults.fps
        self.ledCount = try c.decodeIfPresent(Int.self, forKey: .ledCount) ?? defaults.ledCount
        self.order = try c.decodeIfPresent(ColorOrder.self, forKey: .order) ?? defaults.order
        self.reverse = try c.decodeIfPresent(Bool.self, forKey: .reverse) ?? defaults.reverse
        self.transport = try c.decodeIfPresent(SendTransport.self, forKey: .transport) ?? defaults.transport
        self.connType = try c.decodeIfPresent(ConnectionType.self, forKey: .connType) ?? defaults.connType
        self.log = try c.decodeIfPresent(Bool.self, forKey: .log) ?? defaults.log
        self.power = try c.decodeIfPresent(Bool.self, forKey: .power) ?? defaults.power
        self.launchAtLogin = try c.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? defaults.launchAtLogin
        self.autoOffOnSleep = try c.decodeIfPresent(Bool.self, forKey: .autoOffOnSleep) ?? defaults.autoOffOnSleep
        self.turnOffOnQuit = try c.decodeIfPresent(Bool.self, forKey: .turnOffOnQuit) ?? defaults.turnOffOnQuit
        self.selectedDisplayUUID = try c.decodeIfPresent(String.self, forKey: .selectedDisplayUUID) ?? defaults.selectedDisplayUUID
        self.selectedDisplayName = try c.decodeIfPresent(String.self, forKey: .selectedDisplayName) ?? defaults.selectedDisplayName
        self.hasLaunchedBefore = try c.decodeIfPresent(Bool.self, forKey: .hasLaunchedBefore) ?? defaults.hasLaunchedBefore
        self.hasConfirmedSystemAudioPermission = try c.decodeIfPresent(Bool.self, forKey: .hasConfirmedSystemAudioPermission) ?? defaults.hasConfirmedSystemAudioPermission
        self.hardwareMusicSyncActive = try c.decodeIfPresent(Bool.self, forKey: .hardwareMusicSyncActive) ?? defaults.hardwareMusicSyncActive
    }
}
