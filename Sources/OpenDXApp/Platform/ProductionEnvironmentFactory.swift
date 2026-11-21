import Foundation
import OpenDXCore

enum ProductionEnvironmentFactory {
    static func makeEnvironment() -> PlatformEnvironment {
        PlatformEnvironment(
            controllerTransport: NativeUSBControllerTransportAdapter(),
            audioCapture: PlaceholderAudioCaptureAdapter(),
            screenCapture: PlaceholderScreenCaptureAdapter(),
            systemLifecycle: PlaceholderSystemLifecycleAdapter(),
            settingsStore: UserDefaultsSettingsStore(),
            clock: SystemClockAdapter()
        )
    }
}
