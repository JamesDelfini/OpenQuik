import AppKit
import SwiftUI
import OpenQuikCore

extension LEDColor {
    var swiftUIColor: Color {
        Color(
            .sRGB,
            red: Double(r) / 255.0,
            green: Double(g) / 255.0,
            blue: Double(b) / 255.0,
            opacity: 1.0
        )
    }

    init(swiftUIColor: Color) {
        let nsColor = NSColor(swiftUIColor).usingColorSpace(.sRGB) ?? NSColor.white
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        nsColor.getRed(&r, green: &g, blue: &b, alpha: &a)
        self.init(
            clampingR: Double(r) * 255.0,
            g: Double(g) * 255.0,
            b: Double(b) * 255.0
        )
    }
}
