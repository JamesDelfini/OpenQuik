import Foundation

/// Music Sync visualizer engine supporting all 5 OpenDX styles (`spectrum`, `pulse`, `vu`,
/// `beat`, and `flow`) plus configurable dynamic dimming, noise gate, and peak-tracker curves.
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

    func resetPeak(floor: Double = 0.2) {
        peak = max(0.2, floor)
    }

    func render(
        context: RenderContext,
        dsp: MusicDSP,
        dimming: MusicDimmingSettings = .default,
        collectTelemetry: Bool = true
    ) -> (colors: [LEDColor], telemetry: MusicDimmingTelemetry?) {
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

        let decay = exp(-dt * 6.0 * dimming.releaseMultiplier)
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

        peak = max(frameMax, max(peak * exp(-dt * dimming.peakDecayRate), dimming.autoGainFloor))

        @inline(__always)
        func norm(_ v: Double) -> Double {
            let linear = min(1.0, max(0.0, (v / peak) * gain))
            return dimming.applyNoiseGate(linear)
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

        let telemetry: MusicDimmingTelemetry? = collectTelemetry
            ? MusicDimmingTelemetry(
                rawFrameMax: frameMax,
                autoGainPeak: peak,
                effectiveBoost: peak > 0 ? gain / peak : 0,
                gatedBass: bass,
                gatedLevel: level,
                totalLEDCount: n
            )
            : nil

        let colors: [LEDColor]
        switch settings.music {
        case .spectrum:
            let expVal = dimming.useClassicPerStyleCurves ? 1.5 : dimming.curveExponent
            var out: [LEDColor] = []
            out.reserveCapacity(n)
            for i in 0..<n {
                let b = min(bandCount - 1, Int(floor((Double(idx(i)) / denom) * Double(bandCount))))
                let intensity = pow(norm(bands[b]), expVal)
                let rgb = ColorMath.scale(colAt(Double(b) / Double(bandCount)), intensity)
                out.append(rgb.ledColor)
            }
            colors = out

        case .pulse:
            let floorVal = dimming.useClassicPerStyleFloors ? 0.04 : dimming.idleFloor
            let expVal = dimming.useClassicPerStyleCurves ? 1.6 : dimming.curveExponent
            let c = rainbow ? ColorMath.hsv(t * 0.05) : base
            let rgb = ColorMath.scale(c, floorVal + (1.0 - floorVal) * pow(bass, expVal))
            colors = Array(repeating: rgb.ledColor, count: n)

        case .vu:
            let vuCurve = dimming.useClassicPerStyleCurves ? 1.0 : max(1.0, dimming.curveExponent / 1.5)
            let shapedLevel = vuCurve == 1.0 ? level : pow(level, vuCurve)
            vu = shapedLevel > vu ? shapedLevel : vu * exp(-dt * 3.0 * dimming.releaseMultiplier)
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
            colors = out

        case .beat:
            bassAvg = bassAvg * 0.92 + bass * 0.08
            if bass > bassAvg * 1.35 && bass > 0.25 && (t - lastBeat) > 0.15 {
                lastBeat = t
                flash = 1.0
                beatHue = ColorMath.posMod(beatHue + 0.2 + Double.random(in: 0..<1) * 0.4, 1.0)
            }
            flash *= exp(-dt * 4.0 * dimming.releaseMultiplier)
            let floorVal = dimming.useClassicPerStyleFloors ? 0.05 : dimming.idleFloor
            let flashShape = dimming.useClassicPerStyleCurves ? 1.0 : max(1.0, dimming.curveExponent / 1.5)
            let shapedFlash = flashShape == 1.0 ? flash : pow(flash, flashShape)
            let c = rainbow ? ColorMath.hsv(beatHue) : base
            let rgb = ColorMath.scale(c, floorVal + (1.0 - floorVal) * shapedFlash)
            colors = Array(repeating: rgb.ledColor, count: n)

        case .flow:
            if flowBuffer.count != n {
                flowBuffer = Array(repeating: .black, count: n)
            }
            let steps = max(1, Int((dt * 40.0).rounded()))
            let expVal = dimming.useClassicPerStyleCurves ? 1.4 : dimming.curveExponent
            let lo = norm(dsp.bandLevel(lowHz: 30, highHz: 200))
            let mid = norm(dsp.bandLevel(lowHz: 200, highHz: 2000))
            let hi = norm(dsp.bandLevel(lowHz: 2000, highHz: 12000))
            let c: RGBFloat = rainbow
                ? RGBFloat(r: 255.0 * pow(lo, expVal), g: 255.0 * pow(mid, expVal), b: 255.0 * pow(hi, expVal))
                : ColorMath.scale(base, pow(level, expVal))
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

            colors = flowBuffer.map(\.ledColor)
        }

        return (colors, telemetry)
    }
}
