import Foundation

/// OpenDX-parity Music Sync visualizer engine supporting all 5 styles:
/// `spectrum`, `pulse`, `vu`, `beat`, and `flow`.
///
/// Dimming math (auto-gain `0.12` floor, `v ** 1.5` spectrum curve, `0.04`/`0.05` floors,
/// and linear RGB output) is intentionally kept 1:1 with OpenDX for v1 parity.
final class MusicSyncRenderer {
    private typealias RGB = (Double, Double, Double)

    private var bands: [Double] = []
    private var peak: Double = 0.2
    private var vu: Double = 0.0
    private var bassAvg: Double = 0.0
    private var flash: Double = 0.0
    private var lastBeat: Double = -1.0
    private var beatHue: Double = 0.0
    private var flowBuffer: [RGB] = []

    func reset() {
        bands.removeAll(keepingCapacity: true)
        peak = 0.2
        vu = 0.0
        bassAvg = 0.0
        flash = 0.0
        lastBeat = -1.0
        beatHue = 0.0
        flowBuffer.removeAll(keepingCapacity: true)
    }

    func render(context: RenderContext, dsp: MusicDSP) -> [LEDColor] {
        let n = max(1, min(253, context.ledCount))
        let dt = context.dt
        let t = context.time
        let settings = context.settings

        let mirror = settings.musicMirror
        let rainbow = settings.musicRainbow
        let sens = max(10, min(200, settings.sens))
        let gain = Double(sens) / 100.0
        let base: RGB = (
            Double(settings.musicColor.r),
            Double(settings.musicColor.g),
            Double(settings.musicColor.b)
        )

        let bandCount = mirror ? Int(ceil(Double(n) / 2.0)) : n
        if bands.count != bandCount {
            bands = [Double](repeating: 0, count: bandCount)
        }

        let decay = exp(-dt * 6.0)
        var frameMax = 0.0
        for b in 0..<bandCount {
            let f0 = 40.0 * pow(350.0, Double(b) / Double(bandCount))
            let f1 = 40.0 * pow(350.0, Double(b + 1) / Double(bandCount))
            let v = dsp.bandLevel(lowHz: f0, highHz: f1)
            if v > frameMax { frameMax = v }
            if v > bands[b] {
                bands[b] = v
            } else {
                bands[b] = bands[b] * decay + v * (1.0 - decay)
            }
        }

        peak = max(frameMax, max(peak * exp(-dt * 0.25), 0.12))

        @inline(__always)
        func norm(_ v: Double) -> Double {
            min(1.0, max(0.0, (v / peak) * gain))
        }

        @inline(__always)
        func colAt(_ x: Double) -> RGB {
            rainbow ? Self.hsv(x * 0.8 + t * 0.02) : base
        }

        @inline(__always)
        func idx(_ i: Int) -> Int {
            mirror ? min(i, n - 1 - i) : i
        }

        let bass = norm(dsp.bandLevel(lowHz: 30, highHz: 160))
        let level = norm(dsp.bandLevel(lowHz: 40, highHz: 8000))
        let denom = mirror ? Double(n) / 2.0 : Double(n)

        switch settings.music {
        case .spectrum:
            var out: [LEDColor] = []
            out.reserveCapacity(n)
            for i in 0..<n {
                let b = min(bandCount - 1, Int(floor((Double(idx(i)) / denom) * Double(bandCount))))
                let intensity = pow(norm(bands[b]), 1.5)
                let rgb = Self.scale(colAt(Double(b) / Double(bandCount)), intensity)
                out.append(LEDColor(clampingR: rgb.0, g: rgb.1, b: rgb.2))
            }
            return out

        case .pulse:
            let c = rainbow ? Self.hsv(t * 0.05) : base
            let rgb = Self.scale(c, 0.04 + 0.96 * pow(bass, 1.6))
            return Array(repeating: LEDColor(clampingR: rgb.0, g: rgb.1, b: rgb.2), count: n)

        case .vu:
            vu = level > vu ? level : vu * exp(-dt * 3.0)
            var out: [LEDColor] = []
            out.reserveCapacity(n)
            for i in 0..<n {
                let p = Double(idx(i)) / denom
                if p < vu {
                    let rgb = rainbow ? Self.mix((0, 255, 60), (255, 0, 0), p) : base
                    out.append(LEDColor(clampingR: rgb.0, g: rgb.1, b: rgb.2))
                } else {
                    out.append(.black)
                }
            }
            return out

        case .beat:
            bassAvg = bassAvg * 0.92 + bass * 0.08
            if bass > bassAvg * 1.35 && bass > 0.25 && (t - lastBeat) > 0.15 {
                lastBeat = t
                flash = 1.0
                beatHue = Self.posMod(beatHue + 0.2 + Double.random(in: 0..<1) * 0.4, 1.0)
            }
            flash *= exp(-dt * 4.0)
            let c = rainbow ? Self.hsv(beatHue) : base
            let rgb = Self.scale(c, 0.05 + 0.95 * flash)
            return Array(repeating: LEDColor(clampingR: rgb.0, g: rgb.1, b: rgb.2), count: n)

        case .flow:
            if flowBuffer.count != n {
                flowBuffer = Array(repeating: (0, 0, 0), count: n)
            }
            let steps = max(1, Int((dt * 40.0).rounded()))
            let lo = norm(dsp.bandLevel(lowHz: 30, highHz: 200))
            let mid = norm(dsp.bandLevel(lowHz: 200, highHz: 2000))
            let hi = norm(dsp.bandLevel(lowHz: 2000, highHz: 12000))
            let c: RGB = rainbow
                ? (255.0 * pow(lo, 1.4), 255.0 * pow(mid, 1.4), 255.0 * pow(hi, 1.4))
                : Self.scale(base, pow(level, 1.4))
            let half = Int(ceil(Double(n) / 2.0))

            for _ in 0..<steps {
                if mirror {
                    if half > 1 {
                        for i in 0..<(half - 1) {
                            flowBuffer[i] = flowBuffer[i + 1]
                        }
                    }
                    if n - half + 1 < n {
                        for i in stride(from: n - 1, through: n - half + 1, by: -1) {
                            flowBuffer[i] = flowBuffer[i - 1]
                        }
                    }
                    flowBuffer[half - 1] = c
                    flowBuffer[n - half] = c
                } else {
                    if n > 1 {
                        for i in stride(from: n - 1, through: 1, by: -1) {
                            flowBuffer[i] = flowBuffer[i - 1]
                        }
                    }
                    flowBuffer[0] = c
                }
            }

            return flowBuffer.map { LEDColor(clampingR: $0.0, g: $0.1, b: $0.2) }
        }
    }

    private static func posMod(_ x: Double, _ m: Double) -> Double {
        let r = x.truncatingRemainder(dividingBy: m)
        return r < 0 ? r + m : r
    }

    private static func hsv(_ h: Double, s: Double = 1.0, v: Double = 1.0) -> RGB {
        let hw = posMod(h, 1.0) * 6.0
        let i = Int(floor(hw))
        let f = hw - Double(i)
        let p = v * (1.0 - s)
        let q = v * (1.0 - f * s)
        let t = v * (1.0 - (1.0 - f) * s)
        let raw: RGB
        switch i % 6 {
        case 0: raw = (v, t, p)
        case 1: raw = (q, v, p)
        case 2: raw = (p, v, t)
        case 3: raw = (p, q, v)
        case 4: raw = (t, p, v)
        default: raw = (v, p, q)
        }
        return (raw.0 * 255.0, raw.1 * 255.0, raw.2 * 255.0)
    }

    private static func mix(_ a: RGB, _ b: RGB, _ t: Double) -> RGB {
        (
            a.0 + (b.0 - a.0) * t,
            a.1 + (b.1 - a.1) * t,
            a.2 + (b.2 - a.2) * t
        )
    }

    private static func scale(_ c: RGB, _ k: Double) -> RGB {
        (c.0 * k, c.1 * k, c.2 * k)
    }
}
