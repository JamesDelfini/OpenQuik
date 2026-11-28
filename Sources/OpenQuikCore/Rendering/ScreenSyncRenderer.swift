import Foundation
import os

/// Thread-safe holder sharing the latest captured `ScreenFrame` between background capture callbacks,
/// the `OpenQuikSession` preview state, and `ScreenSyncRenderer`.
public final class ScreenFrameBox: Sendable {
    private struct State {
        var frame: ScreenFrame?
        var resetGeneration: UInt64 = 0
        var captureGeneration: UInt64 = 0
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    public init() {}

    @discardableResult
    public func beginCaptureGeneration() -> UInt64 {
        state.withLock { s in
            s.captureGeneration &+= 1
            s.resetGeneration &+= 1
            s.frame = nil
            return s.captureGeneration
        }
    }

    @discardableResult
    public func storeFrame(_ frame: ScreenFrame, forGeneration generation: UInt64) -> Bool {
        state.withLock { s in
            guard s.captureGeneration == generation else { return false }
            s.frame = frame
            return true
        }
    }

    public func clearAndReset() {
        state.withLock { s in
            s.captureGeneration &+= 1
            s.resetGeneration &+= 1
            s.frame = nil
        }
    }

    public var currentGeneration: UInt64 {
        state.withLock { $0.captureGeneration }
    }

    public func snapshot() -> (frame: ScreenFrame?, resetGeneration: UInt64) {
        state.withLock { ($0.frame, $0.resetGeneration) }
    }
}

public enum ScreenSide: String, CaseIterable, Equatable, Hashable, Sendable {
    case left
    case top
    case right
    case bottom
}

public struct NormalizedRect: Equatable, Hashable, Sendable {
    public let x0: Double
    public let y0: Double
    public let x1: Double
    public let y1: Double

    public init(x0: Double, y0: Double, x1: Double, y1: Double) {
        self.x0 = x0
        self.y0 = y0
        self.x1 = x1
        self.y1 = y1
    }

    public static let fullScreen = NormalizedRect(x0: 0, y0: 0, x1: 1, y1: 1)
}

public struct ScreenLEDPlacement: Equatable, Hashable, Sendable {
    public let index: Int
    public let side: ScreenSide
    /// Normalized monitor X coordinate (`0...1`, left to right).
    public let x: Double
    /// Normalized monitor Y coordinate (`0...1`, top to bottom).
    public let y: Double
    public let sampleRect: NormalizedRect

    public init(
        index: Int,
        side: ScreenSide,
        x: Double,
        y: Double,
        sampleRect: NormalizedRect
    ) {
        self.index = index
        self.side = side
        self.x = x
        self.y = y
        self.sampleRect = sampleRect
    }
}

public struct ScreenSyncRenderer: ModeRenderer {
    public static let captureWidth = 128
    public static let captureHeight = 72

    private let frameBox: ScreenFrameBox
    private var lastSeenResetGeneration: UInt64 = 0
    private var previousColors: [(r: Double, g: Double, b: Double)]?

    public init(frameBox: ScreenFrameBox) {
        self.frameBox = frameBox
    }

    /// Exact OpenDX `SIDES` perimeter traversal order viewed from the front of the display.
    public static func sidesOrder(start: StartCorner, direction: WalkDirection) -> [ScreenSide] {
        switch (direction, start) {
        case (.clockwise, .bottomLeft):
            return [.left, .top, .right, .bottom]
        case (.clockwise, .topLeft):
            return [.top, .right, .bottom, .left]
        case (.clockwise, .topRight):
            return [.right, .bottom, .left, .top]
        case (.clockwise, .bottomRight):
            return [.bottom, .left, .top, .right]
        case (.counterClockwise, .bottomLeft):
            return [.bottom, .right, .top, .left]
        case (.counterClockwise, .bottomRight):
            return [.right, .top, .left, .bottom]
        case (.counterClockwise, .topRight):
            return [.top, .left, .bottom, .right]
        case (.counterClockwise, .topLeft):
            return [.left, .bottom, .right, .top]
        }
    }

    /// Exact OpenDX `sidePoint(side, dir, u)` mapping `u in 0...1` to normalized `(x, y)` (origin top-left).
    public static func sidePoint(
        side: ScreenSide,
        direction: WalkDirection,
        u: Double
    ) -> (x: Double, y: Double) {
        switch (direction, side) {
        case (.clockwise, .left):
            return (0, 1 - u)
        case (.clockwise, .top):
            return (u, 0)
        case (.clockwise, .right):
            return (1, u)
        case (.clockwise, .bottom):
            return (1 - u, 1)
        case (.counterClockwise, .left):
            return (0, u)
        case (.counterClockwise, .top):
            return (1 - u, 0)
        case (.counterClockwise, .right):
            return (1, 1 - u)
        case (.counterClockwise, .bottom):
            return (u, 1)
        }
    }

    /// Exact OpenDX `layoutLeds()` computing perimeter dot coordinates and edge sampling rectangles.
    public static func layoutLEDs(
        layout: ScreenLayout,
        depth: Int
    ) -> [ScreenLEDPlacement] {
        let d = Double(max(3, min(40, depth))) / 100.0
        var placements: [ScreenLEDPlacement] = []
        let orderedSides = sidesOrder(start: layout.start, direction: layout.direction)

        for side in orderedSides {
            let rawCount: Int
            switch side {
            case .left: rawCount = layout.left
            case .top: rawCount = layout.top
            case .right: rawCount = layout.right
            case .bottom: rawCount = layout.bottom
            }
            let n = max(0, min(253, rawCount))
            guard n > 0 else { continue }

            let halfStep = 0.5 / Double(n)
            for k in 0..<n {
                let u = (Double(k) + 0.5) / Double(n)
                let (cx, cy) = sidePoint(side: side, direction: layout.direction, u: u)
                let rect: NormalizedRect
                switch side {
                case .left:
                    rect = NormalizedRect(x0: 0, y0: cy - halfStep, x1: d, y1: cy + halfStep)
                case .right:
                    rect = NormalizedRect(x0: 1 - d, y0: cy - halfStep, x1: 1, y1: cy + halfStep)
                case .top:
                    rect = NormalizedRect(x0: cx - halfStep, y0: 0, x1: cx + halfStep, y1: d)
                case .bottom:
                    rect = NormalizedRect(x0: cx - halfStep, y0: 1 - d, x1: cx + halfStep, y1: 1)
                }
                placements.append(
                    ScreenLEDPlacement(
                        index: placements.count,
                        side: side,
                        x: cx,
                        y: cy,
                        sampleRect: rect
                    )
                )
            }
        }
        return placements
    }

    /// Exact OpenDX 16:9 `autoLayout(sides)` for 3 sides (L/T/R) or 4 sides, resetting start to bottom-left CW.
    public static func autoLayout(sides: Int, ledCount: Int) -> ScreenLayout {
        let n = max(1, min(253, ledCount))
        let ar = 16.0 / 9.0
        if sides == 4 {
            let top = Int((Double(n) * ar / (2.0 * (1.0 + ar))).rounded())
            let left = max(0, (n - 2 * top) / 2)
            let right = max(0, n - 2 * top - left)
            return ScreenLayout(
                left: left,
                top: top,
                right: right,
                bottom: top,
                start: .bottomLeft,
                direction: .clockwise
            )
        } else {
            let top = Int((Double(n) * ar / (ar + 2.0)).rounded())
            let left = max(0, (n - top) / 2)
            let right = max(0, n - top - left)
            return ScreenLayout(
                left: left,
                top: top,
                right: right,
                bottom: 0,
                start: .bottomLeft,
                direction: .clockwise
            )
        }
    }

    public static func layoutMismatchWarning(layout: ScreenLayout, ledCount: Int) -> String? {
        let n = max(1, min(253, ledCount))
        let total = layout.totalLEDs
        guard total != n else { return nil }
        return "Layout has \(total) LEDs but the strip has \(n)."
    }

    /// Converts a `kCVPixelFormatType_32BGRA` buffer (with arbitrary `bytesPerRow` IOSurface alignment padding)
    /// into a tightly packed RGB `ScreenFrame` (`width * height * 3`).
    public static func makeFrameFromBGRA(
        baseAddress: UnsafeRawPointer,
        byteCount: Int,
        width: Int,
        height: Int,
        bytesPerRow: Int
    ) -> ScreenFrame? {
        guard width > 0, height > 0, bytesPerRow >= width * 4 else { return nil }
        let requiredBytes = (height - 1) * bytesPerRow + width * 4
        guard byteCount >= requiredBytes else { return nil }

        let src = baseAddress.assumingMemoryBound(to: UInt8.self)
        var rgb = [UInt8](repeating: 0, count: width * height * 3)
        rgb.withUnsafeMutableBufferPointer { dstBuf in
            guard let dst = dstBuf.baseAddress else { return }
            var dstIdx = 0
            for y in 0..<height {
                let rowOffset = y * bytesPerRow
                for x in 0..<width {
                    let pixelOffset = rowOffset + x * 4
                    dst[dstIdx] = src[pixelOffset + 2]     // R
                    dst[dstIdx + 1] = src[pixelOffset + 1] // G
                    dst[dstIdx + 2] = src[pixelOffset]     // B
                    dstIdx += 3
                }
            }
        }
        return ScreenFrame(width: width, height: height, rgbBytes: rgb)
    }

    public static func makeFrameFromBGRA(
        bytes: [UInt8],
        width: Int,
        height: Int,
        bytesPerRow: Int
    ) -> ScreenFrame? {
        bytes.withUnsafeBytes { rawBuf in
            guard let baseAddress = rawBuf.baseAddress else { return nil }
            return makeFrameFromBGRA(
                baseAddress: baseAddress,
                byteCount: rawBuf.count,
                width: width,
                height: height,
                bytesPerRow: bytesPerRow
            )
        }
    }

    public static func sampleAverage(
        frame: ScreenFrame,
        rect: NormalizedRect
    ) -> (r: Double, g: Double, b: Double) {
        let w = frame.width
        let h = frame.height
        guard w > 0, h > 0, frame.rgbBytes.count >= w * h * 3 else {
            return (0, 0, 0)
        }

        let ix0 = max(0, min(w - 1, Int(floor(rect.x0 * Double(w)))))
        let ix1 = max(ix0 + 1, min(w, Int(ceil(rect.x1 * Double(w)))))
        let iy0 = max(0, min(h - 1, Int(floor(rect.y0 * Double(h)))))
        let iy1 = max(iy0 + 1, min(h, Int(ceil(rect.y1 * Double(h)))))

        var sumR: Double = 0
        var sumG: Double = 0
        var sumB: Double = 0
        var count: Double = 0

        let bytes = frame.rgbBytes
        for y in iy0..<iy1 {
            let rowStart = y * w
            for x in ix0..<ix1 {
                let offset = (rowStart + x) * 3
                sumR += Double(bytes[offset])
                sumG += Double(bytes[offset + 1])
                sumB += Double(bytes[offset + 2])
                count += 1
            }
        }

        guard count > 0 else { return (0, 0, 0) }
        return (sumR / count, sumG / count, sumB / count)
    }

    private static func processSample(
        _ raw: (r: Double, g: Double, b: Double),
        satBoost: Int,
        blackCut: Int
    ) -> (r: Double, g: Double, b: Double) {
        let clampedBoost = max(0, min(100, satBoost))
        let boost = 1.0 + Double(clampedBoost) / 50.0
        let gray = (raw.r + raw.g + raw.b) / 3.0
        var r = max(0.0, min(255.0, gray + (raw.r - gray) * boost))
        var g = max(0.0, min(255.0, gray + (raw.g - gray) * boost))
        var b = max(0.0, min(255.0, gray + (raw.b - gray) * boost))

        let clampedCut = Double(max(0, min(60, blackCut)))
        if max(r, max(g, b)) < clampedCut {
            r = 0
            g = 0
            b = 0
        }
        return (r, g, b)
    }

    public mutating func render(context: RenderContext) -> [LEDColor] {
        let n = max(1, min(253, context.ledCount))
        let snap = frameBox.snapshot()
        if snap.resetGeneration != lastSeenResetGeneration {
            lastSeenResetGeneration = snap.resetGeneration
            previousColors = nil
        }
        guard let frame = snap.frame else {
            return Array(repeating: .black, count: n)
        }

        let settings = context.settings
        var processed: [(r: Double, g: Double, b: Double)] = []
        processed.reserveCapacity(n)

        switch settings.syncStyle {
        case .average:
            let avg = Self.sampleAverage(frame: frame, rect: .fullScreen)
            let p = Self.processSample(avg, satBoost: settings.satBoost, blackCut: settings.blackCut)
            processed = Array(repeating: p, count: n)
        case .edges:
            let placements = Self.layoutLEDs(layout: settings.screenLayout, depth: settings.depth)
            for i in 0..<n {
                if i < placements.count {
                    let avg = Self.sampleAverage(frame: frame, rect: placements[i].sampleRect)
                    processed.append(Self.processSample(avg, satBoost: settings.satBoost, blackCut: settings.blackCut))
                } else {
                    processed.append((0, 0, 0))
                }
            }
        }

        let clampedSmooth = max(0, min(95, settings.smooth))
        let alpha = 1.0 - Double(clampedSmooth) / 100.0
        let smoothed: [(r: Double, g: Double, b: Double)]
        if let prev = previousColors, prev.count == n {
            var next: [(r: Double, g: Double, b: Double)] = []
            next.reserveCapacity(n)
            for i in 0..<n {
                let p = prev[i]
                let v = processed[i]
                next.append((
                    r: p.r + (v.r - p.r) * alpha,
                    g: p.g + (v.g - p.g) * alpha,
                    b: p.b + (v.b - p.b) * alpha
                ))
            }
            smoothed = next
        } else {
            smoothed = processed
        }
        previousColors = smoothed

        return smoothed.map { LEDColor(clampingR: $0.r, g: $0.g, b: $0.b) }
    }

    public mutating func reset() {
        lastSeenResetGeneration = 0
        previousColors = nil
    }
}
