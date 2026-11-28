import Foundation

public struct HardwareModeState: Equatable, Sendable {
    public var effectType: Int
    public var effectIndex: Int
    public var brightness: Int
    public var speed: Int
    public var soundSensitivity: Int
    public var previousMode: LightingMode?

    public init(
        effectType: Int = 2,
        effectIndex: Int = 0,
        brightness: Int = 100,
        speed: Int = 50,
        soundSensitivity: Int = 50,
        previousMode: LightingMode? = nil
    ) {
        self.effectType = effectType
        self.effectIndex = effectIndex
        self.brightness = brightness
        self.speed = speed
        self.soundSensitivity = soundSensitivity
        self.previousMode = previousMode
    }
}

extension OpenQuikSession {
    public func setHardwareEffectType(_ type: Int) {
        hardwareState.effectType = max(0, min(255, type))
    }

    public func setHardwareEffectIndex(_ index: Int) {
        hardwareState.effectIndex = max(0, min(255, index))
    }

    public func sendHardwareEffect(type: Int? = nil, index: Int? = nil) async {
        let clampedType = max(0, min(255, type ?? hardwareState.effectType))
        let clampedIndex = max(0, min(255, index ?? hardwareState.effectIndex))
        hardwareState.effectType = clampedType
        hardwareState.effectIndex = clampedIndex
        hardwarePowerGeneration &+= 1
        isHardwareLightTurnedOff = false
        if !settings.power {
            settings.power = true
        }
        setMode(.hardware)
        do {
            try await sendRawRBCommand(
                action: .setLedEffect,
                payload: [UInt8(clampedType), UInt8(clampedIndex)]
            )
        } catch {
            let message = "Failed to send hardware effect: \(error.localizedDescription)"
            statusMessage = message
            appendDebugLog(message)
        }
    }

    public func stepHardwareEffectIndex(by delta: Int) async {
        let target = max(0, min(255, hardwareState.effectIndex + delta))
        await sendHardwareEffect(type: hardwareState.effectType, index: target)
    }

    public func previousHardwareEffect() async {
        await stepHardwareEffectIndex(by: -1)
    }

    public func nextHardwareEffect() async {
        await stepHardwareEffectIndex(by: 1)
    }

    public func setHardwareBrightness(_ value: Int) async {
        let clamped = max(0, min(100, value))
        hardwareState.brightness = clamped
        await sendHardwareRBCommand(action: .setBrightness, payload: [UInt8(clamped)], label: "hardware brightness")
    }

    public func setHardwareSpeed(_ value: Int) async {
        let clamped = max(0, min(100, value))
        hardwareState.speed = clamped
        await sendHardwareRBCommand(action: .setDynamicSpeed, payload: [UInt8(clamped)], label: "hardware speed")
    }

    public func setHardwareSoundSensitivity(_ value: Int) async {
        let clamped = max(0, min(100, value))
        hardwareState.soundSensitivity = clamped
        await sendHardwareRBCommand(action: .setSoundSensitivity, payload: [UInt8(clamped)], label: "hardware sound sensitivity")
    }

    public func turnOffHardwareLight() async {
        setMode(.hardware)
        isHardwareLightTurnedOff = true
        await sendHardwareRBCommand(action: .turnOffLight, payload: [], label: "hardware turn off")
    }

    public func returnToAppControl() {
        guard settings.mode == .hardware else { return }
        let target: LightingMode
        if let prev = hardwareState.previousMode, prev != .hardware {
            target = prev
        } else {
            target = .effects
        }
        hardwareState.previousMode = nil
        setMode(target)
    }

    public func clearDebugLog() {
        debugLog.removeAll()
    }

    @discardableResult
    public func requestDeviceInfo() async -> DeviceInfo? {
        guard connectionState.isConnected else {
            let message = "Connect a controller to read device info."
            deviceInfoStatus = message
            statusMessage = message
            appendDebugLog("Read device info: not connected")
            return nil
        }

        guard !isReadingDeviceInfo else {
            return deviceInfo
        }

        isReadingDeviceInfo = true
        defer { isReadingDeviceInfo = false }

        if let info = await readDeviceInfo() {
            if (1...253).contains(info.ledCount) && previewColors.count != info.ledCount {
                setLEDCount(info.ledCount)
            }
            deviceInfoStatus = Self.formatDeviceInfoSummary(info)
            statusMessage = nil
            return info
        } else {
            let message = "No response from controller to Read device info (0x82)."
            deviceInfoStatus = message
            statusMessage = message
            appendDebugLog("Read device info: no reply")
            return nil
        }
    }

    public static func formatDeviceInfoSummary(_ info: DeviceInfo) -> String {
        "Device \(info.deviceID) · \(info.ledCount) LEDs · \(info.displaySizeInches)\" · fw \(info.firmwareVersion) · \(info.recommendedTransport.rawValue)"
    }

    private func sendHardwareRBCommand(action: ProtocolAction, payload: [UInt8], label: String) async {
        do {
            try await sendRawRBCommand(action: action, payload: payload)
        } catch {
            let message = "Failed to send \(label): \(error.localizedDescription)"
            statusMessage = message
            appendDebugLog(message)
        }
    }
}
