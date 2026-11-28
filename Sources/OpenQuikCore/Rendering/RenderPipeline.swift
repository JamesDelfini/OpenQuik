import Foundation

public struct RenderContext: Sendable {
    public let ledCount: Int
    public let time: Double
    public let dt: Double
    public let settings: AppSettings

    public init(ledCount: Int, time: Double, dt: Double, settings: AppSettings) {
        self.ledCount = ledCount
        self.time = time
        self.dt = dt
        self.settings = settings
    }
}

public protocol ModeRenderer: Sendable {
    mutating func render(context: RenderContext) -> [LEDColor]
    mutating func reset()
}

public struct StaticColorRenderer: ModeRenderer {
    public init() {}

    public mutating func render(context: RenderContext) -> [LEDColor] {
        Array(repeating: context.settings.color, count: context.ledCount)
    }

    public mutating func reset() {}
}

public struct FinalizedFrame: Equatable, Sendable {
    public let wireRGB: [UInt8]
    public let previewColors: [LEDColor]

    public init(wireRGB: [UInt8], previewColors: [LEDColor]) {
        self.wireRGB = wireRGB
        self.previewColors = previewColors
    }
}

public enum RenderPipeline {
    public static func orientationTestColors(ledCount: Int) -> [LEDColor] {
        let n = max(1, min(253, ledCount))
        var colors = Array(repeating: LEDColor.black, count: n)
        for i in 0..<min(5, n) {
            colors[i] = .white
        }
        if n > 5 {
            colors[n - 1] = .red
        }
        return colors
    }

    public static func finalize(
        colors: [LEDColor],
        ledCount: Int,
        power: Bool,
        brightness: Int,
        reverse: Bool,
        colorOrder: ColorOrder,
        wireGamma: Double = 1.0
    ) -> FinalizedFrame {
        let n = max(1, min(253, ledCount))
        let k = power ? Double(max(0, min(100, brightness))) / 100.0 : 0.0
        let (i0, i1, i2) = colorOrder.channelIndices

        var wireRGB: [UInt8] = []
        wireRGB.reserveCapacity(n * 3)
        var preview: [LEDColor] = []
        preview.reserveCapacity(n)

        for i in 0..<n {
            let previewColor = i < colors.count ? colors[i] : .black
            preview.append(
                LEDColor(
                    clampingR: Double(previewColor.r) * k,
                    g: Double(previewColor.g) * k,
                    b: Double(previewColor.b) * k
                )
            )

            let srcIdx = reverse ? (n - 1 - i) : i
            let c = srcIdx < colors.count ? colors[srcIdx] : .black
            let rWire = MusicDimmingSettings.applyWireGamma(Double(c.r), gamma: wireGamma) * k
            let gWire = MusicDimmingSettings.applyWireGamma(Double(c.g), gamma: wireGamma) * k
            let bWire = MusicDimmingSettings.applyWireGamma(Double(c.b), gamma: wireGamma) * k
            let channels = [rWire, gWire, bWire]
            wireRGB.append(UInt8(max(0, min(255, Int(channels[i0].rounded())))))
            wireRGB.append(UInt8(max(0, min(255, Int(channels[i1].rounded())))))
            wireRGB.append(UInt8(max(0, min(255, Int(channels[i2].rounded())))))
        }

        return FinalizedFrame(wireRGB: wireRGB, previewColors: preview)
    }
}
