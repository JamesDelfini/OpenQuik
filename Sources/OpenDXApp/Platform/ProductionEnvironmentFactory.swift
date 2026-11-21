import Foundation
import OpenDXCore

enum ProductionEnvironmentFactory {
    static func makeEnvironment() -> PlatformEnvironment {
        PlatformEnvironment(
            controllerTransport: NativeUSBControllerTransportAdapter(),
            audioCapture: NativeAudioCaptureAdapter(),
            screenCapture: PlaceholderScreenCaptureAdapter(),
            systemLifecycle: PlaceholderSystemLifecycleAdapter(),
            settingsStore: UserDefaultsSettingsStore(),
            clock: SystemClockAdapter()
        )
    }
}
