import SwiftUI
import OpenQuikCore

struct StripPreviewBar: View {
    let colors: [LEDColor]

    var body: some View {
        Canvas { context, size in
            let count = max(1, colors.count)
            let cellWidth = size.width / CGFloat(count)
            for idx in 0..<count {
                let rgb = idx < colors.count ? colors[idx] : .black
                let rect = CGRect(
                    x: CGFloat(idx) * cellWidth,
                    y: 0,
                    width: ceil(cellWidth),
                    height: size.height
                )
                context.fill(Path(rect), with: .color(rgb.swiftUIColor))
            }
        }
        .frame(height: 22)
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
        )
        .accessibilityLabel("Live LED strip preview")
    }
}
