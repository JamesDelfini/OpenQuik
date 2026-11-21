import Foundation

public enum ProtocolAction: UInt8, Sendable {
    case setSyncScreen = 0x80
    case readDeviceInfo = 0x82
    case setLedEffect = 0x85
    case setSectionLED = 0x86
    case setBrightness = 0x87
    case setDynamicSpeed = 0x8A
    case setSoundSensitivity = 0x8B
    case turnOffLight = 0x97
    case setComputerRhythm = 0x98
}

public struct SequenceGenerator: Sendable {
    private var current: UInt8 = 1

    public init() {}

    /// Increments sequence ID before returning, cycling `1...254` (first emitted value is `2`).
    public mutating func next() -> UInt8 {
        current = (current >= 254) ? 1 : (current + 1)
        return current
    }
}

public enum WireProtocol {
    public static func checksum(_ bytes: [UInt8]) -> UInt8 {
        var sum: UInt32 = 0
        for byte in bytes {
            sum &+= UInt32(byte)
        }
        return UInt8(sum & 0xFF)
    }

    public static let rbSectionChunkMaxBytes = 55
    public static let rbChunkDelayMilliseconds = 20
    public static let hidReportSize = 64
    public static let hidContinuationDelayMilliseconds = 1
    public static let rxBufferMaxBytes = 4096
    public static let deviceInfoReplyLength = 24
    public static let deviceInfoTimeoutMilliseconds = 300

    public static func splitHIDOutputReports(_ frame: [UInt8]) -> [[UInt8]] {
        guard !frame.isEmpty else { return [] }
        var reports: [[UInt8]] = []
        var offset = 0
        while offset < frame.count {
            var report = [UInt8](repeating: 0, count: hidReportSize)
            let count = min(hidReportSize, frame.count - offset)
            for i in 0..<count {
                report[i] = frame[offset + i]
            }
            reports.append(report)
            offset += hidReportSize
        }
        return reports
    }

    public static func trimHIDInputReport(_ raw: [UInt8]) -> [UInt8] {
        if raw.count >= 3,
           raw[0] == 0x52,
           raw[1] == 0x42,
           raw[2] >= 6,
           Int(raw[2]) <= raw.count {
            return Array(raw[0..<Int(raw[2])])
        }
        var end = raw.count
        while end > 0 && raw[end - 1] == 0x00 {
            end -= 1
        }
        return Array(raw[0..<end])
    }

    public static func parseDeviceInfoReply(_ slice: ArraySlice<UInt8>) -> DeviceInfo? {
        guard slice.count == deviceInfoReplyLength else { return nil }
        let base = slice.startIndex
        guard slice[base] == 0x52,
              slice[base + 1] == 0x42,
              slice[base + 4] == ProtocolAction.readDeviceInfo.rawValue else {
            return nil
        }

        let deviceID = String(
            format: "%02x%02x%02x",
            slice[base + 5],
            slice[base + 6],
            slice[base + 7]
        )
        let displaySizeInches = Int(slice[base + 8])
        let ledCount = Int(slice[base + 11])
        let uuidBytes = slice[(base + 12)..<(base + 20)]
        let uuidHex = uuidBytes.map { String(format: "%02x", $0) }.joined()
        let major = Int(slice[base + 21])
        let minor = Int(slice[base + 22])
        let patch = Int(slice[base + 23])

        return DeviceInfo(
            deviceID: deviceID,
            displaySizeInches: displaySizeInches,
            ledCount: ledCount,
            uuidHex: uuidHex,
            firmwareMajor: major,
            firmwareMinor: minor,
            firmwarePatch: patch
        )
    }

    public static func findDeviceInfoReply(
        in rxBuffer: [UInt8],
        expectedSeq: UInt8
    ) -> (exact: DeviceInfo?, fallback: DeviceInfo?) {
        guard rxBuffer.count >= deviceInfoReplyLength else {
            return (nil, nil)
        }
        var lastFallback: DeviceInfo?
        let lastStart = rxBuffer.count - deviceInfoReplyLength
        for i in 0...lastStart {
            if rxBuffer[i] == 0x52,
               rxBuffer[i + 1] == 0x42,
               rxBuffer[i + 4] == ProtocolAction.readDeviceInfo.rawValue {
                let slice = rxBuffer[i..<(i + deviceInfoReplyLength)]
                if let parsed = parseDeviceInfoReply(slice) {
                    if rxBuffer[i + 3] == expectedSeq {
                        return (parsed, parsed)
                    }
                    lastFallback = parsed
                }
            }
        }
        return (nil, lastFallback)
    }

    public static func rbFrame(action: ProtocolAction, payload: [UInt8] = [], seq: UInt8) -> [UInt8] {
        let totalLength = 6 + payload.count
        var frame: [UInt8] = []
        frame.reserveCapacity(totalLength)
        frame.append(0x52) // 'R'
        frame.append(0x42) // 'B'
        frame.append(UInt8(totalLength & 0xFF))
        frame.append(seq)
        frame.append(action.rawValue)
        frame.append(contentsOf: payload)
        frame.append(checksum(frame))
        return frame
    }

    public static func rbSectionLEDFrames(groups: [UInt8], sequence: inout SequenceGenerator) -> [[UInt8]] {
        guard !groups.isEmpty else { return [] }
        var frames: [[UInt8]] = []
        var offset = 0
        while offset < groups.count {
            let end = min(offset + rbSectionChunkMaxBytes, groups.count)
            let chunk = Array(groups[offset..<end])
            frames.append(rbFrame(action: .setSectionLED, payload: chunk, seq: sequence.next()))
            offset = end
        }
        return frames
    }

    public static func scFrame(groups: [UInt8], seq: UInt8) -> [UInt8] {
        let totalLength = 7 + groups.count
        var frame: [UInt8] = []
        frame.reserveCapacity(totalLength)
        frame.append(0x53) // 'S'
        frame.append(0x43) // 'C'
        frame.append(UInt8((totalLength >> 8) & 0xFF))
        frame.append(UInt8(totalLength & 0xFF))
        frame.append(seq)
        frame.append(ProtocolAction.setSyncScreen.rawValue)
        frame.append(contentsOf: groups)
        frame.append(checksum(frame))
        return frame
    }

    public static func toGroups(rgb: [UInt8], ledCount: Int) -> [UInt8] {
        let clampedCount = min(max(ledCount, 1), 253)
        let n = min(clampedCount, rgb.count / 3)
        guard n > 0 else { return [] }

        var groups: [UInt8] = []
        var start = 0
        while start < n {
            let base = start * 3
            let r = rgb[base]
            let g = rgb[base + 1]
            let b = rgb[base + 2]
            var end = start + 1
            while end < n {
                let idx = end * 3
                if rgb[idx] == r && rgb[idx + 1] == g && rgb[idx + 2] == b {
                    end += 1
                } else {
                    break
                }
            }
            groups.append(UInt8(start + 1))
            groups.append(r)
            groups.append(g)
            groups.append(b)
            groups.append(UInt8(end))
            start = end
        }
        return groups
    }
}
