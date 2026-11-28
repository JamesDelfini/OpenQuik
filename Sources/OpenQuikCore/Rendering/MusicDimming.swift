import Foundation

/// Presets for Music Sync dynamic range, quiet-passage dimming, and physical LED gamma.
public enum MusicDimmingPreset: String, CaseIterable, Codable, Identifiable, Equatable, Sendable {
    case classic
    case balanced
    case deepContrast
    case ambientGlow
    case fixedReference
    case custom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .classic: return "Classic"
        case .balanced: return "Balanced"
        case .deepContrast: return "Deep Contrast"
        case .ambientGlow: return "Ambient Glow"
        case .fixedReference: return "Fixed Ref"
        case .custom: return "Custom"
        }
    }

    public static let selectablePresets: [MusicDimmingPreset] = [
        .classic, .balanced, .deepContrast, .ambientGlow, .fixedReference
    ]

    public var shortDescription: String {
        switch self {
        case .classic:
            return "Original OpenDX linear response (0.12 auto-gain floor, 4–5% pulse/beat floor, linear PWM)."
        case .balanced:
            return "Quiet passages dim cleanly, silence drops to black, and loud choruses keep full punch."
        case .deepContrast:
            return "Aggressive noise gate, steeper response curve, and 2.5 LED gamma for dramatic dark/light contrast."
        case .ambientGlow:
            return "Smooth dimming with slower falloff and a subtle low glow on Bass pulse & Beat flash."
        case .fixedReference:
            return "Disables auto-gain boosting (peak floor = 1.0) so LED brightness tracks true audio volume directly."
        case .custom:
            return "Custom hand-tuned DSP & LED dimming recipe."
        }
    }
}

/// Persisted DSP and physical-strip dimming parameters for app-rendered Music Sync styles.
public struct MusicDimmingSettings: Codable, Equatable, Sendable {
    public var preset: MusicDimmingPreset

    /// Macro dimming position (`0...100`): 0 = Classic, 50 = Balanced, 100 = Deep Contrast.
    public var dimmingPercent: Int

    /// Minimum floor for the auto-gain peak tracker (`0.12...1.00`, where `1.00` disables auto-gain boost).
    public var autoGainFloor: Double

    /// Exponential decay rate per second for the auto-gain peak (`0.02...0.50`).
    public var peakDecayRate: Double

    /// Post-normalization noise gate (`0.0...0.55`). Signals below this drop to 0.
    public var noiseGate: Double

    /// Power-law response curve exponent (`1.0...4.0`).
    public var curveExponent: Double

    /// Preserves classic per-style exponents (spectrum 1.5, pulse 1.6, flow 1.4, vu/beat 1.0) when true.
    public var useClassicPerStyleCurves: Bool

    /// Minimum brightness floor (`0.0...0.20`) applied to Bass pulse & Beat flash.
    public var idleFloor: Double

    /// Preserves classic per-style idle floors (pulse 0.04, beat 0.05) when true.
    public var useClassicPerStyleFloors: Bool

    /// Multiplier on style falloff / decay rates (`0.5...2.5`).
    public var releaseMultiplier: Double

    /// Perceptual gamma applied to physical wire RGB (`1.0...3.0`, where `1.0` is linear PWM).
    public var ledGamma: Double

    public init(
        preset: MusicDimmingPreset,
        dimmingPercent: Int,
        autoGainFloor: Double,
        peakDecayRate: Double,
        noiseGate: Double,
        curveExponent: Double,
        useClassicPerStyleCurves: Bool,
        idleFloor: Double,
        useClassicPerStyleFloors: Bool,
        releaseMultiplier: Double,
        ledGamma: Double
    ) {
        self.preset = preset
        self.dimmingPercent = max(0, min(100, dimmingPercent))
        self.autoGainFloor = max(0.12, min(1.00, autoGainFloor))
        self.peakDecayRate = max(0.02, min(0.50, peakDecayRate))
        self.noiseGate = max(0.0, min(0.55, noiseGate))
        self.curveExponent = max(1.0, min(4.0, curveExponent))
        self.useClassicPerStyleCurves = useClassicPerStyleCurves
        self.idleFloor = max(0.0, min(0.20, idleFloor))
        self.useClassicPerStyleFloors = useClassicPerStyleFloors
        self.releaseMultiplier = max(0.5, min(2.5, releaseMultiplier))
        self.ledGamma = max(1.0, min(3.0, ledGamma))
    }

    public static let classic = MusicDimmingSettings(
        preset: .classic,
        dimmingPercent: 0,
        autoGainFloor: 0.12,
        peakDecayRate: 0.25,
        noiseGate: 0.0,
        curveExponent: 1.5,
        useClassicPerStyleCurves: true,
        idleFloor: 0.05,
        useClassicPerStyleFloors: true,
        releaseMultiplier: 1.0,
        ledGamma: 1.0
    )

    public static let balanced = MusicDimmingSettings(
        preset: .balanced,
        dimmingPercent: 50,
        autoGainFloor: 0.45,
        peakDecayRate: 0.12,
        noiseGate: 0.12,
        curveExponent: 2.1,
        useClassicPerStyleCurves: false,
        idleFloor: 0.0,
        useClassicPerStyleFloors: false,
        releaseMultiplier: 1.3,
        ledGamma: 2.0
    )

    public static let deepContrast = MusicDimmingSettings(
        preset: .deepContrast,
        dimmingPercent: 100,
        autoGainFloor: 0.72,
        peakDecayRate: 0.06,
        noiseGate: 0.24,
        curveExponent: 2.8,
        useClassicPerStyleCurves: false,
        idleFloor: 0.0,
        useClassicPerStyleFloors: false,
        releaseMultiplier: 1.8,
        ledGamma: 2.5
    )

    public static let ambientGlow = MusicDimmingSettings(
        preset: .ambientGlow,
        dimmingPercent: 45,
        autoGainFloor: 0.45,
        peakDecayRate: 0.12,
        noiseGate: 0.10,
        curveExponent: 2.0,
        useClassicPerStyleCurves: false,
        idleFloor: 0.14,
        useClassicPerStyleFloors: false,
        releaseMultiplier: 0.85,
        ledGamma: 2.2
    )

    public static let fixedReference = MusicDimmingSettings(
        preset: .fixedReference,
        dimmingPercent: 60,
        autoGainFloor: 1.0,
        peakDecayRate: 0.05,
        noiseGate: 0.10,
        curveExponent: 2.0,
        useClassicPerStyleCurves: false,
        idleFloor: 0.0,
        useClassicPerStyleFloors: false,
        releaseMultiplier: 1.2,
        ledGamma: 2.2
    )

    public static let `default` = MusicDimmingSettings.balanced

    public static func forPreset(_ preset: MusicDimmingPreset) -> MusicDimmingSettings {
        switch preset {
        case .classic: return .classic
        case .balanced: return .balanced
        case .deepContrast: return .deepContrast
        case .ambientGlow: return .ambientGlow
        case .fixedReference: return .fixedReference
        case .custom: return .balanced
        }
    }

    /// Interpolates smoothly from `classic` (0%) → `balanced` (50%) → `deepContrast` (100%).
    public static func fromDimmingPercent(_ percent: Int) -> MusicDimmingSettings {
        let p = max(0, min(100, percent))
        if p == 0 { return .classic }
        if p == 50 { return .balanced }
        if p == 100 { return .deepContrast }

        let (a, b, t): (MusicDimmingSettings, MusicDimmingSettings, Double)
        if p < 50 {
            a = .classic
            b = .balanced
            t = Double(p) / 50.0
        } else {
            a = .balanced
            b = .deepContrast
            t = Double(p - 50) / 50.0
        }

        func lerp(_ x: Double, _ y: Double) -> Double { x + (y - x) * t }

        let floorFade = p < 25 ? 0.05 * (1.0 - Double(p) / 25.0) : 0.0

        return MusicDimmingSettings(
            preset: .custom,
            dimmingPercent: p,
            autoGainFloor: lerp(a.autoGainFloor, b.autoGainFloor),
            peakDecayRate: lerp(a.peakDecayRate, b.peakDecayRate),
            noiseGate: lerp(a.noiseGate, b.noiseGate),
            curveExponent: lerp(a.curveExponent, b.curveExponent),
            useClassicPerStyleCurves: false,
            idleFloor: floorFade,
            useClassicPerStyleFloors: false,
            releaseMultiplier: lerp(a.releaseMultiplier, b.releaseMultiplier),
            ledGamma: lerp(a.ledGamma, b.ledGamma)
        )
    }

    public func clamped() -> MusicDimmingSettings {
        MusicDimmingSettings(
            preset: preset,
            dimmingPercent: dimmingPercent,
            autoGainFloor: autoGainFloor,
            peakDecayRate: peakDecayRate,
            noiseGate: noiseGate,
            curveExponent: curveExponent,
            useClassicPerStyleCurves: useClassicPerStyleCurves,
            idleFloor: idleFloor,
            useClassicPerStyleFloors: useClassicPerStyleFloors,
            releaseMultiplier: releaseMultiplier,
            ledGamma: ledGamma
        )
    }

    @inline(__always)
    public func applyNoiseGate(_ value: Double) -> Double {
        let clamped = min(1.0, max(0.0, value))
        guard noiseGate > 0.0001 else { return clamped }
        if clamped <= noiseGate { return 0.0 }
        let span = max(0.05, 1.0 - noiseGate)
        return min(1.0, (clamped - noiseGate) / span)
    }

    @inline(__always)
    public static func applyWireGamma(_ channelValue: Double, gamma: Double) -> Double {
        guard gamma > 1.001 else { return channelValue }
        let normalized = min(1.0, max(0.0, channelValue / 255.0))
        return pow(normalized, gamma) * 255.0
    }

    public init(from decoder: Decoder) throws {
        let defaults = MusicDimmingSettings.default
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            preset: try c.decodeIfPresent(MusicDimmingPreset.self, forKey: .preset) ?? defaults.preset,
            dimmingPercent: try c.decodeIfPresent(Int.self, forKey: .dimmingPercent) ?? defaults.dimmingPercent,
            autoGainFloor: try c.decodeIfPresent(Double.self, forKey: .autoGainFloor) ?? defaults.autoGainFloor,
            peakDecayRate: try c.decodeIfPresent(Double.self, forKey: .peakDecayRate) ?? defaults.peakDecayRate,
            noiseGate: try c.decodeIfPresent(Double.self, forKey: .noiseGate) ?? defaults.noiseGate,
            curveExponent: try c.decodeIfPresent(Double.self, forKey: .curveExponent) ?? defaults.curveExponent,
            useClassicPerStyleCurves: try c.decodeIfPresent(Bool.self, forKey: .useClassicPerStyleCurves) ?? defaults.useClassicPerStyleCurves,
            idleFloor: try c.decodeIfPresent(Double.self, forKey: .idleFloor) ?? defaults.idleFloor,
            useClassicPerStyleFloors: try c.decodeIfPresent(Bool.self, forKey: .useClassicPerStyleFloors) ?? defaults.useClassicPerStyleFloors,
            releaseMultiplier: try c.decodeIfPresent(Double.self, forKey: .releaseMultiplier) ?? defaults.releaseMultiplier,
            ledGamma: try c.decodeIfPresent(Double.self, forKey: .ledGamma) ?? defaults.ledGamma
        )
    }
}

/// Real-time signal and physical-strip output metrics for Music Sync dimming telemetry.
public struct MusicDimmingTelemetry: Equatable, Sendable {
    public var rawFrameMax: Double
    public var autoGainPeak: Double
    public var effectiveBoost: Double
    public var gatedBass: Double
    public var gatedLevel: Double
    public var wireMaxChannel: UInt8
    public var wireMeanChannel: Double
    public var darkLEDCount: Int
    public var totalLEDCount: Int

    public init(
        rawFrameMax: Double = 0,
        autoGainPeak: Double = 0.2,
        effectiveBoost: Double = 1.0,
        gatedBass: Double = 0,
        gatedLevel: Double = 0,
        wireMaxChannel: UInt8 = 0,
        wireMeanChannel: Double = 0,
        darkLEDCount: Int = 0,
        totalLEDCount: Int = 0
    ) {
        self.rawFrameMax = rawFrameMax
        self.autoGainPeak = autoGainPeak
        self.effectiveBoost = effectiveBoost
        self.gatedBass = gatedBass
        self.gatedLevel = gatedLevel
        self.wireMaxChannel = wireMaxChannel
        self.wireMeanChannel = wireMeanChannel
        self.darkLEDCount = darkLEDCount
        self.totalLEDCount = totalLEDCount
    }

    public static let empty = MusicDimmingTelemetry()
}
