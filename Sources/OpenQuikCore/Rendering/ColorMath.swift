import Foundation

struct RGBFloat: Equatable, Sendable {
    var r: Double
    var g: Double
    var b: Double

    static let black = RGBFloat(r: 0, g: 0, b: 0)
    static let white = RGBFloat(r: 255, g: 255, b: 255)

    init(r: Double, g: Double, b: Double) {
        self.r = r
        self.g = g
        self.b = b
    }

    init(_ color: LEDColor) {
        self.r = Double(color.r)
        self.g = Double(color.g)
        self.b = Double(color.b)
    }

    var ledColor: LEDColor {
        LEDColor(clampingR: r, g: g, b: b)
    }
}

enum ColorMath {
    /// OpenDX speed multiplier curve: `(speed / 50)^1.4` (equals `1.0` at default `speed = 50`).
    static func speedMultiplier(for speed: Int) -> Double {
        let clamped = max(1, min(100, speed))
        return pow(Double(clamped) / 50.0, 1.4)
    }

    /// Always-non-negative floating-point modulo in `[0, m)`.
    static func posMod(_ x: Double, _ m: Double) -> Double {
        guard m > 0 else { return 0 }
        let remainder = x.truncatingRemainder(dividingBy: m)
        let shifted = remainder < 0 ? remainder + m : remainder
        return shifted >= m ? 0 : shifted
    }

    /// 6-sector HSV to RGB (`[0...255]`), wrapping hue `h` modulo 1.
    static func hsv(_ h: Double, s: Double = 1.0, v: Double = 1.0) -> RGBFloat {
        let hw = posMod(h, 1.0) * 6.0
        let sector = Int(floor(hw)) % 6
        let f = hw - floor(hw)
        let p = v * (1.0 - s)
        let q = v * (1.0 - f * s)
        let t = v * (1.0 - (1.0 - f) * s)

        let (rf, gf, bf): (Double, Double, Double)
        switch sector {
        case 0: (rf, gf, bf) = (v, t, p)
        case 1: (rf, gf, bf) = (q, v, p)
        case 2: (rf, gf, bf) = (p, v, t)
        case 3: (rf, gf, bf) = (p, q, v)
        case 4: (rf, gf, bf) = (t, p, v)
        default: (rf, gf, bf) = (v, p, q)
        }
        return RGBFloat(r: rf * 255.0, g: gf * 255.0, b: bf * 255.0)
    }

    static func mix(_ a: RGBFloat, _ b: RGBFloat, _ t: Double) -> RGBFloat {
        RGBFloat(
            r: a.r + (b.r - a.r) * t,
            g: a.g + (b.g - a.g) * t,
            b: a.b + (b.b - a.b) * t
        )
    }

    static func scale(_ c: RGBFloat, _ k: Double) -> RGBFloat {
        RGBFloat(r: c.r * k, g: c.g * k, b: c.b * k)
    }
}
