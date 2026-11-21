import Foundation

private struct SplitMix64: Sendable {
    private var state: UInt64

    init(seed: UInt64) {
        self.state = seed
    }

    mutating func nextUInt64() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }

    /// Uniform random `Double` in `[0.0, 1.0)`, matching `Math.random()`.
    mutating func nextUnitDouble() -> Double {
        Double(nextUInt64() >> 11) * (1.0 / Double(UInt64(1) << 53))
    }
}

public struct SoftwareEffectsRenderer: ModeRenderer {
    private struct RippleDrop: Sendable {
        let x: Double
        let t0: Double
        let hue: Double
    }

    private var rng: SplitMix64
    private var lastEffect: EffectID?
    private var lastLEDCount: Int = 0

    // Stateful effect buffers
    private var twinkleLevels: [Double] = []
    private var twinkleHues: [Double] = []
    private var sparkleLevels: [Double] = []
    private var fireHeat: [Double] = []
    private var fireAccumulator: Double = 0
    private var candleValue: Double = 0.8
    private var candleTarget: Double = 0.8
    private var rippleDrops: [RippleDrop] = []

    public init(seed: UInt64? = nil) {
        let initialSeed = seed ?? UInt64.random(in: 0...UInt64.max)
        self.rng = SplitMix64(seed: initialSeed)
    }

    public mutating func reset() {
        lastEffect = nil
        lastLEDCount = 0
        twinkleLevels.removeAll(keepingCapacity: false)
        twinkleHues.removeAll(keepingCapacity: false)
        sparkleLevels.removeAll(keepingCapacity: false)
        fireHeat.removeAll(keepingCapacity: false)
        fireAccumulator = 0
        candleValue = 0.8
        candleTarget = 0.8
        rippleDrops.removeAll(keepingCapacity: false)
    }

    public mutating func render(context: RenderContext) -> [LEDColor] {
        let n = max(1, context.ledCount)
        let effect = context.settings.effect

        if effect != lastEffect || n != lastLEDCount {
            reset()
            lastEffect = effect
            lastLEDCount = n
            allocateStateIfNeeded(for: effect, ledCount: n)
        }

        let t = context.time
        let dt = max(0.0, context.dt)
        let sp = ColorMath.speedMultiplier(for: context.settings.clampedSpeed)
        let c1 = RGBFloat(context.settings.eff1)
        let c2 = RGBFloat(context.settings.eff2)

        switch effect {
        case .rainbowWave:
            return renderRainbowWave(n: n, t: t, sp: sp)
        case .rainbowCycle:
            return renderRainbowCycle(n: n, t: t, sp: sp)
        case .breathing:
            return renderBreathing(n: n, t: t, sp: sp, c1: c1)
        case .colorFade:
            return renderColorFade(n: n, t: t, sp: sp, c1: c1, c2: c2)
        case .wipe:
            return renderColorWipe(n: n, t: t, sp: sp, c1: c1, c2: c2)
        case .comet:
            return renderComet(n: n, t: t, sp: sp, c1: c1, c2: c2)
        case .dualComet:
            return renderDualComet(n: n, t: t, sp: sp, c1: c1, c2: c2)
        case .chase:
            return renderTheaterChase(n: n, t: t, sp: sp, c1: c1, c2: c2)
        case .scanner:
            return renderScanner(n: n, t: t, sp: sp, c1: c1)
        case .twinkle:
            return renderTwinkle(n: n, dt: dt, sp: sp, c1: c1)
        case .sparkle:
            return renderSparkle(n: n, dt: dt, sp: sp, c1: c1)
        case .fire:
            return renderFire(n: n, dt: dt, sp: sp)
        case .police:
            return renderPolice(n: n, t: t, sp: sp)
        case .aurora:
            return renderAurora(n: n, t: t, sp: sp, c1: c1, c2: c2)
        case .ocean:
            return renderOcean(n: n, t: t, sp: sp)
        case .candle:
            return renderCandle(n: n, dt: dt)
        case .ripple:
            return renderRipple(n: n, t: t, dt: dt, sp: sp, c2: c2)
        }
    }

    private mutating func allocateStateIfNeeded(for effect: EffectID, ledCount n: Int) {
        switch effect {
        case .twinkle:
            twinkleLevels = Array(repeating: 0.0, count: n)
            twinkleHues = Array(repeating: 0.0, count: n)
        case .sparkle:
            sparkleLevels = Array(repeating: 0.0, count: n)
        case .fire:
            let halfCount = Int(ceil(Double(n) / 2.0)) + 1
            fireHeat = Array(repeating: 0.0, count: halfCount)
            fireAccumulator = 0.0
        case .candle:
            candleValue = 0.8
            candleTarget = 0.8
        case .ripple:
            rippleDrops = []
        default:
            break
        }
    }

    // MARK: - Deterministic Effects

    private func renderRainbowWave(n: Int, t: Double, sp: Double) -> [LEDColor] {
        let invN = 1.0 / Double(n)
        let phase = t * 0.2 * sp
        var out: [LEDColor] = []
        out.reserveCapacity(n)
        for i in 0..<n {
            out.append(ColorMath.hsv(Double(i) * invN - phase).ledColor)
        }
        return out
    }

    private func renderRainbowCycle(n: Int, t: Double, sp: Double) -> [LEDColor] {
        let color = ColorMath.hsv(t * 0.08 * sp).ledColor
        return Array(repeating: color, count: n)
    }

    private func renderBreathing(n: Int, t: Double, sp: Double, c1: RGBFloat) -> [LEDColor] {
        let k = (1.0 - cos(t * sp * 1.6)) * 0.5
        let factor = 0.03 + 0.97 * k * k
        return Array(repeating: ColorMath.scale(c1, factor).ledColor, count: n)
    }

    private func renderColorFade(n: Int, t: Double, sp: Double, c1: RGBFloat, c2: RGBFloat) -> [LEDColor] {
        let palette: [RGBFloat] = [
            c1,
            c2,
            ColorMath.hsv(0.0),
            ColorMath.hsv(1.0 / 3.0),
            ColorMath.hsv(2.0 / 3.0)
        ]
        let x = t * 0.25 * sp
        let floored = floor(x)
        let rawIdx = Int(floored) % palette.count
        let idx = rawIdx < 0 ? rawIdx + palette.count : rawIdx
        let f = x - floored
        let smooth = f * f * (3.0 - 2.0 * f)
        let blended = ColorMath.mix(palette[idx], palette[(idx + 1) % palette.count], smooth).ledColor
        return Array(repeating: blended, count: n)
    }

    private func renderColorWipe(n: Int, t: Double, sp: Double, c1: RGBFloat, c2: RGBFloat) -> [LEDColor] {
        let p = ColorMath.posMod(t * 25.0 * sp, Double(2 * n))
        let dn = Double(n)
        let c1Color = c1.ledColor
        let c2Color = c2.ledColor
        var out: [LEDColor] = []
        out.reserveCapacity(n)
        if p < dn {
            for i in 0..<n {
                out.append(Double(i) < p ? c1Color : c2Color)
            }
        } else {
            let q = p - dn
            for i in 0..<n {
                out.append(Double(i) < q ? c2Color : c1Color)
            }
        }
        return out
    }

    private func renderComet(n: Int, t: Double, sp: Double, c1: RGBFloat, c2: RGBFloat) -> [LEDColor] {
        let dn = Double(n)
        let head = ColorMath.posMod(t * 22.0 * sp, dn)
        let tail = max(4.0, dn / 5.0)
        let background = ColorMath.scale(c2, 0.04)
        var out: [LEDColor] = []
        out.reserveCapacity(n)
        for i in 0..<n {
            let d = ColorMath.posMod(head - Double(i), dn)
            let k = d < tail ? pow(1.0 - d / tail, 2.0) : 0.0
            out.append(ColorMath.mix(background, c1, k).ledColor)
        }
        return out
    }

    private func renderDualComet(n: Int, t: Double, sp: Double, c1: RGBFloat, c2: RGBFloat) -> [LEDColor] {
        let dn = Double(n)
        let h1 = ColorMath.posMod(t * 18.0 * sp, dn)
        let h2 = ColorMath.posMod(dn - h1, dn)
        let tail = max(4.0, dn / 6.0)
        var out: [LEDColor] = []
        out.reserveCapacity(n)
        for i in 0..<n {
            let fi = Double(i)
            let d1 = ColorMath.posMod(h1 - fi, dn)
            let d2 = ColorMath.posMod(fi - h2, dn)
            let k1 = d1 < tail ? pow(1.0 - d1 / tail, 2.0) : 0.0
            let k2 = d2 < tail ? pow(1.0 - d2 / tail, 2.0) : 0.0
            let combined = RGBFloat(
                r: min(255.0, c1.r * k1 + c2.r * k2),
                g: min(255.0, c1.g * k1 + c2.g * k2),
                b: min(255.0, c1.b * k1 + c2.b * k2)
            )
            out.append(combined.ledColor)
        }
        return out
    }

    private func renderTheaterChase(n: Int, t: Double, sp: Double, c1: RGBFloat, c2: RGBFloat) -> [LEDColor] {
        let offset = Int(floor(t * 8.0 * sp))
        let onColor = c1.ledColor
        let offColor = ColorMath.scale(c2, 0.08).ledColor
        var out: [LEDColor] = []
        out.reserveCapacity(n)
        for i in 0..<n {
            let mod = ((i + offset) % 3 + 3) % 3
            out.append(mod == 0 ? onColor : offColor)
        }
        return out
    }

    private func renderScanner(n: Int, t: Double, sp: Double, c1: RGBFloat) -> [LEDColor] {
        let position = (sin(t * sp * 1.5) * 0.5 + 0.5) * Double(max(0, n - 1))
        var out: [LEDColor] = []
        out.reserveCapacity(n)
        for i in 0..<n {
            let intensity = pow(max(0.0, 1.0 - abs(Double(i) - position) / 3.5), 1.5)
            out.append(ColorMath.scale(c1, intensity).ledColor)
        }
        return out
    }

    private func renderPolice(n: Int, t: Double, sp: Double) -> [LEDColor] {
        let phase = ColorMath.posMod(t * sp * 1.2, 1.0)
        let firstHalf = phase < 0.5
        let strobeOn = Int(floor(ColorMath.posMod(phase, 0.5) * 12.0)) % 2 == 0
        let midpoint = Double(n) / 2.0
        let policeRed = LEDColor(r: 255, g: 0, b: 0)
        let policeBlue = LEDColor(r: 0, g: 40, b: 255)
        var out: [LEDColor] = []
        out.reserveCapacity(n)
        for i in 0..<n {
            if Double(i) < midpoint {
                out.append((firstHalf && strobeOn) ? policeRed : .black)
            } else {
                out.append((!firstHalf && strobeOn) ? policeBlue : .black)
            }
        }
        return out
    }

    private func renderAurora(n: Int, t: Double, sp: Double, c1: RGBFloat, c2: RGBFloat) -> [LEDColor] {
        var out: [LEDColor] = []
        out.reserveCapacity(n)
        for i in 0..<n {
            let fi = Double(i)
            let a = sin(fi * 0.13 + t * 0.5 * sp) + sin(fi * 0.051 - t * 0.33 * sp)
            let b = sin(fi * 0.09 - t * 0.27 * sp) * 0.5 + 0.5
            let blended = ColorMath.mix(c1, c2, (a + 2.0) * 0.25)
            out.append(ColorMath.scale(blended, 0.25 + 0.75 * b).ledColor)
        }
        return out
    }

    private func renderOcean(n: Int, t: Double, sp: Double) -> [LEDColor] {
        let deep = RGBFloat(r: 0, g: 20, b: 90)
        let crest = RGBFloat(r: 0, g: 200, b: 220)
        var out: [LEDColor] = []
        out.reserveCapacity(n)
        for i in 0..<n {
            let fi = Double(i)
            let w = sin(fi * 0.2 - t * 1.1 * sp) * 0.5 + 0.5
            let w2 = sin(fi * 0.07 + t * 0.6 * sp) * 0.5 + 0.5
            out.append(ColorMath.mix(deep, crest, w * w2).ledColor)
        }
        return out
    }

    // MARK: - Stateful Effects

    private mutating func renderTwinkle(n: Int, dt: Double, sp: Double, c1: RGBFloat) -> [LEDColor] {
        let decay = exp(-dt * 2.2 * sp)
        let spawnChance = dt * 0.9 * sp
        let background = ColorMath.scale(c1, 0.03)
        var out: [LEDColor] = []
        out.reserveCapacity(n)

        for i in 0..<n {
            twinkleLevels[i] *= decay
            if twinkleLevels[i] < 0.02 && rng.nextUnitDouble() < spawnChance {
                twinkleLevels[i] = 1.0
                twinkleHues[i] = rng.nextUnitDouble()
            }
            let starTint = ColorMath.mix(.white, ColorMath.hsv(twinkleHues[i], s: 0.5), 0.5)
            out.append(ColorMath.mix(background, starTint, twinkleLevels[i]).ledColor)
        }
        return out
    }

    private mutating func renderSparkle(n: Int, dt: Double, sp: Double, c1: RGBFloat) -> [LEDColor] {
        let decay = exp(-dt * 10.0)
        let spawnChance = dt * 0.6 * sp
        let base = ColorMath.scale(c1, 0.35)
        var out: [LEDColor] = []
        out.reserveCapacity(n)

        for i in 0..<n {
            sparkleLevels[i] *= decay
            if rng.nextUnitDouble() < spawnChance {
                sparkleLevels[i] = 1.0
            }
            out.append(ColorMath.mix(base, .white, sparkleLevels[i]).ledColor)
        }
        return out
    }

    private mutating func renderFire(n: Int, dt: Double, sp: Double) -> [LEDColor] {
        let m = fireHeat.count
        let coolScale = (550.0 / Double(m) + 2.0) / 255.0
        fireAccumulator += dt * 60.0 * sp

        while fireAccumulator >= 1.0 {
            fireAccumulator -= 1.0
            for i in 0..<m {
                fireHeat[i] = max(0.0, fireHeat[i] - rng.nextUnitDouble() * coolScale)
            }
            if m >= 3 {
                for i in stride(from: m - 1, through: 2, by: -1) {
                    fireHeat[i] = (fireHeat[i - 1] + 2.0 * fireHeat[i - 2]) / 3.0
                }
            }
            if rng.nextUnitDouble() < 0.5 {
                let y = min(m - 1, Int(floor(rng.nextUnitDouble() * 3.0)))
                fireHeat[y] = min(1.0, fireHeat[y] + 0.6 + rng.nextUnitDouble() * 0.4)
            }
        }

        var out: [LEDColor] = []
        out.reserveCapacity(n)
        for i in 0..<n {
            let symIdx = min(i, n - 1 - i)
            out.append(Self.fireColor(fireHeat[symIdx]).ledColor)
        }
        return out
    }

    private static func fireColor(_ heat: Double) -> RGBFloat {
        let clamped = max(0.0, min(1.0, heat))
        let u = clamped * 3.0
        if u < 1.0 {
            return RGBFloat(r: 255.0 * u, g: 0.0, b: 0.0)
        } else if u < 2.0 {
            return RGBFloat(r: 255.0, g: 255.0 * (u - 1.0), b: 0.0)
        } else {
            return RGBFloat(r: 255.0, g: 255.0, b: 255.0 * (u - 2.0))
        }
    }

    private mutating func renderCandle(n: Int, dt: Double) -> [LEDColor] {
        if rng.nextUnitDouble() < dt * 8.0 {
            candleTarget = 0.55 + rng.nextUnitDouble() * 0.45
        }
        candleValue += (candleTarget - candleValue) * min(1.0, dt * 12.0)
        let color = ColorMath.scale(RGBFloat(r: 255.0, g: 120.0, b: 20.0), candleValue).ledColor
        return Array(repeating: color, count: n)
    }

    private mutating func renderRipple(n: Int, t: Double, dt: Double, sp: Double, c2: RGBFloat) -> [LEDColor] {
        if rng.nextUnitDouble() < dt * 0.8 * sp {
            rippleDrops.append(
                RippleDrop(
                    x: rng.nextUnitDouble() * Double(n),
                    t0: t,
                    hue: rng.nextUnitDouble()
                )
            )
        }
        rippleDrops.removeAll { $0.t0 > t || (t - $0.t0) >= 3.0 }

        let background = ColorMath.scale(c2, 0.03)
        var out: [LEDColor] = []
        out.reserveCapacity(n)

        for i in 0..<n {
            let fi = Double(i)
            var c = background
            for drop in rippleDrops {
                let age = t - drop.t0
                let radius = age * 14.0 * sp
                let dist = abs(abs(fi - drop.x) - radius)
                if dist < 2.0 {
                    let weight = (1.0 - dist / 2.0) * max(0.0, 1.0 - age / 3.0)
                    c = ColorMath.mix(c, ColorMath.hsv(drop.hue), weight)
                }
            }
            out.append(c.ledColor)
        }
        return out
    }
}
