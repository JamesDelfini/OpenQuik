import Foundation

public struct GradientRenderer: ModeRenderer {
    public init() {}

    public mutating func render(context: RenderContext) -> [LEDColor] {
        let n = max(1, context.ledCount)
        let settings = context.settings
        let stops: [RGBFloat] = settings.grad3on
            ? [RGBFloat(settings.grad1), RGBFloat(settings.grad2), RGBFloat(settings.grad3)]
            : [RGBFloat(settings.grad1), RGBFloat(settings.grad2)]

        let sp = ColorMath.speedMultiplier(for: settings.clampedSpeed)
        let shift = settings.gradAnim ? context.time * 0.08 * sp : 0.0
        let span = Double(stops.count - 1)
        let maxStopIndex = stops.count - 2

        var output: [LEDColor] = []
        output.reserveCapacity(n)

        for i in 0..<n {
            let wrapped = ColorMath.posMod(Double(i) / Double(n) + shift, 1.0)
            let mirrored = wrapped < 0.5 ? (wrapped * 2.0) : (2.0 - wrapped * 2.0)
            let pos = mirrored * span
            let idx = max(0, min(maxStopIndex, Int(floor(pos))))
            let frac = pos - Double(idx)
            output.append(ColorMath.mix(stops[idx], stops[idx + 1], frac).ledColor)
        }

        return output
    }

    public mutating func reset() {}
}
