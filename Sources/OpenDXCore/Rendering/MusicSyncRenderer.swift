import Foundation

/// OpenDX-parity Music Sync visualizer engine supporting all 5 styles:
/// `spectrum`, `pulse`, `vu`, `beat`, and `flow`.
///
/// Dimming math (auto-gain `0.12` floor, `v ** 1.5` spectrum curve, `0.04`/`0.05` floors,
/// and linear RGB output) is intentionally kept 1:1 with OpenDX for v1 parity.
final class MusicSyncRenderer {
    private var bands: [Double] = []
    private var peak: Double = 0.2
    private var vu: Double = 0.0
    private var bassAvg: Double = 0.0
    private var flash: Double = 0.0
    private var lastBeat: Double = -1.0
    private var beatHue: Double = 0.0
    private var flowBuffer: [RGBFloat] = []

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
        let base = RGBFloat(settings.musicColor)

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
        func colAt(_ x: Double) -> RGBFloat {
            rainbow ? ColorMath.hsv(x * 0.8 + t * 0.02) : base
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
                let rgb = ColorMath.scale(colAt(Double(b) / Double(bandCount)), intensity)
                out.append(rgb.ledColor)
            }
            return out

        case .pulse:
            let c = rainbow ? ColorMath.hsv(t * 0.05) : base
            let rgb = ColorMath.scale(c, 0.04 + 0.96 * pow(bass, 1.6))
            return Array(repeating: rgb.ledColor, count: n)

        case .vu:
            vu = level > vu ? level : vu * exp(-dt * 3.0)
            let vuGreen = RGBFloat(r: 0, g: 255, b: 60)
            let vuRed = RGBFloat(r: 255, g: 0, b: 0)
            var out: [LEDColor] = []
            out.reserveCapacity(n)
            for i in 0..<n {
                let p = Double(idx(i)) / denom
                if p < vu {
                    let rgb = rainbow ? ColorMath.mix(vuGreen, vuRed, p) : base
                    out.append(rgb.ledColor)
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
                beatHue = ColorMath.posMod(beatHue + 0.2 + Double.random(in: 0..<1) * 0.4, 1.0)
            }
            flash *= exp(-dt * 4.0)
            let c = rainbow ? ColorMath.hsv(beatHue) : base
            let rgb = ColorMath.scale(c, 0.05 + 0.95 * flash)
            return Array(repeating: rgb.ledColor, count: n)

        case .flow:
            if flowBuffer.count != n {
                flowBuffer = Array(repeating: .black, count: n)
            }
            let steps = max(1, Int((dt * 40.0).rounded()))
            let lo = norm(dsp.bandLevel(lowHz: 30, highHz: 200))
            let mid = norm(dsp.bandLevel(lowHz: 200, highHz: 2000))
            let hi = norm(dsp.bandLevel(lowHz: 2000, highHz: 12000))
            let c: RGBFloat = rainbow
                ? RGBFloat(r: 255.0 * pow(lo, 1.4), g: 255.0 * pow(mid, 1.4), b: 255.0 * pow(hi, 1.4))
                : ColorMath.scale(base, pow(level, 1.4))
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

            return flowBuffer.map(\.ledColor)
        }
    }
}
